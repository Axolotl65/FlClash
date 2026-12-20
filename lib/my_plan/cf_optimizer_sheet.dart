import 'dart:async';

import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'cf_auto_probe.dart';
import 'cf_optimizer.dart';

typedef MyPlanCfSelectionResult = ({
  CfMode mode,
  String? ip,
  String? downloadIp,
});

String cfDirectionLabel(CfPlan plan) => plan.upload == null
    ? '下行 CF'
    : plan.download == null
    ? '上行 CF'
    : '双向 CF';

String cfModeLabel(CfMode mode) => switch (mode) {
  CfMode.auto => '自动优选',
  CfMode.fixed => '固定地址',
  CfMode.domain => '跟随域名',
};

typedef MyPlanCfProbeRunner =
    Future<List<MyPlanCfProbeResult>> Function({required String sniHost});

typedef MyPlanCfTwoStageProbeRunner =
    Future<List<MyPlanCfProbeResult>> Function({
      required bool ipv6,
      required int sampleCount,
      required bool enableDownloadTest,
      required String sniHost,
      required List<String> customCidrs,
      required void Function(
        MyPlanCfProbeStage stage,
        int completed,
        int total,
        MyPlanCfProbeResult? latest,
      )
      onProgress,
    });

class MyPlanCfOptimizerSheet extends StatefulWidget {
  final CfPlan plan;
  final CfPreference? previous;
  final bool advanced;
  final bool independentAuto;
  final bool Function()? canProbe;
  final bool Function() isCurrent;
  final List<String> customCidrs;
  final MyPlanCfProbeRunner? probeRunner;
  final MyPlanCfTwoStageProbeRunner? twoStageProbeRunner;

  const MyPlanCfOptimizerSheet({
    super.key,
    required this.plan,
    required this.isCurrent,
    this.previous,
    this.advanced = false,
    this.independentAuto = false,
    this.canProbe,
    this.customCidrs = const [],
    this.probeRunner,
    this.twoStageProbeRunner,
  });

  @override
  State<MyPlanCfOptimizerSheet> createState() => _MyPlanCfOptimizerSheetState();
}

class _MyPlanCfOptimizerSheetState extends State<MyPlanCfOptimizerSheet> {
  late final TextEditingController _customIpController;
  late final TextEditingController _downloadController;
  late CfMode _mode;
  late bool _independent;
  late bool _independentAuto;
  String? get _currentIp =>
      widget.previous?.upload ?? widget.previous?.download;
  bool get _canSplit =>
      widget.plan.split &&
      widget.plan.upload != null &&
      widget.plan.download != null;
  List<MyPlanCfProbeResult> _results = const [];
  bool _ipv6 = false;
  int _sampleCount = defaultCloudflareSampleCount;
  bool _enableDownloadTest = false;
  bool _probing = false;
  MyPlanCfProbeStage? _probeStage;
  int _progressCompleted = 0;
  int _progressTotal = 0;
  String? _probeError;
  String? _customIpError;

  @override
  void initState() {
    super.initState();
    _mode = widget.previous?.mode ?? CfMode.auto;
    _independentAuto = _canSplit && widget.independentAuto;
    _independent =
        _canSplit && widget.previous?.upload != widget.previous?.download;
    _customIpController = TextEditingController(text: _currentIp ?? '');
    _downloadController = TextEditingController(
      text: widget.previous?.download ?? '',
    );
  }

  @override
  void dispose() {
    _customIpController.dispose();
    _downloadController.dispose();
    super.dispose();
  }

  String _progressLineText() {
    if (_probeStage == MyPlanCfProbeStage.bandwidth) {
      final total = _progressTotal > 0
          ? _progressTotal
          : defaultCloudflareDownloadTopCount;
      return '吞吐校验 $_progressCompleted/$total';
    }
    final total = _progressTotal > 0 ? _progressTotal : _sampleCount;
    return '延迟筛查 $_progressCompleted/$total';
  }

