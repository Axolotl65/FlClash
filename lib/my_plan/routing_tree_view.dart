import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/method_channel_shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'models.dart';
import 'plan_sections.dart';
import 'routing_mindmap_canvas.dart';
import 'routing_outbound_sheets.dart';
import 'routing_sheets.dart';
import 'routing_strings.dart';
import 'routing_tree_models.dart';

const myPlanRoutingExpandedGroupsPrefKey = 'my_plan_routing_expanded_groups_v1';

const kMyPlanRoutingFolderIds = <String>{
  'basic_cn',
  'ai_overseas',
  'google_services',
  'work_dev',
  'social_media',
  'custom_rules',
};

/// Validates a persisted `SharedPreferences` value for expanded routing folders.
/// Returns `null` when the payload is corrupt, not a JSON array of strings, or
/// contains any unknown/invalid folder ID so the caller can reset to `{}` and
/// self-heal storage.
Set<String>? parseValidMyPlanExpandedGroups(Object? raw) {
  if (raw is! String) {
    return null;
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  try {
    final decoded = jsonDecode(trimmed);
    if (decoded is! List) {
      return null;
    }
    final result = <String>{};
    for (final item in decoded) {
      if (item is! String || !kMyPlanRoutingFolderIds.contains(item)) {
        return null;
      }
      result.add(item);
    }
    return Set<String>.unmodifiable(result);
  } catch (_) {
    return null;
  }
}

final myPlanRoutingPreferencesLoaderProvider =
    Provider<Future<SharedPreferences?> Function()>((ref) {
      return () async {
        if (Platform.environment.containsKey('FLUTTER_TEST') &&
            SharedPreferencesStorePlatform.instance
                is MethodChannelSharedPreferencesStore) {
          return null;
        }
        return SharedPreferences.getInstance();
      };
    });

class MyPlanRoutingExpandedGroupsNotifier extends Notifier<Set<String>> {
  bool _hydrated = false;
  bool _hasLocalMutation = false;
  bool _disposed = false;

  @override
  Set<String> build() {
    _hydrated = false;
    _hasLocalMutation = false;
    _disposed = false;
    ref.onDispose(() {
      _disposed = true;
    });
    unawaited(_hydrateFromPrefs());
    return const <String>{};
  }

  Future<void> _hydrateFromPrefs() async {
    if (_hydrated || _hasLocalMutation) {
      return;
    }
    _hydrated = true;
    try {
      final prefs = await ref.read(myPlanRoutingPreferencesLoaderProvider)();
      if (_disposed || _hasLocalMutation || prefs == null) {
        return;
      }
      final raw = prefs.get(myPlanRoutingExpandedGroupsPrefKey);
      if (raw == null) {
        return;
      }
      final parsed = parseValidMyPlanExpandedGroups(raw);
      if (parsed == null) {
        state = const <String>{};
        try {
          await prefs.setString(myPlanRoutingExpandedGroupsPrefKey, '[]');
        } catch (_) {}
        return;
      }
      if (!(_disposed || _hasLocalMutation)) {
        state = parsed;
      }
    } catch (_) {
      if (!_disposed && !_hasLocalMutation) {
        state = const <String>{};
      }
    }
  }

  Future<void> _persistToPrefs(Set<String> next) async {
    try {
      final prefs = await ref.read(myPlanRoutingPreferencesLoaderProvider)();
      if (prefs == null) {
        return;
      }
      final sorted = next.toList()..sort();
      await prefs.setString(
        myPlanRoutingExpandedGroupsPrefKey,
        jsonEncode(sorted),
      );
    } catch (_) {}
  }

  void toggle(String groupId) {
    if (!kMyPlanRoutingFolderIds.contains(groupId)) {
      return;
    }
    _hasLocalMutation = true;
    final next = Set<String>.from(state);
    if (!next.add(groupId)) {
      next.remove(groupId);
    }
    final frozen = Set<String>.unmodifiable(next);
    state = frozen;
    unawaited(_persistToPrefs(frozen));
  }

  void expandAll() {
    _hasLocalMutation = true;
    final frozen = Set<String>.unmodifiable(kMyPlanRoutingFolderIds);
    state = frozen;
    unawaited(_persistToPrefs(frozen));
  }

  void collapseAll() {
    _hasLocalMutation = true;
    const frozen = <String>{};
    state = frozen;
    unawaited(_persistToPrefs(frozen));
  }
}

final myPlanRoutingExpandedGroupsProvider =
    NotifierProvider<MyPlanRoutingExpandedGroupsNotifier, Set<String>>(
      MyPlanRoutingExpandedGroupsNotifier.new,
    );

class MyPlanRoutingTreeSection extends ConsumerStatefulWidget {
  final MyPlanRoutingTree tree;
  final List<MyPlanNodeSummary> nodes;
  final List<MyPlanExternalNode>? externalNodes;
  final bool isAdvancedMode;
  final Future<bool> Function(MyPlanRoutingTree nextTree) onSaveTree;
  final Future<MyPlanExternalNode> Function(MyPlanExternalNodeInput input)?
  onCreateExternalNode;
  final Future<MyPlanExternalNode> Function(
    String id,
    MyPlanExternalNodeInput input,
  )?
  onUpdateExternalNode;
  final Future<void> Function(String id)? onDeleteExternalNode;
  final VoidCallback? onExternalNodesMutated;

  const MyPlanRoutingTreeSection({
    super.key,
    required this.tree,
    required this.nodes,
    this.externalNodes,
    required this.isAdvancedMode,
    required this.onSaveTree,
    this.onCreateExternalNode,
    this.onUpdateExternalNode,
    this.onDeleteExternalNode,
    this.onExternalNodesMutated,
  });

  @override
  ConsumerState<MyPlanRoutingTreeSection> createState() =>
      _MyPlanRoutingTreeSectionState();
}

class _MyPlanRoutingTreeSectionState
    extends ConsumerState<MyPlanRoutingTreeSection> {
  late MyPlanRoutingTree _tree;
  late List<MyPlanExternalNode> _externalNodes;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _syncFromWidget(widget);
  }

  @override
  void didUpdateWidget(covariant MyPlanRoutingTreeSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tree != widget.tree ||
        oldWidget.externalNodes != widget.externalNodes) {
      _syncFromWidget(widget);
    }
  }

  void _syncFromWidget(MyPlanRoutingTreeSection source) {
    final mergedExt = source.externalNodes ?? source.tree.externalNodes;
    _externalNodes = List<MyPlanExternalNode>.from(mergedExt);
    _tree = source.tree.copyWith(externalNodes: _externalNodes);
  }

  List<MyPlanNodeSummary> get _effectiveNodes =>
      resolveEffectiveMyPlanNodes(widget.nodes, _tree);

  bool get _hasExternalCrudCallbacks =>
      widget.onCreateExternalNode != null &&
      widget.onUpdateExternalNode != null &&
      widget.onDeleteExternalNode != null;

  Future<void> _persistTree(MyPlanRoutingTree nextTree) async {
    if (_saving) {
      return;
    }
    final original = widget.tree;
    final withLocalExt = nextTree.copyWith(externalNodes: _externalNodes);
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await widget.onSaveTree(withLocalExt);
    if (!mounted) {
      return;
    }
    if (!ok) {
      final strings = myPlanRoutingStrings(context);
      setState(() {
        _saving = false;
        _error = strings.saveRoutingTreeError;
      });
      return;
    }
    setState(() {
      if (identical(widget.tree, original)) _tree = withLocalExt;
      _saving = false;
    });
  }

  Future<List<MyPlanExternalNode>?> _openExternalNodesSheet() async {
    if (!_hasExternalCrudCallbacks) {
      return null;
    }
    await showFormSheet<void>(
      context: context,
      builder: (_) => MyPlanExternalNodesSheet(
        initialNodes: _externalNodes,
        onCreate: widget.onCreateExternalNode!,
        onUpdate: widget.onUpdateExternalNode!,
        onDelete: widget.onDeleteExternalNode!,
        onNodesChanged: (nextNodes) {
          if (!mounted) {
            return;
          }
          setState(() {
            _externalNodes = nextNodes;
            _tree = _tree.copyWith(externalNodes: nextNodes);
          });
          widget.onExternalNodesMutated?.call();
        },
      ),
    );
    return _externalNodes;
  }

  Future<void> _openOutboundSheet({MyPlanOutboundProfile? existing}) async {
    if (_saving) {
      return;
    }
    final result = await showFormSheet<MyPlanOutboundProfileEditResult>(
      context: context,
      builder: (_) => MyPlanOutboundProfileSheet(
        advanced: widget.isAdvancedMode,
        tree: _tree,
        nodes: _effectiveNodes,
        externalNodes: _externalNodes,
        initialProfile: existing,
        onManageExternalNodes: _hasExternalCrudCallbacks
            ? _openExternalNodesSheet
            : null,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    final nextTree = result.deleted
        ? _tree.withoutOutboundProfile(result.profile.id)
        : _tree.withOutboundProfile(
            result.profile,
            setAsDefault: result.setAsDefault,
          );
    await _persistTree(nextTree);
  }

  Future<void> _openSceneSheet(
    String sceneKey, {
    String? initialAction,
  }) async {
    if (_saving) {
      return;
    }
    final route = _tree.sceneOf(sceneKey);
    final result = await showFormSheet<MyPlanSceneRoute>(
      context: context,
      builder: (_) => MyPlanSceneRouteSheet(
        scopeKey: sceneKey,
        scopeTitle: formatMyPlanSceneLabel(sceneKey),
        initialAction: initialAction ?? route.action,
        initialOutboundId: route.outboundId,
        defaultOutboundId: _tree.effectiveDefaultOutboundId,
        outboundProfiles: _tree.outboundProfiles,
        nodes: _effectiveNodes,
        externalNodes: _externalNodes,
        anthropicGuard: sceneKey == 'AI-Anthropic' ? _tree.anthropicGuard : null,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    await _persistTree(_tree.withScene(sceneKey, result));
  }

  Future<void> _openCustomRuleGroupSheet(MyPlanCustomRuleGroup group) async {
    if (_saving) {
      return;
    }
    final result = await showFormSheet<MyPlanSceneRoute>(
      context: context,
      builder: (_) => MyPlanSceneRouteSheet(
        scopeKey: 'custom_${group.id}',
        scopeTitle: group.name,
        initialAction: group.action,
        initialOutboundId: group.outboundId,
        defaultOutboundId: _tree.effectiveDefaultOutboundId,
        outboundProfiles: _tree.outboundProfiles,
        nodes: _effectiveNodes,
        externalNodes: _externalNodes,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    await _persistTree(
      _tree.withCustomRuleGroup(
        group.copyWith(action: result.action, outboundId: result.outboundId),
      ),
    );
  }

  void _toggleGroup(String groupId) {
    ref.read(myPlanRoutingExpandedGroupsProvider.notifier).toggle(groupId);
  }

  Widget? _buildOutboundTelemetryWidget(
    BuildContext context,
    MyPlanOutboundProfile profile,
    MyPlanRoutingStrings strings,
  ) {
    final cs = context.colorScheme;
    if (profile.isManagedEntry) {
      final entry = _effectiveNodes
          .where((n) => n.nodeId == profile.entryId)
          .firstOrNull;
      if (entry != null && entry.hasTelemetry) {
        return MyPlanNodeTelemetryText(
          node: entry,
          isZh: strings.isZh,
          style: AppTextStyle.caption1
              .of(context)
              .toTabular
              .copyWith(color: cs.onSurfaceVariant),
        );
      }
      return null;
    }
    final ext = _externalNodes
        .where((e) => e.id == profile.entryId)
        .firstOrNull;
    if (ext != null) {
      return Text(
        '${formatMyPlanExternalProtocolLabel(ext.protocol)} / ${ext.endpointSummary}',
        style: AppTextStyle.caption1.of(context).toTabular,
      );
    }
    return null;
  }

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
      final ob = _tree.outboundById(outboundId);
      if (ob != null) {
        return ob.name;
      }
      return outboundId.isNotEmpty
          ? outboundId
          : formatMyPlanSceneActionLabel('custom');
    }
    final def = _tree.defaultOutbound;
    if (def != null) {
      return '${formatMyPlanSceneActionLabel('inherit')} (${def.name})';
    }
    return formatMyPlanSceneActionLabel('inherit');
  }

  Widget _buildToolbar(
    BuildContext context,
    MyPlanRoutingStrings strings, {
    required bool isDesktop,
  }) {
    final colorScheme = context.colorScheme;
    final defaultId = _tree.effectiveDefaultOutboundId;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              strings.routingTreeTitle,
              style: AppTextStyle.title3.of(context),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isDesktop && widget.isAdvancedMode) ...[
                  TonalChip(
                    key: const Key('routing_expand_all'),
                    label: strings.isZh ? '展开全部' : 'Expand All',
                    color: colorScheme.surfaceContainerHighest,
                    foregroundColor: colorScheme.onSurfaceVariant,
                    onPressed: () => ref
                        .read(myPlanRoutingExpandedGroupsProvider.notifier)
                        .expandAll(),
                  ),
                  TonalChip(
                    key: const Key('routing_collapse_all'),
                    label: strings.isZh ? '收起全部' : 'Collapse All',
                    color: colorScheme.surfaceContainerHighest,
                    foregroundColor: colorScheme.onSurfaceVariant,
                    onPressed: () => ref
                        .read(myPlanRoutingExpandedGroupsProvider.notifier)
                        .collapseAll(),
                  ),
                ],
                if (_hasExternalCrudCallbacks)
                  TonalButton(
                    key: const Key('routing_manage_external_button'),
                    size: TonalButtonSize.compact,
                    glyph: AppGlyphs.sliders,
                    label: strings.manageExternalNodesButton,
                    onPressed: _saving ? null : _openExternalNodesSheet,
                  ),
                TonalButton(
                  key: const Key('routing_add_outbound_button'),
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.addCircle,
                  label: strings.addOutboundProfileButton,
                  onPressed: _saving ? null : () => _openOutboundSheet(),
                ),
              ],
            ),
          ],
        ),
        if (_tree.outboundProfiles.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                strings.defaultOutboundTitle,
                style: AppTextStyle.caption1
                    .of(context, emphasized: true)
                    .copyWith(color: colorScheme.onSurfaceVariant),
              ),
              for (final ob in _tree.outboundProfiles)
                TonalChip(
                  key: Key('routing_default_chip_${ob.id}'),
                  label: ob.name,
                  color: ob.id == defaultId
                      ? colorScheme.primaryContainer
                      : colorScheme.surfaceContainerHighest,
                  foregroundColor: ob.id == defaultId
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                  onPressed: _saving || ob.id == defaultId
                      ? null
                      : () => _persistTree(_tree.withDefaultOutbound(ob.id)),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildNarrowLayout(
    BuildContext context,
    MyPlanRoutingStrings strings,
    Set<String> expandedGroups,
  ) {
    final colorScheme = context.colorScheme;
    final defaultId = _tree.effectiveDefaultOutboundId;

    return Column(
      key: const Key('routing_mindmap_narrow'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        generateSection(
          title: strings.nodeConfigsSectionTitle,
          items: [
            if (_tree.outboundProfiles.isEmpty)
              DecorationListItem(
                key: const Key('narrow_no_outbounds'),
                title: Text(
                  strings.noOutboundProfilesHint,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: colorScheme.onSurfaceVariant),
                ),
              )
            else
              for (final ob in _tree.outboundProfiles)
                ListItem(
                  key: Key('narrow_outbound_${ob.id}'),
                  title: Row(
                    spacing: 8,
                    children: [
                      Flexible(
                        child: Text(
                          ob.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (ob.id == defaultId)
                        Text(
                          strings.isZh ? '默认' : 'Default',
                          style: AppTextStyle.caption2
                              .of(context, emphasized: true)
                              .copyWith(color: colorScheme.primary),
                        ),
                    ],
                  ),
                  subtitle: () {
                    final chain = describeMyPlanOutboundChainSummary(
                      ob,
                      nodes: _effectiveNodes,
                      externalNodes: _externalNodes,
                      strings: strings,
                      nodeOptions: _tree.nodeOptions,
                    );
                    final telemetryWidget = _buildOutboundTelemetryWidget(
                      context,
                      ob,
                      strings,
                    );
                    if (telemetryWidget == null) {
                      return Text(
                        chain,
                        style: AppTextStyle.caption1.of(context).toTabular,
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          chain,
                          style: AppTextStyle.caption1.of(context).toTabular,
                        ),
                        telemetryWidget,
                      ],
                    );
                  }(),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (ob.id != defaultId)
                        IconButton(
                          key: Key('narrow_set_default_${ob.id}'),
                          tooltip: strings.setAsDefaultOutboundTitle,
                          icon: GlyphIcon(
                            AppGlyphs.checkCircle,
                            size: 18,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          onPressed: _saving
                              ? null
                              : () => _persistTree(
                                  _tree.withDefaultOutbound(ob.id),
                                ),
                        ),
                      const GlyphIcon(AppGlyphs.chevronForward, size: 18),
                    ],
                  ),
                  onTap: _saving ? null : () => _openOutboundSheet(existing: ob),
                ),
          ],
        ),
        const SizedBox(height: 16),
        if (!widget.isAdvancedMode)
          _buildNarrowBasicRules(context, strings)
        else
          _buildNarrowAdvancedRules(context, strings, expandedGroups),
      ],
    );
  }

  Widget _buildNarrowBasicRules(
    BuildContext context,
    MyPlanRoutingStrings strings,
  ) {
    final colorScheme = context.colorScheme;

    return generateSection(
      title: strings.basicOverviewLabel,
      items: [
        for (final sceneKey in const ['AdBlock', 'YouTube', 'Media', 'CDN']) ...[
          DecorationListItem(
            key: Key('narrow_basic_scene_$sceneKey'),
            onPressed: _saving ? null : () => _openSceneSheet(sceneKey),
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(
                      child: Text(
                        formatMyPlanSceneLabel(sceneKey),
                        style: AppTextStyle.subheadline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                    ),
                    Text(
                      _boundLabelForRoute(
                        action: _tree.sceneOf(sceneKey).action,
                        outboundId: _tree.sceneOf(sceneKey).outboundId,
                        strings: strings,
                      ),
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                    const GlyphIcon(AppGlyphs.chevronForward, size: 16),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final action in myPlanRoutingTreeSceneActions)
                      TonalChip(
                        key: Key('narrow_basic_${sceneKey}_$action'),
                        label: formatMyPlanSceneActionLabel(action),
                        color: _tree.sceneOf(sceneKey).action == action
                            ? colorScheme.primaryContainer
                            : colorScheme.surfaceContainerHighest,
                        foregroundColor:
                            _tree.sceneOf(sceneKey).action == action
                            ? colorScheme.onPrimaryContainer
                            : colorScheme.onSurfaceVariant,
                        onPressed: _saving
                            ? null
                            : () {
                                if (action == 'custom') {
                                  _openSceneSheet(
                                    sceneKey,
                                    initialAction: 'custom',
                                  );
                                } else {
                                  _persistTree(
                                    _tree.withScene(
                                      sceneKey,
                                      MyPlanSceneRoute(action: action),
                                    ),
                                  );
                                }
                              },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
        ListItem(
          key: const Key('narrow_admin_managed_summary'),
          title: Text(
            strings.isZh ? '其他 11 项分流策略' : '11 Admin-Managed Policies',
          ),
          subtitle: Text(
            strings.isZh
                ? '已按默认安全基线托管（可在进阶模式独立调整）'
                : 'Managed by baseline policy (unlock Advanced Mode to customize)',
          ),
        ),
      ],
    );
  }

  Widget _buildNarrowAdvancedRules(
    BuildContext context,
    MyPlanRoutingStrings strings,
    Set<String> expandedGroups,
  ) {
    final colorScheme = context.colorScheme;
    final groups = [
      (
        id: 'basic_cn',
        title: strings.advancedGroupBasic,
        scenes: const ['AdBlock', 'CN-Direct'],
      ),
      (
        id: 'ai_overseas',
        title: strings.advancedGroupAi,
        scenes: myPlanNormalAiGroupScenes,
      ),
      (
        id: 'google_services',
        title: strings.advancedGroupGoogle,
        scenes: myPlanNormalGoogleGroupScenes,
      ),
      (
        id: 'work_dev',
        title: strings.advancedGroupWork,
        scenes: myPlanNormalWorkDevGroupScenes,
      ),
      (
        id: 'social_media',
        title: strings.advancedGroupSocial,
        scenes: myPlanNormalSocialMediaGroupScenes,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        for (final group in groups)
          generateSection(
            items: [
              ListItem(
                key: Key('narrow_folder_${group.id}'),
                leading: GlyphIcon(
                  expandedGroups.contains(group.id)
                      ? AppGlyphs.chevronDown
                      : AppGlyphs.chevronForward,
                  size: 18,
                ),
                title: Text(group.title),
                subtitle: group.id == 'google_services'
                    ? Text(
                        strings.isZh
                            ? 'Gemini 归入 AI 策略'
                            : 'Gemini in AI Policies',
                      )
                    : null,
                trailing: Text(
                  '${group.scenes.length}',
                  style: AppTextStyle.caption1.of(context).toTabular,
                ),
                onTap: () => _toggleGroup(group.id),
              ),
              if (expandedGroups.contains(group.id))
                for (final sceneKey in group.scenes)
                  _buildNarrowSceneRow(
                    context,
                    sceneKey: sceneKey,
                    strings: strings,
                    colorScheme: colorScheme,
                  ),
            ],
          ),
        if (_tree.customRuleGroups.isNotEmpty)
          generateSection(
            items: [
              ListItem(
                key: const Key('narrow_folder_custom_rules'),
                leading: GlyphIcon(
                  expandedGroups.contains('custom_rules')
                      ? AppGlyphs.chevronDown
                      : AppGlyphs.chevronForward,
                  size: 18,
                ),
                title: Text(strings.advancedGroupCustomRules),
                trailing: Text(
                  '${_tree.customRuleGroups.length}',
                  style: AppTextStyle.caption1.of(context).toTabular,
                ),
                onTap: () => _toggleGroup('custom_rules'),
              ),
              if (expandedGroups.contains('custom_rules'))
                for (final ruleGroup in _tree.customRuleGroups)
                  ListItem(
                    key: Key('narrow_custom_rule_${ruleGroup.id}'),
                    title: Text(ruleGroup.name),
                    subtitle: Text(
                      '${formatMyPlanCustomRuleFormatLabel(ruleGroup.format)} / ${_boundLabelForRoute(action: ruleGroup.action, outboundId: ruleGroup.outboundId, strings: strings)}',
                    ),
                    trailing: const GlyphIcon(
                      AppGlyphs.chevronForward,
                      size: 18,
                    ),
                    onTap: _saving
                        ? null
                        : () => _openCustomRuleGroupSheet(ruleGroup),
                  ),
            ],
          ),
      ],
    );
  }

  Widget _buildNarrowSceneRow(
    BuildContext context, {
    required String sceneKey,
    required MyPlanRoutingStrings strings,
    required ColorScheme colorScheme,
  }) {
    final route = _tree.sceneOf(sceneKey);
    final guard = _tree.anthropicGuard;
    final isAnthropicBlocked =
        sceneKey == 'AI-Anthropic' && guard.autoBlocked;
    final isAnthropicSafeFailClosed =
        sceneKey == 'AI-Anthropic' &&
        !guard.autoBlocked &&
        route.action == 'custom' &&
        !(_tree.outboundById(route.outboundId)?.egressFallbackEnabled ?? false);

    final subtitleText = isAnthropicBlocked && guard.reason.isNotEmpty
        ? guard.reason
        : _boundLabelForRoute(
            action: route.action,
            outboundId: route.outboundId,
            strings: strings,
          );

    return DecorationListItem(
      key: Key('narrow_scene_$sceneKey'),
      invalid: isAnthropicBlocked,
      title: Row(
        spacing: 8,
        children: [
          Flexible(
            child: Text(
              formatMyPlanSceneLabel(sceneKey),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: isAnthropicBlocked
                  ? TextStyle(color: colorScheme.onErrorContainer)
                  : null,
            ),
          ),
          if (isAnthropicBlocked)
            MyPlanFailClosedBadge(
              key: const Key('narrow_anthropic_auto_blocked_badge'),
              label: strings.anthropicAutoBlockedBadge,
            )
          else if (isAnthropicSafeFailClosed)
            MyPlanFailClosedBadge(
              key: const Key('narrow_anthropic_fail_closed_badge'),
              label: strings.failClosedBadge,
            ),
        ],
      ),
      subtitle: Text(
        subtitleText,
        style: isAnthropicBlocked
            ? TextStyle(color: colorScheme.onErrorContainer)
            : null,
      ),
      trailing: GlyphIcon(
        AppGlyphs.chevronForward,
        size: 18,
        color: isAnthropicBlocked ? colorScheme.onErrorContainer : null,
      ),
      onPressed: _saving ? null : () => _openSceneSheet(sceneKey),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final expandedGroups = ref.watch(myPlanRoutingExpandedGroupsProvider);

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDesktop = constraints.maxWidth >= 720;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 14,
          children: [
            _buildToolbar(context, strings, isDesktop: isDesktop),
            ErrorBanner(message: _error),
            if (_tree.anthropicGuard.autoBlocked && !widget.isAdvancedMode)
              MyPlanAnthropicBlockedCallout(
                key: const Key('routing_basic_anthropic_blocked_callout'),
                guard: _tree.anthropicGuard,
                strings: strings,
              ),
            if (isDesktop)
              MyPlanRoutingMindmapCanvas(
                key: const Key('routing_mindmap_canvas'),
                tree: _tree,
                nodes: _effectiveNodes,
                isAdvancedMode: widget.isAdvancedMode,
                expandedGroups: expandedGroups,
                onToggleGroup: _toggleGroup,
                onTapScene: _openSceneSheet,
                onTapCustomRuleGroup: _openCustomRuleGroupSheet,
                onTapEditOutbound: (ob) => _openOutboundSheet(existing: ob),
                onSetDefaultOutbound: (outboundId) =>
                    _persistTree(_tree.withDefaultOutbound(outboundId)),
                onTapAddOutbound: () => _openOutboundSheet(),
              )
            else
              _buildNarrowLayout(context, strings, expandedGroups),
          ],
        );
      },
    );
  }
}
