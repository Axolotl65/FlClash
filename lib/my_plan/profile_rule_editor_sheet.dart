import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'models.dart';
import 'process_picker.dart';
import 'profile_models.dart';
import 'profile_strings.dart';

class MyPlanRuleEditorSheet extends ConsumerStatefulWidget {
  final MyPlanRoutingProfileRule? initialRule;
  final List<MyPlanNodeSummary> nodes;
  final bool? isAndroidOverride;
  final bool? isDesktopOverride;

  const MyPlanRuleEditorSheet({
    super.key,
    this.initialRule,
    this.nodes = const [],
    this.isAndroidOverride,
    this.isDesktopOverride,
  });

  @override
  ConsumerState<MyPlanRuleEditorSheet> createState() =>
      _MyPlanRuleEditorSheetState();
}

class _MyPlanRuleEditorSheetState extends ConsumerState<MyPlanRuleEditorSheet> {
  late String _type;
  late String _action;
  late bool _enabled;
  late final TextEditingController _valueController;
  late final TextEditingController _commentController;
  String? _inlineError;
  var _hasEditedValue = false;

  bool get _isAndroid => widget.isAndroidOverride ?? system.isAndroid;

  bool get _isDesktop =>
      widget.isDesktopOverride ?? (!_isAndroid && system.isDesktop);

  @override
  void initState() {
    super.initState();
    final initial = widget.initialRule;
    _type = initial?.type ?? 'DOMAIN-SUFFIX';
    _action = initial?.action ?? 'PROXY';
    _enabled = initial?.enabled ?? true;
    _valueController = TextEditingController(text: initial?.value ?? '');
    _commentController = TextEditingController(text: initial?.comment ?? '');
    if (initial != null) {
      _inlineError = validateMyPlanProfileRuleValue(_type, initial.value);
    }
  }

  @override
  void dispose() {
    _valueController.dispose();
    _commentController.dispose();
    super.dispose();
  }

  void _onTypeSelected(String nextType) {
    setState(() {
      _type = nextType;
      if (_hasEditedValue || _valueController.text.isNotEmpty) {
        _inlineError = validateMyPlanProfileRuleValue(
          _type,
          _valueController.text,
        );
      } else {
        _inlineError = null;
      }
    });
  }

  void _onValueChanged(String value) {
    setState(() {
      _hasEditedValue = true;
      _inlineError = validateMyPlanProfileRuleValue(_type, value);
    });
  }

  Future<void> _pickRunningProcess() async {
    final picked = await showSheet<String>(
      context: context,
      builder: (_) => MyPlanProcessPickerSheet(
        initialQuery: _inlineError == null
            ? _valueController.text.trim()
            : null,
      ),
    );
    if (picked != null && picked.trim().isNotEmpty && mounted) {
      _valueController.text = picked.trim();
      _onValueChanged(_valueController.text);
    }
  }

  Future<void> _pickInstalledAndroidApp() async {
    final picked = await showSheet<String>(
      context: context,
      builder: (_) => const _MyPlanInstalledAppPickerSheet(),
    );
    if (picked != null && picked.trim().isNotEmpty && mounted) {
      _valueController.text = picked.trim();
      _onValueChanged(_valueController.text);
    }
  }

  void _handleSave() {
    final valueError = validateMyPlanProfileRuleValue(
      _type,
      _valueController.text,
    );
    if (valueError != null) {
      setState(() {
        _hasEditedValue = true;
        _inlineError = valueError;
      });
      return;
    }
    final actionError = validateMyPlanProfileAction(_action);
    if (actionError != null) {
      setState(() => _inlineError = actionError);
      return;
    }
    final rawComment = _commentController.text;
    if (rawComment.contains('\n') || rawComment.contains('\r')) {
      setState(() => _inlineError = '备注不能包含换行符');
      return;
    }

    final rule = MyPlanRoutingProfileRule(
      id:
          widget.initialRule?.id ??
          'rule_${DateTime.now().microsecondsSinceEpoch}',
      type: _type,
      value: normalizeMyPlanProfileRuleValue(_type, _valueController.text),
      action: _action.trim(),
      enabled: _enabled,
      comment: rawComment.trim(),
    );
    Navigator.of(context).pop(rule);
  }

