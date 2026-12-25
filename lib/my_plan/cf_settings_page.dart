import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'cf_auto_probe.dart';
import 'cf_optimizer.dart';
import 'cf_settings.dart';
import 'cf_speedtest_page.dart';

class MyPlanCfSettingsPage extends StatefulWidget {
  final int profileId;
  final List<CfPlan> plans;
  final CfOptimizerSettings initialSettings;
  final bool ipv6MasterEnabled;
  final CfPreference? Function(CfPlan plan) choiceFor;
  final CfCandidateHistory history;
  final List<String> customCidrs;
  final String? Function() issue;
  final ValueChanged<CfOptimizerSettings> onSettingsChanged;
  final Future<void> Function(
    CfPlan plan,
    CfMode mode,
    String? ip,
    String? downloadIp,
  )
  onApplyPlanSelection;
  final Future<void> Function(
    CfOptimizerSettings nextSettings, {
    String? bannerText,
  })?
  onApplyOptimizerSettings;
  final Future<void> Function(CfPlan plan) onOpenPlanSheet;

  const MyPlanCfSettingsPage({
    super.key,
    required this.profileId,
    required this.plans,
    required this.initialSettings,
    this.ipv6MasterEnabled = true,
    required this.choiceFor,
    required this.history,
    required this.customCidrs,
    required this.issue,
    required this.onSettingsChanged,
    required this.onApplyPlanSelection,
    this.onApplyOptimizerSettings,
    required this.onOpenPlanSheet,
  });

  @override
  State<MyPlanCfSettingsPage> createState() => _MyPlanCfSettingsPageState();
}

class _MyPlanCfSettingsPageState extends State<MyPlanCfSettingsPage> {
  late CfOptimizerSettings _settings;
  late TextEditingController _cnamesController;
  late TextEditingController _downloadHostController;
  late TextEditingController _downloadPathController;
  final TextEditingController _newProfileNameController =
      TextEditingController();
  final TextEditingController _fixedIpController = TextEditingController();
  bool _editingCnames = false;
  bool _editingDownload = false;
  bool _addingProfile = false;
  bool _showHostOverrides = false;
  String? _editingFixedNodeId;
  bool _auxiliaryTesting = false;
  String? _statusMessage;

  CfProfile get _active => _settings.activeProfile;

  @override
  void initState() {
    super.initState();
    _settings = widget.initialSettings;
    _cnamesController = TextEditingController(
      text: _active.preferredCnames.join(', '),
    );
    _downloadHostController = TextEditingController(
      text: _settings.downloadTestHost,
    );
    _downloadPathController = TextEditingController(
      text: _settings.downloadTestPath,
    );
  }

  @override
  void dispose() {
    _cnamesController.dispose();
    _downloadHostController.dispose();
    _downloadPathController.dispose();
    _newProfileNameController.dispose();
    _fixedIpController.dispose();
    super.dispose();
  }

  void _syncControllersForActive() {
    _cnamesController.text = _active.preferredCnames.join(', ');
  }

  void _update(CfOptimizerSettings next, {bool applyLive = false, String? banner}) {
    setState(() {
      _settings = next;
      _statusMessage = null;
    });
    _syncControllersForActive();
    if (applyLive && widget.onApplyOptimizerSettings != null) {
      unawaited(widget.onApplyOptimizerSettings!(next, bannerText: banner));
    } else {
      widget.onSettingsChanged(next);
    }
  }

