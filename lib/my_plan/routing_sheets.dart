import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

import 'l10n.dart';
import 'local_routing.dart';
import 'models.dart';
import 'port_state.dart';
import 'ports.dart';
import 'routing_outbound_sheets.dart';
import 'routing_strings.dart';
import 'routing_tree_models.dart';
import 'state.dart';

class MyPlanVpnAccessConflictBanner extends ConsumerWidget {
  final bool visible;

  const MyPlanVpnAccessConflictBanner({super.key, required this.visible});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!visible) {
      return const SizedBox.shrink();
    }
    final strings = myPlanRoutingStrings(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(message: strings.vpnAccessConflictMessage),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: TonalButton(
            size: TonalButtonSize.bar,
            glyph: AppGlyphs.warning,
            label: strings.disableDefaultVpnAccessControl,
            onPressed: () {
              ref.read(vpnSettingProvider.notifier).update(
                (state) => state.copyWith(
                  accessControlProps: state.accessControlProps.copyWith(
                    enable: false,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class MyPlanGlobalSmartRoutingSheet extends ConsumerStatefulWidget {
  final MyPlanSession session;
  final MyPlanSmartRouting? initialRouting;
  final List<MyPlanNodeSummary> nodes;

  const MyPlanGlobalSmartRoutingSheet({
    super.key,
    required this.session,
    required this.initialRouting,
    required this.nodes,
  });

  @override
  ConsumerState<MyPlanGlobalSmartRoutingSheet> createState() =>
      _MyPlanGlobalSmartRoutingSheetState();
}

class _MyPlanGlobalSmartRoutingSheetState
    extends ConsumerState<MyPlanGlobalSmartRoutingSheet> {
  late bool _bypassManagedNodeIps;
  late bool _sshPort22Direct;
  late final TextEditingController _directEntriesController;
  late final TextEditingController _proxyEntriesController;
  late String _stunPolicy;
  late String _cnGeoipMode;
  late bool _clientIpv6Enabled;
  late int _privacyCheckIntervalHours;
  late Map<String, String> _aiRoutes;
  var _loading = false;
  var _saving = false;
  String? _error;
  CancelToken? _loadToken;
  CancelToken? _saveToken;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialRouting ?? const MyPlanSmartRouting();
    _bypassManagedNodeIps = initial.bypassManagedNodeIps;
    _sshPort22Direct = initial.sshPort22Direct;
    _directEntriesController = TextEditingController(
      text: initial.directEntries.join('\n'),
    );
    _proxyEntriesController = TextEditingController(
      text: initial.proxyEntries.join('\n'),
    );
    _stunPolicy = initial.stunPolicy;
    _cnGeoipMode = initial.cnGeoipMode;
    _clientIpv6Enabled = initial.clientIpv6Enabled;
    _privacyCheckIntervalHours = initial.privacyCheckIntervalHours;
    _aiRoutes = {
      for (final slot in myPlanAiSlotKeys) slot: initial.aiRouteOf(slot),
    };
    if (widget.initialRouting == null) {
      unawaited(_loadRemote());
    }
  }

  @override
  void dispose() {
    _loadToken?.cancel();
    _saveToken?.cancel();
    _directEntriesController.dispose();
    _proxyEntriesController.dispose();
    super.dispose();
  }

  Future<void> _loadRemote() async {
    final token = CancelToken();
    _loadToken = token;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched = await ref
          .read(myPlanRepositoryProvider)
          .smartRouting(widget.session, cancelToken: token);
      if (!mounted || token.isCancelled) {
        return;
      }
      setState(() {
        _bypassManagedNodeIps = fetched.bypassManagedNodeIps;
        _sshPort22Direct = fetched.sshPort22Direct;
        _directEntriesController.text = fetched.directEntries.join('\n');
        _proxyEntriesController.text = fetched.proxyEntries.join('\n');
        _stunPolicy = fetched.stunPolicy;
        _cnGeoipMode = fetched.cnGeoipMode;
        _clientIpv6Enabled = fetched.clientIpv6Enabled;
        _privacyCheckIntervalHours = fetched.privacyCheckIntervalHours;
        _aiRoutes = {
          for (final slot in myPlanAiSlotKeys) slot: fetched.aiRouteOf(slot),
        };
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

  String _nodeName(String nodeId) {
    for (final node in widget.nodes) {
      if (node.nodeId == nodeId) {
        return node.countryEmoji.isEmpty
            ? node.name
            : '${node.countryEmoji} ${node.name}';
      }
    }
    return nodeId;
  }

  List<String> _optionsForSlot(String currentValue) {
    final base = <String>[
      'follow_proxy',
      'direct',
      'reject',
      for (final node in widget.nodes) 'node:${node.nodeId}',
    ];
    if (!base.contains(currentValue)) {
      base.add(currentValue);
    }
    return base;
  }

  Future<void> _handleSave() async {
    if (_saving || _loading) {
      return;
    }
    final strings = myPlanRoutingStrings(context);
    final entries = parseMyPlanEntryLines(_directEntriesController.text);
    final invalid = validateMyPlanHostEntries(entries);
    if (invalid != null) {
      setState(() => _error = strings.invalidEntryError(invalid));
      return;
    }
    final proxyEntries = parseMyPlanEntryLines(_proxyEntriesController.text);
    final invalidProxy = validateMyPlanHostEntries(proxyEntries);
    if (invalidProxy != null) {
      setState(() => _error = strings.invalidEntryError(invalidProxy));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final token = CancelToken();
    _saveToken = token;
    try {
      final payload = MyPlanSmartRouting(
        bypassManagedNodeIps: _bypassManagedNodeIps,
        sshPort22Direct: _sshPort22Direct,
        directEntries: entries,
        proxyEntries: proxyEntries,
        stunPolicy: _stunPolicy,
        cnGeoipMode: _cnGeoipMode,
        clientIpv6Enabled: _clientIpv6Enabled,
        privacyCheckIntervalHours: _privacyCheckIntervalHours,
        aiRoutes: Map.unmodifiable(_aiRoutes),
      );
      await ref
          .read(myPlanRepositoryProvider)
          .saveSmartRouting(widget.session, payload, cancelToken: token);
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

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    return FormPage(
      title: strings.globalEntryTitle,
      onSave: _handleSave,
      saving: _saving || _loading,
      error: _error,
      children: [
        generateSection(
          items: [
            DecorationListItem(
              leading: const GlyphIcon(AppGlyphs.info),
              title: Text(strings.globalScopeBanner),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          items: [
            ListItem.toggle(
              title: Text(strings.bypassManagedNodeIpsTitle),
              subtitle: Text(strings.bypassManagedNodeIpsSubtitle),
              value: _bypassManagedNodeIps,
              onChanged: (value) =>
                  setState(() => _bypassManagedNodeIps = value),
            ),
            ListItem.toggle(
              title: Text(strings.sshPort22DirectTitle),
              subtitle: Text(strings.sshPort22DirectSubtitle),
              value: _sshPort22Direct,
              onChanged: (value) => setState(() => _sshPort22Direct = value),
            ),
          ],
        ),
        generateSection(
          title: strings.globalDirectEntriesTitle,
          items: [
            DecorationListItem(
              title: TextField(
                key: const ValueKey('my_plan_global_direct_entries'),
                controller: _directEntriesController,
                minLines: 3,
                maxLines: 8,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: InputDecoration.collapsed(
                  border: const NoInputBorder(),
                  hintText: strings.entriesHint,
                ),
              ),
            ),
          ],
        ),
        generateSection(
          title: strings.globalProxyEntriesTitle,
          footer: strings.globalProxyEntriesHelper,
          items: [
            DecorationListItem(
              title: TextField(
                key: const ValueKey('my_plan_global_proxy_entries'),
                controller: _proxyEntriesController,
                minLines: 2,
                maxLines: 8,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: InputDecoration.collapsed(
                  border: const NoInputBorder(),
                  hintText: strings.entriesHint,
                ),
              ),
            ),
          ],
        ),
        generateSection(
          title: strings.advancedPrivacySectionTitle,
          items: [
            ListItem<String>.options(
              key: const ValueKey('my_plan_global_stun_policy'),
              title: Text(strings.stunPolicyTitle),
              subtitle: Text(strings.stunPolicyHelper),
              options: myPlanStunPolicies,
              value: _stunPolicy,
              textBuilder: strings.stunPolicyLabel,
              onChanged: (policy) => setState(() => _stunPolicy = policy),
            ),
            ListItem<String>.options(
              key: const ValueKey('my_plan_global_cn_geoip_mode'),
              title: Text(strings.cnGeoipModeTitle),
              subtitle: Text(strings.cnGeoipModeHelper),
              options: myPlanCnGeoipModes,
              value: _cnGeoipMode,
              textBuilder: strings.cnGeoipModeLabel,
              onChanged: (mode) => setState(() => _cnGeoipMode = mode),
            ),
            ListItem.toggle(
              key: const ValueKey('my_plan_global_client_ipv6_toggle'),
              title: Text(strings.clientIpv6EnabledTitle),
              subtitle: Text(strings.clientIpv6EnabledHelper),
              value: _clientIpv6Enabled,
              onChanged: (enabled) =>
                  setState(() => _clientIpv6Enabled = enabled),
            ),
            ListItem<int>.options(
              key: const ValueKey('my_plan_global_privacy_interval'),
              title: Text(strings.privacyCheckIntervalTitle),
              subtitle: Text(strings.privacyCheckIntervalHelper),
              options: myPlanPrivacyCheckIntervals,
              value: _privacyCheckIntervalHours,
              textBuilder: strings.privacyCheckIntervalLabel,
              onChanged: (hours) =>
                  setState(() => _privacyCheckIntervalHours = hours),
            ),
          ],
        ),
        generateSection(
          title: strings.globalAiSectionTitle,
          items: [
            for (final slot in myPlanAiSlotKeys)
              ListItem<String>.options(
                title: Text(strings.aiSlotTitle(slot)),
                options: _optionsForSlot(_aiRoutes[slot] ?? 'follow_proxy'),
                value: _aiRoutes[slot] ?? 'follow_proxy',
                textBuilder: (route) =>
                    strings.globalAiRouteLabel(route, _nodeName),
                onChanged: (route) => setState(() => _aiRoutes[slot] = route),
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

class MyPlanLocalRoutingFormSheet extends ConsumerStatefulWidget {
  const MyPlanLocalRoutingFormSheet({super.key});

  @override
  ConsumerState<MyPlanLocalRoutingFormSheet> createState() =>
      _MyPlanLocalRoutingFormSheetState();
}

class _MyPlanLocalRoutingFormSheetState
    extends ConsumerState<MyPlanLocalRoutingFormSheet> {
  late String _anthropicMode;
  late String _openaiMode;
  late String _geminiMode;
  late String _othersMode;
  late final TextEditingController _localDirectController;
  late final TextEditingController _localProxyController;
  String? _error;

  @override
  void initState() {
    super.initState();
    final local = ref.read(myPlanPortSettingsProvider).localRouting;
    _anthropicMode = local.anthropicMode;
    _openaiMode = local.openaiMode;
    _geminiMode = local.geminiMode;
    _othersMode = local.othersMode;
    _localDirectController = TextEditingController(
      text: local.localDirectEntries.join('\n'),
    );
    _localProxyController = TextEditingController(
      text: local.localProxyEntries.join('\n'),
    );
  }

  @override
  void dispose() {
    _localDirectController.dispose();
    _localProxyController.dispose();
    super.dispose();
  }

  String _modeOf(String slot) => switch (slot) {
    'anthropic' => _anthropicMode,
    'openai' => _openaiMode,
    'gemini' => _geminiMode,
    'others' => _othersMode,
    _ => 'inherit',
  };

  void _setMode(String slot, String mode) {
    setState(() {
      switch (slot) {
        case 'anthropic':
          _anthropicMode = mode;
        case 'openai':
          _openaiMode = mode;
        case 'gemini':
          _geminiMode = mode;
        case 'others':
          _othersMode = mode;
      }
    });
  }

  void _handleSave() {
    final strings = myPlanRoutingStrings(context);
    final directEntries = parseMyPlanEntryLines(_localDirectController.text);
    final invalidDirect = validateMyPlanHostEntries(directEntries);
    if (invalidDirect != null) {
      setState(() => _error = strings.invalidEntryError(invalidDirect));
      return;
    }
    final proxyEntries = parseMyPlanEntryLines(_localProxyController.text);
    final invalidProxy = validateMyPlanHostEntries(proxyEntries);
    if (invalidProxy != null) {
      setState(() => _error = strings.invalidEntryError(invalidProxy));
      return;
    }
    ref.read(myPlanPortSettingsProvider.notifier).update(
      (state) => state.copyWith(
        localRouting: state.localRouting.copyWith(
          anthropicMode: _anthropicMode,
          openaiMode: _openaiMode,
          geminiMode: _geminiMode,
          othersMode: _othersMode,
          localDirectEntries: directEntries,
          localProxyEntries: proxyEntries,
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  void _handleReset() {
    ref.read(myPlanPortSettingsProvider.notifier).update(
      (state) => state.copyWith(
        localRouting: state.localRouting.copyWith(
          anthropicMode: 'inherit',
          openaiMode: 'inherit',
          geminiMode: 'inherit',
          othersMode: 'inherit',
          localDirectEntries: const [],
          localProxyEntries: const [],
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    return FormPage(
      title: strings.localRulesEntryTitle,
      onSave: _handleSave,
      error: _error,
      children: [
        generateSection(
          items: [
            DecorationListItem(
              leading: const GlyphIcon(AppGlyphs.info),
              title: Text(strings.localScopeFooter),
            ),
          ],
        ),
        generateSection(
          title: strings.localAiSectionTitle,
          items: [
            for (final slot in myPlanAiSlotKeys)
              ListItem<String>.options(
                title: Text(strings.aiSlotTitle(slot)),
                options: myPlanLocalAiModes,
                value: _modeOf(slot),
                textBuilder: strings.localAiModeLabel,
                onChanged: (mode) => _setMode(slot, mode),
              ),
          ],
        ),
        generateSection(
          title: strings.localDirectEntriesTitle,
          items: [
            DecorationListItem(
              title: TextField(
                key: const ValueKey('my_plan_local_direct_entries'),
                controller: _localDirectController,
                minLines: 2,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: InputDecoration.collapsed(
                  border: const NoInputBorder(),
                  hintText: strings.entriesHint,
                ),
              ),
            ),
          ],
        ),
        generateSection(
          title: strings.localProxyEntriesTitle,
          items: [
            DecorationListItem(
              title: TextField(
                key: const ValueKey('my_plan_local_proxy_entries'),
                controller: _localProxyController,
                minLines: 2,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: InputDecoration.collapsed(
                  border: const NoInputBorder(),
                  hintText: strings.entriesHint,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          items: [
            FormRow(
              title: strings.resetLocalOverrides,
              onPressed: _handleReset,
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

class MyPlanAppRoutingSheet extends ConsumerStatefulWidget {
  final String? targetMode;

  const MyPlanAppRoutingSheet({super.key, this.targetMode});

  @override
  ConsumerState<MyPlanAppRoutingSheet> createState() =>
      _MyPlanAppRoutingSheetState();
}

class _MyPlanAppRoutingSheetState extends ConsumerState<MyPlanAppRoutingSheet> {
  final _manualPackageController = TextEditingController();
  String _searchQuery = '';
  String? _packageError;
  var _loadingPackages = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(packagesProvider).isEmpty) {
      unawaited(_loadInstalledPackages());
    }
  }

  @override
  void dispose() {
    _manualPackageController.dispose();
    super.dispose();
  }

  Future<void> _loadInstalledPackages() async {
    setState(() => _loadingPackages = true);
    try {
      await ref.read(systemActionProvider.notifier).getPackages();
    } catch (_) {
      // Manual package input remains available when package query fails.
    } finally {
      if (mounted) {
        setState(() => _loadingPackages = false);
      }
    }
  }

  void _setAppMode(String packageName, String mode) {
    ref.read(myPlanPortSettingsProvider.notifier).update(
      (state) => state.copyWith(
        localRouting: state.localRouting.withAppRoutingMode(packageName, mode),
      ),
    );
  }

  void _handleAddManualPackage() {
    final strings = myPlanRoutingStrings(context);
    final raw = _manualPackageController.text.trim();
    if (!isValidAndroidPackageName(raw)) {
      setState(() => _packageError = strings.invalidPackageError(raw));
      return;
    }
    setState(() => _packageError = null);
    _manualPackageController.clear();
    final target = widget.targetMode;
    if (target == 'global' || target == 'direct') {
      _setAppMode(raw, target!);
      return;
    }
    final current = ref
        .read(myPlanPortSettingsProvider)
        .localRouting
        .appModeOf(raw);
    if (current == 'rule') {
      _setAppMode(raw, 'direct');
    }
  }

  List<({String packageName, String label})> _mergedAppEntries(
    List<Package> installed,
    Map<String, String> configured,
  ) {
    final byPkg = <String, String>{
      for (final pkg in installed) pkg.packageName: pkg.label,
    };
    for (final configuredPkg in configured.keys) {
      byPkg.putIfAbsent(configuredPkg, () => configuredPkg);
    }
    final query = _searchQuery.trim().toLowerCase();
    final entries = [
      for (final entry in byPkg.entries)
        if (query.isEmpty ||
            entry.key.toLowerCase().contains(query) ||
            entry.value.toLowerCase().contains(query))
          (packageName: entry.key, label: entry.value),
    ];
    final target = widget.targetMode;
    entries.sort((a, b) {
      if (target != null) {
        final inTargetA = configured[a.packageName] == target;
        final inTargetB = configured[b.packageName] == target;
        if (inTargetA != inTargetB) {
          return inTargetA ? -1 : 1;
        }
      }
      final activeA = configured.containsKey(a.packageName);
      final activeB = configured.containsKey(b.packageName);
      if (activeA != activeB) {
        return activeA ? -1 : 1;
      }
      return a.label.compareTo(b.label);
    });
    return entries;
  }

  Widget _buildAppRow(
    ({String packageName, String label}) app,
    MyPlanLocalRouting localRouting,
    MyPlanRoutingStrings strings,
  ) {
    final target = widget.targetMode;
    final appMode = localRouting.appModeOf(app.packageName);
    if (target == 'global' || target == 'direct') {
      final otherHint = target == 'global' && appMode == 'direct'
          ? (strings.isZh ? ' (当前为强制直连)' : ' (Forced Direct)')
          : (target == 'direct' && appMode == 'global'
                ? (strings.isZh ? ' (当前为强制全局)' : ' (Forced Global)')
                : '');
      return ListItem.toggle(
        key: ValueKey('my_plan_app_${app.packageName}'),
        leading: const GlyphIcon(AppGlyphs.appsList),
        title: Text(app.label),
        subtitle: Text('${app.packageName}$otherHint'),
        value: appMode == target,
        onChanged: (enabled) =>
            _setAppMode(app.packageName, enabled ? target! : 'rule'),
      );
    }
    return ListItem<String>.options(
      key: ValueKey('my_plan_app_${app.packageName}'),
      leading: const GlyphIcon(AppGlyphs.appsList),
      title: Text(app.label),
      subtitle: Text(app.packageName),
      options: myPlanAppRouteModes,
      value: appMode,
      textBuilder: strings.appRouteModeLabel,
      onChanged: (mode) => _setAppMode(app.packageName, mode),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final localizations = context.appLocalizations;
    final accessControlEnabled = ref.watch(
      vpnSettingProvider.select((state) => state.accessControlProps.enable),
    );
    final installedPackages = ref.watch(packagesProvider);
    final localRouting = ref.watch(
      myPlanPortSettingsProvider.select((state) => state.localRouting),
    );
    final appEntries = _mergedAppEntries(
      installedPackages,
      localRouting.appRoutingModes,
    );
    final sheetTitle = switch (widget.targetMode) {
      'global' => strings.isZh ? '强制全局应用' : 'Forced Global Apps',
      'direct' => strings.isZh ? '强制直连应用' : 'Forced Direct Apps',
      _ => strings.appRoutingEntryTitle,
    };
    final manualFooter = switch (widget.targetMode) {
      'global' =>
        strings.isZh
            ? '开启后的应用无视一切分流规则，始终走默认代理配置。'
            : 'Enabled apps ignore all routing rules and always use the default proxy profile.',
      'direct' =>
        strings.isZh
            ? '开启后的应用无视一切分流规则，始终直连。'
            : 'Enabled apps ignore all routing rules and always connect directly.',
      _ => strings.localScopeFooter,
    };

    return Scaffold(
      isLoading: _loadingPackages,
      title: sheetTitle,
      searchState: AppBarSearchState(
        onSearch: (value) => setState(() => _searchQuery = value),
      ),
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
              MyPlanVpnAccessConflictBanner(visible: accessControlEnabled),
              ErrorBanner(message: _packageError),
              generateSection(
                title: strings.manualPackageSectionTitle,
                last: appEntries.isEmpty,
                footer: manualFooter,
                items: [
                  FormRow(
                    title: strings.manualPackageFieldTitle,
                    invalid: _packageError != null,
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: FormRowTextField(
                            controller: _manualPackageController,
                            hintText: strings.manualPackageHint,
                            autocorrect: false,
                            onChanged: (_) {
                              if (_packageError != null) {
                                setState(() => _packageError = null);
                              }
                            },
                            onFieldSubmitted: (_) => _handleAddManualPackage(),
                          ),
                        ),
                        EntryButton.add(onPressed: _handleAddManualPackage),
                      ],
                    ),
                  ),
                ],
              ),
              if (appEntries.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: NullStatus(
                    label: localizations.noData,
                    illustration: NullStatusIllustration.apps,
                  ),
                )
              else
                generateSection(
                  items: [
                    for (final app in appEntries)
                      _buildAppRow(app, localRouting, strings),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class MyPlanAndroidGlobalOverrideSheet extends ConsumerStatefulWidget {
  const MyPlanAndroidGlobalOverrideSheet({super.key});

  @override
  ConsumerState<MyPlanAndroidGlobalOverrideSheet> createState() =>
      _MyPlanAndroidGlobalOverrideSheetState();
}

class _MyPlanAndroidGlobalOverrideSheetState
    extends ConsumerState<MyPlanAndroidGlobalOverrideSheet> {
  late String _mode;
  late bool _syncExceptions;
  late final TextEditingController _globalDirectController;
  late final TextEditingController _directProxyController;
  String? _error;

  @override
  void initState() {
    super.initState();
    final local = ref.read(myPlanPortSettingsProvider).localRouting;
    _mode = local.androidGlobalOverride;
    _syncExceptions = local.syncExceptionsWithPortsAndLocal;
    _globalDirectController = TextEditingController(
      text: local.androidGlobalDirectExceptions.join('\n'),
    );
    _directProxyController = TextEditingController(
      text: local.androidDirectProxyExceptions.join('\n'),
    );
  }

  @override
  void dispose() {
    _globalDirectController.dispose();
    _directProxyController.dispose();
    super.dispose();
  }

  void _handleSave() {
    final strings = myPlanRoutingStrings(context);
    final globalDirectEntries = parseMyPlanEntryLines(
      _globalDirectController.text,
    );
    final invalidGlobalDirect = validateMyPlanExceptionEntries(
      globalDirectEntries,
    );
    if (invalidGlobalDirect != null) {
      setState(
        () => _error = strings.invalidExceptionError(invalidGlobalDirect),
      );
      return;
    }
    final directProxyEntries = parseMyPlanEntryLines(
      _directProxyController.text,
    );
    final invalidDirectProxy = validateMyPlanExceptionEntries(
      directProxyEntries,
    );
    if (invalidDirectProxy != null) {
      setState(
        () => _error = strings.invalidExceptionError(invalidDirectProxy),
      );
      return;
    }
    ref.read(myPlanPortSettingsProvider.notifier).update(
      (state) => state.copyWith(
        localRouting: state.localRouting.copyWith(
          androidGlobalOverride: _mode,
          androidGlobalDirectExceptions: globalDirectEntries,
          androidDirectProxyExceptions: directProxyEntries,
          syncExceptionsWithPortsAndLocal: _syncExceptions,
        ),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    return FormPage(
      title: strings.androidGlobalOverrideTitle,
      onSave: _handleSave,
      error: _error,
      children: [
        generateSection(
          footer: strings.localScopeFooter,
          items: [
            for (final mode in myPlanAndroidGlobalOverrides)
              ListItem(
                key: Key('android_override_mode_$mode'),
                onTap: () => setState(() => _mode = mode),
                leading: GlyphIcon(
                  _mode == mode ? AppGlyphs.checkCircle : AppGlyphs.connections,
                  color: _mode == mode
                      ? context.colorScheme.primary
                      : context.colorScheme.onSurfaceVariant,
                ),
                title: Text(strings.androidGlobalModeLabel(mode)),
              ),
          ],
        ),
        generateSection(
          title: strings.androidGlobalDirectExceptionsTitle,
          items: [
            DecorationListItem(
              title: TextField(
                key: const Key('android_global_direct_exceptions_field'),
                controller: _globalDirectController,
                minLines: 2,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: InputDecoration.collapsed(
                  border: const NoInputBorder(),
                  hintText: strings.androidExceptionEntriesHint,
                ),
              ),
            ),
          ],
        ),
        generateSection(
          title: strings.androidDirectProxyExceptionsTitle,
          items: [
            DecorationListItem(
              title: TextField(
                key: const Key('android_direct_proxy_exceptions_field'),
                controller: _directProxyController,
                minLines: 2,
                maxLines: 6,
                keyboardType: TextInputType.multiline,
                autocorrect: false,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() => _error = null);
                  }
                },
                decoration: InputDecoration.collapsed(
                  border: const NoInputBorder(),
                  hintText: strings.androidExceptionEntriesHint,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        generateSection(
          items: [
            ListItem.toggle(
              key: const Key('android_sync_exceptions_toggle'),
              title: Text(strings.syncExceptionsToggleTitle),
              subtitle: Text(strings.syncExceptionsToggleSubtitle),
              value: _syncExceptions,
              onChanged: (value) => setState(() => _syncExceptions = value),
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

class MyPlanFailClosedBadge extends StatelessWidget {
  final String label;

  const MyPlanFailClosedBadge({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colorScheme.errorContainer,
        shape: AppShape.sm,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.caption2
              .of(context, emphasized: true)
              .copyWith(color: colorScheme.onErrorContainer),
        ),
      ),
    );
  }
}

List<MyPlanNodeSummary> resolveMyPlanEntryNodes(
  List<MyPlanNodeSummary> nodes,
) {
  final edges = nodes
      .where((node) => node.canActAsEntry && node.role.trim().toLowerCase() != 'egress')
      .toList();
  return edges.isNotEmpty ? edges : nodes;
}

List<MyPlanNodeSummary> resolveMyPlanCandidateExits(
  List<MyPlanNodeSummary> nodes,
  String activeEntryId,
) {
  return [
    for (final node in nodes)
      if (node.isEgressCapable && node.nodeId != activeEntryId) node,
  ];
}

class MyPlanAnthropicBlockedCallout extends StatelessWidget {
  final MyPlanAnthropicGuard guard;
  final MyPlanRoutingStrings strings;

  const MyPlanAnthropicBlockedCallout({
    super.key,
    required this.guard,
    required this.strings,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final detail = guard.reason.isNotEmpty
        ? guard.reason
        : strings.anthropicFailClosedHint;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: colorScheme.errorContainer,
        shape: AppShape.lg.copyWith(
          side: BorderSide(color: colorScheme.error.withValues(alpha: 0.7)),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 10,
          children: [
            GlyphIcon(
              AppGlyphs.warning,
              size: 20,
              color: colorScheme.onErrorContainer,
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Row(
                    spacing: 8,
                    children: [
                      Expanded(
                        child: Text(
                          strings.anthropicAutoBlockedBannerTitle,
                          style: AppTextStyle.footnote
                              .of(context, emphasized: true)
                              .copyWith(color: colorScheme.onErrorContainer),
                        ),
                      ),
                      MyPlanFailClosedBadge(
                        label: strings.anthropicAutoBlockedBadge,
                      ),
                    ],
                  ),
                  Text(
                    detail,
                    style: AppTextStyle.caption1
                        .of(context)
                        .copyWith(color: colorScheme.onErrorContainer),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyPlanSceneRouteSheet extends StatefulWidget {
  final String scopeKey;
  final String scopeTitle;
  final String initialAction;
  final String initialOutboundId;
  final String defaultOutboundId;
  final List<MyPlanOutboundProfile> outboundProfiles;
  final List<MyPlanNodeSummary> nodes;
  final List<MyPlanExternalNode> externalNodes;
  final MyPlanAnthropicGuard? anthropicGuard;

  const MyPlanSceneRouteSheet({
    super.key,
    required this.scopeKey,
    required this.scopeTitle,
    this.initialAction = 'inherit',
    this.initialOutboundId = '',
    required this.defaultOutboundId,
    required this.outboundProfiles,
    required this.nodes,
    this.externalNodes = const [],
    this.anthropicGuard,
  });

  @override
  State<MyPlanSceneRouteSheet> createState() => _MyPlanSceneRouteSheetState();
}

class _MyPlanSceneRouteSheetState extends State<MyPlanSceneRouteSheet> {
  late String _action;
  late String _outboundId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _action = MyPlanSceneRoute.normalizeAction(widget.initialAction);
    _outboundId = widget.initialOutboundId.trim();
    if (_action == 'custom' &&
        !widget.outboundProfiles.any((ob) => ob.id == _outboundId)) {
      _outboundId = widget.outboundProfiles.isNotEmpty
          ? widget.outboundProfiles.first.id
          : '';
    }
  }

  void _handleSave() {
    final strings = myPlanRoutingStrings(context);
    var finalOutboundId = _outboundId;
    if (_action == 'custom') {
      if (finalOutboundId.isEmpty && widget.outboundProfiles.isNotEmpty) {
        finalOutboundId = widget.outboundProfiles.first.id;
      }
      if (finalOutboundId.isEmpty) {
        setState(() => _error = strings.noOutboundProfilesHint);
        return;
      }
    } else {
      finalOutboundId = '';
    }
    Navigator.of(context).pop(
      MyPlanSceneRoute(action: _action, outboundId: finalOutboundId),
    );
  }

  String _actionSubtitle(String action, MyPlanRoutingStrings strings) {
    return switch (action) {
      'inherit' => () {
        final def = widget.outboundProfiles
            .where((ob) => ob.id == widget.defaultOutboundId)
            .firstOrNull ??
            widget.outboundProfiles.firstOrNull;
        if (def == null) {
          return strings.isZh ? '跟随默认主出站配置' : 'Route via default outbound';
        }
        return strings.isZh
            ? '跟随默认：${def.name}'
            : 'Follow default: ${def.name}';
      }(),
      'custom' => strings.isZh
          ? '为该分流单独绑定一个已定义的节点配置'
          : 'Bind a specific outbound configuration',
      'direct' => strings.isZh
          ? '不经代理直接连接目标网络'
          : 'Connect directly without proxy',
      'reject' => strings.isZh
          ? '匹配后直接丢弃请求'
          : 'Block matching requests',
      _ => '',
    };
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final colorScheme = context.colorScheme;
    final guard = widget.anthropicGuard;
    final showAnthropicAutoBlocked =
        widget.scopeKey == 'AI-Anthropic' &&
        guard != null &&
        guard.autoBlocked;

    return FormPage(
      title: strings.chainEditorSheetTitle(widget.scopeTitle),
      error: _error,
      onSave: _handleSave,
      children: [
        if (showAnthropicAutoBlocked) ...[
          MyPlanAnthropicBlockedCallout(
            key: Key('scene_sheet_${widget.scopeKey}_blocked_callout'),
            guard: guard,
            strings: strings,
          ),
          const SizedBox(height: 16),
        ],
        generateSection(
          title: strings.actionSectionTitle,
          items: [
            for (final action in myPlanRoutingTreeSceneActions)
              ListItem(
                key: Key('scene_sheet_${widget.scopeKey}_action_$action'),
                title: Text(formatMyPlanSceneActionLabel(action)),
                subtitle: Text(_actionSubtitle(action, strings)),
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
                        widget.outboundProfiles.isNotEmpty) {
                      _outboundId = widget.outboundProfiles.first.id;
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
              if (widget.outboundProfiles.isEmpty)
                DecorationListItem(
                  key: Key('scene_sheet_${widget.scopeKey}_no_outbounds'),
                  title: Text(
                    strings.noOutboundProfilesHint,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                )
              else
                for (final profile in widget.outboundProfiles)
                  ListItem(
                    key: Key(
                      'scene_sheet_${widget.scopeKey}_outbound_${profile.id}',
                    ),
                    title: Row(
                      spacing: 6,
                      children: [
                        Flexible(
                          child: Text(
                            profile.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (profile.id == widget.defaultOutboundId)
                          Text(
                            strings.isZh ? '默认' : 'Default',
                            style: AppTextStyle.caption2
                                .of(context, emphasized: true)
                                .copyWith(color: colorScheme.primary),
                          ),
                      ],
                    ),
                    subtitle: Text(
                      describeMyPlanOutboundChainSummary(
                        profile,
                        nodes: widget.nodes,
                        externalNodes: widget.externalNodes,
                        strings: strings,
                      ),
                    ),
                    trailing: _outboundId == profile.id
                        ? GlyphIcon(
                            AppGlyphs.checkCircle,
                            color: colorScheme.primary,
                          )
                        : null,
                    onTap: () => setState(() {
                      _outboundId = profile.id;
                      _error = null;
                    }),
                  ),
            ],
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