  String _nodeNameOf(String nodeId) {
    for (final node in widget.nodes) {
      if (node.nodeId == nodeId) {
        return node.countryEmoji.isEmpty
            ? node.name
            : '${node.countryEmoji} ${node.name}';
      }
    }
    return nodeId;
  }

  static const _basicActions = {'DIRECT', 'PROXY', 'REJECT'};

  @override
  Widget build(BuildContext context) {
    final strings = myPlanProfileStrings(context);
    final isEditing = widget.initialRule != null;
    final initialType = widget.initialRule?.type;
    final availableTypes = <String>[
      for (final type in myPlanProfileRuleTypes)
        if ((type != 'ANDROID-PACKAGE' ||
                _isAndroid ||
                initialType == 'ANDROID-PACKAGE') &&
            (type != 'PROCESS-NAME' ||
                (_isDesktop && !_isAndroid) ||
                initialType == 'PROCESS-NAME'))
          type,
    ];
    if (!availableTypes.contains(_type)) {
      availableTypes.add(_type);
    }
    final isBasicAction = _basicActions.contains(_action);
    final knownEquivalent = <String>{
      '',
      'AI-Anthropic',
      'AI-OpenAI',
      'AI-Gemini',
      'AI-Others',
      for (final node in widget.nodes) 'node:${node.nodeId}',
    };
    final equivalentOptions = <String>[
      ...knownEquivalent,
      if (!isBasicAction && !knownEquivalent.contains(_action)) _action,
    ];

    String equivalentLabel(String value) {
      if (value.isEmpty) {
        return strings.noSpecificNode;
      }
      return strings.actionLabel(value, _nodeNameOf);
    }

    return FormPage(
      title: isEditing ? strings.editRuleTitle : strings.addRuleTitle,
      onSave: _handleSave,
      error: _inlineError,
      children: [
        generateSection(
          title: strings.ruleTypeSectionTitle,
          items: [
            ListItem<String>.options(
              key: const ValueKey('my_plan_rule_type_select'),
              title: Text(strings.isZh ? '匹配类型' : 'Rule Type'),
              options: availableTypes,
              value: _type,
              textBuilder: strings.ruleTypeChipLabel,
              onChanged: _onTypeSelected,
            ),
            FormRow(
              title: strings.ruleValueSectionTitle,
              invalid: _inlineError != null,
              trailing: FormRowTextField(
                key: const ValueKey('my_plan_rule_value_input'),
                controller: _valueController,
                hintText: strings.ruleValueHint(_type),
                autocorrect: false,
                textInputAction: TextInputAction.done,
                onChanged: _onValueChanged,
                onFieldSubmitted: (_) => _handleSave(),
              ),
            ),
            if (_type == 'PROCESS-NAME' && _isDesktop && !_isAndroid)
              ListItem(
                key: const ValueKey('my_plan_pick_process_btn'),
                leading: const GlyphIcon(AppGlyphs.search),
                title: Text(strings.pickRunningProcessButton),
                trailing: const GlyphIcon(AppGlyphs.chevronForward),
                onTap: () => unawaited(_pickRunningProcess()),
              ),
            if (_type == 'ANDROID-PACKAGE' && _isAndroid)
              ListItem(
                key: const ValueKey('my_plan_pick_android_app_btn'),
                leading: const GlyphIcon(AppGlyphs.appsList),
                title: Text(strings.pickInstalledAppButton),
                trailing: const GlyphIcon(AppGlyphs.chevronForward),
                onTap: () => unawaited(_pickInstalledAndroidApp()),
              ),
          ],
        ),
        ListHeader(title: strings.ruleActionSectionTitle),
        SegmentedControl<String>(
          key: const ValueKey('my_plan_rule_action_segment'),
          segments: [
            ('DIRECT', strings.actionLabel('DIRECT', _nodeNameOf)),
            ('PROXY', strings.actionLabel('PROXY', _nodeNameOf)),
            ('REJECT', strings.actionLabel('REJECT', _nodeNameOf)),
          ],
          value: isBasicAction ? _action : '',
          onChanged: (value) => setState(() => _action = value),
        ),
        const SizedBox(height: 10),
        generateSection(
          items: [
            ListItem<String>.options(
              key: const ValueKey('my_plan_rule_proxy_equiv'),
              title: Text(strings.ruleNodeSectionTitle),
              options: equivalentOptions,
              value: isBasicAction ? '' : _action,
              textBuilder: equivalentLabel,
              onChanged: (value) {
                setState(() {
                  if (value.isEmpty) {
                    if (!isBasicAction) {
                      _action = 'PROXY';
                    }
                  } else {
                    _action = value;
                  }
                });
              },
            ),
          ],
        ),
        generateSection(
          title: strings.ruleMetaSectionTitle,
          items: [
            FormRow(
              title: strings.isZh ? '启用此规则' : 'Enable Rule',
              onPressed: () => setState(() => _enabled = !_enabled),
              trailing: Switch(
                value: _enabled,
                onChanged: (value) => setState(() => _enabled = value),
              ),
            ),
            FormRow(
              title: strings.isZh ? '备注' : 'Comment',
              trailing: FormRowTextField(
                key: const ValueKey('my_plan_rule_comment_input'),
                controller: _commentController,
                hintText: strings.commentHint,
              ),
            ),
          ],
        ),
        Builder(
          builder: (bodyContext) => SizedBox(
            height: math.max(0.0, bodyContext.bottomInset - 12),
          ),
        ),
      ],
    );
  }
}

