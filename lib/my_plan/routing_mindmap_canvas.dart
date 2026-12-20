import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'models.dart';
import 'plan_sections.dart';
import 'routing_outbound_sheets.dart';
import 'routing_sheets.dart';
import 'routing_strings.dart';
import 'routing_tree_models.dart';

class _CanvasAnchorRect {
  final Rect rect;

  const _CanvasAnchorRect({required this.rect});

  double get left => rect.left;
  double get right => rect.right;
  double get top => rect.top;
  double get bottom => rect.bottom;
  double get centerY => rect.center.dy;
  Offset get leftCenter => Offset(rect.left, rect.center.dy);
  Offset get rightCenter => Offset(rect.right, rect.center.dy);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is _CanvasAnchorRect &&
        (rect.left - other.rect.left).abs() <= 0.5 &&
        (rect.top - other.rect.top).abs() <= 0.5 &&
        (rect.right - other.rect.right).abs() <= 0.5 &&
        (rect.bottom - other.rect.bottom).abs() <= 0.5;
  }

  @override
  int get hashCode => rect.hashCode;
}

enum _RuleActionRank { inherit, reject, direct, custom, autoBlocked }

class _RawEdge {
  final String fromId;
  final String toId;
  final Color color;
  final double strokeWidth;
  final bool dashed;
  final int count;
  final double weight;

  const _RawEdge({
    required this.fromId,
    required this.toId,
    required this.color,
    required this.strokeWidth,
    this.dashed = false,
    this.count = 1,
    this.weight = 1.0,
  });
}

class _CanvasEdgeSpec {
  final String fromId;
  final String toId;
  final Color color;
  final double strokeWidth;
  final bool dashed;
  final bool highlighted;
  final bool dimmed;
  final int count;

  const _CanvasEdgeSpec({
    required this.fromId,
    required this.toId,
    required this.color,
    this.strokeWidth = 1.4,
    this.dashed = false,
    this.highlighted = false,
    this.dimmed = false,
    this.count = 1,
  });

  @override
  bool operator ==(Object other) {
    return other is _CanvasEdgeSpec &&
        other.fromId == fromId &&
        other.toId == toId &&
        other.color == color &&
        other.strokeWidth == strokeWidth &&
        other.dashed == dashed &&
        other.highlighted == highlighted &&
        other.dimmed == dimmed &&
        other.count == count;
  }

  @override
  int get hashCode => Object.hash(
    fromId,
    toId,
    color,
    strokeWidth,
    dashed,
    highlighted,
    dimmed,
    count,
  );
}

class MyPlanRoutingMindmapCanvas extends StatefulWidget {
  final MyPlanRoutingTree tree;
  final List<MyPlanNodeSummary> nodes;
  final bool isAdvancedMode;
  final Set<String> expandedGroups;
  final ValueChanged<String> onToggleGroup;
  final ValueChanged<String> onTapScene;
  final ValueChanged<MyPlanCustomRuleGroup> onTapCustomRuleGroup;
  final ValueChanged<MyPlanOutboundProfile> onTapEditOutbound;
  final ValueChanged<String> onSetDefaultOutbound;
  final VoidCallback onTapAddOutbound;

  const MyPlanRoutingMindmapCanvas({
    super.key,
    required this.tree,
    required this.nodes,
    required this.isAdvancedMode,
    required this.expandedGroups,
    required this.onToggleGroup,
    required this.onTapScene,
    required this.onTapCustomRuleGroup,
    required this.onTapEditOutbound,
    required this.onSetDefaultOutbound,
    required this.onTapAddOutbound,
  });

  @override
  State<MyPlanRoutingMindmapCanvas> createState() =>
      _MyPlanRoutingMindmapCanvasState();
}

