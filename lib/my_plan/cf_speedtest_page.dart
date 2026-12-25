import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'cf_auto_probe.dart';
import 'cf_optimizer.dart';
import 'cf_optimizer_sheet.dart';
import 'cf_settings.dart';

typedef CfSpeedtestPickResult = ({
  CfPlan? plan,
  String profileId,
  CfMode mode,
  String ip,
  bool ipv6,
  MyPlanCfProbeResult? metric,
});

class MyPlanCfSpeedtestPage extends StatefulWidget {
  final List<CfPlan> plans;
  final CfPlan? initialPlan;
  final CfProfile? targetProfile;
  final CfOptimizerSettings settings;
  final bool ipv6MasterEnabled;
  final CfCandidateHistory? history;
  final List<String> customCidrs;
  final String? Function() issue;
  final MyPlanCfTwoStageProbeRunner? twoStageProbeRunner;

  const MyPlanCfSpeedtestPage({
    super.key,
    required this.plans,
    this.initialPlan,
    this.targetProfile,
    required this.settings,
    this.ipv6MasterEnabled = true,
    required this.issue,
    this.history,
    this.customCidrs = const [],
    this.twoStageProbeRunner,
  });

  @override
  State<MyPlanCfSpeedtestPage> createState() => _MyPlanCfSpeedtestPageState();
}

const _cfSweepSubnetOptions = <int>[512, 1500, 0];
const _cfSweepConcurrencyOptions = <int>[64, 128];

MyPlanCfProbeResult _parseSweepItem(Map item) {
  final ttfb = (item['ttfbMs'] as num?)?.toInt();
  final https = (item['httpsMs'] as num?)?.toInt();
  final dlMbps = (item['downloadMbps'] as num?)?.toDouble();
  final dlStatus = (item['downloadStatus'] as String?)?.trim();
  return MyPlanCfProbeResult(
    ip: (item['ip'] as String?) ?? '',
    cidr: (item['cidr'] as String?) ?? '',
    colo: (item['colo'] as String?)?.isEmpty == true
        ? null
        : item['colo'] as String?,
    tcpRttMs: (item['tcpMs'] as num?)?.toInt(),
    tlsRttMs: (item['tlsMs'] as num?)?.toInt(),
    httpsRttMs: https ?? ttfb,
    ttfbMs: ttfb ?? https,
    ttfbP95Ms: (item['ttfbP95Ms'] as num?)?.toInt(),
    jitterMs: (item['jitterMs'] as num?)?.toInt(),
    avgRttMs: ttfb ?? https,
    lossRate: (item['lossRate'] as num?)?.toDouble() ?? 0.0,
    probeCount: (item['probeCount'] as num?)?.toInt() ?? 1,
    successCount: (item['successCount'] as num?)?.toInt() ?? 1,
    reachable: true,
    h3Ok: item['h3Ok'] is bool ? item['h3Ok'] as bool : null,
    h3Ms: (item['h3Ms'] as num?)?.toInt(),
    downloadMbps: (dlMbps != null && dlMbps > 0) ? dlMbps : null,
    downloadBytes: (item['downloadBytes'] as num?)?.toInt(),
    downloadStatus: (dlStatus != null && dlStatus.isNotEmpty) ? dlStatus : null,
  );
}

class _MyPlanCfSpeedtestPageState extends State<MyPlanCfSpeedtestPage> {
  late CfProfile _profile;
  bool _ipv6 = false;
  int _subnetLimit = 512;
  int _concurrency = 128;
  bool _enableDownloadVerify = true;
  bool _running = false;
  String? _retestingIp;
  MyPlanCfProbeStage? _stage;
  int _completed = 0;
  int _total = 0;
  String? _error;
  List<MyPlanCfProbeResult> _results = const [];
  final _partial = <String, MyPlanCfProbeResult>{};
  int _scannedSubnets = 0;
  int _aliveTcp = 0;
  int _elapsedMs = 0;
  Map<String, int> _regionCounts = const {};

  @override
  void initState() {
    super.initState();
    _profile = widget.targetProfile ?? widget.settings.activeProfile;
    if (!widget.ipv6MasterEnabled) {
      _ipv6 = false;
    }
  }

  CfTarget _resolveProbeTarget() {
    final seed = widget.initialPlan ?? (widget.plans.isNotEmpty ? widget.plans.first : null);
    final candidate = seed?.upload ?? seed?.download;
    if (candidate != null) return candidate;
    return (sni: defaultCfDownloadTestHost, host: defaultCfDownloadTestHost, port: 443);
  }