class _MyPlanInstalledAppPickerSheet extends ConsumerStatefulWidget {
  const _MyPlanInstalledAppPickerSheet();

  @override
  ConsumerState<_MyPlanInstalledAppPickerSheet> createState() =>
      _MyPlanInstalledAppPickerSheetState();
}

class _MyPlanInstalledAppPickerSheetState
    extends ConsumerState<_MyPlanInstalledAppPickerSheet> {
  final _searchController = TextEditingController();
  String _query = '';
  var _loading = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(packagesProvider).isEmpty) {
      unawaited(_loadPackages());
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadPackages() async {
    setState(() => _loading = true);
    try {
      await ref.read(systemActionProvider.notifier).getPackages();
    } catch (_) {
      // 仅本地无权限或非 Android 时保持空列表
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanProfileStrings(context);
    final packages = ref.watch(packagesProvider);
    final lower = _query.trim().toLowerCase();
    final filtered = [
      for (final pkg in packages)
        if (lower.isEmpty ||
            pkg.label.toLowerCase().contains(lower) ||
            pkg.packageName.toLowerCase().contains(lower))
          pkg,
    ]..sort((a, b) => a.label.compareTo(b.label));

    return Scaffold(
      isLoading: _loading,
      title: strings.pickInstalledAppTitle,
      body: Builder(
        builder: (bodyContext) {
          return Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  bodyContext.contentTopPadding,
                  16,
                  8,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: TextField(
                    controller: _searchController,
                    autocorrect: false,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      prefixIcon: const Padding(
                        padding: EdgeInsets.all(12),
                        child: GlyphIcon(AppGlyphs.search, size: 18),
                      ),
                      hintText: strings.isZh
                          ? '搜索应用名或包名'
                          : 'Filter app name or package',
                      filled: true,
                      fillColor: bodyContext.colorScheme.surfaceContainerHigh,
                      border: const NoInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: filtered.isEmpty
                    ? ListView(
                        padding: const EdgeInsets.all(20),
                        children: [
                          NullStatus(
                            label: strings.isZh
                                ? '暂无可用的已安装应用列表，可在弹窗直接输入包名'
                                : 'No installed apps available; enter package manually.',
                            illustration: NullStatusIllustration.apps,
                          ),
                        ],
                      )
                    : ListView(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          4,
                          16,
                          16 + bodyContext.bottomInset,
                        ),
                        children: [
                          generateSection(
                            items: [
                              for (final Package pkg in filtered)
                                ListItem(
                                  leading: const GlyphIcon(AppGlyphs.appsList),
                                  title: Text(pkg.label),
                                  subtitle: Text(pkg.packageName),
                                  onTap: () => Navigator.of(
                                    context,
                                  ).pop(pkg.packageName),
                                ),
                            ],
                          ),
                        ],
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