  void _handleStageProgress(
    MyPlanCfProbeStage stage,
    int completed,
    int total,
    MyPlanCfProbeResult? latest,
  ) {
    if (!mounted) {
      return;
    }
    setState(() {
      _probeStage = stage;
      _progressCompleted = completed;
      _progressTotal = total;
    });
  }

  Future<void> _runProbe() async {
    if (_probing) return;
    if (widget.canProbe?.call() == false || !widget.isCurrent()) {
      setState(() => _probeError = '请检查网络并启用当前订阅后再测速');
      return;
    }
    setState(() {
      _probing = true;
      _probeStage = MyPlanCfProbeStage.latency;
      _progressCompleted = 0;
      _progressTotal = _sampleCount;
      _probeError = null;
    });
    var results = const <MyPlanCfProbeResult>[];
    var first = true;
    bool current() =>
        mounted && widget.isCurrent() && (widget.canProbe?.call() ?? true);
    Future<String?> pick(Set<CfTarget> targets, String? existing) async {
      if (!current()) throw const FormatException('网络或订阅已变化，请重新检测');
      final sni = targets.first.sni;
      // The manual download allowance is shared across both directions.
      final download = first && _mode != CfMode.domain && _enableDownloadTest;
      first = false;
      if (widget.twoStageProbeRunner != null) {
        results = await widget.twoStageProbeRunner!(
          ipv6: _ipv6,
          sampleCount: _sampleCount,
          enableDownloadTest: download,
          sniHost: sni,
          customCidrs: widget.customCidrs,
          onProgress: _handleStageProgress,
        );
      } else if (widget.probeRunner != null) {
        results = await widget.probeRunner!(sniHost: sni);
      } else {
        final candidates = sampleCloudflareIpsFromCidrs(
          ipv6: _ipv6,
          count: _sampleCount,
          customCidrs: widget.customCidrs,
        );
        results = await runCloudflareTwoStageProbe(
          candidates: [
            if (existing != null) (ip: existing, cidr: '当前地址'),
            ...candidates.where((item) => item.ip != existing),
          ],
          probeFn: cfTargetProbe(targets, current),
          sniHost: sni,
          enableDownloadTest: download,
          onStageProgress: _handleStageProgress,
        );
      }
      return selectAutomaticCfIp(results, current: existing);
    }

    try {
      final pair = await chooseAutomaticCfPair(
        plan: widget.plan,
        previous: widget.previous,
        independent: _mode == CfMode.auto && _independentAuto,
        pick: pick,
      );
      if (!mounted) return;
      if (!current()) throw const FormatException('网络或订阅已变化，请重新检测');
      if (_mode == CfMode.auto && pair != null) {
        Navigator.of(context).pop<MyPlanCfSelectionResult>((
          mode: CfMode.auto,
          ip: pair.ip,
          downloadIp: pair.downloadIp,
        ));
        return;
      }
      setState(() {
        if (_mode == CfMode.auto) _probeError = '没有通过全部探测的地址，保留原配置';
        _results = results;
        _probing = false;
        _probeStage = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _probeError = error.toString();
        _probing = false;
        _probeStage = null;
      });
    }
  }

  void _applyCustomIp() {
    final raw = _customIpController.text.trim();
    final download = _independent ? _downloadController.text.trim() : null;
    final error =
        validateCustomCfIp(raw) ??
        (download == null ? null : validateCustomCfIp(download));
    if (error != null) {
      setState(() {
        _customIpError = error;
      });
      return;
    }
    setState(() {
      _customIpError = null;
    });
    Navigator.of(context).pop<MyPlanCfSelectionResult>((
      mode: CfMode.fixed,
      ip: raw,
      downloadIp: download,
    ));
  }

  void _resetSelection() {
    Navigator.of(context).pop<MyPlanCfSelectionResult>((
      mode: CfMode.domain,
      ip: null,
      downloadIp: null,
    ));
  }

