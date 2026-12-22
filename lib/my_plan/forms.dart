import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'l10n.dart';
import 'models.dart';
import 'plan_sections.dart';
import 'port_state.dart';
import 'ports.dart';
import 'state.dart';

class MyPlanNodesSheet extends StatelessWidget {
  final List<MyPlanNodeSummary> nodes;

  const MyPlanNodesSheet({super.key, required this.nodes});

  Widget _buildNodeSubtitle(BuildContext context, MyPlanNodeSummary node) {
    final isZh =
        (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase() ==
        'zh';
    final roleLine = node.statusText.isEmpty
        ? node.role
        : '${node.role} / ${node.statusText}';
    if (!node.hasTelemetry) {
      return TooltipLabel(roleLine);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TooltipLabel(roleLine),
        const SizedBox(height: 2),
        MyPlanNodeTelemetryText(
          node: node,
          isZh: isZh,
          style: AppTextStyle.footnote
              .of(context)
              .toTabular
              .copyWith(color: context.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    return Scaffold(
      title: localizations.nodes,
      body: Builder(
        builder: (bodyContext) {
          if (nodes.isEmpty) {
            return NullStatus(
              label: context.myPlanL10n.planNotConfigured,
              illustration: NullStatusIllustration.proxies,
            );
          }
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              bodyContext.contentTopPadding,
              16,
              16 + bodyContext.bottomInset,
            ),
            children: [
              generateSection(
                items: [
                  for (final node in nodes)
                    DecorationListItem(
                      leading: GlyphIcon(
                        node.isHealthy
                            ? AppGlyphs.checkCircle
                            : AppGlyphs.warning,
                      ),
                      title: TooltipLabel(
                        node.countryEmoji.isEmpty
                            ? node.name
                            : '${node.countryEmoji} ${node.name}',
                      ),
                      subtitle: _buildNodeSubtitle(bodyContext, node),
                      trailing: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (node.billingMultiplierLabel case final label?)
                            Text(
                              label,
                              style: AppTextStyle.caption1
                                  .of(bodyContext)
                                  .toJetBrainsMono
                                  .copyWith(
                                    color: bodyContext
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                            ),
                          Text(
                            node.isHealthy
                                ? bodyContext.myPlanL10n.nodeHealthHealthy
                                : bodyContext.myPlanL10n.nodeHealthUnhealthy,
                            style: AppTextStyle.footnote.of(bodyContext),
                          ),
                        ],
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
}

class MyPlanPortsFormSheet extends ConsumerStatefulWidget {
  const MyPlanPortsFormSheet({super.key});

  @override
  ConsumerState<MyPlanPortsFormSheet> createState() =>
      _MyPlanPortsFormSheetState();
}

class _MyPlanPortsFormSheetState extends ConsumerState<MyPlanPortsFormSheet> {
  late final TextEditingController _globalController;
  late final TextEditingController _ruleController;
  late final TextEditingController _directController;

  @override
  void initState() {
    super.initState();
    final ports = ref.read(myPlanPortSettingsProvider);
    _globalController = TextEditingController(text: '${ports.globalPort}');
    _ruleController = TextEditingController(text: '${ports.rulePort}');
    _directController = TextEditingController(text: '${ports.directPort}');
  }

  @override
  void dispose() {
    _globalController.dispose();
    _ruleController.dispose();
    _directController.dispose();
    super.dispose();
  }

  Map<MyPlanPortKind, String> _labels(MyPlanL10n myPlanL10n) => {
    MyPlanPortKind.global: myPlanL10n.exclusivePortGlobal,
    MyPlanPortKind.rule: myPlanL10n.exclusivePortRule,
    MyPlanPortKind.direct: myPlanL10n.exclusivePortDirect,
  };

  Map<MyPlanPortKind, String> _issues(
    AppLocalizations localizations,
    MyPlanL10n myPlanL10n,
  ) {
    return validateMyPlanPorts(
      inputs: {
        MyPlanPortKind.global: _globalController.text,
        MyPlanPortKind.rule: _ruleController.text,
        MyPlanPortKind.direct: _directController.text,
      },
      labels: _labels(myPlanL10n),
      clashConfig: ref.read(patchClashConfigProvider),
      appLocalizations: localizations,
    );
  }

  void _handleSave() {
    final localizations = context.appLocalizations;
    final myPlanL10n = context.myPlanL10n;
    if (_issues(localizations, myPlanL10n).isNotEmpty) {
      setState(() {});
      return;
    }
    ref
        .read(myPlanPortSettingsProvider.notifier)
        .update(
          (state) => state.copyWith(
            globalPort: int.parse(_globalController.text.trim()),
            rulePort: int.parse(_ruleController.text.trim()),
            directPort: int.parse(_directController.text.trim()),
          ),
        );
    Navigator.of(context).pop();
  }

  Future<void> _handleReset() async {
    final localizations = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      message: TextSpan(text: localizations.resetTip),
      destructive: true,
      confirmText: localizations.reset,
    );
    if (confirmed != true) {
      return;
    }
    ref
        .read(myPlanPortSettingsProvider.notifier)
        .update(
          (state) => MyPlanPortSettings(localRouting: state.localRouting),
        );
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final myPlanL10n = context.myPlanL10n;
    final labels = _labels(myPlanL10n);
    final issues = _issues(localizations, myPlanL10n);
    final controllers = {
      MyPlanPortKind.global: _globalController,
      MyPlanPortKind.rule: _ruleController,
      MyPlanPortKind.direct: _directController,
    };

    return FormPage(
      title: myPlanL10n.exclusivePorts,
      onSave: _handleSave,
      error: issues.values.firstOrNull,
      children: [
        generateSection(
          items: [
            for (final kind in MyPlanPortKind.values)
              FormRow(
                title: labels[kind]!,
                invalid: issues.containsKey(kind),
                trailing: FormRowTextField(
                  controller: controllers[kind],
                  hintText: localizations.required,
                  keyboardType: TextInputType.number,
                  textInputAction: kind == MyPlanPortKind.direct
                      ? TextInputAction.done
                      : TextInputAction.next,
                  inputFormatters: TextInputLimits.digitsOnly(
                    TextInputLimits.port,
                  ),
                  onChanged: (_) => setState(() {}),
                  onFieldSubmitted: (_) => _handleSave(),
                ),
              ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          items: [FormRow(title: localizations.reset, onPressed: _handleReset)],
        ),
        Builder(
          builder: (bodyContext) =>
              SizedBox(height: bodyContext.bottomInset),
        ),
      ],
    );
  }
}

class MyPlanClientChainFormSheet extends ConsumerStatefulWidget {
  final MyPlanSession session;
  final MyPlanClientChain initialChain;
  final List<MyPlanNodePlans> nodePlans;
  final bool isAdvancedMode;

  const MyPlanClientChainFormSheet({
    super.key,
    required this.session,
    required this.initialChain,
    required this.nodePlans,
    required this.isAdvancedMode,
  });

  @override
  ConsumerState<MyPlanClientChainFormSheet> createState() =>
      _MyPlanClientChainFormSheetState();
}

class _MyPlanClientChainFormSheetState
    extends ConsumerState<MyPlanClientChainFormSheet> {
  late bool _enabled;
  late String _entryNodeId;
  late String _entryPlanId;
  late String _exitNodeId;
  late String _exitPlanId;
  String? _error;
  var _saving = false;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    _enabled = widget.initialChain.enabled;
    final entries = _candidateEntries();
    _entryNodeId = _pickId(
      widget.initialChain.entryNodeId,
      entries.map((n) => n.nodeId).toList(),
    );
    _entryPlanId = _pickPlanId(_entryNodeId, widget.initialChain.entryPlanId);
    final exits = _candidateExits();
    _exitNodeId = _pickId(
      widget.initialChain.exitNodeId,
      exits.map((n) => n.nodeId).toList(),
    );
    _exitPlanId = _pickPlanId(_exitNodeId, widget.initialChain.exitPlanId);
  }

  @override
  void dispose() {
    _cancelToken?.cancel();
    super.dispose();
  }

  List<MyPlanNodePlans> _candidateEntries() => [
    for (final node in widget.nodePlans)
      if (node.role == 'edge' && node.canActAsEntry && node.availablePlans.any(_isEntryPlan))
        node,
  ];

  List<MyPlanNodePlans> _candidateExits() => [
    for (final node in widget.nodePlans)
      if (node.nodeId != _entryNodeId &&
          node.canActAsEgress &&
          node.exitPlanOptions.isNotEmpty)
        node,
  ];

  bool _isEntryPlan(MyPlanNodePlanOption plan) =>
      plan.userProtocol == 'xhttp' || plan.userProtocol == 'mieru';

  List<MyPlanNodePlanOption> _plansFor(String nodeId) {
    for (final node in widget.nodePlans) {
      if (node.nodeId == nodeId) {
        return nodeId == _entryNodeId
            ? node.availablePlans.where(_isEntryPlan).toList()
            : node.exitPlanOptions;
      }
    }
    return const [];
  }

  String _pickId(String current, List<String> candidates) {
    if (candidates.contains(current)) {
      return current;
    }
    return candidates.firstOrNull ?? '';
  }

  String _pickPlanId(String nodeId, String current) {
    final plans = _plansFor(nodeId);
    if (plans.any((plan) => plan.id == current)) {
      return current;
    }
    final selected = plans.where((plan) => plan.selected).singleOrNull;
    return selected?.id ?? plans.firstOrNull?.id ?? '';
  }

  String _nodeLabel(String nodeId) {
    for (final node in widget.nodePlans) {
      if (node.nodeId == nodeId) {
        return node.nodeName;
      }
    }
    return nodeId;
  }

  String _planLabel(String nodeId, String planId) {
    for (final plan in _plansFor(nodeId)) {
      if (plan.id == planId) {
        return plan.label;
      }
    }
    return planId;
  }

  Future<void> _handleSave() async {
    if (_saving) return;
    final myPlanL10n = context.myPlanL10n;
    if (_enabled &&
        (_entryNodeId.isEmpty ||
            _entryPlanId.isEmpty ||
            _exitNodeId.isEmpty ||
            _exitPlanId.isEmpty ||
            _entryNodeId == _exitNodeId)) {
      setState(() => _error = myPlanL10n.clientChainUnavailable);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    try {
      final payload = _enabled
          ? MyPlanClientChain(
              enabled: true,
              entryNodeId: _entryNodeId,
              entryPlanId: _entryPlanId,
              exitNodeId: _exitNodeId,
              exitPlanId: _exitPlanId,
            )
          : const MyPlanClientChain(enabled: false);
      await ref
          .read(myPlanRepositoryProvider)
          .saveClientChain(widget.session, payload, cancelToken: cancelToken);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on DioException {
      if (mounted) {
        setState(() => _error = myPlanL10n.syncChangesFailed);
      }
    } on FormatException {
      if (mounted) {
        setState(() => _error = myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (identical(_cancelToken, cancelToken)) {
        _cancelToken = null;
      }
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final myPlanL10n = context.myPlanL10n;
    final entryNodes = _candidateEntries();
    final exitNodes = _candidateExits();
    final entryPlans = _plansFor(_entryNodeId);
    final exitPlans = _plansFor(_exitNodeId);

    return FormPage(
      title: myPlanL10n.clientChain,
      onSave: _handleSave,
      saving: _saving,
      error: _error,
      children: [
        generateSection(
          items: [
            ListItem.toggle(
              title: Text(myPlanL10n.clientChainEnabled),
              value: _enabled,
              onChanged: (value) => setState(() => _enabled = value),
            ),
          ],
        ),
        if (_enabled && entryNodes.isNotEmpty) ...[
          const SizedBox(height: 16),
          generateSection(
            items: [
              ListItem<String>.options(
                title: Text(myPlanL10n.clientChainEntryNode),
                options: [for (final node in entryNodes) node.nodeId],
                value: _entryNodeId,
                textBuilder: _nodeLabel,
                onChanged: (value) => setState(() {
                  _entryNodeId = value;
                  _entryPlanId = _pickPlanId(value, _entryPlanId);
                  final validExits = _candidateExits()
                      .map((node) => node.nodeId)
                      .toList();
                  _exitNodeId = _pickId(_exitNodeId, validExits);
                  _exitPlanId = _pickPlanId(_exitNodeId, _exitPlanId);
                }),
              ),
              if (widget.isAdvancedMode && entryPlans.length > 1)
                ListItem<String>.options(
                  title: Text(myPlanL10n.clientChainEntryPlan),
                  options: [for (final plan in entryPlans) plan.id],
                  value: _entryPlanId,
                  textBuilder: (id) => _planLabel(_entryNodeId, id),
                  onChanged: (value) => setState(() => _entryPlanId = value),
                ),
              if (exitNodes.isNotEmpty)
                ListItem<String>.options(
                  title: Text(myPlanL10n.clientChainExitNode),
                  options: [for (final node in exitNodes) node.nodeId],
                  value: _exitNodeId,
                  textBuilder: _nodeLabel,
                  onChanged: (value) => setState(() {
                    _exitNodeId = value;
                    _exitPlanId = _pickPlanId(value, _exitPlanId);
                  }),
                ),
              if (widget.isAdvancedMode && exitPlans.length > 1)
                ListItem<String>.options(
                  title: Text(myPlanL10n.clientChainExitPlan),
                  options: [for (final plan in exitPlans) plan.id],
                  value: _exitPlanId,
                  textBuilder: (id) => _planLabel(_exitNodeId, id),
                  onChanged: (value) => setState(() => _exitPlanId = value),
                ),
            ],
          ),
        ],
        if (_enabled && exitNodes.isEmpty) Text(myPlanL10n.clientChainUnavailable),
        Builder(
          builder: (bodyContext) =>
              SizedBox(height: bodyContext.bottomInset),
        ),
      ],
    );
  }
}

class MyPlanServerRouterFormSheet extends ConsumerStatefulWidget {
  final MyPlanSession session;
  final List<MyPlanNodeSummary> edgeNodes;

  const MyPlanServerRouterFormSheet({
    super.key,
    required this.session,
    required this.edgeNodes,
  });

  @override
  ConsumerState<MyPlanServerRouterFormSheet> createState() =>
      _MyPlanServerRouterFormSheetState();
}

class _MyPlanServerRouterFormSheetState
    extends ConsumerState<MyPlanServerRouterFormSheet> {
  late String _selectedNodeId;
  MyPlanRouteCapabilities? _capabilities;
  String _defaultEgress = 'direct';
  final Set<String> _enabledPresets = {};
  var _loading = false;
  var _saving = false;
  String? _error;
  CancelToken? _loadToken;
  CancelToken? _saveToken;

  @override
  void initState() {
    super.initState();
    _selectedNodeId = widget.edgeNodes.firstOrNull?.nodeId ?? '';
    if (_selectedNodeId.isNotEmpty) {
      _loadNode(_selectedNodeId);
    }
  }

  @override
  void dispose() {
    _loadToken?.cancel();
    _saveToken?.cancel();
    super.dispose();
  }

  Future<void> _loadNode(String nodeId) async {
    _loadToken?.cancel();
    final token = CancelToken();
    _loadToken = token;
    setState(() {
      _selectedNodeId = nodeId;
      _loading = true;
      _error = null;
    });
    final repo = ref.read(myPlanRepositoryProvider);
    try {
      final results = await Future.wait([
        repo.routeCapabilities(widget.session, nodeId, cancelToken: token),
        repo.routeChoice(widget.session, nodeId, cancelToken: token),
      ]);
      if (!mounted || token.isCancelled) return;
      final capabilities = results[0] as MyPlanRouteCapabilities;
      final choice = results[1] as MyPlanRouteChoice;
      setState(() {
        _capabilities = capabilities;
        _defaultEgress =
            capabilities.allowedEgresses.contains(choice.defaultEgress)
            ? choice.defaultEgress
            : (capabilities.allowedEgresses.firstOrNull ??
                  choice.defaultEgress);
        _enabledPresets
          ..clear()
          ..addAll(choice.enabledPresets);
      });
    } on DioException {
      if (mounted && !token.isCancelled) {
        setState(() => _error = context.myPlanL10n.syncChangesFailed);
      }
    } on FormatException {
      if (mounted && !token.isCancelled) {
        setState(() => _error = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (mounted && identical(_loadToken, token)) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _handleSave() async {
    if (_saving || _loading || _selectedNodeId.isEmpty) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final token = CancelToken();
    _saveToken = token;
    try {
      await ref
          .read(myPlanRepositoryProvider)
          .saveRouteChoice(
            widget.session,
            _selectedNodeId,
            MyPlanRouteChoice(
              nodeId: _selectedNodeId,
              defaultEgress: _defaultEgress,
              enabledPresets: _enabledPresets.toList(),
            ),
            cancelToken: token,
          );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on DioException {
      if (mounted) {
        setState(() => _error = context.myPlanL10n.syncChangesFailed);
      }
    } on FormatException {
      if (mounted) {
        setState(() => _error = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (identical(_saveToken, token)) {
        _saveToken = null;
      }
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  String _nodeName(String id) {
    for (final node in widget.edgeNodes) {
      if (node.nodeId == id) return node.name;
    }
    return id;
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final myPlanL10n = context.myPlanL10n;
    if (widget.edgeNodes.isEmpty) {
      return Scaffold(
        title: myPlanL10n.serverRouter,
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
                NullStatus(
                  label: myPlanL10n.noEdgeNodesForRouting,
                  illustration: NullStatusIllustration.rules,
                ),
              ],
            );
          },
        ),
      );
    }

    final capabilities = _capabilities;
    return FormPage(
      title: myPlanL10n.serverRouter,
      onSave: _handleSave,
      saving: _saving || _loading,
      error: _error,
      children: [
        generateSection(
          items: [
            ListItem<String>.options(
              title: Text(localizations.nodes),
              options: [for (final node in widget.edgeNodes) node.nodeId],
              value: _selectedNodeId,
              textBuilder: _nodeName,
              onChanged: (nodeId) => _loadNode(nodeId),
            ),
            if (capabilities != null && capabilities.allowedEgresses.isNotEmpty)
              ListItem<String>.options(
                title: Text(myPlanL10n.defaultEgress),
                options: capabilities.allowedEgresses,
                value: _defaultEgress,
                textBuilder: (value) => value,
                onChanged: (value) => setState(() => _defaultEgress = value),
              ),
          ],
        ),
        if (capabilities != null)
          generateSection(
            title: myPlanL10n.routingPresets,
            items: capabilities.presets.isEmpty
                ? [
                    DecorationListItem(
                      title: Text(myPlanL10n.noPresetsAvailable),
                    ),
                  ]
                : [
                    for (final preset in capabilities.presets)
                      ListItem.toggle(
                        title: Text(preset.name),
                        subtitle: Text(preset.outbound),
                        value: _enabledPresets.contains(preset.id),
                        onChanged: (checked) => setState(() {
                          if (checked) {
                            _enabledPresets.add(preset.id);
                          } else {
                            _enabledPresets.remove(preset.id);
                          }
                        }),
                      ),
                  ],
          ),
        Builder(
          builder: (bodyContext) =>
              SizedBox(height: bodyContext.bottomInset),
        ),
      ],
    );
  }
}

class MyPlanConnectionPlanRow extends StatelessWidget {
  final MyPlanNodePlans node;
  final ValueChanged<String> onChanged;

  const MyPlanConnectionPlanRow({
    super.key,
    required this.node,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final zh = Localizations.localeOf(context).languageCode == 'zh';
    final plans = node.availablePlans;
    final labels = {for (final plan in plans) plan.id: plan.label};
    final recommended = labels[node.defaultPlanId];
    final invalidSelection = node.hasMissingPlans ||
        node.plans.any((plan) => plan.selected && !plan.enabledForUsers);
    final selected = invalidSelection
        ? null
        : plans.where((plan) => plan.selected).singleOrNull;
    if (node.fixedPlanId != null && plans.isNotEmpty) {
      return ListItem(
        title: Text(node.nodeName),
        subtitle: Text('${zh ? '管理员指定' : 'Fixed'} ${plans.single.label}'),
      );
    }
    if (plans.length <= 1) {
      final reset = node.fixedPlanId == null &&
          !node.followsDefault &&
          selected == null;
      return ListItem(
        title: Text(node.nodeName),
        subtitle: Text(
          plans.singleOrNull?.label ?? (zh ? '暂无可用方案' : 'No available plans'),
        ),
        trailing: reset
            ? TextButton(
                onPressed: () => onChanged(''),
                child: Text(zh ? '恢复默认' : 'Reset'),
              )
            : null,
      );
    }
    return ListItem<String?>.options(
      title: Text(node.nodeName),
      subtitle: recommended == null
          ? null
          : Text('${zh ? '推荐' : 'Recommended'} $recommended'),
      options: ['', ...labels.keys],
      value: node.followsDefault ? '' : selected?.id,
      textBuilder: (id) {
        if (id == '') {
          if (recommended == null) return zh ? '跟随默认' : 'Default';
          return zh ? '跟随推荐' : 'Auto';
        }
        return labels[id] ?? (zh ? '需要重新选择' : 'Choose again');
      },
      onChanged: (id) {
        if (id != null) onChanged(id);
      },
    );
  }
}
