import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'api.dart';
import 'models.dart';
import 'outbound_transport.dart';
import 'outbound_transport_section.dart';
import 'routing_strings.dart';
import 'routing_tree_models.dart';

List<MyPlanNodeSummary> resolveEffectiveMyPlanNodes(
  List<MyPlanNodeSummary> nodes,
  MyPlanRoutingTree tree,
) {
  if (!tree.hasNodeOptions) return nodes;
  final summaries = {for (final node in nodes) node.nodeId: node};
  return [
    for (final opt in tree.nodeOptions)
      if (opt.nodeId.isNotEmpty)
        (summaries[opt.nodeId] ??
                MyPlanNodeSummary(
                  nodeId: opt.nodeId,
                  name: opt.name,
                  role: opt.role,
                  healthSummary: '',
                ))
            .copyWith(
              role: opt.role,
              canActAsEntry: opt.canActAsEntry,
              canActAsEgress: opt.canActAsEgress,
              hasSocks5Egress: opt.hasSocks5Egress,
              supportsWarp: opt.supportsWarp,
            ),
  ];
}

String generateMyPlanOutboundProfileId(List<MyPlanOutboundProfile> existing) {
  final used = {for (final item in existing) item.id};
  var index = 1;
  while (true) {
    final candidate = 'ob-$index';
    if (!used.contains(candidate)) {
      return candidate;
    }
    index++;
  }
}

String describeMyPlanOutboundChainSummary(
  MyPlanOutboundProfile profile, {
  required List<MyPlanNodeSummary> nodes,
  required List<MyPlanExternalNode> externalNodes,
  required MyPlanRoutingStrings strings,
  List<MyPlanRoutingTreeNodeOption> nodeOptions = const [],
}) {
  final entryName = () {
    if (profile.isExternalEntry) {
      final ext = externalNodes
          .where((item) => item.id == profile.entryId)
          .firstOrNull;
      if (ext != null) {
        return '${ext.name} (${formatMyPlanExternalProtocolLabel(ext.protocol)})';
      }
      return profile.entryId;
    }
    final managed = nodes
        .where((item) => item.nodeId == profile.entryId)
        .firstOrNull;
    return managed?.name ?? profile.entryId;
  }();

  final transportSuffix = () {
    if (!profile.isManagedEntry || profile.xhttpTransport == null) {
      return '';
    }
    final caps = nodeOptions
        .where((item) => item.nodeId == profile.entryId)
        .firstOrNull
        ?.xhttpCapabilities;
    final label = formatMyPlanXhttpTransportSummary(
      profile.xhttpTransport!,
      capabilities: caps,
      isZh: strings.isZh,
    );
    return label.isNotEmpty ? ' · $label' : '';
  }();

  final exitLabel = () {
    if (profile.isManagedEntry && profile.exitMode == 'warp') {
      return 'WARP';
    }
    if (profile.exitMode == 'egress' && profile.exitId.isNotEmpty) {
      if (profile.exitKind == 'external') {
        final ext = externalNodes
            .where((item) => item.id == profile.exitId)
            .firstOrNull;
        return ext != null ? '${ext.name} (外部出口)' : profile.exitId;
      }
      final managed = nodes
          .where((item) => item.nodeId == profile.exitId)
          .firstOrNull;
      if (managed != null) {
        return strings.formatExitNodeLabel(
          managed.name,
          isEdgeAsEgress: managed.isEdgeActingAsEgress,
        );
      }
      return profile.exitId;
    }
    return formatMyPlanExitModeLabel('direct');
  }();

  final fallbackSuffix =
      profile.exitMode == 'egress' && profile.egressFallbackEnabled
      ? (profile.fallbackExits.isNotEmpty
            ? ' / +${profile.fallbackExits.length} 备选'
            : ' / 自动故障转移')
      : '';

  return '$entryName$transportSuffix -> $exitLabel$fallbackSuffix';
}

class MyPlanOutboundProfileEditResult {
  final MyPlanOutboundProfile profile;
  final bool setAsDefault;
  final bool deleted;

  const MyPlanOutboundProfileEditResult({
    required this.profile,
    this.setAsDefault = false,
    this.deleted = false,
  });
}

class MyPlanOutboundProfileSheet extends StatefulWidget {
  final MyPlanRoutingTree tree;
  final List<MyPlanNodeSummary> nodes;
  final List<MyPlanExternalNode> externalNodes;
  final MyPlanOutboundProfile? initialProfile;
  final bool advanced;
  final Future<List<MyPlanExternalNode>?> Function()? onManageExternalNodes;

  const MyPlanOutboundProfileSheet({
    super.key,
    required this.tree,
    required this.nodes,
    this.externalNodes = const [],
    this.initialProfile,
    this.advanced = false,
    this.onManageExternalNodes,
  });

  @override
  State<MyPlanOutboundProfileSheet> createState() =>
      _MyPlanOutboundProfileSheetState();
}