  String _stageText() {
    if (_stage == MyPlanCfProbeStage.bandwidth) {
      final total = _total > 0 ? _total : defaultCloudflareDownloadTopCount;
      return '1 MB 验活中 $_completed/$total';
    }
    if (widget.twoStageProbeRunner != null && _total > 0) {
      return '延迟与丢包观测 $_completed/$_total';
    }
    return 'Go 核心 $_concurrency 并发扫描（TTFB + 丢包 + H3 + 1 MB 验活）...';
  }

  String _sourceTag(String cidr) {
    if (cidr.startsWith('CNAME') || cidr == '单点复测') return cidr;
    return '网段 $cidr';
  }

  String _formatMetricsLine(MyPlanCfProbeResult item) {
    final parts = <String>[];
    if (item.colo != null) {
      final reg = item.region;
      parts.add(
        reg != null && reg != 'OTHER' ? '${item.colo}($reg)' : item.colo!,
      );
    }
    final lossPct = (item.lossRate * 100).round();
    parts.add('丢包 $lossPct%(${item.successCount}/${item.probeCount})');
    if (item.h3Ok == true) {
      parts.add(item.h3Ms != null ? 'H3 ${item.h3Ms}ms' : 'H3✓');
    }
    if (item.downloadStatus == 'zero') {
      parts.add('0速');
    } else if (item.downloadStatus == 'blocked') {
      parts.add('测速源拒访');
    } else if (item.downloadMbps != null) {
      parts.add('${item.downloadMbps!.toStringAsFixed(1)} Mbps');
    }
    final detail = <String>[];
    if (item.tcpRttMs != null && item.tcpRttMs! > 0) {
      detail.add('TCP ${item.tcpRttMs}');
    }
    if (item.tlsRttMs != null && item.tlsRttMs! > 0) {
      detail.add('TLS ${item.tlsRttMs}');
    }
    if (item.jitterMs != null && item.probeCount >= 2) {
      detail.add('抖动 ${item.jitterMs}ms');
    }
    if (detail.isNotEmpty) {
      parts.add(detail.join(' / '));
    }
    parts.add(_sourceTag(item.cidr));
    return parts.join(' · ');
  }

  Future<void> _start() async {
    if (_running) return;
    if (widget.issue() case final msg?) {
      setState(() => _error = msg);
      return;
    }
    final target = _resolveProbeTarget();
    final useIpv6 = widget.ipv6MasterEnabled && _ipv6;
    setState(() {
      _running = true;
      _stage = MyPlanCfProbeStage.latency;
      _completed = 0;
      _total = _subnetLimit > 0 ? _subnetLimit : 1500;
      _error = null;
      _results = const [];
      _partial.clear();
      _scannedSubnets = 0;
      _aliveTcp = 0;
      _elapsedMs = 0;
      _regionCounts = const {};
    });

    bool current() => mounted && widget.issue() == null;
    try {
      List<MyPlanCfProbeResult> results;
      if (widget.twoStageProbeRunner != null) {
        results = await widget.twoStageProbeRunner!(
          ipv6: useIpv6,
          sampleCount: _subnetLimit > 0 ? _subnetLimit : 256,
          enableDownloadTest: _enableDownloadVerify,
          sniHost: target.sni,
          customCidrs: widget.customCidrs,
          onProgress: (stage, completed, total, latest) {
            if (!mounted) return;
            if (latest != null) _partial[latest.ip] = latest;
            setState(() {
              _stage = stage;
              _completed = completed;
              _total = total;
            });
          },
        );
      } else {
        final raw = await coreController.cfSweep(
          ipv6: useIpv6,
          concurrency: _concurrency,
          maxSubnets: _subnetLimit,
          sni: target.sni,
          host: target.host,
          port: target.port,
          preferredCnames: _profile.enableCnameHybrid
              ? _profile.preferredCnames
              : const [],
          customCidrs: widget.customCidrs,
          preferredRegions: _profile.preferredRegions,
          excludeIps: const [],
          enableDownload: _enableDownloadVerify,
          enableH3Probe: true,
          downloadHost: widget.settings.downloadTestHost,
          downloadPath: widget.settings.downloadTestPath,
          downloadMaxBytes: cloudflareBandwidthCapBytes,
          minMbps: 0,
          targetPerRegion: 2,
          earlyExitOnCname: false,
        );
        if (!current()) throw const FormatException('测速已停止');
        final rawList = (raw['results'] as List?) ?? const [];
        final rawCounts = (raw['regionCounts'] as Map?) ?? const {};
        final counts = <String, int>{
          for (final entry in rawCounts.entries)
            entry.key.toString(): (entry.value as num?)?.toInt() ?? 0,
        };
        results = [
          for (final item in rawList)
            if (item is Map) _parseSweepItem(item),
        ];
        if (mounted) {
          _scannedSubnets = (raw['scannedSubnets'] as num?)?.toInt() ?? 0;
          _aliveTcp = (raw['aliveTcp'] as num?)?.toInt() ?? 0;
          _elapsedMs = (raw['elapsedMs'] as num?)?.toInt() ?? 0;
          _regionCounts = counts;
        }
      }
      if (!mounted) return;
      final seedPlan =
          widget.initialPlan ?? (widget.plans.isNotEmpty ? widget.plans.first : null);
      if (seedPlan != null) {
        widget.history?.remember(
          seedPlan,
          CfProbeDirection.shared,
          useIpv6,
          results,
        );
      }
      setState(() {
        _results = results;
        _running = false;
        _stage = null;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = widget.issue() ?? '测速中断，请检查网络后重试';
        _results = _partial.values.toList();
        _running = false;
        _stage = null;
      });
    }
  }