  Future<void> _openSpeedtest() async {
    final picked = await showSheet<CfSpeedtestPickResult>(
      context: context,
      builder: (_) => MyPlanCfSpeedtestPage(
        plans: widget.plans,
        initialPlan: widget.plans.isNotEmpty ? widget.plans.first : null,
        targetProfile: _active,
        settings: _settings,
        ipv6MasterEnabled: widget.ipv6MasterEnabled,
        history: widget.history,
        customCidrs: widget.customCidrs,
        issue: widget.issue,
      ),
    );
    if (picked == null || !mounted) return;
    final metric = picked.metric;
    final isV6 = picked.ipv6 || picked.ip.contains(':');
    final updatedProfile = _active.copyWith(
      pinnedIpv4: isV6 ? null : picked.ip,
      pinnedIpv6: isV6 ? picked.ip : null,
      lastColo: metric?.colo,
      lastRegion: metric?.region,
      lastTtfbMs: metric?.effectiveRttMs,
      lastJitterMs: metric?.jitterMs,
      lastLossRate: metric?.lossRate,
      lastH3Ok: metric?.h3Ok,
      lastDownloadMbps: metric?.downloadMbps,
    );
    final nextSettings = _settings.upsertProfile(updatedProfile);
    if (widget.onApplyOptimizerSettings != null) {
      setState(() => _settings = nextSettings);
      await widget.onApplyOptimizerSettings!(
        nextSettings,
        bannerText: '已将 ${picked.ip} 驻留到「${updatedProfile.name}」并应用到全部关联节点',
      );
    } else {
      _update(nextSettings);
      if (picked.plan != null) {
        await widget.onApplyPlanSelection(
          picked.plan!,
          picked.mode,
          picked.ip,
          null,
        );
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _runAuxiliaryDownloadCheck() async {
    if (_auxiliaryTesting) return;
    final ip = _active.pinnedIpv4 ??
        (widget.ipv6MasterEnabled ? _active.pinnedIpv6 : null);
    if (ip == null) return;
    final seed = widget.plans.isNotEmpty ? widget.plans.first : null;
    final target = seed?.upload ?? seed?.download;
    final sni = target?.sni ?? defaultCfDownloadTestHost;
    final host = target?.host ?? sni;
    final port = target?.port ?? 443;
    setState(() {
      _auxiliaryTesting = true;
      _statusMessage = null;
    });
    try {
      final raw = await coreController.cfSweep(
        ipv6: ip.contains(':'),
        concurrency: 16,
        maxSubnets: 1,
        singleIp: ip,
        sni: sni,
        host: host,
        port: port,
        preferredCnames: const [],
        customCidrs: const [],
        preferredRegions: _active.preferredRegions,
        excludeIps: const [],
        enableDownload: true,
        enableH3Probe: true,
        downloadHost: _settings.downloadTestHost,
        downloadPath: _settings.downloadTestPath,
        downloadMaxBytes: cloudflareBandwidthCapBytes,
        minMbps: 0,
        targetPerRegion: 1,
        earlyExitOnCname: false,
      );
      final rawList = (raw['results'] as List?) ?? const [];
      if (!mounted) return;
      if (rawList.isNotEmpty && rawList.first is Map) {
        final item = rawList.first as Map;
        final ttfb = (item['ttfbMs'] as num?)?.toInt() ??
            (item['httpsMs'] as num?)?.toInt();
        final jitter = (item['jitterMs'] as num?)?.toInt();
        final loss = (item['lossRate'] as num?)?.toDouble();
        final h3 = item['h3Ok'] is bool ? item['h3Ok'] as bool : null;
        final mbps = (item['downloadMbps'] as num?)?.toDouble();
        final colo = (item['colo'] as String?)?.trim();
        final updated = _active.copyWith(
          lastColo: (colo != null && colo.isNotEmpty) ? colo : null,
          lastRegion: (colo != null && colo.isNotEmpty)
              ? cfRegionForColo(colo)
              : null,
          lastTtfbMs: ttfb,
          lastJitterMs: jitter,
          lastLossRate: loss,
          lastH3Ok: h3,
          lastDownloadMbps: (mbps != null && mbps > 0) ? mbps : null,
        );
        _update(_settings.upsertProfile(updated));
        setState(() {
          _statusMessage =
              '辅助复测完成：TTFB ${ttfb ?? '--'} ms · 丢包 ${((loss ?? 0) * 100).round()}%${mbps != null && mbps > 0 ? ' · ${mbps.toStringAsFixed(1)} Mbps' : ''}';
        });
      } else {
        setState(() => _statusMessage = '驻留地址当前不可达，建议重新扫描优选');
      }
    } catch (_) {
      if (mounted) setState(() => _statusMessage = '辅助复测失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _auxiliaryTesting = false);
    }
  }

  String _activeSummaryLine() {
    final parts = <String>[];
    if (_active.pinnedIpv4 != null) parts.add('IPv4 ${_active.pinnedIpv4}');
    if (_active.pinnedIpv6 != null) {
      parts.add(
        widget.ipv6MasterEnabled
            ? 'IPv6 ${_active.pinnedIpv6}'
            : 'IPv6 已由总开关暂停',
      );
    }
    if (parts.isEmpty) return '尚未驻留优选地址（当前走原生域名）';
    final metrics = <String>[];
    if (_active.lastColo != null) metrics.add(_active.lastColo!);
    if (_active.lastTtfbMs != null) metrics.add('${_active.lastTtfbMs}ms');
    if (_active.lastLossRate != null) {
      metrics.add('丢包 ${(_active.lastLossRate! * 100).round()}%');
    }
    if (_active.lastH3Ok == true) metrics.add('H3✓');
    if (_active.lastDownloadMbps != null) {
      metrics.add('${_active.lastDownloadMbps!.toStringAsFixed(1)} Mbps');
    }
    return metrics.isEmpty
        ? parts.join('  ·  ')
        : '${parts.join('  ·  ')}\n${metrics.join(' · ')}';
  }

  String _overrideSummary(CfNodeOverride? ov) {
    if (ov == null || ov.isDefault) {
      return '跟随默认档案（${_active.name}）';
    }
    return switch (ov.mode) {
      CfNodeOverrideMode.followDefault => '跟随默认档案（${_active.name}）',
      CfNodeOverrideMode.profile =>
        '指定档案：${_settings.profileById(ov.profileId)?.name ?? _active.name}',
      CfNodeOverrideMode.fixed =>
        '固定 IP：${[?ov.fixedIpv4, ?ov.fixedIpv6].join(' / ')}',
      CfNodeOverrideMode.domain => '原生域名（跳过优选）',
    };
  }

  @override
  Widget build(BuildContext context) {
    final hostGroups = cfHostGroupsFromPlans(widget.plans);
    final profiles = _settings.effectiveProfiles;
    final hasOverrideCount = _settings.nodeOverrides.length;

    return Scaffold(
      isLoading: _auxiliaryTesting,
      title: 'Cloudflare 优选档案',
      body: Builder(
        builder: (bodyContext) => ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            bodyContext.contentTopPadding,
            16,
            24 + bodyContext.bottomInset,
          ),
          children: [
            generateSection(
              title: '当前默认档案',
              items: [
                ListItem<String>.options(
                  key: const Key('cf_active_profile_selector'),
                  title: const Text('生效档案'),
                  value: _active.id,
                  options: [for (final p in profiles) p.id],
                  textBuilder: (id) =>
                      _settings.profileById(id)?.name ?? defaultCfProfileName,
                  onChanged: (id) => _update(
                    _settings.copyWith(activeProfileId: id),
                    applyLive: true,
                    banner: '已切换默认 CF 优选档案',
                  ),
                ),
                ListItem(
                  key: const Key('cf_active_profile_status'),
                  title: const Text('驻留边缘节点'),
                  subtitle: Text(
                    _activeSummaryLine(),
                    style: AppTextStyle.caption1.of(context).toTabular,
                  ),
                ),
                if (_active.hasPinnedIp)
                  ListItem(
                    key: const Key('cf_aux_retest_btn'),
                    title: Text(
                      _auxiliaryTesting
                          ? '正在辅助复测...'
                          : '单点辅助测速（TTFB / 丢包 / 1 MB）',
                    ),
                    trailing: const GlyphIcon(AppGlyphs.bolt),
                    onTap: _auxiliaryTesting
                        ? null
                        : () => unawaited(_runAuxiliaryDownloadCheck()),
                  ),
                if (_active.hasPinnedIp)
                  ListItem(
                    key: const Key('cf_clear_pinned_btn'),
                    title: const Text('清除此档案驻留地址（恢复原生域名）'),
                    onTap: () => _update(
                      _settings.upsertProfile(
                        _active.copyWith(
                          clearPinnedIpv4: true,
                          clearPinnedIpv6: true,
                          clearMetrics: true,
                        ),
                      ),
                      applyLive: true,
                      banner: '已清除驻留地址',
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: TonalButton(
                key: const Key('cf_open_speedtest_btn'),
                size: TonalButtonSize.bar,
                glyph: AppGlyphs.bolt,
                label: '扫描并更新「${_active.name}」',
                onPressed: _openSpeedtest,
              ),
            ),
            if (_statusMessage != null) ...[
              const SizedBox(height: 8),
              generateSection(
                items: [
                  ListItem(
                    title: Text(
                      _statusMessage!,
                      style: AppTextStyle.caption1.of(context).toTabular,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 12),
            generateSection(
              title: '优先观察区域',
              items: [
                for (final code in allCloudflareRegionTags)
                  ListItem.toggle(
                    key: Key('cf_region_toggle_$code'),
                    title: Text(formatCfRegionLabel(code)),
                    value: _active.preferredRegions.contains(code),
                    onChanged: (enabled) {
                      final next = List<String>.from(_active.preferredRegions);
                      if (enabled && !next.contains(code)) {
                        next.add(code);
                      } else if (!enabled) {
                        next.remove(code);
                      }
                      _update(
                        _settings.upsertProfile(
                          _active.copyWith(preferredRegions: next),
                        ),
                      );
                    },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            generateSection(
              title: '候选池与档案管理',
              items: [
                ListItem.toggle(
                  key: const Key('cf_cname_hybrid_toggle'),
                  title: const Text('CNAME + IP 混合优选'),
                  value: _active.enableCnameHybrid,
                  onChanged: (v) => _update(
                    _settings.upsertProfile(
                      _active.copyWith(enableCnameHybrid: v),
                    ),
                  ),
                ),
                if (_active.enableCnameHybrid) ...[
                  ListItem(
                    key: const Key('cf_cname_edit_toggle'),
                    title: const Text('优选 CNAME 域名'),
                    subtitle: Text(
                      '${_active.preferredCnames.length} 个域名',
                      style: AppTextStyle.caption1.of(context).toTabular,
                    ),
                    trailing: GlyphIcon(
                      _editingCnames
                          ? AppGlyphs.chevronDown
                          : AppGlyphs.chevronForward,
                    ),
                    onTap: () =>
                        setState(() => _editingCnames = !_editingCnames),
                  ),
                  if (_editingCnames) ...[
                    FormRow(
                      title: '逗号分隔',
                      trailing: FormRowTextField(
                        key: const Key('cf_cname_list_field'),
                        controller: _cnamesController,
                        hintText: 'www.wto.org, icook.hk',
                        autocorrect: false,
                        enableSuggestions: false,
                      ),
                    ),
                    ListItem(
                      key: const Key('cf_cname_save_btn'),
                      title: const Text('保存 CNAME 列表'),
                      onTap: () {
                        final parsed = _cnamesController.text.split(
                          RegExp(r'[\n,;]+'),
                        );
                        _update(
                          _settings.upsertProfile(
                            _active.copyWith(preferredCnames: parsed),
                          ),
                        );
                        setState(() => _editingCnames = false);
                      },
                    ),
                  ],
                ],
                ListItem(
                  key: const Key('cf_add_profile_toggle'),
                  title: const Text('新建优选档案'),
                  trailing: GlyphIcon(
                    _addingProfile
                        ? AppGlyphs.chevronDown
                        : AppGlyphs.chevronForward,
                  ),
                  onTap: () => setState(() => _addingProfile = !_addingProfile),
                ),
                if (_addingProfile) ...[
                  FormRow(
                    title: '档案名',
                    trailing: FormRowTextField(
                      key: const Key('cf_new_profile_name_field'),
                      controller: _newProfileNameController,
                      hintText: '例如：美西下载 / 亚洲低延迟',
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                  ),
                  ListItem(
                    key: const Key('cf_new_profile_save_btn'),
                    title: const Text('创建并切换'),
                    onTap: () {
                      final name = _newProfileNameController.text.trim();
                      if (name.isEmpty) return;
                      final newId =
                          'cfp_${DateTime.now().millisecondsSinceEpoch}';
                      final created = CfProfile(id: newId, name: name);
                      _newProfileNameController.clear();
                      _update(
                        _settings
                            .upsertProfile(created)
                            .copyWith(activeProfileId: newId),
                      );
                      setState(() => _addingProfile = false);
                    },
                  ),
                ],
                if (_active.id != defaultCfProfileId)
                  ListItem(
                    key: const Key('cf_delete_profile_btn'),
                    title: Text('删除档案「${_active.name}」'),
                    onTap: () => _update(
                      _settings.deleteProfile(_active.id),
                      applyLive: true,
                      banner: '已删除档案并切回默认优选',
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            generateSection(
              title: '质量监控与验活源',
              items: [
                ListItem<int>.options(
                  key: const Key('cf_auto_cooldown_selector'),
                  title: const Text('劣化重测冷却'),
                  subtitle: const Text('异常触发的最短间隔'),
                  value: _settings.autoCooldownMinutes,
                  options: cfAutoCooldownMinuteOptions,
                  textBuilder: formatCfCooldownLabel,
                  onChanged: (v) =>
                      _update(_settings.copyWith(autoCooldownMinutes: v)),
                ),
                ListItem.toggle(
                  key: const Key('cf_auto_fallback_toggle'),
                  title: const Text('失败自动回退'),
                  subtitle: const Text('自动优选劣化时自动切换备用节点'),
                  value: _settings.autoFallbackEnabled,
                  onChanged: (v) =>
                      _update(_settings.copyWith(autoFallbackEnabled: v)),
                ),
                ListItem(
                  key: const Key('cf_download_source_toggle'),
                  title: const Text('1 MB 验活测速源'),
                  subtitle: Text(
                    _settings.downloadTestHost,
                    style: AppTextStyle.caption1.of(context).toTabular,
                  ),
                  trailing: GlyphIcon(
                    _editingDownload
                        ? AppGlyphs.chevronDown
                        : AppGlyphs.chevronForward,
                  ),
                  onTap: () =>
                      setState(() => _editingDownload = !_editingDownload),
                ),
                if (_editingDownload) ...[
                  FormRow(
                    title: '主机',
                    trailing: FormRowTextField(
                      key: const Key('cf_download_host_field'),
                      controller: _downloadHostController,
                      hintText: defaultCfDownloadTestHost,
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                  ),
                  FormRow(
                    title: '路径',
                    trailing: FormRowTextField(
                      key: const Key('cf_download_path_field'),
                      controller: _downloadPathController,
                      hintText: defaultCfDownloadTestPath,
                      autocorrect: false,
                      enableSuggestions: false,
                    ),
                  ),
                  ListItem(
                    key: const Key('cf_download_save_btn'),
                    title: const Text('保存验活测速源'),
                    onTap: () {
                      _update(
                        _settings.copyWith(
                          downloadTestHost: _downloadHostController.text,
                          downloadTestPath: _downloadPathController.text,
                        ),
                      );
                      setState(() => _editingDownload = false);
                    },
                  ),
                ],
              ],
            ),
            if (hostGroups.isNotEmpty) ...[
              const SizedBox(height: 14),
              generateSection(
                title: '个别节点独立覆写',
                items: [
                  ListItem(
                    key: const Key('cf_host_overrides_toggle'),
                    title: const Text('按主机节点覆写'),
                    subtitle: Text(
                      hasOverrideCount > 0
                          ? '已自定义 $hasOverrideCount 台主机（其余跟随默认档案）'
                          : '全部 ${hostGroups.length} 台主机均跟随默认档案',
                      style: AppTextStyle.caption1.of(context).toTabular,
                    ),
                    trailing: GlyphIcon(
                      _showHostOverrides
                          ? AppGlyphs.chevronDown
                          : AppGlyphs.chevronForward,
                    ),
                    onTap: () => setState(
                      () => _showHostOverrides = !_showHostOverrides,
                    ),
                  ),
                  if (_showHostOverrides)
                    for (final host in hostGroups) ...[
                      Builder(
                        builder: (context) {
                          final ov = _settings.nodeOverrides[host.nodeId];
                          final currentOption = switch (ov?.mode) {
                            CfNodeOverrideMode.domain => '__domain__',
                            CfNodeOverrideMode.fixed => '__fixed__',
                            CfNodeOverrideMode.profile =>
                              'profile:${ov?.profileId ?? _active.id}',
                            _ => '__default__',
                          };
                          final optionKeys = <String>[
                            '__default__',
                            for (final p in profiles)
                              if (p.id != _active.id) 'profile:${p.id}',
                            '__fixed__',
                            '__domain__',
                          ];
                          if (!optionKeys.contains(currentOption)) {
                            optionKeys.insert(1, currentOption);
                          }
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListItem<String>.options(
                                key: Key('cf_host_override_${host.nodeId}'),
                                title: Text(host.displayName),
                                subtitle: Text(
                                  '${_overrideSummary(ov)} · 覆盖 ${host.plans.length} 条 CF 路径',
                                  style: AppTextStyle.caption1
                                      .of(context)
                                      .toTabular,
                                ),
                                value: currentOption,
                                options: optionKeys,
                                textBuilder: (opt) {
                                  if (opt == '__default__') {
                                    return '跟随默认档案（${_active.name}）';
                                  }
                                  if (opt == '__domain__') {
                                    return '原生域名（不优选）';
                                  }
                                  if (opt == '__fixed__') {
                                    return '自定义固定 IP';
                                  }
                                  if (opt.startsWith('profile:')) {
                                    final pid = opt.substring(8);
                                    return '指定档案：${_settings.profileById(pid)?.name ?? pid}';
                                  }
                                  return opt;
                                },
                                onChanged: (opt) {
                                  if (opt == '__default__') {
                                    setState(() => _editingFixedNodeId = null);
                                    _update(
                                      _settings.withNodeOverride(
                                        host.nodeId,
                                        const CfNodeOverride(
                                          mode: CfNodeOverrideMode.followDefault,
                                        ),
                                      ),
                                      applyLive: true,
                                    );
                                  } else if (opt == '__domain__') {
                                    setState(() => _editingFixedNodeId = null);
                                    _update(
                                      _settings.withNodeOverride(
                                        host.nodeId,
                                        const CfNodeOverride(
                                          mode: CfNodeOverrideMode.domain,
                                        ),
                                      ),
                                      applyLive: true,
                                    );
                                  } else if (opt == '__fixed__') {
                                    _fixedIpController.text =
                                        ov?.fixedIpv4 ?? ov?.fixedIpv6 ?? '';
                                    setState(
                                      () => _editingFixedNodeId = host.nodeId,
                                    );
                                  } else if (opt.startsWith('profile:')) {
                                    final pid = opt.substring(8);
                                    setState(() => _editingFixedNodeId = null);
                                    _update(
                                      _settings.withNodeOverride(
                                        host.nodeId,
                                        CfNodeOverride(
                                          mode: CfNodeOverrideMode.profile,
                                          profileId: pid,
                                        ),
                                      ),
                                      applyLive: true,
                                    );
                                  }
                                },
                              ),
                              if (_editingFixedNodeId == host.nodeId) ...[
                                FormRow(
                                  title: '固定 IP',
                                  trailing: FormRowTextField(
                                    key: Key('cf_host_fixed_field_${host.nodeId}'),
                                    controller: _fixedIpController,
                                    hintText: '输入 IPv4 或 IPv6',
                                    autocorrect: false,
                                    enableSuggestions: false,
                                  ),
                                ),
                                ListItem(
                                  key: Key('cf_host_fixed_save_${host.nodeId}'),
                                  title: const Text('保存固定 IP'),
                                  onTap: () {
                                    final ip = _fixedIpController.text.trim();
                                    final parsed = InternetAddress.tryParse(ip);
                                    if (parsed == null) {
                                      setState(
                                        () => _statusMessage = '请输入合法的 IPv4 或 IPv6 地址',
                                      );
                                      return;
                                    }
                                    final isV6 = parsed.type == InternetAddressType.IPv6;
                                    setState(() => _editingFixedNodeId = null);
                                    _update(
                                      _settings.withNodeOverride(
                                        host.nodeId,
                                        CfNodeOverride(
                                          mode: CfNodeOverrideMode.fixed,
                                          fixedIpv4: isV6 ? ov?.fixedIpv4 : ip,
                                          fixedIpv6: isV6 ? ip : ov?.fixedIpv6,
                                        ),
                                      ),
                                      applyLive: true,
                                      banner: '已为 ${host.displayName} 绑定固定 IP $ip',
                                    );
                                  },
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