class _MyPlanOutboundProfileSheetState
    extends State<MyPlanOutboundProfileSheet> {
  late final TextEditingController _nameController;
  late List<MyPlanExternalNode> _externalNodes;
  late String _entryKind;
  late String _entryId;
  late String _exitMode;
  late String _exitKind;
  late String _exitId;
  late bool _egressFallbackEnabled;
  late List<MyPlanFallbackExitRef> _fallbackExits;
  late bool _setAsDefault;
  String? _error;

  bool get _isEditing => widget.initialProfile != null;
  final _transports = <String, MyPlanOutboundTransport>{};
  final _xhttpTransports = <String, MyPlanXhttpTransport?>{};

  MyPlanRoutingTreeNodeOption? get _entryOption => _entryKind == 'managed'
      ? widget.tree.nodeOptions.where((n) => n.nodeId == _entryId).firstOrNull
      : null;

  MyPlanOutboundTransport get _transport => _entryKind == 'managed'
      ? _transports[_entryId] ?? followEntryPlan
      : followEntryPlan;

  MyPlanXhttpTransport? get _xhttpTransport => _entryKind == 'managed'
      ? _xhttpTransports[_entryId]
      : null;

  List<MyPlanNodeSummary> get _effectiveNodes =>
      resolveEffectiveMyPlanNodes(widget.nodes, widget.tree);

  List<MyPlanNodeSummary> get _managedEntryNodes => _effectiveNodes
      .where((node) => node.canActAsEntry && node.role.trim().toLowerCase() != 'egress')
      .toList();

  MyPlanNodeSummary? get _selectedManagedEntry => _entryKind == 'managed'
      ? _effectiveNodes.where((n) => n.nodeId == _entryId).firstOrNull
      : null;

  MyPlanExternalNode? get _selectedExternalEntry => _entryKind == 'external'
      ? _externalNodes.where((n) => n.id == _entryId).firstOrNull
      : null;

  bool get _selectedManagedNodeSupportsWarp =>
      _selectedManagedEntry?.supportsWarp ?? false;

  bool get _entryAvailable => _entryKind == 'managed'
      ? _managedEntryNodes.any((node) => node.nodeId == _entryId)
      : _selectedExternalEntry != null;

  bool get _isExternalHttpEntry =>
      _entryKind == 'external' &&
      (_selectedExternalEntry?.protocol.trim().toLowerCase() == 'http');

  List<MyPlanNodeSummary> get _managedExitCandidates {
    if (_isExternalHttpEntry) {
      return const [];
    }
    return [
      for (final node in _effectiveNodes)
        if (node.isEgressCapable &&
            !(_entryKind == 'managed' && node.nodeId == _entryId))
          node,
    ];
  }

  List<MyPlanExternalNode> get _externalExitCandidates {
    final entryExternalProto = _selectedExternalEntry?.protocol ?? '';
    return [
      for (final node in _externalNodes)
        if (node.canActAsEgress &&
            !(_entryKind == 'external' && node.id == _entryId) &&
            !isMyPlanHttpEntryForbiddenExit(
              entryKind: _entryKind,
              entryExternalProtocol: entryExternalProto,
              exitKind: 'external',
              exitExternalProtocol: node.protocol,
            ))
          node,
    ];
  }

  bool _isValidExitTarget(String kind, String id) {
    if (id.trim().isEmpty) {
      return false;
    }
    if (kind == 'external') {
      return _externalExitCandidates.any((n) => n.id == id);
    }
    return _managedExitCandidates.any((n) => n.nodeId == id);
  }

  void _ensureValidSelectionState() {
    _error = null;
    if (_entryId.isEmpty) {
      _entryId = _entryKind == 'managed'
          ? _managedEntryNodes.firstOrNull?.nodeId ?? ''
          : _externalNodes.firstOrNull?.id ?? '';
    }
    if (_exitMode == 'warp' && !_selectedManagedNodeSupportsWarp) {
      _exitMode = 'direct';
    }
    if (_exitMode != 'egress') {
      _exitKind = '';
      _exitId = '';
      _egressFallbackEnabled = false;
      _fallbackExits = const [];
      return;
    }
    if (_fallbackExits.isEmpty) return;
    _fallbackExits = normalizeMyPlanFallbackExits(
      _fallbackExits,
      exitMode: _exitMode,
      entryKind: _entryKind,
      entryId: _entryId,
      exitKind: _exitKind,
      exitId: _exitId,
    );
    // An empty enabled list would expand a specific backup to every exit.
    if (_fallbackExits.isEmpty) _egressFallbackEnabled = false;
  }

  @override
  void initState() {
    super.initState();
    _externalNodes = List<MyPlanExternalNode>.from(widget.externalNodes);
    final initial = widget.initialProfile;
    _nameController = TextEditingController(text: initial?.name ?? '');
    if (initial != null) {
      _entryKind = initial.entryKind;
      _entryId = initial.entryId;
      if (initial.isManagedEntry) {
        _transports[_entryId] = initial.transport;
        if (initial.xhttpTransport != null) {
          _xhttpTransports[_entryId] = initial.xhttpTransport;
        }
      }
      _exitMode = initial.exitMode;
      _exitKind = initial.exitKind;
      _exitId = initial.exitId;
      _egressFallbackEnabled = initial.egressFallbackEnabled;
      _fallbackExits = List<MyPlanFallbackExitRef>.from(initial.fallbackExits);
      _setAsDefault = widget.tree.effectiveDefaultOutboundId == initial.id;
    } else {
      final managedEntries = _managedEntryNodes;
      _entryKind = managedEntries.isNotEmpty ? 'managed' : 'external';
      _entryId = managedEntries.isNotEmpty
          ? managedEntries.first.nodeId
          : (_externalNodes.isNotEmpty ? _externalNodes.first.id : '');
      _exitMode = 'direct';
      _exitKind = '';
      _exitId = '';
      _egressFallbackEnabled = false;
      _fallbackExits = const [];
      _setAsDefault = widget.tree.outboundProfiles.isEmpty;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _openExternalNodesManager() async {
    final handler = widget.onManageExternalNodes;
    if (handler == null) {
      return;
    }
    final nextNodes = await handler();
    if (!mounted || nextNodes == null) {
      return;
    }
    setState(() {
      _externalNodes = nextNodes;
      _ensureValidSelectionState();
    });
  }

  String _autoDerivedName(MyPlanRoutingStrings strings) {
    final entryName = _entryKind == 'external'
        ? (_selectedExternalEntry?.name ?? _entryId)
        : (_selectedManagedEntry?.name ?? _entryId);
    final exitPart = switch (_exitMode) {
      'warp' when _entryKind == 'managed' => 'WARP',
      'egress' => () {
        if (_exitKind == 'external') {
          return _externalNodes
                  .where((n) => n.id == _exitId)
                  .firstOrNull
                  ?.name ??
              _exitId;
        }
        return _effectiveNodes
                .where((n) => n.nodeId == _exitId)
                .firstOrNull
                ?.name ??
            _exitId;
      }(),
      _ => formatMyPlanExitModeLabel('direct'),
    };
    final candidate = '$entryName - $exitPart'.trim();
    if (candidate.runes.length <= 64) {
      return candidate;
    }
    return String.fromCharCodes(candidate.runes.take(64));
  }

  bool get _isReferencedByRoutesOrDefault {
    final initial = widget.initialProfile;
    if (initial == null) {
      return false;
    }
    if (widget.tree.effectiveDefaultOutboundId == initial.id) {
      return true;
    }
    for (final sceneKey in widget.tree.orderedSceneKeys) {
      final route = widget.tree.sceneOf(sceneKey);
      if (route.action == 'custom' && route.outboundId == initial.id) {
        return true;
      }
    }
    for (final group in widget.tree.customRuleGroups) {
      if (group.action == 'custom' && group.outboundId == initial.id) {
        return true;
      }
    }
    return false;
  }

  void _handleSave() {
    final strings = myPlanRoutingStrings(context);
    if (_entryId.isNotEmpty && !_entryAvailable) {
      setState(() => _error = strings.unavailableEntryHint);
      return;
    }
    if (_entryId.trim().isEmpty) {
      setState(() {
        _error = _entryKind == 'external'
            ? strings.noExternalNodesHint
            : strings.noNodesHint;
      });
      return;
    }
    if (_exitMode == 'warp' && !_selectedManagedNodeSupportsWarp) {
      setState(() {
        _error = _entryKind == 'external'
            ? strings.externalEntryUnsupportedExitHint
            : strings.nodeDoesNotSupportWarpHint;
      });
      return;
    }
    if (_exitMode == 'egress' && !_isValidExitTarget(_exitKind, _exitId)) {
      setState(() {
        _error = strings.unavailableExitHint;
      });
      return;
    }

    if (_egressFallbackEnabled &&
        _fallbackExits.any((ref) => !_isValidExitTarget(ref.kind, ref.id))) {
      setState(() => _error = strings.unavailableBackupHint);
      return;
    }

    final option = _entryOption;
    final xhttpCaps = option?.xhttpCapabilities;
    final usesOrthogonalXhttp = xhttpCaps != null && xhttpCaps.hasAnyXhttpDoor;
    if (usesOrthogonalXhttp) {
      final problem = xhttpCaps.validateXhttpTransport(
        _xhttpTransport,
        zh: strings.isZh,
      );
      if (problem != null) {
        setState(() => _error = problem);
        return;
      }
    } else if (option != null && option.entryPlans != null) {
      final plans = option.entryPlans!;
      final unavailable = plans.isEmpty ||
          (option.fixedPlanId.isNotEmpty && !plans.any((plan) => plan.id == option.fixedPlanId));
      if (unavailable) {
        setState(() => _error = strings.isZh ? '暂无可用方案' : 'No available plans');
        return;
      }
      if (option.fixedPlanId.isEmpty) {
        final problem = plans.validateTransport(_transport, zh: strings.isZh);
        if (problem != null) {
          setState(() => _error = problem);
          return;
        }
      }
    }

    var name = _nameController.text.trim();
    if (name.isEmpty) {
      name = _autoDerivedName(strings);
    }
    if (name.runes.length > 64) {
      setState(() {
        _error = strings.isZh ? '配置名称不能超过 64 个字符' : 'Name max 64 characters';
      });
      return;
    }

    final id =
        widget.initialProfile?.id ??
        generateMyPlanOutboundProfileId(widget.tree.outboundProfiles);

    final original = widget.initialProfile;
    final activeXhttpTransport = _entryKind == 'managed'
        ? _xhttpTransport
        : null;
    final transport = normalizeMyPlanOutboundDraftTransport(
      protocol:
          original?.entryId == _entryId &&
              _transport == followEntryPlan &&
              activeXhttpTransport == null
          ? original?.protocol
          : 'auto',
      xhttpMode: activeXhttpTransport == null ? original?.xhttpMode : '',
    );
    final profile = MyPlanOutboundProfile(
      id: id,
      name: name,
      entryKind: _entryKind,
      entryId: _entryId,
      transport: usesOrthogonalXhttp ? followEntryPlan : _transport,
      xhttpTransport: activeXhttpTransport,
      protocol: _entryKind == 'managed' ? transport.protocol : '',
      xhttpMode: _entryKind == 'managed' ? transport.xhttpMode : '',
      exitMode: _exitMode,
      exitKind: _exitMode == 'egress' ? _exitKind : '',
      exitId: _exitMode == 'egress' ? _exitId : '',
      egressFallbackEnabled: _exitMode == 'egress' && _egressFallbackEnabled,
      fallbackExits: _exitMode == 'egress' && _egressFallbackEnabled
          ? _fallbackExits
          : const [],
    );

    Navigator.of(context).pop(
      MyPlanOutboundProfileEditResult(
        profile: profile,
        setAsDefault: _setAsDefault,
      ),
    );
  }

  Future<void> _handleDelete() async {
    final initial = widget.initialProfile;
    if (initial == null) {
      return;
    }
    final strings = myPlanRoutingStrings(context);
    if (_isReferencedByRoutesOrDefault) {
      setState(() {
        _error = strings.outboundInUseDeleteHint;
      });
      return;
    }
    Navigator.of(context).pop(
      MyPlanOutboundProfileEditResult(profile: initial, deleted: true),
    );
  }

  String _exitCandidateLabel(
    MyPlanFallbackExitRef ref,
    MyPlanRoutingStrings strings,
  ) {
    if (ref.kind == 'external') {
      final ext = _externalNodes.where((n) => n.id == ref.id).firstOrNull;
      return ext != null
          ? '${ext.name} (${formatMyPlanExternalProtocolLabel(ext.protocol)})'
          : ref.id;
    }
    final node = _effectiveNodes.where((n) => n.nodeId == ref.id).firstOrNull;
    if (node == null) {
      return ref.id;
    }
    return strings.formatExitNodeLabel(
      node.name,
      isEdgeAsEgress: node.isEdgeActingAsEgress,
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final colorScheme = context.colorScheme;
    final option = _entryOption;
    final managedEntries = _managedEntryNodes;
    final backups = _egressFallbackEnabled
        ? _fallbackExits.toSet()
        : const <MyPlanFallbackExitRef>{};
    final managedExits = _managedExitCandidates.where(
      (node) => !backups.contains(MyPlanFallbackExitRef(kind: 'managed', id: node.nodeId)),
    ).toList();
    final externalExits = _externalExitCandidates.where(
      (node) => !backups.contains(MyPlanFallbackExitRef(kind: 'external', id: node.id)),
    ).toList();
    final availableBackupRefs = [
      for (final node in managedExits)
        if (_exitKind != 'managed' || node.nodeId != _exitId)
          MyPlanFallbackExitRef(kind: 'managed', id: node.nodeId),
      for (final ext in externalExits)
        if (_exitKind != 'external' || ext.id != _exitId)
          MyPlanFallbackExitRef(kind: 'external', id: ext.id),
    ];

    final availableExitModes = [
      'direct',
      if (_selectedManagedNodeSupportsWarp) 'warp',
      if (managedExits.isNotEmpty || externalExits.isNotEmpty) 'egress',
    ];

    return FormPage(
      title: _isEditing
          ? strings.editOutboundProfileTitle
          : strings.createOutboundProfileTitle,
      error: _error ??
          (_entryId.isNotEmpty && !_entryAvailable
              ? strings.unavailableEntryHint
              : null),
      onSave: _handleSave,
      children: [
        generateSection(
          footer: _setAsDefault ? strings.setAsDefaultOutboundSubtitle : null,
          items: [
            FormRow(
              title: strings.outboundProfileNameTitle,
              trailing: FormRowTextField(
                key: const Key('outbound_sheet_name_input'),
                controller: _nameController,
                hintText: strings.outboundProfileNameHint,
              ),
            ),
            ListItem.toggle(
              key: const Key('outbound_sheet_default_toggle'),
              title: Text(strings.setAsDefaultOutboundTitle),
              value: _setAsDefault,
              onChanged: (value) => setState(() => _setAsDefault = value),
            ),
            ListItem<String>.options(
              key: const Key('outbound_sheet_entry_kind'),
              title: Text(strings.entryKindSectionTitle),
              value: _entryKind,
              options: myPlanOutboundEntryKinds,
              textBuilder: (val) =>
                  formatMyPlanEntryKindLabel(val, isZh: strings.isZh),
              onChanged: (val) {
                setState(() {
                  _entryKind = val;
                  _entryId = '';
                  _ensureValidSelectionState();
                });
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (_entryKind == 'managed')
          generateSection(
            title: strings.entryNodeSectionTitle,
            items: [
              if (managedEntries.isEmpty)
                DecorationListItem(
                  title: Text(
                    strings.noNodesHint,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              else
                for (final node in managedEntries)
                  ListItem(
                    key: Key('outbound_sheet_managed_entry_${node.nodeId}'),
                    title: Text(node.name),
                    subtitle: node.hasTelemetry
                        ? Text(
                            node.formatTelemetrySummary(isZh: strings.isZh),
                            style: AppTextStyle.caption1.of(context).toTabular,
                          )
                        : (node.canActAsEgress
                              ? Text(strings.edgeAsEgressTag)
                              : null),
                    trailing: _entryId == node.nodeId
                        ? GlyphIcon(
                            AppGlyphs.checkCircle,
                            color: colorScheme.primary,
                          )
                        : null,
                    onTap: () {
                      setState(() {
                        _entryId = node.nodeId;
                        _ensureValidSelectionState();
                      });
                    },
                  ),
            ],
          )
        else
          generateSection(
            title: strings.externalEntrySectionTitle,
            footer: _isExternalHttpEntry
                ? strings.externalHttpExitBlockedHint
                : strings.externalEntryExitHint,
            last: true,
            items: [
              if (_externalNodes.isEmpty)
                DecorationListItem(
                  title: Text(
                    strings.noExternalNodesHint,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              else
                for (final ext in _externalNodes)
                  ListItem(
                    key: Key('outbound_sheet_external_entry_${ext.id}'),
                    title: Text(ext.name),
                    subtitle: Text(
                      '${formatMyPlanExternalProtocolLabel(ext.protocol)} / ${ext.endpointSummary}',
                      style: AppTextStyle.caption1.of(context).toTabular,
                    ),
                    trailing: _entryId == ext.id
                        ? GlyphIcon(
                            AppGlyphs.checkCircle,
                            color: colorScheme.primary,
                          )
                        : null,
                    onTap: () {
                      setState(() {
                        _entryId = ext.id;
                        _ensureValidSelectionState();
                      });
                    },
                  ),
            ],
          ),
        if (option?.xhttpCapabilities case final caps?
            when caps.hasAnyXhttpDoor) ...[
          const SizedBox(height: 16),
          OrthogonalXhttpTransportSection(
            key: ValueKey('xhttp_caps_$_entryId'),
            capabilities: caps,
            advanced: widget.advanced,
            value: _xhttpTransport,
            onChanged: (value) => setState(() {
              _xhttpTransports[_entryId] = value;
              _error = null;
            }),
          ),
        ] else if (option != null && option.entryPlans != null) ...[
          const SizedBox(height: 16),
          OutboundTransportSection(
            key: ValueKey(_entryId),
            plans: option.entryPlans!,
            defaultId: option.defaultPlanId,
            fixedId: option.fixedPlanId,
            advanced: widget.advanced,
            value: _transport,
            onChanged: (value) => setState(() {
              _transports[_entryId] = value;
              _error = null;
            }),
          ),
        ],
        if (_entryKind == 'external' && widget.onManageExternalNodes != null) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: TonalButton(
              key: const Key('outbound_sheet_manage_external'),
              glyph: AppGlyphs.sliders,
              label: strings.manageExternalNodesButton,
              onPressed: _openExternalNodesManager,
            ),
          ),
        ],
        if (availableExitModes.length > 1 || _exitMode != 'direct') ...[
          const SizedBox(height: 16),
          generateSection(
            items: [
              ListItem<String>.options(
                key: const Key('outbound_sheet_exit_mode'),
                title: Text(strings.exitModeSectionTitle),
                value: _exitMode,
                options: availableExitModes,
                textBuilder: (value) => availableExitModes.contains(value)
                    ? formatMyPlanExitModeLabel(value)
                    : (strings.isZh ? '已不可用' : 'Unavailable'),
                onChanged: (val) {
                  setState(() {
                    if (val == 'egress' && _exitMode != 'egress') {
                      _exitKind = managedExits.isNotEmpty ? 'managed' : 'external';
                      _exitId = managedExits.firstOrNull?.nodeId ?? externalExits.first.id;
                    }
                    _exitMode = val;
                    _ensureValidSelectionState();
                  });
                },
              ),
            ],
          ),
        ],
        if (_exitMode == 'egress') ...[
          const SizedBox(height: 16),
          generateSection(
            title: strings.primaryExitNodeTitle,
            footer: managedExits.isEmpty && externalExits.isEmpty
                ? (_isExternalHttpEntry
                      ? strings.externalHttpExitBlockedHint
                      : strings.noEgressNodesHint)
                : null,
            items: [
              if (!_isValidExitTarget(_exitKind, _exitId))
                DecorationListItem(
                  title: Text(strings.unavailableExitHint),
                ),
              for (final node in managedExits)
                ListItem(
                  key: Key('outbound_sheet_exit_managed_${node.nodeId}'),
                  title: Text(
                    strings.formatExitNodeLabel(
                      node.name,
                      isEdgeAsEgress: node.isEdgeActingAsEgress,
                    ),
                  ),
                  subtitle: node.hasTelemetry
                      ? Text(
                          node.formatTelemetrySummary(isZh: strings.isZh),
                          style: AppTextStyle.caption1.of(context).toTabular,
                        )
                      : null,
                  trailing: _exitKind == 'managed' && _exitId == node.nodeId
                      ? GlyphIcon(
                          AppGlyphs.checkCircle,
                          color: colorScheme.primary,
                        )
                      : null,
                  onTap: () {
                    setState(() {
                      _exitKind = 'managed';
                      _exitId = node.nodeId;
                      _ensureValidSelectionState();
                    });
                  },
                ),
              for (final ext in externalExits)
                ListItem(
                  key: Key('outbound_sheet_exit_external_${ext.id}'),
                  title: Text('${ext.name} (外部)'),
                  subtitle: Text(
                    '${formatMyPlanExternalProtocolLabel(ext.protocol)} / ${ext.endpointSummary}',
                    style: AppTextStyle.caption1.of(context).toTabular,
                  ),
                  trailing: _exitKind == 'external' && _exitId == ext.id
                      ? GlyphIcon(
                          AppGlyphs.checkCircle,
                          color: colorScheme.primary,
                        )
                      : null,
                  onTap: () {
                    setState(() {
                      _exitKind = 'external';
                      _exitId = ext.id;
                      _ensureValidSelectionState();
                    });
                  },
                ),
            ],
          ),
          if (_egressFallbackEnabled ||
              (_isValidExitTarget(_exitKind, _exitId) &&
                  managedExits.length + externalExits.length > 1)) ...[
            const SizedBox(height: 16),
            generateSection(
              footer: _egressFallbackEnabled
                  ? strings.egressFallbackToggleSubtitle
                  : strings.egressFallbackLockedSubtitle,
              last: !_egressFallbackEnabled,
              items: [
                ListItem.toggle(
                  key: const Key('outbound_sheet_fallback_toggle'),
                  title: Text(strings.egressFallbackToggleTitle),
                  value: _egressFallbackEnabled,
                  onChanged: (value) => setState(() {
                    _error = null;
                    _egressFallbackEnabled = value;
                    if (!value) _fallbackExits = const [];
                  }),
                ),
              ],
            ),
          ],
          if (_egressFallbackEnabled)
            generateSection(
              title: strings.backupExitNodesTitle,
              items: [
                if (_fallbackExits.isEmpty)
                  DecorationListItem(
                    key: const Key('outbound_sheet_backup_empty'),
                    title: Text(
                      availableBackupRefs.isEmpty
                          ? strings.noMoreBackupExitsHint
                          : strings.backupExitNodesEmptyHint,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  )
                else
                  for (var idx = 0; idx < _fallbackExits.length; idx++)
                    ListItem(
                      key: Key(
                        'outbound_sheet_backup_item_${_fallbackExits[idx].kind}_${_fallbackExits[idx].id}',
                      ),
                      leading: Text(
                        '#${idx + 1}',
                        style: AppTextStyle.footnote.of(context).toTabular,
                      ),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _isValidExitTarget(
                                _fallbackExits[idx].kind,
                                _fallbackExits[idx].id,
                              )
                                  ? _exitCandidateLabel(_fallbackExits[idx], strings)
                                  : strings.unavailableBackupHint,
                            ),
                          ),
                          IconButton(
                            key: Key(
                              'outbound_sheet_backup_up_${_fallbackExits[idx].kind}_${_fallbackExits[idx].id}',
                            ),
                            icon: const GlyphIcon(AppGlyphs.chevronUp),
                            onPressed: idx > 0
                                ? () {
                                    setState(() {
                                      final next =
                                          List<MyPlanFallbackExitRef>.from(
                                            _fallbackExits,
                                          );
                                      final item = next.removeAt(idx);
                                      next.insert(idx - 1, item);
                                      _fallbackExits = next;
                                    });
                                  }
                                : null,
                          ),
                          IconButton(
                            key: Key(
                              'outbound_sheet_backup_down_${_fallbackExits[idx].kind}_${_fallbackExits[idx].id}',
                            ),
                            icon: const GlyphIcon(AppGlyphs.chevronDown),
                            onPressed: idx < _fallbackExits.length - 1
                                ? () {
                                    setState(() {
                                      final next =
                                          List<MyPlanFallbackExitRef>.from(
                                            _fallbackExits,
                                          );
                                      final item = next.removeAt(idx);
                                      next.insert(idx + 1, item);
                                      _fallbackExits = next;
                                    });
                                  }
                                : null,
                          ),
                          IconButton(
                            key: Key(
                              'outbound_sheet_backup_remove_${_fallbackExits[idx].kind}_${_fallbackExits[idx].id}',
                            ),
                            icon: const GlyphIcon(AppGlyphs.close),
                            onPressed: () {
                              setState(() {
                                _error = null;
                                final removed = _fallbackExits[idx];
                                if (_fallbackExits.length == 1 &&
                                    !_isValidExitTarget(removed.kind, removed.id)) {
                                  _egressFallbackEnabled = false;
                                }
                                _fallbackExits = [
                                  for (var i = 0;
                                      i < _fallbackExits.length;
                                      i++)
                                    if (i != idx) _fallbackExits[i],
                                ];
                              });
                            },
                          ),
                        ],
                      ),
                    ),
                if (availableBackupRefs.isNotEmpty)
                  DecorationListItem(
                    title: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.addBackupExitTitle,
                          style: AppTextStyle.footnote.of(context),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final cand in availableBackupRefs)
                              TonalChip(
                                key: Key(
                                  'outbound_sheet_backup_add_${cand.kind}_${cand.id}',
                                ),
                                label: '+ ${_exitCandidateLabel(cand, strings)}',
                                color: colorScheme.surfaceContainerHighest,
                                foregroundColor: colorScheme.onSurfaceVariant,
                                onPressed: () {
                                  setState(() {
                                    _fallbackExits = [
                                      ..._fallbackExits,
                                      cand,
                                    ];
                                  });
                                },
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
        ],
        if (_isEditing) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: TonalButton(
              key: const Key('outbound_sheet_delete_button'),
              glyph: AppGlyphs.delete,
              label: strings.deleteOutboundProfileButton,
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

class MyPlanExternalNodesSheet extends StatefulWidget {
  final List<MyPlanExternalNode> initialNodes;
  final Future<MyPlanExternalNode> Function(MyPlanExternalNodeInput input)
  onCreate;
  final Future<MyPlanExternalNode> Function(
    String id,
    MyPlanExternalNodeInput input,
  )
  onUpdate;
  final Future<void> Function(String id) onDelete;
  final ValueChanged<List<MyPlanExternalNode>>? onNodesChanged;

  const MyPlanExternalNodesSheet({
    super.key,
    required this.initialNodes,
    required this.onCreate,
    required this.onUpdate,
    required this.onDelete,
    this.onNodesChanged,
  });

  @override
  State<MyPlanExternalNodesSheet> createState() =>
      _MyPlanExternalNodesSheetState();
}

class _MyPlanExternalNodesSheetState extends State<MyPlanExternalNodesSheet> {
  late List<MyPlanExternalNode> _nodes;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _nodes = List<MyPlanExternalNode>.from(widget.initialNodes);
  }

  void _commitNodes(List<MyPlanExternalNode> next) {
    setState(() {
      _nodes = next;
      _error = null;
    });
    widget.onNodesChanged?.call(List<MyPlanExternalNode>.unmodifiable(_nodes));
  }

  Future<void> _openCreateForm() async {
    final result = await showFormSheet<_ExternalNodeFormOutcome>(
      context: context,
      builder: (_) => MyPlanExternalNodeFormSheet(
        onSubmitCreate: widget.onCreate,
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.createdOrUpdated != null) {
      _commitNodes([..._nodes, result.createdOrUpdated!]);
    }
  }

  Future<void> _openEditForm(MyPlanExternalNode existing) async {
    final result = await showFormSheet<_ExternalNodeFormOutcome>(
      context: context,
      builder: (_) => MyPlanExternalNodeFormSheet(
        existing: existing,
        onSubmitUpdate: (input) => widget.onUpdate(existing.id, input),
        onSubmitDelete: () => widget.onDelete(existing.id),
      ),
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.deletedId != null) {
      _commitNodes([
        for (final node in _nodes)
          if (node.id != result.deletedId) node,
      ]);
      return;
    }
    if (result.createdOrUpdated != null) {
      _commitNodes([
        for (final node in _nodes)
          if (node.id == result.createdOrUpdated!.id)
            result.createdOrUpdated!
          else
            node,
      ]);
    }
  }

  Future<void> _deleteNode(MyPlanExternalNode node) async {
    if (_busy) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onDelete(node.id);
      if (!mounted) {
        return;
      }
      _commitNodes([
        for (final item in _nodes)
          if (item.id != node.id) item,
      ]);
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = describeMyPlanErrorDetail(error) ?? '$error';
      });
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    return Scaffold(
      title: strings.externalNodesTitle,
      iconActions: [
        IconButtonData(
          glyph: AppGlyphs.addCircle,
          tooltip: strings.addExternalNodeButton,
          onPressed: _busy ? null : _openCreateForm,
        ),
      ],
      body: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(
          horizontal: 16,
        ).copyWith(top: context.contentTopPadding, bottom: 20),
        children: [
          ErrorBanner(message: _error),
          if (_nodes.isEmpty)
            NullStatus(
              label: strings.externalEmptyTitle,
              illustration: NullStatusIllustration.proxies,
              description: strings.externalEmptySubtitle,
              action: TonalButton(
                key: const Key('external_nodes_empty_add_button'),
                glyph: AppGlyphs.addCircle,
                label: strings.addExternalNodeButton,
                onPressed: _busy ? null : _openCreateForm,
              ),
            )
          else ...[
            generateSection(
              items: [
                for (final node in _nodes)
                  ListItem(
                    key: Key('external_node_item_${node.id}'),
                    title: Text(node.name),
                    subtitle: Text(
                      '${formatMyPlanExternalProtocolLabel(node.protocol)} / ${node.endpointSummary}${node.canActAsEgress ? ' / 可作出口' : ''}',
                      style: AppTextStyle.caption1.of(context).toTabular,
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          key: Key('external_node_delete_${node.id}'),
                          icon: const GlyphIcon(AppGlyphs.delete),
                          onPressed: _busy ? null : () => _deleteNode(node),
                        ),
                        const GlyphIcon(AppGlyphs.chevronForward, size: 18),
                      ],
                    ),
                    onTap: _busy ? null : () => _openEditForm(node),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Align(
              alignment: Alignment.centerLeft,
              child: TonalButton(
                key: const Key('external_nodes_add_button'),
                glyph: AppGlyphs.addCircle,
                label: strings.addExternalNodeButton,
                onPressed: _busy ? null : _openCreateForm,
              ),
            ),
          ],
          Builder(
            builder: (bodyContext) =>
                SizedBox(height: bodyContext.bottomInset),
          ),
        ],
      ),
    );
  }
}

class _ExternalNodeFormOutcome {
  final MyPlanExternalNode? createdOrUpdated;
  final String? deletedId;

  const _ExternalNodeFormOutcome({
    this.createdOrUpdated,
    this.deletedId,
  });
}

class MyPlanExternalNodeFormSheet extends StatefulWidget {
  final MyPlanExternalNode? existing;
  final Future<MyPlanExternalNode> Function(MyPlanExternalNodeInput input)?
  onSubmitCreate;
  final Future<MyPlanExternalNode> Function(MyPlanExternalNodeInput input)?
  onSubmitUpdate;
  final Future<void> Function()? onSubmitDelete;

  const MyPlanExternalNodeFormSheet({
    super.key,
    this.existing,
    this.onSubmitCreate,
    this.onSubmitUpdate,
    this.onSubmitDelete,
  });

  @override
  State<MyPlanExternalNodeFormSheet> createState() =>
      _MyPlanExternalNodeFormSheetState();
}

class _MyPlanExternalNodeFormSheetState
    extends State<MyPlanExternalNodeFormSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _serverController;
  late final TextEditingController _portController;
  late final TextEditingController _sniController;
  late final TextEditingController _hostController;
  late final TextEditingController _pathController;
  late final TextEditingController _fingerprintController;
  late final TextEditingController _alpnController;
  late final TextEditingController _flowController;
  late final TextEditingController _alterIdController;
  late final TextEditingController _realityPublicKeyController;
  late final TextEditingController _realityShortIdController;
  late final TextEditingController _wgAddressController;
  late final TextEditingController _wgMtuController;
  late final TextEditingController _wgPublicKeyController;
  late final TextEditingController _hy2UpController;
  late final TextEditingController _hy2DownController;

  late final TextEditingController _uuidController;
  late final TextEditingController _passwordController;
  late final TextEditingController _usernameController;
  late final TextEditingController _privateKeyController;
  late final TextEditingController _presharedKeyController;
  late final TextEditingController _obfsPasswordController;

  late String _protocol;
  late bool _canActAsEgress;
  late String _network;
  late bool _tls;
  late bool _skipCertVerify;
  late String _vmessCipher;
  late String _ssCipher;
  late String _hy2Obfs;
  late String _tuicCc;
  late String _tuicUdpMode;
  late bool _replaceCredentials;

  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.existing != null;

  static int _defaultPortForProtocol(String protocol) {
    return switch (protocol) {
      'wireguard' => 51820,
      'socks5' => 1080,
      'http' => 8080,
      _ => 443,
    };
  }

  @override
  void initState() {
    super.initState();
    final ext = widget.existing;
    final p = ext?.params ?? const MyPlanExternalNodeParams();
    _protocol = ext?.protocol ?? 'vless';
    if (!myPlanExternalProtocols.contains(_protocol)) {
      _protocol = 'vless';
    }
    _canActAsEgress = ext?.canActAsEgress ?? true;
    _replaceCredentials = ext == null;

    _nameController = TextEditingController(text: ext?.name ?? '');
    _serverController = TextEditingController(text: ext?.server ?? '');
    _portController = TextEditingController(
      text: '${ext?.port ?? _defaultPortForProtocol(_protocol)}',
    );
    _sniController = TextEditingController(text: p.sni);
    _hostController = TextEditingController(text: p.host);
    _pathController = TextEditingController(text: p.path);
    _fingerprintController = TextEditingController(text: p.fingerprint);
    _alpnController = TextEditingController(text: p.alpn.join(', '));
    _flowController = TextEditingController(text: p.flow);
    _alterIdController = TextEditingController(
      text: p.alterId > 0 ? '${p.alterId}' : '',
    );
    _realityPublicKeyController = TextEditingController(
      text: p.realityPublicKey,
    );
    _realityShortIdController = TextEditingController(text: p.realityShortId);
    _wgAddressController = TextEditingController(text: p.wgAddress);
    _wgMtuController = TextEditingController(
      text: p.wgMtu > 0 ? '${p.wgMtu}' : '',
    );
    _wgPublicKeyController = TextEditingController(text: p.wgPublicKey);
    _hy2UpController = TextEditingController(
      text: p.hy2UpMbps > 0 ? '${p.hy2UpMbps}' : '',
    );
    _hy2DownController = TextEditingController(
      text: p.hy2DownMbps > 0 ? '${p.hy2DownMbps}' : '',
    );

    _uuidController = TextEditingController();
    _passwordController = TextEditingController();
    _usernameController = TextEditingController();
    _privateKeyController = TextEditingController();
    _presharedKeyController = TextEditingController();
    _obfsPasswordController = TextEditingController();

    _network = p.network;
    _tls = p.tls ?? (_protocol == 'trojan' || _protocol == 'hysteria2' || _protocol == 'tuic');
    _skipCertVerify = p.skipCertVerify;
    _vmessCipher = myPlanExternalVmessCiphers.contains(p.cipher)
        ? p.cipher
        : 'auto';
    _ssCipher = myPlanExternalSsCiphers.contains(p.cipher)
        ? p.cipher
        : myPlanExternalSsCiphers.first;
    _hy2Obfs = myPlanExternalHy2ObfsModes.contains(p.hy2Obfs) ? p.hy2Obfs : '';
    _tuicCc =
        myPlanExternalTuicCongestionControllers.contains(p.congestionController)
        ? p.congestionController
        : '';
    _tuicUdpMode = myPlanExternalTuicUdpRelayModes.contains(p.udpRelayMode)
        ? p.udpRelayMode
        : '';
  }

  @override
  void dispose() {
    _nameController.dispose();
    _serverController.dispose();
    _portController.dispose();
    _sniController.dispose();
    _hostController.dispose();
    _pathController.dispose();
    _fingerprintController.dispose();
    _alpnController.dispose();
    _flowController.dispose();
    _alterIdController.dispose();
    _realityPublicKeyController.dispose();
    _realityShortIdController.dispose();
    _wgAddressController.dispose();
    _wgMtuController.dispose();
    _wgPublicKeyController.dispose();
    _hy2UpController.dispose();
    _hy2DownController.dispose();
    _uuidController.dispose();
    _passwordController.dispose();
    _usernameController.dispose();
    _privateKeyController.dispose();
    _presharedKeyController.dispose();
    _obfsPasswordController.dispose();
    super.dispose();
  }

  List<String> get _networkOptionsForProtocol {
    return switch (_protocol) {
      'vless' => myPlanExternalVlessNetworks,
      'vmess' => myPlanExternalVmessNetworks,
      'trojan' => myPlanExternalTrojanNetworks,
      _ => const [''],
    };
  }

  bool get _supportsNetwork =>
      _protocol == 'vless' || _protocol == 'vmess' || _protocol == 'trojan';

  bool get _supportsTls =>
      _protocol == 'vless' ||
      _protocol == 'vmess' ||
      _protocol == 'trojan' ||
      _protocol == 'hysteria2' ||
      _protocol == 'tuic' ||
      _protocol == 'socks5' ||
      _protocol == 'http';

  MyPlanExternalNodeParams _buildParams() {
    final alpnList = [
      for (final part in _alpnController.text.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    ];
    final alterId = int.tryParse(_alterIdController.text.trim()) ?? 0;
    final wgMtu = int.tryParse(_wgMtuController.text.trim()) ?? 0;
    final hy2Up = int.tryParse(_hy2UpController.text.trim()) ?? 0;
    final hy2Down = int.tryParse(_hy2DownController.text.trim()) ?? 0;

    return MyPlanExternalNodeParams(
      network: _supportsNetwork ? _network : '',
      path: _supportsNetwork ? _pathController.text.trim() : '',
      host: _supportsNetwork ? _hostController.text.trim() : '',
      sni: _supportsTls ? _sniController.text.trim() : '',
      tls: _supportsTls ? _tls : null,
      skipCertVerify: _supportsTls && _skipCertVerify,
      alpn: _supportsTls ? alpnList : const [],
      fingerprint:
          (_protocol == 'vless' || _protocol == 'vmess' || _protocol == 'trojan')
          ? _fingerprintController.text.trim()
          : '',
      flow: _protocol == 'vless' ? _flowController.text.trim() : '',
      alterId: _protocol == 'vmess' ? alterId : 0,
      cipher: switch (_protocol) {
        'vmess' => _vmessCipher,
        'ss' => _ssCipher,
        _ => '',
      },
      wgAddress: _protocol == 'wireguard'
          ? _wgAddressController.text.trim()
          : '',
      wgMtu: _protocol == 'wireguard' ? wgMtu : 0,
      wgPublicKey: _protocol == 'wireguard'
          ? _wgPublicKeyController.text.trim()
          : '',
      hy2UpMbps: _protocol == 'hysteria2' ? hy2Up : 0,
      hy2DownMbps: _protocol == 'hysteria2' ? hy2Down : 0,
      hy2Obfs: _protocol == 'hysteria2' ? _hy2Obfs : '',
      congestionController: _protocol == 'tuic' ? _tuicCc : '',
      udpRelayMode: _protocol == 'tuic' ? _tuicUdpMode : '',
      realityPublicKey: _protocol == 'vless'
          ? _realityPublicKeyController.text.trim()
          : '',
      realityShortId: _protocol == 'vless'
          ? _realityShortIdController.text.trim()
          : '',
    );
  }

  MyPlanExternalNodeCredentialsInput? _buildCredentials() {
    if (_isEditing && !_replaceCredentials) {
      return null;
    }
    return MyPlanExternalNodeCredentialsInput(
      uuid: _uuidController.text.trim(),
      password: _passwordController.text.trim(),
      username: _usernameController.text.trim(),
      privateKey: _privateKeyController.text.trim(),
      presharedKey: _presharedKeyController.text.trim(),
      obfsPassword: _obfsPasswordController.text.trim(),
    );
  }

  String? _validateForm(int? parsedPort, MyPlanRoutingStrings strings) {
    final name = _nameController.text.trim();
    if (!isSafeMyPlanExternalNodeName(name)) {
      return strings.isZh
          ? '请输入合法的节点名称（1-64 字符，勿含逗号或换行）'
          : 'Enter a valid node name (1-64 chars)';
    }
    if (_serverController.text.trim().isEmpty) {
      return strings.isZh ? '请输入服务器地址' : 'Server host is required';
    }
    if (parsedPort == null || parsedPort < 1 || parsedPort > 65535) {
      return strings.isZh ? '端口须在 1-65535 之间' : 'Port must be 1-65535';
    }
    if (_protocol == 'wireguard') {
      if (_wgAddressController.text.trim().isEmpty ||
          _wgPublicKeyController.text.trim().isEmpty) {
        return strings.isZh
            ? 'WireGuard 需要填写本地接口地址与对端公钥'
            : 'WireGuard requires interface address and peer public key';
      }
    }
    if (!_isEditing || _replaceCredentials) {
      switch (_protocol) {
        case 'vless':
        case 'vmess':
        case 'tuic':
          if (_uuidController.text.trim().isEmpty) {
            return strings.isZh ? '请输入 UUID' : 'UUID is required';
          }
        case 'trojan':
        case 'ss':
        case 'hysteria2':
          if (_passwordController.text.trim().isEmpty) {
            return strings.isZh ? '请输入连接密码' : 'Password is required';
          }
        case 'wireguard':
          if (_privateKeyController.text.trim().isEmpty) {
            return strings.isZh ? '请输入本端私钥' : 'Private key is required';
          }
      }
    }
    return null;
  }

  Future<void> _handleSave() async {
    if (_saving) {
      return;
    }
    final strings = myPlanRoutingStrings(context);
    final parsedPort = int.tryParse(_portController.text.trim());
    final validationError = _validateForm(parsedPort, strings);
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }

    final input = MyPlanExternalNodeInput(
      id: widget.existing?.id,
      name: _nameController.text.trim(),
      protocol: _protocol,
      server: _serverController.text.trim(),
      port: parsedPort!,
      canActAsEgress: _canActAsEgress,
      params: _buildParams(),
      credentials: _buildCredentials(),
      replaceCredentials: _isEditing && _replaceCredentials,
    );

    setState(() {
      _saving = true;
      _error = null;
    });

    try {
      final MyPlanExternalNode saved;
      if (_isEditing && widget.onSubmitUpdate != null) {
        saved = await widget.onSubmitUpdate!(input);
      } else if (widget.onSubmitCreate != null) {
        saved = await widget.onSubmitCreate!(input);
      } else {
        throw StateError('Missing submit callback');
      }
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(_ExternalNodeFormOutcome(createdOrUpdated: saved));
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _saving = false;
        _error = describeMyPlanErrorDetail(error) ?? '$error';
      });
    }
  }

  Future<void> _handleDelete() async {
    final handler = widget.onSubmitDelete;
    final existing = widget.existing;
    if (_saving || handler == null || existing == null) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await handler();
      if (!mounted) {
        return;
      }
      Navigator.of(context).pop(_ExternalNodeFormOutcome(deletedId: existing.id));
    } catch (error) {
      if (!mounted) {
        return;
      }
      setState(() {
        _saving = false;
        _error = describeMyPlanErrorDetail(error) ?? '$error';
      });
    }
  }

  List<Widget> _buildCredentialRows(MyPlanRoutingStrings strings) {
    final rows = <Widget>[];
    if (_protocol == 'vless' || _protocol == 'vmess' || _protocol == 'tuic') {
      rows.add(
        FormRow(
          title: 'UUID',
          trailing: FormRowTextField(
            key: const Key('external_node_uuid_input'),
            controller: _uuidController,
            hintText: 'xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx',
          ),
        ),
      );
    }
    if (_protocol == 'socks5' || _protocol == 'http') {
      rows.add(
        FormRow(
          title: strings.isZh ? '用户名 (可选)' : 'Username (Optional)',
          trailing: FormRowTextField(
            key: const Key('external_node_username_input'),
            controller: _usernameController,
          ),
        ),
      );
    }
    if (_protocol == 'trojan' ||
        _protocol == 'ss' ||
        _protocol == 'hysteria2' ||
        _protocol == 'tuic' ||
        _protocol == 'socks5' ||
        _protocol == 'http') {
      rows.add(
        FormRow(
          title: (_protocol == 'socks5' || _protocol == 'http' || _protocol == 'tuic')
              ? (strings.isZh ? '密码 (可选)' : 'Password (Optional)')
              : (strings.isZh ? '密码' : 'Password'),
          trailing: FormRowTextField(
            key: const Key('external_node_password_input'),
            controller: _passwordController,
            obscureText: true,
          ),
        ),
      );
    }
    if (_protocol == 'wireguard') {
      rows.addAll([
        FormRow(
          title: strings.isZh ? '本端私钥' : 'Private Key',
          trailing: FormRowTextField(
            key: const Key('external_node_wg_privkey_input'),
            controller: _privateKeyController,
            obscureText: true,
          ),
        ),
        FormRow(
          title: strings.isZh ? '预共享密钥 (可选)' : 'Preshared Key',
          trailing: FormRowTextField(
            key: const Key('external_node_wg_psk_input'),
            controller: _presharedKeyController,
            obscureText: true,
          ),
        ),
      ]);
    }
    if (_protocol == 'hysteria2' && _hy2Obfs == 'salamander') {
      rows.add(
        FormRow(
          title: strings.isZh ? '混淆密码' : 'Obfs Password',
          trailing: FormRowTextField(
            key: const Key('external_node_obfs_password_input'),
            controller: _obfsPasswordController,
            obscureText: true,
          ),
        ),
      );
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final networkOptions = _networkOptionsForProtocol;
    final currentNetwork = networkOptions.contains(_network)
        ? _network
        : networkOptions.first;
    final showCredentialFields = !_isEditing || _replaceCredentials;

    return FormPage(
      title: _isEditing
          ? strings.editExternalNodeTitle
          : strings.addExternalNodeButton,
      error: _error,
      saving: _saving,
      onSave: _handleSave,
      children: [
        generateSection(
          footer: strings.canActAsEgressSubtitle,
          items: [
            FormRow(
              title: strings.externalNodeNameLabel,
              trailing: FormRowTextField(
                key: const Key('external_node_name_input'),
                controller: _nameController,
                hintText: strings.externalNodeNameHint,
              ),
            ),
            ListItem<String>.options(
              key: const Key('external_node_protocol_option'),
              title: Text(strings.externalNodeProtocolLabel),
              value: _protocol,
              options: myPlanExternalProtocols,
              textBuilder: formatMyPlanExternalProtocolLabel,
              onChanged: (next) {
                setState(() {
                  final prevDefault = _defaultPortForProtocol(_protocol);
                  _protocol = next;
                  if (_portController.text.trim() == '$prevDefault') {
                    _portController.text = '${_defaultPortForProtocol(next)}';
                  }
                  if (!networkOptions.contains(_network)) {
                    _network = '';
                  }
                });
              },
            ),
            FormRow(
              title: strings.externalNodeServerLabel,
              trailing: FormRowTextField(
                key: const Key('external_node_server_input'),
                controller: _serverController,
                hintText: strings.externalNodeServerHint,
                keyboardType: TextInputType.url,
              ),
            ),
            FormRow(
              title: strings.externalNodePortLabel,
              trailing: FormRowTextField(
                key: const Key('external_node_port_input'),
                controller: _portController,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              ),
            ),
            ListItem.toggle(
              key: const Key('external_node_egress_toggle'),
              title: Text(strings.canActAsEgressTitle),
              value: _canActAsEgress,
              onChanged: (val) => setState(() => _canActAsEgress = val),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          title: strings.externalCredentialsSectionTitle,
          footer: _isEditing
              ? strings.replaceCredentialsToggleSubtitle
              : null,
          items: [
            if (_isEditing && widget.existing!.hasCredentials)
              DecorationListItem(
                title: Text(
                  strings.externalCredentialSavedHint(
                    widget.existing!.credentialHint,
                  ),
                  style: AppTextStyle.footnote.of(context),
                ),
              ),
            if (_isEditing)
              ListItem.toggle(
                key: const Key('external_node_replace_creds_toggle'),
                title: Text(strings.replaceCredentialsToggleTitle),
                value: _replaceCredentials,
                onChanged: (val) => setState(() => _replaceCredentials = val),
              ),
            if (showCredentialFields) ..._buildCredentialRows(strings),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          title: strings.externalParamsSectionTitle,
          items: [
            if (_protocol == 'vmess') ...[
              ListItem<String>.options(
                key: const Key('external_node_vmess_cipher'),
                title: Text(strings.isZh ? '加密方式' : 'Cipher'),
                value: _vmessCipher,
                options: myPlanExternalVmessCiphers,
                textBuilder: formatMyPlanVmessCipherOptionLabel,
                onChanged: (val) => setState(() => _vmessCipher = val),
              ),
              FormRow(
                title: 'Alter ID',
                trailing: FormRowTextField(
                  key: const Key('external_node_alter_id_input'),
                  controller: _alterIdController,
                  hintText: '0',
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
            ],
            if (_protocol == 'ss')
              ListItem<String>.options(
                key: const Key('external_node_ss_cipher'),
                title: Text(strings.isZh ? '加密算法' : 'Cipher'),
                value: _ssCipher,
                options: myPlanExternalSsCiphers,
                textBuilder: formatMyPlanSsCipherOptionLabel,
                onChanged: (val) => setState(() => _ssCipher = val),
              ),
            if (_supportsNetwork) ...[
              ListItem<String>.options(
                key: const Key('external_node_network_option'),
                title: Text(strings.isZh ? '底层传输' : 'Network'),
                value: currentNetwork,
                options: networkOptions,
                textBuilder: (val) => formatMyPlanExternalNetworkOptionLabel(
                  val,
                  isZh: strings.isZh,
                ),
                onChanged: (val) => setState(() => _network = val),
              ),
              FormRow(
                title: 'Host',
                trailing: FormRowTextField(
                  key: const Key('external_node_host_input'),
                  controller: _hostController,
                  hintText: 'cdn.example.com',
                ),
              ),
              FormRow(
                title: 'Path',
                trailing: FormRowTextField(
                  key: const Key('external_node_path_input'),
                  controller: _pathController,
                  hintText: '/ws',
                ),
              ),
            ],
            if (_protocol == 'vless') ...[
              FormRow(
                title: 'Flow',
                trailing: FormRowTextField(
                  key: const Key('external_node_flow_input'),
                  controller: _flowController,
                  hintText: 'xtls-rprx-vision',
                ),
              ),
              FormRow(
                title: 'REALITY Public Key',
                trailing: FormRowTextField(
                  key: const Key('external_node_reality_pk_input'),
                  controller: _realityPublicKeyController,
                ),
              ),
              FormRow(
                title: 'REALITY Short ID',
                trailing: FormRowTextField(
                  key: const Key('external_node_reality_sid_input'),
                  controller: _realityShortIdController,
                ),
              ),
            ],
            if (_protocol == 'hysteria2') ...[
              FormRow(
                title: strings.isZh ? '上行 Mbps' : 'Up Mbps',
                trailing: FormRowTextField(
                  key: const Key('external_node_hy2_up_input'),
                  controller: _hy2UpController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
              FormRow(
                title: strings.isZh ? '下行 Mbps' : 'Down Mbps',
                trailing: FormRowTextField(
                  key: const Key('external_node_hy2_down_input'),
                  controller: _hy2DownController,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
              ListItem<String>.options(
                key: const Key('external_node_hy2_obfs_option'),
                title: Text(strings.isZh ? '混淆模式' : 'Obfs'),
                value: _hy2Obfs,
                options: myPlanExternalHy2ObfsModes,
                textBuilder: (val) =>
                    formatMyPlanHy2ObfsOptionLabel(val, isZh: strings.isZh),
                onChanged: (val) => setState(() => _hy2Obfs = val),
              ),
            ],
            if (_protocol == 'tuic') ...[
              ListItem<String>.options(
                key: const Key('external_node_tuic_cc_option'),
                title: Text(strings.isZh ? '拥塞控制' : 'Congestion'),
                value: _tuicCc,
                options: myPlanExternalTuicCongestionControllers,
                textBuilder: (val) =>
                    formatMyPlanTuicCcOptionLabel(val, isZh: strings.isZh),
                onChanged: (val) => setState(() => _tuicCc = val),
              ),
              ListItem<String>.options(
                key: const Key('external_node_tuic_udp_option'),
                title: const Text('UDP 模式'),
                value: _tuicUdpMode,
                options: myPlanExternalTuicUdpRelayModes,
                textBuilder: (val) =>
                    formatMyPlanTuicUdpModeOptionLabel(val, isZh: strings.isZh),
                onChanged: (val) => setState(() => _tuicUdpMode = val),
              ),
            ],
            if (_protocol == 'wireguard') ...[
              FormRow(
                title: strings.isZh ? '接口地址 (CIDR)' : 'Interface Address',
                trailing: FormRowTextField(
                  key: const Key('external_node_wg_addr_input'),
                  controller: _wgAddressController,
                  hintText: '10.0.0.2/32',
                ),
              ),
              FormRow(
                title: strings.isZh ? '对端公钥' : 'Peer Public Key',
                trailing: FormRowTextField(
                  key: const Key('external_node_wg_pubkey_input'),
                  controller: _wgPublicKeyController,
                ),
              ),
              FormRow(
                title: 'MTU',
                trailing: FormRowTextField(
                  key: const Key('external_node_wg_mtu_input'),
                  controller: _wgMtuController,
                  hintText: '1420',
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                ),
              ),
            ],
            if (_supportsTls) ...[
              ListItem.toggle(
                key: const Key('external_node_tls_toggle'),
                title: Text(strings.tlsEnabledTitle),
                value: _tls,
                onChanged: (val) => setState(() => _tls = val),
              ),
              FormRow(
                title: 'SNI',
                trailing: FormRowTextField(
                  key: const Key('external_node_sni_input'),
                  controller: _sniController,
                  hintText: 'example.com',
                ),
              ),
              if (_protocol == 'vless' ||
                  _protocol == 'vmess' ||
                  _protocol == 'trojan')
                FormRow(
                  title: 'Fingerprint',
                  trailing: FormRowTextField(
                    key: const Key('external_node_fp_input'),
                    controller: _fingerprintController,
                    hintText: 'chrome',
                  ),
                ),
              FormRow(
                title: 'ALPN',
                trailing: FormRowTextField(
                  key: const Key('external_node_alpn_input'),
                  controller: _alpnController,
                  hintText: 'h2, http/1.1',
                ),
              ),
              ListItem.toggle(
                key: const Key('external_node_skip_cert_toggle'),
                title: Text(strings.skipCertVerifyTitle),
                value: _skipCertVerify,
                onChanged: (val) => setState(() => _skipCertVerify = val),
              ),
            ],
          ],
        ),
        if (_isEditing && widget.onSubmitDelete != null) ...[
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: TonalButton(
              key: const Key('external_node_form_delete_button'),
              glyph: AppGlyphs.delete,
              label: strings.deleteExternalNodeButton,
              onPressed: _saving ? null : _handleDelete,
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
