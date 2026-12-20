import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

import 'api.dart';
import 'l10n.dart';
import 'models.dart';
import 'plan_sections.dart';
import 'routing_strings.dart';
import 'state.dart';

typedef MyPlanTrafficBreakdownLoader =
    Future<MyPlanTrafficBreakdown?> Function(CancelToken cancelToken);

class MyPlanTrafficBreakdownSheet extends ConsumerStatefulWidget {
  final MyPlanSession session;
  final MyPlanUsage usage;
  final MyPlanSummary? plan;
  final List<MyPlanNodeSummary> nodes;
  final MyPlanTrafficBreakdownLoader? loadBreakdown;

  const MyPlanTrafficBreakdownSheet({
    super.key,
    required this.session,
    required this.usage,
    this.plan,
    this.nodes = const [],
    this.loadBreakdown,
  });

  @override
  ConsumerState<MyPlanTrafficBreakdownSheet> createState() =>
      _MyPlanTrafficBreakdownSheetState();
}

class _MyPlanTrafficBreakdownSheetState
    extends ConsumerState<MyPlanTrafficBreakdownSheet> {
  final Set<String> _expandedKeys = <String>{};
  CancelToken? _cancelToken;
  MyPlanTrafficBreakdown? _breakdown;
  bool _loading = true;
  bool _unsupported = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    _cancelToken = null;
    super.dispose();
  }

  Future<void> _load() async {
    _cancelToken?.cancel();
    final token = CancelToken();
    _cancelToken = token;
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final result = widget.loadBreakdown != null
          ? await widget.loadBreakdown!(token)
          : await ref
                .read(myPlanRepositoryProvider)
                .fetchUserTrafficBreakdown(widget.session, cancelToken: token);
      if (!mounted || token.isCancelled || !identical(_cancelToken, token)) {
        return;
      }
      setState(() {
        _breakdown = result;
        _unsupported = result == null;
        _loading = false;
        _error = null;
      });
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel ||
          !mounted ||
          !identical(_cancelToken, token)) {
        return;
      }
      final status = error.response?.statusCode;
      if (status == 404 || status == 405 || status == 501) {
        setState(() {
          _breakdown = null;
          _unsupported = true;
          _loading = false;
          _error = null;
        });
        return;
      }
      setState(() {
        _loading = false;
        _error =
            describeMyPlanErrorDetail(error) ??
            context.myPlanL10n.planLoadFailed;
      });
    } on FormatException catch (error) {
      if (!mounted || !identical(_cancelToken, token)) {
        return;
      }
      setState(() {
        _loading = false;
        _error =
            describeMyPlanErrorDetail(error) ??
            context.myPlanL10n.planLoadFailed;
      });
    }
  }

  void _toggleExpanded(String key) {
    setState(() {
      if (!_expandedKeys.add(key)) {
        _expandedKeys.remove(key);
      }
    });
  }

  Color _segmentColor(
    BuildContext context,
    MyPlanTrafficBreakdownSegment segment,
    int index,
  ) {
    final cs = context.colorScheme;
    final kind = segment.kind.trim().toLowerCase();
    final key = segment.key.trim().toLowerCase();
    if (kind == 'other' || key == 'other') {
      return cs.outline;
    }
    final dark = cs.brightness == Brightness.dark;
    final palette = <Color>[
      cs.primary,
      cs.tertiary,
      cs.warning,
      cs.success,
      dark ? const Color(0xFF38BDF8) : const Color(0xFF0284C7),
      dark ? const Color(0xFFA78BFA) : const Color(0xFF7C3AED),
      dark ? const Color(0xFFF472B6) : const Color(0xFFDB2777),
      cs.secondary,
    ];
    return palette[index % palette.length];
  }

  String _segmentLabel(
    MyPlanTrafficBreakdownSegment segment, {
    required bool isZh,
  }) {
    if (segment.label.isNotEmpty) {
      return segment.label;
    }
    if (segment.kind.trim().toLowerCase() == 'other' ||
        segment.key.trim().toLowerCase() == 'other') {
      return isZh ? '其他节点' : 'Other';
    }
    if (segment.nodeId.isNotEmpty) {
      return segment.nodeId;
    }
    return segment.key.isNotEmpty
        ? segment.key
        : (isZh ? '未知节点' : 'Unknown');
  }

  String _formatProtocolLabel(String raw, {required bool isZh}) {
    final normalized = raw.trim().toLowerCase();
    if (normalized.isEmpty) {
      return isZh ? '其他' : 'Other';
    }
    if (normalized == 'xhttp' ||
        normalized == 'xhttp-h3' ||
        normalized == 'xhttp-cf' ||
        normalized == 'mieru') {
      return formatMyPlanProtocolLabel(normalized);
    }
    if (const {
      'vless',
      'vmess',
      'trojan',
      'ss',
      'hysteria2',
      'tuic',
      'wireguard',
      'socks5',
      'http',
    }.contains(normalized)) {
      return formatMyPlanExternalProtocolLabel(normalized);
    }
    return raw.trim().toUpperCase();
  }

  MyPlanNodeSummary? _findNode(String nodeId) {
    if (nodeId.isEmpty) {
      return null;
    }
    for (final node in widget.nodes) {
      if (node.nodeId == nodeId) {
        return node;
      }
    }
    return null;
  }

  Widget _buildSegmentedBar(
    BuildContext context, {
    required int usedBytes,
    required int? quotaBytes,
    required bool hasQuota,
    required int remainingBytes,
  }) {
    final cs = context.colorScheme;
    final segments = _breakdown?.segments ?? const [];
    final separatorColor = SurfaceLevel.card.colorOf(cs);
    final trackColor = SurfaceLevel.block.colorOf(cs);

    if (segments.isNotEmpty) {
      final rawWeights = <(Color color, int weight)>[];
      var segmentsTotal = 0;
      for (var i = 0; i < segments.length; i++) {
        final seg = segments[i];
        final weight = seg.bytes > 0
            ? seg.bytes
            : (seg.percent > 0 ? (seg.percent * 1000).round() : 0);
        if (weight <= 0) {
          continue;
        }
        segmentsTotal += weight;
        rawWeights.add((_segmentColor(context, seg, i), weight));
      }

      if (rawWeights.isNotEmpty) {
        final totalBasis = math.max(
          hasQuota ? quotaBytes! : 0,
          math.max(usedBytes, segmentsTotal),
        );
        final slices = <(Color color, int flex)>[
          for (final entry in rawWeights)
            (
              entry.$1,
              totalBasis > 0
                  ? math.max(1, (entry.$2 / totalBasis * 10000).round())
                  : 1,
            ),
        ];
        if (hasQuota && remainingBytes > 0 && totalBasis > 0) {
          slices.add((
            trackColor,
            math.max(1, (remainingBytes / totalBasis * 10000).round()),
          ));
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            key: const ValueKey('traffic_breakdown_bar'),
            height: 8,
            child: ColoredBox(
              color: trackColor,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < slices.length; i++) ...[
                    if (i > 0) Container(width: 1.5, color: separatorColor),
                    Expanded(
                      flex: slices[i].$2,
                      child: ColoredBox(color: slices[i].$1),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      }
    }

    final progress = (hasQuota && quotaBytes! > 0)
        ? (usedBytes / quotaBytes).clamp(0.0, 1.0)
        : 0.0;
    final usedFlex = (progress * 1000).round();
    final remFlex = math.max(0, 1000 - usedFlex);
    final tier = MyPlanTrafficThreshold.tierOf(
      trafficPercent: hasQuota ? progress * 100 : null,
    );
    final fillColor = switch (tier) {
      MyPlanTrafficTier.danger => cs.error,
      MyPlanTrafficTier.warn => cs.warning,
      MyPlanTrafficTier.normal => cs.primary,
    };

    return ClipRRect(
      borderRadius: BorderRadius.circular(999),
      child: SizedBox(
        key: const ValueKey('traffic_breakdown_bar'),
        height: 8,
        child: usedFlex <= 0
            ? ColoredBox(color: trackColor)
            : Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: usedFlex,
                    child: ColoredBox(color: fillColor),
                  ),
                  if (remFlex > 0)
                    Expanded(
                      flex: remFlex,
                      child: ColoredBox(color: trackColor),
                    ),
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final cs = context.colorScheme;
    final isZh =
        (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase() ==
        'zh';

    final breakdown = _breakdown;
    final usedBytes =
        breakdown?.usedBytes ?? widget.usage.periodUsedBillableBytes;
    final usedRawBytes = breakdown?.usedRawBytes;
    final showBillableWeightedNote =
        (breakdown?.isBillableWeighted ?? false) &&
        usedRawBytes != null &&
        usedRawBytes != usedBytes;
    final quotaBytes = breakdown != null
        ? breakdown.quotaBytes
        : (widget.usage.periodQuotaBillableBytes ??
              widget.plan?.periodQuotaBytes);
    final hasQuota = quotaBytes != null && quotaBytes > 0;
    final remainingBytes = breakdown != null
        ? breakdown.effectiveRemainingBytes
        : (hasQuota ? math.max(0, quotaBytes - usedBytes) : 0);
    final usedPercent = breakdown != null
        ? breakdown.effectiveUsedPercent
        : (hasQuota
              ? (usedBytes / quotaBytes * 100).clamp(0.0, 100.0).toDouble()
              : 0.0);
    final periodStart = breakdown?.periodStart ?? widget.usage.periodStart;
    final periodEnd = breakdown?.periodEnd ?? widget.usage.periodEnd;

    final headerHeadline = hasQuota
        ? (isZh
              ? '本期已用 ${usedPercent.toStringAsFixed(1)}%'
              : 'Used ${usedPercent.toStringAsFixed(1)}%')
        : (isZh ? '本期已用' : 'Period Used');
    final headerTier = hasQuota
        ? MyPlanTrafficThreshold.tierOf(trafficPercent: usedPercent)
        : MyPlanTrafficTier.normal;
    final headerHeadlineColor = switch (headerTier) {
      MyPlanTrafficTier.danger => cs.error,
      MyPlanTrafficTier.warn => cs.warning,
      MyPlanTrafficTier.normal => null,
    };

    final quotaLabel = hasQuota
        ? quotaBytes.traffic.show
        : (isZh ? '不限额' : 'Unlimited');

    return Scaffold(
      isLoading: _loading,
      title: isZh ? '流量明细' : 'Traffic Breakdown',
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.sync,
          tooltip: localizations.update,
          onPressed: _loading ? null : () => unawaited(_load()),
        ),
      ],
      body: Builder(
        builder: (bodyContext) {
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              bodyContext.contentTopPadding,
              16,
              16 + bodyContext.bottomInset,
            ),
            children: [
              ErrorBanner(message: _error),
              generateSection(
                items: [
                  DecorationListItem(
                    key: const ValueKey('traffic_breakdown_header_card'),
                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              headerHeadline,
                              style: AppTextStyle.headline
                                  .of(bodyContext, emphasized: true)
                                  .toTabular
                                  .copyWith(color: headerHeadlineColor),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${usedBytes.traffic.show} / ',
                                  style: AppTextStyle.subheadline
                                      .of(bodyContext)
                                      .toTabular
                                      .copyWith(color: cs.onSurfaceVariant),
                                ),
                                Flexible(
                                  child: Text(
                                    quotaLabel,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.subheadline
                                        .of(bodyContext)
                                        .toTabular
                                        .copyWith(color: cs.onSurfaceVariant),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        if (showBillableWeightedNote) ...[
                          const SizedBox(height: 4),
                          Text(
                            isZh
                                ? '按倍率计费（原始 ${usedRawBytes.traffic.show}）'
                                : 'Billable weighted (raw ${usedRawBytes.traffic.show})',
                            key: const ValueKey(
                              'traffic_breakdown_billable_weighted_note',
                            ),
                            style: AppTextStyle.caption1
                                .of(bodyContext)
                                .toTabular
                                .copyWith(color: cs.onSurfaceVariant),
                          ),
                        ],
                        const SizedBox(height: 10),
                        _buildSegmentedBar(
                          bodyContext,
                          usedBytes: usedBytes,
                          quotaBytes: quotaBytes,
                          hasQuota: hasQuota,
                          remainingBytes: remainingBytes,
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 12,
                          runSpacing: 4,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            if (hasQuota)
                              Text(
                                isZh
                                    ? '剩余 ${remainingBytes.traffic.show}'
                                    : 'Remaining ${remainingBytes.traffic.show}',
                                style: AppTextStyle.caption1
                                    .of(bodyContext)
                                    .toTabular
                                    .copyWith(color: cs.onSurfaceVariant),
                              ),
                            Text(
                              '${periodStart.show} – ${periodEnd.show}',
                              style: AppTextStyle.caption1
                                  .of(bodyContext)
                                  .toTabular
                                  .copyWith(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (breakdown != null && breakdown.segments.isNotEmpty)
                generateSection(
                  title: isZh ? '节点流量分布' : 'Usage by Node',
                  items: [
                    for (var i = 0; i < breakdown.segments.length; i++)
                      _buildSegmentRow(
                        bodyContext,
                        segment: breakdown.segments[i],
                        index: i,
                        hasQuota: hasQuota,
                        quotaBytes: quotaBytes,
                        isZh: isZh,
                      ),
                  ],
                )
              else if (breakdown != null)
                generateSection(
                  title: isZh ? '节点流量分布' : 'Usage by Node',
                  items: [
                    DecorationListItem(
                      key: const ValueKey('traffic_breakdown_empty'),
                      leading: const GlyphIcon(AppGlyphs.info),
                      title: Text(
                        isZh
                            ? '本期暂无节点流量记录'
                            : 'No node traffic recorded yet',
                      ),
                    ),
                  ],
                )
              else if (_unsupported && !_loading)
                generateSection(
                  title: isZh ? '用量汇总' : 'Usage Summary',
                  last: true,
                  footer: isZh
                      ? '当前服务器版本暂不支持按节点流量明细，仅展示总用量汇总。'
                      : 'Per-node traffic breakdown is unavailable on this server version; showing total usage summary.',
                  items: [
                    DecorationListItem(
                      key: const ValueKey('traffic_breakdown_fallback_used'),
                      title: Text(isZh ? '已用流量' : 'Used'),
                      trailing: Text(
                        usedBytes.traffic.show,
                        style: AppTextStyle.footnote
                            .of(bodyContext)
                            .toTabular
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                    if (hasQuota)
                      DecorationListItem(
                        key: const ValueKey(
                          'traffic_breakdown_fallback_remaining',
                        ),
                        title: Text(isZh ? '剩余流量' : 'Remaining'),
                        trailing: Text(
                          remainingBytes.traffic.show,
                          style: AppTextStyle.footnote
                              .of(bodyContext)
                              .toTabular
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    DecorationListItem(
                      key: const ValueKey('traffic_breakdown_fallback_quota'),
                      title: Text(isZh ? '套餐限额' : 'Quota'),
                      trailing: Text(
                        quotaLabel,
                        style: AppTextStyle.footnote
                            .of(bodyContext)
                            .toTabular
                            .copyWith(color: cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSegmentRow(
    BuildContext context, {
    required MyPlanTrafficBreakdownSegment segment,
    required int index,
    required bool hasQuota,
    required int? quotaBytes,
    required bool isZh,
  }) {
    final cs = context.colorScheme;
    final rowKey = segment.key.isNotEmpty
        ? segment.key
        : '${segment.nodeId}_$index';
    final isExpanded = _expandedKeys.contains(rowKey);
    final color = _segmentColor(context, segment, index);
    final label = _segmentLabel(segment, isZh: isZh);
    final pctVal = segment.percent > 0 || !hasQuota
        ? segment.percent
        : (quotaBytes != null && quotaBytes > 0
              ? segment.bytes / quotaBytes * 100
              : 0.0);
    final pctText = '${pctVal.toStringAsFixed(1)}%';
    final matchedNode = _findNode(segment.nodeId);
    final protectionLabel = matchedNode?.protectionStatusLabel(isZh: isZh);

    return DecorationListItem(
      key: Key('traffic_breakdown_segment_$rowKey'),
      horizontalTitleGap: 10,
      onPressed: () => _toggleExpanded(rowKey),
      leading: SizedBox(
        width: 16,
        height: 20,
        child: Center(
          child: Container(
            key: Key('traffic_breakdown_swatch_$rowKey'),
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ),
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (protectionLabel != null)
            MyPlanTrafficProtectionBadge(label: protectionLabel),
        ],
      ),
      subtitle: isExpanded
          ? Padding(
              key: Key('traffic_breakdown_details_$rowKey'),
              padding: const EdgeInsets.only(top: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(
                    isZh
                        ? '上行 ${segment.uplinkBytes.traffic.show} / 下行 ${segment.downlinkBytes.traffic.show}'
                        : 'Up ${segment.uplinkBytes.traffic.show} / Down ${segment.downlinkBytes.traffic.show}',
                    style: AppTextStyle.caption1
                        .of(context)
                        .toTabular
                        .copyWith(color: cs.onSurfaceVariant),
                  ),
                  if (segment.protocols.isNotEmpty)
                    Wrap(
                      spacing: 12,
                      runSpacing: 2,
                      children: [
                        for (final proto in segment.protocols)
                          Text(
                            '${_formatProtocolLabel(proto.protocol, isZh: isZh)}: ${proto.bytes.traffic.show}',
                            style: AppTextStyle.caption1
                                .of(context)
                                .toTabular
                                .copyWith(color: cs.onSurfaceVariant),
                          ),
                      ],
                    ),
                ],
              ),
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          Flexible(
            child: Text(
              '${segment.bytes.traffic.show}  $pctText',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.footnote
                  .of(context)
                  .toTabular
                  .copyWith(color: cs.onSurfaceVariant),
            ),
          ),
          GlyphIcon(
            isExpanded ? AppGlyphs.chevronDown : AppGlyphs.chevronForward,
            size: 14,
            color: cs.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}