class _MyPlanRoutingMindmapCanvasState
    extends State<MyPlanRoutingMindmapCanvas> {
  static const _layoutAnimDuration = Duration(milliseconds: 220);
  static const _focusAnimDuration = Duration(milliseconds: 180);
  static const _minCardGap = 8.0;

  final GlobalKey _canvasKey = GlobalKey();
  final Map<String, GlobalKey> _anchorKeys = {};
  Map<String, _CanvasAnchorRect> _anchors = const {};
  String? _hoveredNodeId;
  String? _pinnedNodeId;
  bool _measureScheduled = false;
  double? _lastMaxWidth;
  double? _lastMaxHeight;

  String? get _effectiveFocusId => _hoveredNodeId ?? _pinnedNodeId;

  GlobalKey _keyFor(String anchorId) =>
      _anchorKeys.putIfAbsent(anchorId, GlobalKey.new);

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant MyPlanRoutingMindmapCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tree != widget.tree ||
        oldWidget.nodes != widget.nodes ||
        oldWidget.isAdvancedMode != widget.isAdvancedMode ||
        !setEquals(oldWidget.expandedGroups, widget.expandedGroups)) {
      if (_pinnedNodeId != null &&
          !_isKnownPossibleAnchor(_pinnedNodeId!)) {
        _pinnedNodeId = null;
      }
      _scheduleMeasure();
    }
  }

  bool get _showWarpTarget =>
      widget.tree.hasAnyWarpCapableNode ||
      widget.nodes.any((n) => n.supportsWarp) ||
      widget.tree.outboundProfiles.any(
        (p) => p.entryKind == 'managed' && p.exitMode == 'warp',
      );

  bool _isKnownPossibleAnchor(String anchorId) {
    if (anchorId == 'target:warp') {
      return _showWarpTarget;
    }
    if (anchorId == 'terminal:direct' ||
        anchorId == 'terminal:reject' ||
        anchorId == 'outbound:empty' ||
        anchorId == 'target:direct' ||
        anchorId == 'scene:admin_managed') {
      return true;
    }
    if (anchorId.startsWith('folder:') ||
        anchorId.startsWith('scene:') ||
        anchorId.startsWith('custom_rule:') ||
        anchorId.startsWith('outbound:') ||
        anchorId.startsWith('target:')) {
      return true;
    }
    return false;
  }

  void _scheduleMeasure() {
    if (_measureScheduled) {
      return;
    }
    _measureScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) {
        return;
      }
      _measureAnchors();
    });
  }

  void _measureAnchors() {
    final canvasBox =
        _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (canvasBox == null || !canvasBox.hasSize || !canvasBox.attached) {
      return;
    }
    final next = <String, _CanvasAnchorRect>{};
    for (final entry in _anchorKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) {
        continue;
      }
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize || !box.attached) {
        continue;
      }
      if (box.size.height <= 0.5 || box.size.width <= 0.5) {
        continue;
      }
      final topLeft = box.localToGlobal(Offset.zero, ancestor: canvasBox);
      next[entry.key] = _CanvasAnchorRect(rect: topLeft & box.size);
    }
    if (!mapEquals(_anchors, next)) {
      setState(() => _anchors = next);
    }
  }

  void _setHovered(String anchorId, bool hovering) {
    if (hovering) {
      if (_hoveredNodeId != anchorId) {
        setState(() => _hoveredNodeId = anchorId);
      }
    } else if (_hoveredNodeId == anchorId) {
      setState(() => _hoveredNodeId = null);
    }
  }

  void _togglePinnedFocus(String anchorId) {
    setState(() {
      _pinnedNodeId = _pinnedNodeId == anchorId ? null : anchorId;
    });
  }

  List<MyPlanNodeSummary> get _effectiveNodes =>
      resolveEffectiveMyPlanNodes(widget.nodes, widget.tree);

  List<_FolderSpec> _advancedFolders() => const [
    _FolderSpec(id: 'basic_cn', scenes: ['AdBlock', 'CN-Direct']),
    _FolderSpec(id: 'ai_overseas', scenes: myPlanNormalAiGroupScenes),
    _FolderSpec(id: 'google_services', scenes: myPlanNormalGoogleGroupScenes),
    _FolderSpec(id: 'work_dev', scenes: myPlanNormalWorkDevGroupScenes),
    _FolderSpec(id: 'social_media', scenes: myPlanNormalSocialMediaGroupScenes),
  ];

  String _boundLabelForRoute({
    required String action,
    required String outboundId,
    required MyPlanRoutingStrings strings,
  }) {
    if (action == 'direct') {
      return formatMyPlanSceneActionLabel('direct');
    }
    if (action == 'reject') {
      return formatMyPlanSceneActionLabel('reject');
    }
    if (action == 'custom') {
      final ob = widget.tree.outboundById(outboundId);
      if (ob != null) {
        return ob.name;
      }
      return outboundId.isNotEmpty
          ? outboundId
          : formatMyPlanSceneActionLabel('custom');
    }
    final def = widget.tree.defaultOutbound;
    if (def != null) {
      return '${formatMyPlanSceneActionLabel('inherit')} (${def.name})';
    }
    return formatMyPlanSceneActionLabel('inherit');
  }

  String _ruleTargetAnchor(
    String action,
    String outboundId, {
    bool forceReject = false,
  }) {
    if (forceReject || action == 'reject') {
      return 'terminal:reject';
    }
    if (action == 'direct') {
      return 'terminal:direct';
    }
    if (action == 'custom') {
      if (outboundId.isNotEmpty &&
          widget.tree.outboundById(outboundId) != null) {
        return 'outbound:$outboundId';
      }
      if (outboundId.isNotEmpty && widget.tree.outboundProfiles.isNotEmpty) {
        return 'outbound:$outboundId';
      }
      return 'outbound:empty';
    }
    final defaultId = widget.tree.effectiveDefaultOutboundId;
    if (defaultId.isNotEmpty) {
      return 'outbound:$defaultId';
    }
    return 'outbound:empty';
  }

  ({Color color, double strokeWidth, bool dashed, _RuleActionRank rank})
  _ruleEdgeStyle(
    BuildContext context, {
    required String action,
    required String toId,
    bool autoBlockedReject = false,
  }) {
    final colorScheme = context.colorScheme;
    if (autoBlockedReject) {
      return (
        color: colorScheme.error.withValues(alpha: 0.85),
        strokeWidth: 2.0,
        dashed: true,
        rank: _RuleActionRank.autoBlocked,
      );
    }
    if (toId == 'outbound:empty') {
      return (
        color: colorScheme.onSurfaceVariant.withValues(alpha: 0.34),
        strokeWidth: 1.25,
        dashed: true,
        rank: action == 'custom'
            ? _RuleActionRank.custom
            : _RuleActionRank.inherit,
      );
    }
    if (action == 'reject') {
      return (
        color: colorScheme.error.withValues(alpha: 0.48),
        strokeWidth: 1.5,
        dashed: true,
        rank: _RuleActionRank.reject,
      );
    }
    if (action == 'direct') {
      return (
        color: colorScheme.tertiary.withValues(alpha: 0.65),
        strokeWidth: 1.6,
        dashed: false,
        rank: _RuleActionRank.direct,
      );
    }
    if (action == 'custom') {
      return (
        color: colorScheme.primary.withValues(alpha: 0.72),
        strokeWidth: 1.8,
        dashed: false,
        rank: _RuleActionRank.custom,
      );
    }
    return (
      color: colorScheme.onSurfaceVariant.withValues(alpha: 0.28),
      strokeWidth: 1.25,
      dashed: false,
      rank: _RuleActionRank.inherit,
    );
  }

  List<_RawEdge> _buildRawEdges(BuildContext context) {
    final colorScheme = context.colorScheme;
    final edges = <_RawEdge>[];

    void addRuleEdge(
      String fromId,
      String action,
      String outboundId, {
      bool autoBlockedReject = false,
    }) {
      final toId = _ruleTargetAnchor(
        action,
        outboundId,
        forceReject: autoBlockedReject,
      );
      final style = _ruleEdgeStyle(
        context,
        action: action,
        toId: toId,
        autoBlockedReject: autoBlockedReject,
      );
      edges.add(
        _RawEdge(
          fromId: fromId,
          toId: toId,
          color: style.color,
          strokeWidth: style.strokeWidth,
          dashed: style.dashed,
        ),
      );
    }

    void addCollapsedAggregatedEdges(
      String folderAnchorId,
      Iterable<({String action, String outboundId, bool autoBlocked})> items,
    ) {
      final byTarget =
          <
            String,
            ({
              int count,
              Color color,
              double strokeWidth,
              bool dashed,
              _RuleActionRank rank,
            })
          >{};
      for (final item in items) {
        final toId = _ruleTargetAnchor(
          item.action,
          item.outboundId,
          forceReject: item.autoBlocked,
        );
        final style = _ruleEdgeStyle(
          context,
          action: item.action,
          toId: toId,
          autoBlockedReject: item.autoBlocked,
        );
        final prev = byTarget[toId];
        if (prev == null) {
          byTarget[toId] = (
            count: 1,
            color: style.color,
            strokeWidth: style.strokeWidth,
            dashed: style.dashed,
            rank: style.rank,
          );
        } else {
          final useNewStyle = style.rank.index > prev.rank.index;
          byTarget[toId] = (
            count: prev.count + 1,
            color: useNewStyle ? style.color : prev.color,
            strokeWidth: useNewStyle ? style.strokeWidth : prev.strokeWidth,
            dashed: useNewStyle ? style.dashed : prev.dashed,
            rank: useNewStyle ? style.rank : prev.rank,
          );
        }
      }
      for (final entry in byTarget.entries) {
        edges.add(
          _RawEdge(
            fromId: folderAnchorId,
            toId: entry.key,
            color: entry.value.color,
            strokeWidth: entry.value.strokeWidth,
            dashed: entry.value.dashed,
            count: entry.value.count,
            weight: entry.value.count.toDouble(),
          ),
        );
      }
    }

    if (!widget.isAdvancedMode) {
      for (final sceneKey in const ['AdBlock', 'YouTube', 'Media']) {
        final route = widget.tree.sceneOf(sceneKey);
        addRuleEdge('scene:$sceneKey', route.action, route.outboundId);
      }
      addRuleEdge('scene:admin_managed', 'inherit', '');
      return edges;
    }

    for (final folder in _advancedFolders()) {
      final expanded = widget.expandedGroups.contains(folder.id);
      if (expanded) {
        for (final sceneKey in folder.scenes) {
          final route = widget.tree.sceneOf(sceneKey);
          final autoBlocked =
              sceneKey == 'AI-Anthropic' &&
              widget.tree.anthropicGuard.autoBlocked;
          addRuleEdge(
            'scene:$sceneKey',
            route.action,
            route.outboundId,
            autoBlockedReject: autoBlocked,
          );
        }
      } else if (folder.scenes.isNotEmpty) {
        addCollapsedAggregatedEdges('folder:${folder.id}', [
          for (final sceneKey in folder.scenes)
            () {
              final route = widget.tree.sceneOf(sceneKey);
              final autoBlocked =
                  sceneKey == 'AI-Anthropic' &&
                  widget.tree.anthropicGuard.autoBlocked;
              return (
                action: route.action,
                outboundId: route.outboundId,
                autoBlocked: autoBlocked,
              );
            }(),
        ]);
      }
    }

    if (widget.tree.customRuleGroups.isNotEmpty) {
      if (widget.expandedGroups.contains('custom_rules')) {
        for (final group in widget.tree.customRuleGroups) {
          addRuleEdge(
            'custom_rule:${group.id}',
            group.action,
            group.outboundId,
          );
        }
      } else {
        addCollapsedAggregatedEdges('folder:custom_rules', [
          for (final group in widget.tree.customRuleGroups)
            (
              action: group.action,
              outboundId: group.outboundId,
              autoBlocked: false,
            ),
        ]);
      }
    }

    for (final ob in widget.tree.outboundProfiles) {
      final fromId = 'outbound:${ob.id}';
      final toId = switch (ob.exitMode) {
        'warp' when ob.isManagedEntry => 'target:warp',
        'egress' =>
          'target:${ob.exitKind == 'external' ? 'external' : 'managed'}:${ob.exitId}',
        _ => 'target:direct',
      };
      final isDefault = ob.id == widget.tree.effectiveDefaultOutboundId;
      edges.add(
        _RawEdge(
          fromId: fromId,
          toId: toId,
          color: isDefault
              ? colorScheme.primary.withValues(alpha: 0.72)
              : colorScheme.secondary.withValues(alpha: 0.55),
          strokeWidth: isDefault ? 1.8 : 1.55,
          weight: 1.0,
        ),
      );
      if (ob.exitMode == 'egress' && ob.egressFallbackEnabled) {
        for (final fb in ob.fallbackExits) {
          final fbTarget = 'target:${fb.kind}:${fb.id}';
          edges.add(
            _RawEdge(
              fromId: fromId,
              toId: fbTarget,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.38),
              strokeWidth: 1.25,
              dashed: true,
              weight: 0.5,
            ),
          );
        }
      }
    }

    return edges;
  }

  ({Set<String> activeNodes, Set<int> activeEdgeIndices}) _resolveFocusSubgraph(
    List<_RawEdge> rawEdges,
    String? focusId,
  ) {
    if (focusId == null) {
      return (activeNodes: const {}, activeEdgeIndices: const {});
    }

    final outgoing = <String, List<int>>{};
    final incoming = <String, List<int>>{};
    for (var i = 0; i < rawEdges.length; i++) {
      final edge = rawEdges[i];
      outgoing.putIfAbsent(edge.fromId, () => []).add(i);
      incoming.putIfAbsent(edge.toId, () => []).add(i);
    }

    final folderChildren = <String, List<String>>{};
    final childToFolder = <String, String>{};
    if (widget.isAdvancedMode) {
      for (final folder in _advancedFolders()) {
        if (widget.expandedGroups.contains(folder.id)) {
          final fId = 'folder:${folder.id}';
          final children = [for (final s in folder.scenes) 'scene:$s'];
          folderChildren[fId] = children;
          for (final child in children) {
            childToFolder[child] = fId;
          }
        }
      }
      if (widget.expandedGroups.contains('custom_rules') &&
          widget.tree.customRuleGroups.isNotEmpty) {
        const fId = 'folder:custom_rules';
        final children = [
          for (final g in widget.tree.customRuleGroups) 'custom_rule:${g.id}',
        ];
        folderChildren[fId] = children;
        for (final child in children) {
          childToFolder[child] = fId;
        }
      }
    }

    final activeNodes = <String>{focusId};
    final activeEdgeIndices = <int>{};

    final fwdQueue = <String>[focusId];
    if (folderChildren[focusId] case final children?) {
      for (final child in children) {
        if (activeNodes.add(child)) {
          fwdQueue.add(child);
        }
      }
    }
    var fwdHead = 0;
    while (fwdHead < fwdQueue.length) {
      final u = fwdQueue[fwdHead++];
      for (final edgeIdx in outgoing[u] ?? const <int>[]) {
        activeEdgeIndices.add(edgeIdx);
        final v = rawEdges[edgeIdx].toId;
        if (activeNodes.add(v)) {
          fwdQueue.add(v);
        }
      }
    }

    final bwdQueue = <String>[focusId];
    var bwdHead = 0;
    while (bwdHead < bwdQueue.length) {
      final v = bwdQueue[bwdHead++];
      for (final edgeIdx in incoming[v] ?? const <int>[]) {
        activeEdgeIndices.add(edgeIdx);
        final u = rawEdges[edgeIdx].fromId;
        if (activeNodes.add(u)) {
          bwdQueue.add(u);
        }
      }
    }

    for (final nodeId in activeNodes.toList()) {
      if (childToFolder[nodeId] case final parentFolderId?) {
        activeNodes.add(parentFolderId);
      }
    }

    return (activeNodes: activeNodes, activeEdgeIndices: activeEdgeIndices);
  }

  List<_CanvasEdgeSpec> _decorateEdges(
    List<_RawEdge> rawEdges,
    Set<int> activeEdgeIndices,
    bool hasFocus,
  ) {
    return [
      for (var i = 0; i < rawEdges.length; i++)
        () {
          final raw = rawEdges[i];
          final highlighted = hasFocus && activeEdgeIndices.contains(i);
          final dimmed = hasFocus && !highlighted;
          final color = highlighted
              ? raw.color.withValues(alpha: 0.96)
              : (dimmed ? raw.color.withValues(alpha: 0.10) : raw.color);
          final strokeWidth = highlighted
              ? 2.6
              : (dimmed ? 1.1 : raw.strokeWidth);
          return _CanvasEdgeSpec(
            fromId: raw.fromId,
            toId: raw.toId,
            color: color,
            strokeWidth: strokeWidth,
            dashed: raw.dashed,
            highlighted: highlighted,
            dimmed: dimmed,
            count: raw.count,
          );
        }(),
    ];
  }

  ({List<double> gaps, Map<String, double> predictedCenterY})
  _computeBalancedColumnGaps({
    required List<String> itemIds,
    required Map<String, double> upstreamCenterY,
    required List<_RawEdge> incomingEdges,
    required double columnContentStartY,
    required double maxColumnBottomY,
  }) {
    if (itemIds.isEmpty) {
      return (gaps: const [], predictedCenterY: const {});
    }
    if (_anchors.isEmpty || upstreamCenterY.isEmpty) {
      return (
        gaps: [0.0, for (var i = 1; i < itemIds.length; i++) _minCardGap],
        predictedCenterY: {
          for (final id in itemIds)
            if (_anchors[id] case final anchor?) id: anchor.centerY,
        },
      );
    }

    final heights = <double>[
      for (final id in itemIds) _anchors[id]?.rect.height ?? 56.0,
    ];
    final barycenters = <double?>[];
    for (final id in itemIds) {
      var weightedSum = 0.0;
      var totalWeight = 0.0;
      for (final edge in incomingEdges) {
        if (edge.toId != id) {
          continue;
        }
        final fromY = upstreamCenterY[edge.fromId];
        if (fromY == null) {
          continue;
        }
        weightedSum += fromY * edge.weight;
        totalWeight += edge.weight;
      }
      barycenters.add(totalWeight > 0 ? weightedSum / totalWeight : null);
    }

    final remainingMinHeights = List<double>.filled(itemIds.length, 0.0);
    for (var i = itemIds.length - 2; i >= 0; i--) {
      remainingMinHeights[i] =
          remainingMinHeights[i + 1] + heights[i + 1] + _minCardGap;
    }

    final gaps = <double>[];
    final predictedCenterY = <String, double>{};
    var cursorY = columnContentStartY;

    for (var i = 0; i < itemIds.length; i++) {
      final minTop = i == 0 ? cursorY : cursorY + _minCardGap;
      final bary = barycenters[i];
      var targetTop = minTop;
      if (bary != null) {
        final idealTop = bary - heights[i] / 2.0;
        final maxAllowed = maxColumnBottomY.isFinite
            ? math.max(
                minTop,
                maxColumnBottomY - heights[i] - remainingMinHeights[i],
              )
            : double.infinity;
        targetTop = idealTop.clamp(minTop, maxAllowed);
      }
      final rawGap = i == 0
          ? math.max(0.0, targetTop - columnContentStartY)
          : math.max(_minCardGap, targetTop - cursorY);
      final quantizedGap = rawGap.roundToDouble();
      final actualTop = (i == 0 ? columnContentStartY : cursorY) + quantizedGap;
      gaps.add(quantizedGap);
      predictedCenterY[itemIds[i]] = actualTop + heights[i] / 2.0;
      cursorY = actualTop + heights[i];
    }

    return (gaps: gaps, predictedCenterY: predictedCenterY);
  }

  Widget _buildColumnHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 8),
      child: Text(
        title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.caption1
            .of(context, emphasized: true)
            .copyWith(color: context.colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _buildNodeCard(
    BuildContext context, {
    required String anchorId,
    Key? widgetKey,
    required String title,
    String? subtitle,
    Widget? subtitleWidget,
    String? extraLine,
    Widget? extraWidget,
    String? badge,
    bool badgeDanger = false,
    bool highlighted = false,
    bool isDanger = false,
    required Set<String> activeFocusNodes,
    bool hasFocus = false,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    final colorScheme = context.colorScheme;
    final isFocused =
        _effectiveFocusId == anchorId ||
        (hasFocus && activeFocusNodes.contains(anchorId));
    final isDimmed = hasFocus && !activeFocusNodes.contains(anchorId);

    final Color bg;
    final Color borderColor;
    final double borderWidth;
    final Color titleColor;
    final Color subtitleColor;

    if (isDanger) {
      bg = colorScheme.errorContainer;
      borderColor = colorScheme.error;
      borderWidth = isFocused ? 1.8 : 1.5;
      titleColor = colorScheme.onErrorContainer;
      subtitleColor = colorScheme.onErrorContainer.withValues(alpha: 0.85);
    } else if (isFocused || highlighted) {
      bg = colorScheme.primaryContainer.withValues(
        alpha: isFocused ? 0.55 : 0.40,
      );
      borderColor = colorScheme.primary;
      borderWidth = isFocused ? 1.6 : 1.3;
      titleColor = colorScheme.onSurface;
      subtitleColor = colorScheme.onSurfaceVariant;
    } else {
      bg = colorScheme.surfaceContainerLow;
      borderColor = colorScheme.outlineVariant;
      borderWidth = 1.0;
      titleColor = colorScheme.onSurface;
      subtitleColor = colorScheme.onSurfaceVariant;
    }

    return MouseRegion(
      onEnter: (_) => _setHovered(anchorId, true),
      onExit: (_) => _setHovered(anchorId, false),
      child: AnimatedOpacity(
        duration: _focusAnimDuration,
        curve: Curves.easeOut,
        opacity: isDimmed ? 0.35 : 1.0,
        child: KeyedSubtree(
          key: _keyFor(anchorId),
          child: PressSurface(
            key: widgetKey,
            fill: bg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: borderColor, width: borderWidth),
            ),
            clipsChild: true,
            onPressed: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Row(
                          spacing: 6,
                          children: [
                            Flexible(
                              child: Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.footnote
                                    .of(context, emphasized: true)
                                    .copyWith(color: titleColor),
                              ),
                            ),
                            if (badge != null && badge.isNotEmpty)
                              badgeDanger
                                  ? MyPlanFailClosedBadge(label: badge)
                                  : DecoratedBox(
                                      decoration: ShapeDecoration(
                                        color: colorScheme.primaryContainer,
                                        shape: AppShape.sm,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 5,
                                          vertical: 1,
                                        ),
                                        child: Text(
                                          badge,
                                          style: AppTextStyle.caption2
                                              .of(context, emphasized: true)
                                              .copyWith(
                                                color: colorScheme
                                                    .onPrimaryContainer,
                                              ),
                                        ),
                                      ),
                                    ),
                          ],
                        ),
                        if (subtitleWidget != null)
                          DefaultTextStyle.merge(
                            style: AppTextStyle.caption1
                                .of(context)
                                .toTabular
                                .copyWith(color: subtitleColor),
                            child: subtitleWidget,
                          )
                        else if (subtitle != null && subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .toTabular
                                .copyWith(color: subtitleColor),
                          ),
                        if (extraWidget != null)
                          DefaultTextStyle.merge(
                            style: AppTextStyle.caption1
                                .of(context)
                                .toTabular
                                .copyWith(color: subtitleColor),
                            child: extraWidget,
                          )
                        else if (extraLine != null && extraLine.isNotEmpty)
                          Text(
                            extraLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption1
                                .of(context)
                                .toTabular
                                .copyWith(color: subtitleColor),
                          ),
                      ],
                    ),
                  ),
                  ?trailing,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFolderHeader(
    BuildContext context, {
    required String groupId,
    required String title,
    required int count,
    String? subtitle,
    required Set<String> activeFocusNodes,
    required bool hasFocus,
  }) {
    final colorScheme = context.colorScheme;
    final expanded = widget.expandedGroups.contains(groupId);
    final anchorId = 'folder:$groupId';
    final isFocused =
        _effectiveFocusId == anchorId ||
        (hasFocus && activeFocusNodes.contains(anchorId));
    final isDimmed = hasFocus && !activeFocusNodes.contains(anchorId);

    return MouseRegion(
      onEnter: (_) => _setHovered(anchorId, true),
      onExit: (_) => _setHovered(anchorId, false),
      child: AnimatedOpacity(
        duration: _focusAnimDuration,
        curve: Curves.easeOut,
        opacity: isDimmed ? 0.35 : 1.0,
        child: KeyedSubtree(
          key: _keyFor(anchorId),
          child: PressSurface(
            key: Key('canvas_folder_$groupId'),
            fill: isFocused
                ? colorScheme.primaryContainer.withValues(alpha: 0.42)
                : colorScheme.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(
                color: isFocused
                    ? colorScheme.primary
                    : colorScheme.outlineVariant,
                width: isFocused ? 1.5 : 1.0,
              ),
            ),
            clipsChild: true,
            onPressed: () => widget.onToggleGroup(groupId),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                spacing: 6,
                children: [
                  GlyphIcon(
                    expanded
                        ? AppGlyphs.chevronDown
                        : AppGlyphs.chevronForward,
                    size: 16,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 1,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.footnote.of(
                            context,
                            emphasized: true,
                          ),
                        ),
                        if (subtitle != null && subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption2
                                .of(context)
                                .copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    '$count',
                    style: AppTextStyle.caption2
                        .of(context)
                        .toTabular
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFolderBlock(
    BuildContext context, {
    required String groupId,
    required String title,
    required int count,
    String? subtitle,
    required bool expanded,
    required List<Widget> expandedChildren,
    required Set<String> activeFocusNodes,
    required bool hasFocus,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildFolderHeader(
          context,
          groupId: groupId,
          title: title,
          subtitle: subtitle,
          count: count,
          activeFocusNodes: activeFocusNodes,
          hasFocus: hasFocus,
        ),
        SizeChangedLayoutNotifier(
          child: AnimatedSize(
            duration: _layoutAnimDuration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? Padding(
                    padding: const EdgeInsets.only(top: _minCardGap),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: _minCardGap,
                      children: expandedChildren,
                    ),
                  )
                : const SizedBox(width: double.infinity, height: 0),
          ),
        ),
      ],
    );
  }

  Widget _buildLeftColumn(
    BuildContext context,
    MyPlanRoutingStrings strings, {
    required Set<String> activeFocusNodes,
    required bool hasFocus,
  }) {
    if (!widget.isAdvancedMode) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildColumnHeader(context, strings.mindmapColBasicScenes),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: _minCardGap,
            children: [
              for (final sceneKey in const ['AdBlock', 'YouTube', 'Media'])
                _buildSceneCard(
                  context,
                  sceneKey,
                  strings,
                  activeFocusNodes: activeFocusNodes,
                  hasFocus: hasFocus,
                ),
              _buildNodeCard(
                context,
                anchorId: 'scene:admin_managed',
                widgetKey: const Key('canvas_admin_managed_summary'),
                title: strings.isZh ? '其他 12 项分流策略' : '12 Admin Policies',
                subtitle: strings.isZh
                    ? '由管理员默认策略托管（开启进阶模式可逐项定制）'
                    : 'Managed by baseline policy (unlock Advanced Mode to customize)',
                badge: strings.isZh ? '只读' : 'Readonly',
                activeFocusNodes: activeFocusNodes,
                hasFocus: hasFocus,
                onTap: () => _togglePinnedFocus('scene:admin_managed'),
              ),
            ],
          ),
        ],
      );
    }

    final groups = [
      (
        id: 'basic_cn',
        title: strings.advancedGroupBasic,
        subtitle: null,
        scenes: const ['AdBlock', 'CN-Direct'],
      ),
      (
        id: 'ai_overseas',
        title: strings.advancedGroupAi,
        subtitle: null,
        scenes: myPlanNormalAiGroupScenes,
      ),
      (
        id: 'google_services',
        title: strings.advancedGroupGoogle,
        subtitle: strings.isZh
            ? 'Gemini 归入 AI 策略'
            : 'Gemini managed in AI Policies',
        scenes: myPlanNormalGoogleGroupScenes,
      ),
      (
        id: 'work_dev',
        title: strings.advancedGroupWork,
        subtitle: null,
        scenes: myPlanNormalWorkDevGroupScenes,
      ),
      (
        id: 'social_media',
        title: strings.advancedGroupSocial,
        subtitle: null,
        scenes: myPlanNormalSocialMediaGroupScenes,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildColumnHeader(context, strings.mindmapColSceneGroups),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _minCardGap,
          children: [
            for (final group in groups)
              _buildFolderBlock(
                context,
                groupId: group.id,
                title: group.title,
                subtitle: group.subtitle,
                count: group.scenes.length,
                expanded: widget.expandedGroups.contains(group.id),
                activeFocusNodes: activeFocusNodes,
                hasFocus: hasFocus,
                expandedChildren: [
                  for (final sceneKey in group.scenes)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: _buildSceneCard(
                        context,
                        sceneKey,
                        strings,
                        activeFocusNodes: activeFocusNodes,
                        hasFocus: hasFocus,
                      ),
                    ),
                ],
              ),
            if (widget.tree.customRuleGroups.isNotEmpty)
              _buildFolderBlock(
                context,
                groupId: 'custom_rules',
                title: strings.advancedGroupCustomRules,
                count: widget.tree.customRuleGroups.length,
                expanded: widget.expandedGroups.contains('custom_rules'),
                activeFocusNodes: activeFocusNodes,
                hasFocus: hasFocus,
                expandedChildren: [
                  for (final ruleGroup in widget.tree.customRuleGroups)
                    Padding(
                      padding: const EdgeInsets.only(left: 12),
                      child: _buildNodeCard(
                        context,
                        anchorId: 'custom_rule:${ruleGroup.id}',
                        widgetKey: Key('canvas_custom_rule_${ruleGroup.id}'),
                        title: ruleGroup.name,
                        subtitle:
                            '${formatMyPlanCustomRuleFormatLabel(ruleGroup.format)} / ${_boundLabelForRoute(action: ruleGroup.action, outboundId: ruleGroup.outboundId, strings: strings)}',
                        activeFocusNodes: activeFocusNodes,
                        hasFocus: hasFocus,
                        onTap: () => widget.onTapCustomRuleGroup(ruleGroup),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildSceneCard(
    BuildContext context,
    String sceneKey,
    MyPlanRoutingStrings strings, {
    required Set<String> activeFocusNodes,
    required bool hasFocus,
  }) {
    final route = widget.tree.sceneOf(sceneKey);
    final guard = widget.tree.anthropicGuard;
    final isAnthropicBlocked =
        sceneKey == 'AI-Anthropic' && guard.autoBlocked;
    final isAnthropicSafeFailClosed =
        sceneKey == 'AI-Anthropic' &&
        !guard.autoBlocked &&
        route.action == 'custom' &&
        !(widget.tree.outboundById(route.outboundId)?.egressFallbackEnabled ??
            false);

    String subtitle = _boundLabelForRoute(
      action: route.action,
      outboundId: route.outboundId,
      strings: strings,
    );
    if (isAnthropicBlocked && guard.reason.isNotEmpty) {
      subtitle = guard.reason;
    }

    return _buildNodeCard(
      context,
      anchorId: 'scene:$sceneKey',
      widgetKey: Key('canvas_scene_$sceneKey'),
      title: formatMyPlanSceneLabel(sceneKey),
      subtitle: subtitle,
      badge: isAnthropicBlocked
          ? strings.anthropicAutoBlockedBadge
          : (isAnthropicSafeFailClosed ? strings.failClosedBadge : null),
      badgeDanger: isAnthropicBlocked || isAnthropicSafeFailClosed,
      isDanger: isAnthropicBlocked,
      highlighted: route.action == 'custom',
      activeFocusNodes: activeFocusNodes,
      hasFocus: hasFocus,
      trailing: const GlyphIcon(AppGlyphs.chevronForward, size: 14),
      onTap: () => widget.onTapScene(sceneKey),
    );
  }

  List<String> _middleCardIds() {
    return [
      for (final ob in widget.tree.outboundProfiles) 'outbound:${ob.id}',
      if (widget.tree.outboundProfiles.isEmpty) 'outbound:empty',
      'terminal:direct',
      'terminal:reject',
    ];
  }

  List<String> _rightCardIds(List<MyPlanNodeSummary> effectiveNodes) {
    return [
      'target:direct',
      if (_showWarpTarget) 'target:warp',
      for (final node in effectiveNodes)
        if (node.isEgressCapable) 'target:managed:${node.nodeId}',
      for (final ext in widget.tree.externalNodes)
        if (ext.canActAsEgress) 'target:external:${ext.id}',
    ];
  }

  Widget _buildMiddleColumn(
    BuildContext context,
    MyPlanRoutingStrings strings, {
    required List<double> gaps,
    required List<MyPlanNodeSummary> effectiveNodes,
    required Set<String> activeFocusNodes,
    required bool hasFocus,
  }) {
    final colorScheme = context.colorScheme;
    final defaultId = widget.tree.effectiveDefaultOutboundId;

    final cards = <Widget>[
      for (final ob in widget.tree.outboundProfiles)
        _buildOutboundCard(
          context,
          profile: ob,
          isDefault: ob.id == defaultId,
          effectiveNodes: effectiveNodes,
          strings: strings,
          activeFocusNodes: activeFocusNodes,
          hasFocus: hasFocus,
        ),
      if (widget.tree.outboundProfiles.isEmpty)
        _buildNodeCard(
          context,
          anchorId: 'outbound:empty',
          widgetKey: const Key('canvas_outbound_empty'),
          title: strings.noOutboundProfilesHint,
          activeFocusNodes: activeFocusNodes,
          hasFocus: hasFocus,
          onTap: widget.onTapAddOutbound,
        ),
      _buildNodeCard(
        context,
        anchorId: 'terminal:direct',
        widgetKey: const Key('canvas_terminal_direct'),
        title: formatMyPlanSceneActionLabel('direct'),
        subtitle: 'DIRECT',
        activeFocusNodes: activeFocusNodes,
        hasFocus: hasFocus,
        onTap: () => _togglePinnedFocus('terminal:direct'),
      ),
      _buildNodeCard(
        context,
        anchorId: 'terminal:reject',
        widgetKey: const Key('canvas_terminal_reject'),
        title: formatMyPlanSceneActionLabel('reject'),
        subtitle: 'REJECT',
        activeFocusNodes: activeFocusNodes,
        hasFocus: hasFocus,
        onTap: () => _togglePinnedFocus('terminal:reject'),
      ),
    ];

    return SizeChangedLayoutNotifier(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildColumnHeader(context, strings.mindmapColOutboundsPolicies),
          for (var i = 0; i < cards.length; i++) ...[
            AnimatedContainer(
              duration: _layoutAnimDuration,
              curve: Curves.easeOutCubic,
              height: i < gaps.length ? gaps[i] : (i == 0 ? 0.0 : _minCardGap),
            ),
            cards[i],
          ],
          const SizedBox(height: 10),
          AnimatedOpacity(
            duration: _focusAnimDuration,
            opacity: hasFocus ? 0.45 : 1.0,
            child: Align(
              alignment: Alignment.centerLeft,
              child: TonalChip(
                key: const Key('canvas_inline_add_outbound'),
                label: '+ ${strings.addOutboundProfileButton}',
                color: colorScheme.surfaceContainerHighest,
                foregroundColor: colorScheme.primary,
                onPressed: widget.onTapAddOutbound,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOutboundCard(
    BuildContext context, {
    required MyPlanOutboundProfile profile,
    required bool isDefault,
    required List<MyPlanNodeSummary> effectiveNodes,
    required MyPlanRoutingStrings strings,
    required Set<String> activeFocusNodes,
    required bool hasFocus,
  }) {
    final colorScheme = context.colorScheme;
    final chainText = describeMyPlanOutboundChainSummary(
      profile,
      nodes: effectiveNodes,
      externalNodes: widget.tree.externalNodes,
      strings: strings,
    );
    String telemetryText = '';
    Widget? telemetryWidget;
    if (profile.isManagedEntry) {
      final entryNode = effectiveNodes
          .where((n) => n.nodeId == profile.entryId)
          .firstOrNull;
      if (entryNode != null && entryNode.hasTelemetry) {
        telemetryWidget = MyPlanNodeTelemetryText(
          node: entryNode,
          isZh: strings.isZh,
          style: AppTextStyle.caption1
              .of(context)
              .toTabular
              .copyWith(color: colorScheme.onSurfaceVariant),
        );
      }
    } else {
      final extNode = widget.tree.externalNodeById(profile.entryId);
      if (extNode != null) {
        telemetryText =
            '${formatMyPlanExternalProtocolLabel(extNode.protocol)} / ${extNode.endpointSummary}';
      }
    }

    return _buildNodeCard(
      context,
      anchorId: 'outbound:${profile.id}',
      widgetKey: Key('canvas_outbound_${profile.id}'),
      title: profile.name,
      subtitle: chainText,
      extraLine: telemetryText.isNotEmpty ? telemetryText : null,
      extraWidget: telemetryWidget,
      badge: isDefault ? (strings.isZh ? '默认' : 'Default') : null,
      highlighted: isDefault,
      activeFocusNodes: activeFocusNodes,
      hasFocus: hasFocus,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isDefault)
            IconButton(
              key: Key('canvas_set_default_${profile.id}'),
              tooltip: strings.setAsDefaultOutboundTitle,
              style: ButtonStyle.from(visualDensity: VisualDensity.compact),
              icon: GlyphIcon(
                AppGlyphs.checkCircle,
                size: 16,
                color: colorScheme.onSurfaceVariant,
              ),
              onPressed: () => widget.onSetDefaultOutbound(profile.id),
            ),
          IconButton(
            key: Key('canvas_edit_outbound_${profile.id}'),
            tooltip: strings.editOutboundProfileTitle,
            style: ButtonStyle.from(visualDensity: VisualDensity.compact),
            icon: GlyphIcon(
              AppGlyphs.edit,
              size: 16,
              color: colorScheme.onSurfaceVariant,
            ),
            onPressed: () => widget.onTapEditOutbound(profile),
          ),
        ],
      ),
      onTap: () => widget.onTapEditOutbound(profile),
    );
  }

  Widget _buildRightColumn(
    BuildContext context,
    MyPlanRoutingStrings strings, {
    required List<double> gaps,
    required List<MyPlanNodeSummary> effectiveNodes,
    required Set<String> activeFocusNodes,
    required bool hasFocus,
  }) {
    final managedEgressNodes = [
      for (final node in effectiveNodes)
        if (node.isEgressCapable) node,
    ];
    final externalEgressNodes = [
      for (final ext in widget.tree.externalNodes)
        if (ext.canActAsEgress) ext,
    ];

    final cards = <Widget>[
      _buildNodeCard(
        context,
        anchorId: 'target:direct',
        widgetKey: const Key('canvas_target_direct'),
        title: strings.isZh ? '直出公网' : 'Direct Exit',
        subtitle: strings.isZh ? '由入口节点直出公网' : 'Exit directly from entry',
        activeFocusNodes: activeFocusNodes,
        hasFocus: hasFocus,
        onTap: () => _togglePinnedFocus('target:direct'),
      ),
      if (_showWarpTarget)
        _buildNodeCard(
          context,
          anchorId: 'target:warp',
          widgetKey: const Key('canvas_target_warp'),
          title: 'Cloudflare WARP',
          subtitle: formatMyPlanExitModeLabel('warp'),
          activeFocusNodes: activeFocusNodes,
          hasFocus: hasFocus,
          onTap: () => _togglePinnedFocus('target:warp'),
        ),
      for (final node in managedEgressNodes)
        _buildNodeCard(
          context,
          anchorId: 'target:managed:${node.nodeId}',
          widgetKey: Key('canvas_target_managed_${node.nodeId}'),
          title: strings.formatExitNodeLabel(
            node.name,
            isEdgeAsEgress: node.isEdgeActingAsEgress,
            hasSocks5Egress: node.hasSocks5Egress,
          ),
          subtitle: node.hasTelemetry
              ? null
              : (strings.isZh ? '托管落地机' : 'Managed Egress'),
          subtitleWidget: node.hasTelemetry
              ? MyPlanNodeTelemetryText(
                  node: node,
                  isZh: strings.isZh,
                  style: AppTextStyle.caption1
                      .of(context)
                      .toTabular
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                )
              : null,
          activeFocusNodes: activeFocusNodes,
          hasFocus: hasFocus,
          onTap: () => _togglePinnedFocus('target:managed:${node.nodeId}'),
        ),
      for (final ext in externalEgressNodes)
        _buildNodeCard(
          context,
          anchorId: 'target:external:${ext.id}',
          widgetKey: Key('canvas_target_external_${ext.id}'),
          title: '${ext.name} (${strings.isZh ? '外部落地' : 'External'})',
          subtitle:
              '${formatMyPlanExternalProtocolLabel(ext.protocol)} / ${ext.endpointSummary}',
          activeFocusNodes: activeFocusNodes,
          hasFocus: hasFocus,
          onTap: () => _togglePinnedFocus('target:external:${ext.id}'),
        ),
    ];

    return SizeChangedLayoutNotifier(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildColumnHeader(context, strings.mindmapColEgressTargets),
          for (var i = 0; i < cards.length; i++) ...[
            AnimatedContainer(
              duration: _layoutAnimDuration,
              curve: Curves.easeOutCubic,
              height: i < gaps.length ? gaps[i] : (i == 0 ? 0.0 : _minCardGap),
            ),
            cards[i],
          ],
        ],
      ),
    );
  }

  List<String> _visibleLeftAnchorIds() {
    if (!widget.isAdvancedMode) {
      return const [
        'scene:AdBlock',
        'scene:YouTube',
        'scene:Media',
        'scene:admin_managed',
      ];
    }
    final ids = <String>[];
    for (final folder in _advancedFolders()) {
      ids.add('folder:${folder.id}');
      if (widget.expandedGroups.contains(folder.id)) {
        for (final s in folder.scenes) {
          ids.add('scene:$s');
        }
      }
    }
    if (widget.tree.customRuleGroups.isNotEmpty) {
      ids.add('folder:custom_rules');
      if (widget.expandedGroups.contains('custom_rules')) {
        for (final g in widget.tree.customRuleGroups) {
          ids.add('custom_rule:${g.id}');
        }
      }
    }
    return ids;
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final colorScheme = context.colorScheme;
    final effectiveNodes = _effectiveNodes;
    final rawEdges = _buildRawEdges(context);
    final focusId = _effectiveFocusId;
    final hasFocus = focusId != null;
    final subgraph = _resolveFocusSubgraph(rawEdges, focusId);
    final edges = _decorateEdges(
      rawEdges,
      subgraph.activeEdgeIndices,
      hasFocus,
    );

    final leftIds = _visibleLeftAnchorIds();
    final leftCenterY = <String, double>{
      for (final id in leftIds)
        if (_anchors[id] case final rect?) id: rect.centerY,
    };
    var leftContentTopY = double.infinity;
    var leftMaxBottomY = 0.0;
    for (final id in leftIds) {
      final rect = _anchors[id];
      if (rect == null) {
        continue;
      }
      if (rect.top < leftContentTopY) {
        leftContentTopY = rect.top;
      }
      if (rect.bottom > leftMaxBottomY) {
        leftMaxBottomY = rect.bottom;
      }
    }
    if (!leftContentTopY.isFinite) {
      leftContentTopY = 28.0;
    }

    final middleIds = _middleCardIds();
    final middleLayout = _computeBalancedColumnGaps(
      itemIds: middleIds,
      upstreamCenterY: leftCenterY,
      incomingEdges: rawEdges,
      columnContentStartY: leftContentTopY,
      maxColumnBottomY: leftMaxBottomY > leftContentTopY
          ? leftMaxBottomY
          : double.infinity,
    );

    final rightIds = widget.isAdvancedMode
        ? _rightCardIds(effectiveNodes)
        : const <String>[];
    final rightMaxBottomY = math.max(
      leftMaxBottomY,
      middleLayout.predictedCenterY.isEmpty
          ? 0.0
          : middleLayout.predictedCenterY.values.reduce(math.max) + 40.0,
    );
    final rightLayout = widget.isAdvancedMode
        ? _computeBalancedColumnGaps(
            itemIds: rightIds,
            upstreamCenterY: middleLayout.predictedCenterY,
            incomingEdges: rawEdges,
            columnContentStartY: leftContentTopY,
            maxColumnBottomY: rightMaxBottomY > leftContentTopY
                ? rightMaxBottomY
                : double.infinity,
          )
        : (gaps: const <double>[], predictedCenterY: const <String, double>{});

    return LayoutBuilder(
      builder: (context, constraints) {
        if (_lastMaxWidth != constraints.maxWidth ||
            _lastMaxHeight != constraints.maxHeight) {
          _lastMaxWidth = constraints.maxWidth;
          _lastMaxHeight = constraints.maxHeight;
          _scheduleMeasure();
        }
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () {
            if (_pinnedNodeId != null) {
              setState(() => _pinnedNodeId = null);
            }
          },
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _scheduleMeasure();
              return false;
            },
            child: SizeChangedLayoutNotifier(
              child: Stack(
                key: _canvasKey,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _RoutingCanvasEdgePainter(
                          anchors: _anchors,
                          edges: edges,
                          badgeBackgroundColor:
                              colorScheme.surfaceContainerHighest,
                          badgeTextColor: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 4,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: widget.isAdvancedMode ? 48 : 56,
                      children: [
                        Expanded(
                          flex: 5,
                          child: _buildLeftColumn(
                            context,
                            strings,
                            activeFocusNodes: subgraph.activeNodes,
                            hasFocus: hasFocus,
                          ),
                        ),
                        Expanded(
                          flex: widget.isAdvancedMode ? 5 : 4,
                          child: _buildMiddleColumn(
                            context,
                            strings,
                            gaps: middleLayout.gaps,
                            effectiveNodes: effectiveNodes,
                            activeFocusNodes: subgraph.activeNodes,
                            hasFocus: hasFocus,
                          ),
                        ),
                        if (widget.isAdvancedMode)
                          Expanded(
                            flex: 4,
                            child: _buildRightColumn(
                              context,
                              strings,
                              gaps: rightLayout.gaps,
                              effectiveNodes: effectiveNodes,
                              activeFocusNodes: subgraph.activeNodes,
                              hasFocus: hasFocus,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _FolderSpec {
  final String id;
  final List<String> scenes;

  const _FolderSpec({required this.id, required this.scenes});
}

class _RoutingCanvasEdgePainter extends CustomPainter {
  final Map<String, _CanvasAnchorRect> anchors;
  final List<_CanvasEdgeSpec> edges;
  final Color badgeBackgroundColor;
  final Color badgeTextColor;

  const _RoutingCanvasEdgePainter({
    required this.anchors,
    required this.edges,
    required this.badgeBackgroundColor,
    required this.badgeTextColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final visibleIndices = <int>[
      for (var i = 0; i < edges.length; i++)
        if (anchors.containsKey(edges[i].fromId) &&
            anchors.containsKey(edges[i].toId))
          i,
    ];
    if (visibleIndices.isEmpty) {
      return;
    }

    final outgoingByNode = <String, List<int>>{};
    final incomingByNode = <String, List<int>>{};
    for (final idx in visibleIndices) {
      final edge = edges[idx];
      outgoingByNode.putIfAbsent(edge.fromId, () => []).add(idx);
      incomingByNode.putIfAbsent(edge.toId, () => []).add(idx);
    }

    final startY = <int, double>{};
    for (final entry in outgoingByNode.entries) {
      final rect = anchors[entry.key]!.rect;
      final group = entry.value;
      group.sort((a, b) {
        final ay = anchors[edges[a].toId]!.centerY;
        final by = anchors[edges[b].toId]!.centerY;
        final cmp = ay.compareTo(by);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
      if (group.length == 1) {
        startY[group.first] = rect.center.dy;
      } else {
        final span = rect.height * 0.64;
        final top = rect.center.dy - span / 2.0;
        for (var i = 0; i < group.length; i++) {
          startY[group[i]] = top + span * (i / (group.length - 1));
        }
      }
    }

    final endY = <int, double>{};
    for (final entry in incomingByNode.entries) {
      final rect = anchors[entry.key]!.rect;
      final group = entry.value;
      group.sort((a, b) {
        final ay = startY[a] ?? anchors[edges[a].fromId]!.centerY;
        final by = startY[b] ?? anchors[edges[b].fromId]!.centerY;
        final cmp = ay.compareTo(by);
        return cmp != 0 ? cmp : a.compareTo(b);
      });
      if (group.length == 1) {
        endY[group.first] = rect.center.dy;
      } else {
        final span = rect.height * 0.64;
        final top = rect.center.dy - span / 2.0;
        for (var i = 0; i < group.length; i++) {
          endY[group[i]] = top + span * (i / (group.length - 1));
        }
      }
    }

    final orderedPaintIndices = [
      for (final idx in visibleIndices)
        if (!edges[idx].highlighted) idx,
      for (final idx in visibleIndices)
        if (edges[idx].highlighted) idx,
    ];

    for (final idx in orderedPaintIndices) {
      final edge = edges[idx];
      final fromRect = anchors[edge.fromId]!;
      final toRect = anchors[edge.toId]!;
      final start = Offset(fromRect.right, startY[idx] ?? fromRect.centerY);
      final end = Offset(toRect.left, endY[idx] ?? toRect.centerY);
      final dx = math.max(18.0, (end.dx - start.dx).abs() * 0.48);
      final c1 = Offset(start.dx + dx, start.dy);
      final c2 = Offset(end.dx - dx, end.dy);

      final path = ui.Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, end.dx, end.dy);

      final paint = Paint()
        ..color = edge.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = edge.strokeWidth
        ..strokeCap = StrokeCap.round;

      if (!edge.dashed) {
        canvas.drawPath(path, paint);
      } else {
        _drawDashedPath(canvas, path, paint);
      }

      if (edge.highlighted) {
        final dotPaint = Paint()
          ..color = edge.color
          ..style = PaintingStyle.fill;
        canvas.drawCircle(Offset(start.dx + 1.5, start.dy), 2.2, dotPaint);
        canvas.drawCircle(Offset(end.dx - 1.5, end.dy), 3.2, dotPaint);
      }

      if (edge.count > 1) {
        final anchor = _evalCubic(start, c1, c2, end, 0.26);
        _drawCountBadge(canvas, anchor, edge);
      }
    }
  }

  Offset _evalCubic(
    Offset p0,
    Offset p1,
    Offset p2,
    Offset p3,
    double t,
  ) {
    final u = 1.0 - t;
    final uu = u * u;
    final tt = t * t;
    return p0 * (uu * u) +
        p1 * (3.0 * uu * t) +
        p2 * (3.0 * u * tt) +
        p3 * (tt * t);
  }

  void _drawCountBadge(Canvas canvas, Offset center, _CanvasEdgeSpec edge) {
    final label = '×${edge.count}';
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: 10,
          height: 1.1,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: edge.highlighted
              ? edge.color
              : badgeTextColor.withValues(alpha: edge.dimmed ? 0.25 : 0.88),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    const hPad = 5.0;
    const vPad = 1.5;
    final pillRect = Rect.fromCenter(
      center: center,
      width: textPainter.width + hPad * 2,
      height: textPainter.height + vPad * 2,
    );
    final rrect = RRect.fromRectAndRadius(
      pillRect,
      const Radius.circular(999),
    );
    final fillPaint = Paint()
      ..color = badgeBackgroundColor.withValues(alpha: edge.dimmed ? 0.35 : 0.96)
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = edge.color.withValues(alpha: edge.dimmed ? 0.14 : 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    canvas.drawRRect(rrect, fillPaint);
    canvas.drawRRect(rrect, borderPaint);
    textPainter.paint(
      canvas,
      Offset(
        pillRect.left + hPad,
        pillRect.top + vPad,
      ),
    );
  }

  void _drawDashedPath(Canvas canvas, ui.Path path, Paint paint) {
    const dashLen = 6.0;
    const gapLen = 4.0;
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = (distance + dashLen).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance += dashLen + gapLen;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RoutingCanvasEdgePainter oldDelegate) {
    return !mapEquals(oldDelegate.anchors, anchors) ||
        !listEquals(oldDelegate.edges, edges) ||
        oldDelegate.badgeBackgroundColor != badgeBackgroundColor ||
        oldDelegate.badgeTextColor != badgeTextColor;
  }
}
