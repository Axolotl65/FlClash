import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';

import 'models.dart';
import 'routing_outbound_sheets.dart';
import 'routing_strings.dart';
import 'routing_tree_models.dart';

String generateMyPlanCustomRuleGroupId(List<MyPlanCustomRuleGroup> existing) {
  final used = {for (final item in existing) item.id};
  var index = 1;
  while (true) {
    final candidate = 'custom-rule-$index';
    if (!used.contains(candidate)) {
      return candidate;
    }
    index++;
  }
}

class MyPlanCloudRuleGroupEditResult {
  final MyPlanCustomRuleGroup group;
  final bool deleted;

  const MyPlanCloudRuleGroupEditResult({
    required this.group,
    this.deleted = false,
  });
}

class MyPlanCloudRuleSetsSection extends StatefulWidget {
  final MyPlanRoutingTree tree;
  final List<MyPlanNodeSummary> nodes;
  final Future<bool> Function(MyPlanRoutingTree nextTree) onSaveTree;

  const MyPlanCloudRuleSetsSection({
    super.key,
    required this.tree,
    required this.nodes,
    required this.onSaveTree,
  });

  @override
  State<MyPlanCloudRuleSetsSection> createState() =>
      _MyPlanCloudRuleSetsSectionState();
}

class _MyPlanCloudRuleSetsSectionState
    extends State<MyPlanCloudRuleSetsSection> {
  bool _saving = false;
  String? _error;

  String _boundLabel(
    MyPlanCustomRuleGroup group,
    MyPlanRoutingStrings strings,
  ) {
    if (group.action == 'direct') {
      return formatMyPlanSceneActionLabel('direct');
    }
    if (group.action == 'reject') {
      return formatMyPlanSceneActionLabel('reject');
    }
    if (group.action == 'custom') {
      final ob = widget.tree.outboundById(group.outboundId);
      if (ob != null) {
        return ob.name;
      }
      return group.outboundId.isNotEmpty
          ? group.outboundId
          : formatMyPlanSceneActionLabel('custom');
    }
    final def = widget.tree.defaultOutbound;
    if (def != null) {
      return '${formatMyPlanSceneActionLabel('inherit')} (${def.name})';
    }
    return formatMyPlanSceneActionLabel('inherit');
  }

  Future<void> _saveNextTree(MyPlanRoutingTree nextTree) async {
    if (_saving) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final ok = await widget.onSaveTree(nextTree);
    if (!mounted) {
      return;
    }
    final strings = myPlanRoutingStrings(context);
    setState(() {
      _saving = false;
      if (!ok) {
        _error = strings.saveRoutingTreeError;
      }
    });
  }

  Future<void> _openEditor({MyPlanCustomRuleGroup? existing}) async {
    if (_saving) {
      return;
    }
    final result = await showFormSheet<MyPlanCloudRuleGroupEditResult>(
      context: context,
      builder: (_) => MyPlanCloudRuleGroupSheet(
        tree: widget.tree,
        nodes: widget.nodes,
        existing: existing,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    final nextTree = result.deleted
        ? widget.tree.withoutCustomRuleGroup(result.group.id)
        : widget.tree.withCustomRuleGroup(result.group);
    await _saveNextTree(nextTree);
  }

  Future<void> _deleteGroup(MyPlanCustomRuleGroup group) async {
    await _saveNextTree(widget.tree.withoutCustomRuleGroup(group.id));
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final groups = widget.tree.customRuleGroups;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(message: _error),
        generateSection(
          title: strings.cloudRuleSetsSectionTitle,
          items: [
            if (groups.isEmpty)
              DecorationListItem(
                key: const Key('cloud_rule_empty'),
                title: Text(strings.cloudRuleSetsEmptyTitle),
                subtitle: Text(strings.cloudRuleSetsEmptySubtitle),
              )
            else
              for (final group in groups)
                DecorationListItem(
                  key: Key('cloud_rule_item_${group.id}'),
                  onPressed: _saving
                      ? null
                      : () => _openEditor(existing: group),
                  title: Text(
                    group.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${formatMyPlanCustomRuleFormatLabel(group.format)} / ${formatMyPlanCustomRuleBehaviorLabel(group.behavior, isZh: strings.isZh)} / ${_boundLabel(group, strings)}\n${group.url}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption1.of(context).toTabular,
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        key: Key('cloud_rule_edit_${group.id}'),
                        tooltip: strings.editCloudRuleSetTitle,
                        icon: const GlyphIcon(AppGlyphs.edit, size: 18),
                        onPressed: _saving
                            ? null
                            : () => _openEditor(existing: group),
                      ),
                      IconButton(
                        key: Key('cloud_rule_delete_${group.id}'),
                        tooltip: strings.deleteCloudRuleSetButton,
                        icon: const GlyphIcon(AppGlyphs.delete, size: 18),
                        onPressed: _saving ? null : () => _deleteGroup(group),
                      ),
                    ],
                  ),
                ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: TonalButton(
            key: const Key('cloud_rule_add_button'),
            glyph: AppGlyphs.addCircle,
            label: strings.addCloudRuleSetButton,
            onPressed: _saving ? null : () => _openEditor(),
          ),
        ),
      ],
    );
  }
}