  Future<void> _retestSingleIp(int index) async {
    if (_running || _retestingIp != null) return;
    if (index < 0 || index >= _results.length) return;
    final currentItem = _results[index];
    final target = _resolveProbeTarget();
    setState(() {
      _retestingIp = currentItem.ip;
      _error = null;
    });
    try {
      final raw = await coreController.cfSweep(
        ipv6: currentItem.ip.contains(':'),
        concurrency: 16,
        maxSubnets: 1,
        singleIp: currentItem.ip,
        sni: target.sni,
        host: target.host,
        port: target.port,
        preferredCnames: const [],
        customCidrs: const [],
        preferredRegions: _profile.preferredRegions,
        excludeIps: const [],
        enableDownload: true,
        enableH3Probe: true,
        downloadHost: widget.settings.downloadTestHost,
        downloadPath: widget.settings.downloadTestPath,
        downloadMaxBytes: cloudflareBandwidthCapBytes,
        minMbps: 0,
        targetPerRegion: 1,
        earlyExitOnCname: false,
      );
      final rawList = (raw['results'] as List?) ?? const [];
      if (mounted && rawList.isNotEmpty && rawList.first is Map) {
        final refreshed = _parseSweepItem(rawList.first as Map);
        final next = List<MyPlanCfProbeResult>.from(_results);
        next[index] = refreshed.copyWith(
          colo: refreshed.colo ?? currentItem.colo,
        );
        setState(() => _results = next);
      }
    } catch (_) {
      if (mounted) setState(() => _error = '单点辅助测速失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _retestingIp = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final useIpv6 = widget.ipv6MasterEnabled && _ipv6;
    final regionSummary = _profile.preferredRegions.isEmpty
        ? '全区域'
        : _profile.preferredRegions.join(' / ');

    return Scaffold(
      isLoading: _running || _retestingIp != null,
      title: 'Cloudflare 优选测速',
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
              title: '目标档案',
              items: [
                ListItem(
                  key: const Key('cf_speedtest_target_profile'),
                  title: Text(_profile.name),
                  subtitle: Text(
                    '目标区 $regionSummary${_profile.enableCnameHybrid ? ' · 含 ${_profile.preferredCnames.length} 个优选域名' : ''}',
                    style: AppTextStyle.caption1.of(context).toTabular,
                  ),
                ),
                ListItem<int>.options(
                  key: const Key('cf_speedtest_sample_count'),
                  title: const Text('/24 子网范围'),
                  value: _subnetLimit,
                  options: _cfSweepSubnetOptions,
                  textBuilder: (v) => switch (v) {
                    512 => '均衡（512 个 /24）',
                    1500 => '深度（1500 个 /24）',
                    0 => '全段（全部 /24）',
                    _ => '$v 个 /24',
                  },
                  onChanged: (v) {
                    if (_running) return;
                    setState(() => _subnetLimit = v);
                  },
                ),
                ListItem<int>.options(
                  key: const Key('cf_speedtest_concurrency'),
                  title: const Text('Go 核心并发'),
                  value: _concurrency,
                  options: _cfSweepConcurrencyOptions,
                  textBuilder: (v) => '$v 并发',
                  onChanged: (v) {
                    if (_running) return;
                    setState(() => _concurrency = v);
                  },
                ),
                ListItem.toggle(
                  key: const Key('cf_speedtest_download_toggle'),
                  title: const Text('前排 1 MB 非零速验活'),
                  subtitle: Text(
                    '仅验证非 0 速，下载速率作辅助参考',
                    style: AppTextStyle.caption1.of(context),
                  ),
                  value: _enableDownloadVerify,
                  onChanged: _running
                      ? null
                      : (v) => setState(() => _enableDownloadVerify = v),
                ),
              ],
            ),
            const ListHeader(title: 'IP 协议栈'),
            if (!widget.ipv6MasterEnabled)
              generateSection(
                items: const [
                  ListItem(
                    key: Key('cf_speedtest_ipv6_locked'),
                    title: Text('仅 IPv4'),
                    subtitle: Text('IPv6 总开关已关闭，测速与优选均锁定 IPv4'),
                  ),
                ],
              )
            else
              SegmentedControl<bool>(
                key: const Key('cf_speedtest_ip_stack'),
                segments: const [(false, 'IPv4'), (true, 'IPv6')],
                value: _ipv6,
                onChanged: (v) {
                  if (_running) return;
                  setState(() => _ipv6 = v);
                },
              ),
            const SizedBox(height: 12),
            TonalButton(
              key: const Key('cf_speedtest_start_btn'),
              size: TonalButtonSize.bar,
              glyph: AppGlyphs.bolt,
              label: _running ? '正在扫描...' : '开始优选扫描',
              onPressed: _running ? null : _start,
            ),
            if (_running) ...[
              const SizedBox(height: 10),
              generateSection(
                items: [
                  DecorationListItem(
                    key: const Key('cf_speedtest_progress'),
                    title: Text(
                      _stageText(),
                      style: AppTextStyle.footnote.of(context).toTabular,
                    ),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          minHeight: 4,
                          value: widget.twoStageProbeRunner != null && _total > 0
                              ? (_completed / _total).clamp(0.0, 1.0)
                              : null,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              ErrorBanner(message: _error),
            ],
            if (_results.isNotEmpty) ...[
              if (_scannedSubnets > 0 || _regionCounts.isNotEmpty) ...[
                const SizedBox(height: 12),
                generateSection(
                  title: '扫描摘要',
                  items: [
                    ListItem(
                      title: Text(
                        'HK ${_regionCounts['HK'] ?? 0}  ·  JP ${_regionCounts['JP'] ?? 0}  ·  SG ${_regionCounts['SG'] ?? 0}  ·  US ${_regionCounts['US'] ?? 0}',
                        style: AppTextStyle.subheadline.of(context).toTabular,
                      ),
                      subtitle: Text(
                        '已扫 $_scannedSubnets 子网，TCP 存活 $_aliveTcp${_elapsedMs > 0 ? '，耗时 ${(_elapsedMs / 1000).toStringAsFixed(1)}s' : ''}',
                        style: AppTextStyle.caption1.of(context).toTabular,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              generateSection(
                title: '候选边缘节点（点击驻留到「${_profile.name}」）',
                items: [
                  for (var i = 0; i < _results.length; i++)
                    Builder(
                      builder: (context) {
                        final item = _results[i];
                        final isRetesting = _retestingIp == item.ip;
                        return ListItem(
                          key: Key('cf_speedtest_result_${item.ip}'),
                          onTap: !_running && _retestingIp == null && item.reachable
                              ? () => Navigator.of(
                                  context,
                                ).pop<CfSpeedtestPickResult>((
                                  plan: widget.initialPlan ??
                                      (widget.plans.isNotEmpty
                                          ? widget.plans.first
                                          : null),
                                  profileId: _profile.id,
                                  mode: CfMode.fixed,
                                  ip: item.ip,
                                  ipv6: useIpv6 || item.ip.contains(':'),
                                  metric: item,
                                ))
                              : null,
                          leading: GlyphIcon(
                            item.reachable && item.downloadStatus != 'zero'
                                ? AppGlyphs.checkCircle
                                : AppGlyphs.warning,
                            color: item.reachable && item.downloadStatus != 'zero'
                                ? colorScheme.primary
                                : colorScheme.onSurfaceVariant,
                          ),
                          title: Text(
                            item.ip,
                            style: AppTextStyle.body.of(context).toTabular,
                          ),
                          subtitle: Text(
                            item.reachable
                                ? _formatMetricsLine(item)
                                : _sourceTag(item.cidr),
                            style: AppTextStyle.caption1.of(context).toTabular,
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 8,
                            children: [
                              if (item.reachable && widget.twoStageProbeRunner == null)
                                GestureDetector(
                                  key: Key('cf_speedtest_retest_${item.ip}'),
                                  onTap: isRetesting || _running
                                      ? null
                                      : () => unawaited(_retestSingleIp(i)),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                      vertical: 2,
                                    ),
                                    child: Text(
                                      isRetesting ? '测速中' : '1MB',
                                      style: AppTextStyle.caption1
                                          .of(context)
                                          .copyWith(color: colorScheme.primary),
                                    ),
                                  ),
                                ),
                              Text(
                                item.reachable
                                    ? '${item.effectiveRttMs} ms'
                                    : (item.error ?? '不可达'),
                                style: AppTextStyle.subheadline
                                    .of(context)
                                    .toTabular,
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