  void _selectResult(MyPlanCfProbeResult item) {
    if (!item.reachable) {
      return;
    }
    Navigator.of(context).pop<MyPlanCfSelectionResult>((
      mode: CfMode.fixed,
      ip: item.ip,
      downloadIp: null,
    ));
  }

  String _resultMetricsSubtitle(MyPlanCfProbeResult item) {
    if (!item.reachable) {
      return item.cidr;
    }
    final parts = <String>[
      item.cidr,
      '探测成功 ${item.successCount}/${item.probeCount}',
    ];
    final mbps = item.downloadMBps;
    if (mbps != null) {
      parts.add('${mbps.toStringAsFixed(1)} MB/s');
    }
    return parts.join(' | ');
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final currentIp = _currentIp;
    final plan = widget.plan;
    final current =
        _canSplit && widget.previous?.upload != widget.previous?.download
        ? '${widget.previous?.upload} / ${widget.previous?.download}'
        : currentIp;
    return Scaffold(
      isLoading: _probing,
      title: 'Cloudflare IP 优选',
      body: Builder(
        builder: (bodyContext) {
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              bodyContext.contentTopPadding,
              16,
              24 + bodyContext.bottomInset,
            ),
            children: [
              generateSection(
                title: plan.name,
                footer: '切换地址时，现有连接可能中断。',
                items: [
                  ListItem(
                    title: Text('配置方向  ${cfDirectionLabel(plan)}'),
                    subtitle: Text(
                      current ?? '使用订阅域名',
                      style: AppTextStyle.footnote.of(context).toTabular,
                    ),
                  ),
                  if (widget.advanced)
                    for (final target in {?plan.upload, ?plan.download})
                      ListItem(
                        title: Text(
                          '${target.host}:${target.port}',
                          style: AppTextStyle.body.of(context).toTabular,
                        ),
                      ),
                ],
              ),
              const ListHeader(title: '优选方式'),
              SegmentedControl<CfMode>(
                segments: [
                  for (final mode in CfMode.values) (mode, cfModeLabel(mode)),
                ],
                value: _mode,
                onChanged: (value) {
                  if (_probing) return;
                  setState(() {
                    _mode = value;
                    _results = const [];
                    _probeError = null;
                  });
                },
              ),
              const SizedBox(height: 12),
              if (_mode == CfMode.domain)
                TonalButton(
                  key: const Key('cf_reset_btn'),
                  size: TonalButtonSize.bar,
                  label: '使用订阅域名',
                  onPressed: _probing ? null : _resetSelection,
                ),
              if (_mode != CfMode.domain) ...[
                const ListHeader(title: 'IP 协议栈'),
                SegmentedControl<bool>(
                  key: const Key('cf_ip_stack_segment'),
                  segments: const [(false, 'IPv4'), (true, 'IPv6')],
                  value: _ipv6,
                  onChanged: (value) {
                    if (_probing) {
                      return;
                    }
                    setState(() => _ipv6 = value);
                  },
                ),
                const SizedBox(height: 12),
                generateSection(
                  title: '测速配置',
                  last: true,
                  footer: _enableDownloadTest
                      ? '仅测前三名，下载响应体合计最多 3 MiB。'
                      : _mode == CfMode.auto
                      ? '首次自动测速后，仅在连接变差时重测，间隔至少 24 小时。手动测速不受冷却限制。'
                      : '选中结果后固定地址。',
                  items: [
                    if (_mode == CfMode.auto &&
                        _canSplit &&
                        (widget.advanced || _independentAuto))
                      ListItem.toggle(
                        title: const Text('上下行分别测速'),
                        value: _independentAuto,
                        onChanged: _probing
                            ? null
                            : (value) =>
                                  setState(() => _independentAuto = value),
                      ),
                    ListItem<int>.options(
                      key: const Key('cf_sample_count_selector'),
                      title: const Text('采样数量'),
                      value: _sampleCount,
                      options: _probing
                          ? [_sampleCount]
                          : cloudflareSampleCountOptions,
                      textBuilder: (val) => '$val 个',
                      onChanged: (val) {
                        if (_probing) {
                          return;
                        }
                        setState(() => _sampleCount = val);
                      },
                    ),
                    ListItem.toggle(
                      key: const Key('cf_download_test_switch'),
                      title: const Text('下载测速'),
                      value: _enableDownloadTest,
                      onChanged: _probing
                          ? null
                          : (val) => setState(() => _enableDownloadTest = val),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 12),
              TonalButton(
                key: const Key('cf_probe_start_btn'),
                size: TonalButtonSize.bar,
                glyph: AppGlyphs.bolt,
                label: _probing ? '正在测速...' : '立即测速',
                onPressed: _probing ? null : _runProbe,
              ),
              if (_probing) ...[
                const SizedBox(height: 10),
                generateSection(
                  items: [
                    DecorationListItem(
                      key: const Key('cf_probe_progress'),
                      title: Text(
                        _progressLineText(),
                        style: AppTextStyle.footnote.of(context).toTabular,
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: LinearProgressIndicator(
                            minHeight: 4,
                            value: _progressTotal > 0
                                ? (_progressCompleted / _progressTotal).clamp(
                                    0.0,
                                    1.0,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (_probeError != null) ...[
                const SizedBox(height: 10),
                ErrorBanner(message: _probeError),
              ],
              if (_results.isNotEmpty) ...[
                const SizedBox(height: 14),
                generateSection(
                  title: _mode == CfMode.fixed && !_independent
                      ? '点击固定地址'
                      : '测速结果',
                  items: [
                    for (final item in _results)
                      ListItem(
                        key: Key('cf_result_${item.ip}'),
                        onTap:
                            _mode == CfMode.fixed &&
                                item.reachable &&
                                !_independent
                            ? () => _selectResult(item)
                            : null,
                        leading: GlyphIcon(
                          item.reachable
                              ? AppGlyphs.checkCircle
                              : AppGlyphs.warning,
                          color: item.reachable
                              ? colorScheme.primary
                              : colorScheme.onSurfaceVariant,
                        ),
                        title: Text(
                          item.ip,
                          style: AppTextStyle.body.of(context).toTabular,
                        ),
                        subtitle: Text(
                          _resultMetricsSubtitle(item),
                          style: AppTextStyle.caption1.of(context).toTabular,
                        ),
                        trailing: Text(
                          item.reachable
                              ? '${item.effectiveRttMs} ms'
                              : (item.error ?? '不可达'),
                          style: AppTextStyle.subheadline
                              .of(context)
                              .toTabular
                              .copyWith(
                                color: item.reachable
                                    ? (currentIp == item.ip
                                          ? colorScheme.primary
                                          : colorScheme.onSurface)
                                    : colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                  ],
                ),
              ],
              if (_mode == CfMode.fixed) ...[
                generateSection(
                  title: '手动指定',
                  items: [
                    if (_canSplit && (widget.advanced || _independent))
                      ListItem.toggle(
                        title: const Text('独立设置上下行'),
                        value: _independent,
                        onChanged: _probing
                            ? null
                            : (value) => setState(() => _independent = value),
                      ),
                    FormRow(
                      title: _independent ? '上行 IP' : '固定 IP',
                      invalid: _customIpError != null,
                      trailing: FormRowTextField(
                        key: const Key('cf_custom_ip_field'),
                        controller: _customIpController,
                        hintText: 'IPv4 / IPv6',
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                      ),
                    ),
                    if (_independent)
                      FormRow(
                        title: '下行 IP',
                        trailing: FormRowTextField(
                          controller: _downloadController,
                          hintText: 'IPv4 / IPv6',
                          keyboardType: TextInputType.url,
                          autocorrect: false,
                        ),
                      ),
                  ],
                ),
                if (_customIpError != null)
                  ErrorBanner(message: _customIpError),
                const SizedBox(height: 12),
                TonalButton(
                  key: const Key('cf_custom_ip_apply_btn'),
                  size: TonalButtonSize.bar,
                  label: '固定地址',
                  onPressed: _probing ? null : _applyCustomIp,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