class MyPlanCloudRuleGroupSheet extends StatefulWidget {
  final MyPlanRoutingTree tree;
  final List<MyPlanNodeSummary> nodes;
  final MyPlanCustomRuleGroup? existing;

  const MyPlanCloudRuleGroupSheet({
    super.key,
    required this.tree,
    required this.nodes,
    this.existing,
  });

  @override
  State<MyPlanCloudRuleGroupSheet> createState() =>
      _MyPlanCloudRuleGroupSheetState();
}

class _MyPlanCloudRuleGroupSheetState extends State<MyPlanCloudRuleGroupSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _idController;
  late final TextEditingController _urlController;
  late String _format;
  late String _behavior;
  late String _parentGroup;
  late String _action;
  late String _outboundId;
  bool _formatManuallyPicked = false;
  String? _error;

  bool get _isEditing => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _idController = TextEditingController(text: existing?.id ?? '');
    _urlController = TextEditingController(text: existing?.url ?? '');
    _format = myPlanCustomRuleFormats.contains(existing?.format)
        ? existing!.format
        : 'srs';
    _behavior = myPlanCustomRuleBehaviors.contains(existing?.behavior)
        ? existing!.behavior
        : 'domain';
    _parentGroup = myPlanCustomRuleParentGroups.contains(existing?.parentGroup)
        ? existing!.parentGroup
        : '';
    _action = MyPlanSceneRoute.normalizeAction(existing?.action ?? 'inherit');
    _outboundId = existing?.outboundId ?? '';
    if (_action == 'custom' &&
        !widget.tree.outboundProfiles.any((ob) => ob.id == _outboundId)) {
      _outboundId = widget.tree.outboundProfiles.isNotEmpty
          ? widget.tree.outboundProfiles.first.id
          : '';
    }
    _formatManuallyPicked = existing != null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _idController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _handleSave() {
    final strings = myPlanRoutingStrings(context);
    final name = _nameController.text.trim();
    if (!isSafeMyPlanCustomRuleGroupName(name)) {
      setState(() {
        _error = strings.isZh
            ? '请输入合法的规则集名称（1-64 字符，勿含逗号、引号或换行）'
            : 'Enter a valid rule set name';
      });
      return;
    }
    if (isReservedMyPlanCustomRuleGroupName(name)) {
      setState(() {
        _error = strings.isZh
            ? '规则集名称不能与系统保留策略组重名'
            : 'Rule set name conflicts with a reserved group name';
      });
      return;
    }

    var id = widget.existing?.id ?? _idController.text.trim();
    if (id.isEmpty) {
      id = generateMyPlanCustomRuleGroupId(widget.tree.customRuleGroups);
    }
    if (!isValidMyPlanResourceId(id)) {
      setState(() {
        _error = strings.isZh
            ? '规则 ID 须以字母或数字开头，仅可包含字母、数字、- 和 _'
            : 'Invalid Rule Group ID format';
      });
      return;
    }

    for (final item in widget.tree.customRuleGroups) {
      if (item.id == id && widget.existing?.id != item.id) {
        setState(() {
          _error = strings.isZh ? '规则 ID 已存在' : 'Rule Group ID already exists';
        });
        return;
      }
      if (item.name.toLowerCase() == name.toLowerCase() &&
          item.id != id) {
        setState(() {
          _error = strings.isZh ? '规则集名称已存在' : 'Rule set name already exists';
        });
        return;
      }
    }

    final url = _urlController.text.trim();
    if (!isValidMyPlanCustomRuleGroupUrl(url)) {
      setState(() {
        _error = strings.isZh
            ? '请输入合法的 HTTPS 规则集链接'
            : 'Enter a valid HTTPS rule set URL';
      });
      return;
    }

    var outboundId = _outboundId;
    if (_action == 'custom') {
      if (outboundId.isEmpty && widget.tree.outboundProfiles.isNotEmpty) {
        outboundId = widget.tree.outboundProfiles.first.id;
      }
      if (outboundId.isEmpty) {
        setState(() => _error = strings.noOutboundProfilesHint);
        return;
      }
    } else {
      outboundId = '';
    }

    final saved = MyPlanCustomRuleGroup(
      id: id,
      name: name,
      parentGroup: _parentGroup,
      format: _format,
      behavior: _behavior,
      url: url,
      sourcePreset: widget.existing?.sourcePreset ?? '',
      action: _action,
      outboundId: outboundId,
    );
    Navigator.of(context).pop(MyPlanCloudRuleGroupEditResult(group: saved));
  }

  void _handleDelete() {
    final existing = widget.existing;
    if (existing == null) {
      return;
    }
    Navigator.of(
      context,
    ).pop(MyPlanCloudRuleGroupEditResult(group: existing, deleted: true));
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final colorScheme = context.colorScheme;
    final effectiveNodes = resolveEffectiveMyPlanNodes(
      widget.nodes,
      widget.tree,
    );

    return FormPage(
      title: _isEditing
          ? strings.editCloudRuleSetTitle
          : strings.addCloudRuleSetButton,
      error: _error,
      onSave: _handleSave,
      children: [
        generateSection(
          items: [
            FormRow(
              title: strings.cloudRuleSetNameTitle,
              trailing: FormRowTextField(
                key: const Key('cloud_rule_sheet_name_input'),
                controller: _nameController,
                hintText: strings.cloudRuleSetNameHint,
              ),
            ),
            if (!_isEditing)
              FormRow(
                title: strings.cloudRuleSetIdTitle,
                trailing: FormRowTextField(
                  key: const Key('cloud_rule_sheet_id_input'),
                  controller: _idController,
                  hintText: strings.cloudRuleSetIdHint,
                ),
              ),
            FormRow(
              title: strings.cloudRuleSetUrlTitle,
              trailing: FormRowTextField(
                key: const Key('cloud_rule_sheet_url_input'),
                controller: _urlController,
                hintText: strings.cloudRuleSetUrlHint,
                keyboardType: TextInputType.url,
                onChanged: (value) {
                  if (!_formatManuallyPicked) {
                    setState(() {
                      _format = inferMyPlanCustomRuleFormat(value);
                    });
                  }
                },
              ),
            ),
            ListItem<String>.options(
              key: const Key('cloud_rule_sheet_format_option'),
              title: Text(strings.cloudRuleSetFormatTitle),
              value: _format,
              options: myPlanCustomRuleFormats,
              textBuilder: formatMyPlanCustomRuleFormatLabel,
              onChanged: (val) => setState(() {
                _format = val;
                _formatManuallyPicked = true;
              }),
            ),
            ListItem<String>.options(
              key: const Key('cloud_rule_sheet_behavior_option'),
              title: Text(strings.cloudRuleSetBehaviorTitle),
              value: _behavior,
              options: myPlanCustomRuleBehaviors,
              textBuilder: (val) =>
                  formatMyPlanCustomRuleBehaviorLabel(val, isZh: strings.isZh),
              onChanged: (val) => setState(() => _behavior = val),
            ),
            ListItem<String>.options(
              key: const Key('cloud_rule_sheet_parent_group_option'),
              title: Text(strings.cloudRuleSetParentGroupTitle),
              value: _parentGroup,
              options: myPlanCustomRuleParentGroups,
              textBuilder: (val) =>
                  formatMyPlanParentGroupOptionLabel(val, isZh: strings.isZh),
              onChanged: (val) => setState(() => _parentGroup = val),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          title: strings.actionSectionTitle,
          items: [
            for (final action in myPlanRoutingTreeSceneActions)
              ListItem(
                key: Key('cloud_rule_sheet_action_$action'),
                title: Text(formatMyPlanSceneActionLabel(action)),
                trailing: _action == action
                    ? GlyphIcon(
                        AppGlyphs.checkCircle,
                        color: colorScheme.primary,
                      )
                    : null,
                onTap: () {
                  setState(() {
                    _action = action;
                    _error = null;
                    if (action == 'custom' &&
                        _outboundId.isEmpty &&
                        widget.tree.outboundProfiles.isNotEmpty) {
                      _outboundId = widget.tree.outboundProfiles.first.id;
                    }
                  });
                },
              ),
          ],
        ),
        if (_action == 'custom') ...[
          const SizedBox(height: 16),
          generateSection(
            title: strings.selectOutboundProfileTitle,
            items: [
              if (widget.tree.outboundProfiles.isEmpty)
                DecorationListItem(
                  title: Text(
                    strings.noOutboundProfilesHint,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              else
                for (final ob in widget.tree.outboundProfiles)
                  ListItem(
                    key: Key('cloud_rule_sheet_outbound_${ob.id}'),
                    title: Text(ob.name),
                    subtitle: Text(
                      describeMyPlanOutboundChainSummary(
                        ob,
                        nodes: effectiveNodes,
                        externalNodes: widget.tree.externalNodes,
                        strings: strings,
                        nodeOptions: widget.tree.nodeOptions,
                      ),
                    ),
                    trailing: _outboundId == ob.id
                        ? GlyphIcon(
                            AppGlyphs.checkCircle,
                            color: colorScheme.primary,
                          )
                        : null,
                    onTap: () => setState(() {
                      _outboundId = ob.id;
                      _error = null;
                    }),
                  ),
            ],
          ),
        ],
        if (_isEditing) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: TonalButton(
              key: const Key('cloud_rule_sheet_delete_button'),
              glyph: AppGlyphs.delete,
              label: strings.deleteCloudRuleSetButton,
              onPressed: _handleDelete,
            ),
          ),
        ],
        Builder(
          builder: (bodyContext) =>
              SizedBox(height: bodyContext.bottomInset),
        ),
      ],
    );
  }
}
