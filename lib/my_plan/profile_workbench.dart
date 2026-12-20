import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';

import 'l10n.dart';
import 'models.dart';
import 'port_state.dart';
import 'profile_api.dart';
import 'profile_json_sheets.dart';
import 'profile_models.dart';
import 'profile_rule_editor_sheet.dart';
import 'profile_strings.dart';
import 'profile_workbench_cards.dart';
import 'state.dart';

export 'profile_workbench_cards.dart';

class MyPlanProfileWorkbench extends ConsumerStatefulWidget {
  final MyPlanSession session;
  final List<MyPlanNodeSummary> nodes;
  final Profile? matchedProfile;
  final Future<void> Function() onSyncMatchedProfile;
  final bool? isAndroidOverride;
  final bool? isDesktopOverride;

  const MyPlanProfileWorkbench({
    super.key,
    required this.session,
    required this.nodes,
    required this.matchedProfile,
    required this.onSyncMatchedProfile,
    this.isAndroidOverride,
    this.isDesktopOverride,
  });

  @override
  ConsumerState<MyPlanProfileWorkbench> createState() =>
      _MyPlanProfileWorkbenchState();
}

class _MyPlanProfileWorkbenchState
    extends ConsumerState<MyPlanProfileWorkbench> {
  List<MyPlanRoutingProfile>? _localProfiles;
  var _dirty = false;
  var _fromCache = false;
  var _isBusy = false;
  String? _error;
  String? _notice;

  Map<String, String> get _nodeDisplayNames => {
    for (final node in widget.nodes)
      node.nodeId: node.countryEmoji.isEmpty
          ? node.name
          : '${node.countryEmoji} ${node.name}',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncNodeNamesToLocalRouting();
      final current = ref.read(myPlanRoutingProfilesProvider(widget.session));
      if (current case AsyncData(:final value)) {
        _hydrateFromRemote(value);
      }
    });
  }

  @override
  void didUpdateWidget(covariant MyPlanProfileWorkbench oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nodes != widget.nodes) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _syncNodeNamesToLocalRouting();
        }
      });
    }
    if (oldWidget.session != widget.session) {
      _localProfiles = null;
      _dirty = false;
      _fromCache = false;
      _error = null;
      _notice = null;
    }
  }

  void _syncNodeNamesToLocalRouting() {
    final names = _nodeDisplayNames;
    if (names.isEmpty) {
      return;
    }
    ref.read(myPlanPortSettingsProvider.notifier).update((state) {
      return state.copyWith(
        localRouting: state.localRouting.copyWith(nodeDisplayNames: names),
      );
    });
  }

  void _hydrateFromRemote(MyPlanProfileListResult result) {
    if (_dirty && _localProfiles != null) {
      return;
    }
    setState(() {
      _localProfiles = List<MyPlanRoutingProfile>.from(result.profiles);
      _fromCache = result.fromCache;
    });
    final active = _resolveActiveProfile(result.profiles);
    if (active != null) {
      _applyProfileLocally(active, syncPorts: false);
    }
  }

  MyPlanRoutingProfile? _resolveActiveProfile(
    List<MyPlanRoutingProfile> profiles,
  ) {
    if (profiles.isEmpty) {
      return null;
    }
    final activeSlug = ref
        .read(myPlanPortSettingsProvider)
        .localRouting
        .activeProfileSlug;
    if (activeSlug != null) {
      for (final profile in profiles) {
        if (profile.slug == activeSlug) {
          return profile;
        }
      }
    }
    for (final profile in profiles) {
      if (profile.isDefault) {
        return profile;
      }
    }
    return profiles.first;
  }

  void _applyProfileLocally(
    MyPlanRoutingProfile profile, {
    bool syncPorts = true,
  }) {
    final names = _nodeDisplayNames;
    ref.read(myPlanPortSettingsProvider.notifier).update((state) {
      var next = state.copyWith(
        localRouting: state.localRouting.withActiveProfile(
          profile,
          nodeDisplayNames: names,
        ),
      );
      if (syncPorts &&
          profile.portSettings != const MyPlanProfilePortSettings()) {
        next = profile.portSettings.applyTo(next);
      }
      return next;
    });
  }

  void _selectProfile(MyPlanRoutingProfile profile) {
    setState(() {
      _error = null;
      _notice = null;
    });
    _applyProfileLocally(profile, syncPorts: true);
  }

  void _updateActiveProfileRules(
    MyPlanRoutingProfile active,
    List<MyPlanRoutingProfileRule> nextRules,
  ) {
    final updated = active.copyWith(
      rules: List<MyPlanRoutingProfileRule>.unmodifiable(nextRules),
      portSettings: MyPlanProfilePortSettings.fromPortSettings(
        ref.read(myPlanPortSettingsProvider),
      ),
      updatedAt: DateTime.now().toUtc(),
    );
    final list = List<MyPlanRoutingProfile>.from(_localProfiles ?? const []);
    final idx = list.indexWhere((item) => item.slug == active.slug);
    if (idx >= 0) {
      list[idx] = updated;
    } else {
      list.add(updated);
    }
    setState(() {
      _localProfiles = list;
      _dirty = true;
      _error = null;
      _notice = null;
    });
    _applyProfileLocally(updated, syncPorts: false);
    unawaited(
      ref
          .read(myPlanProfileRepositoryProvider)
          .writeCachedProfiles(widget.session, list),
    );
  }

  bool _isOfflineOrServerFailure(DioException error) {
    if (error.type == DioExceptionType.cancel) {
      return false;
    }
    final statusCode = error.response?.statusCode;
    return statusCode == null || statusCode >= 500;
  }

  String _formatDioError(DioException error, BuildContext context) {
    final statusCode = error.response?.statusCode;
    if (statusCode == 401) {
      return context.myPlanL10n.sessionExpired;
    }
    final isZh = myPlanProfileStrings(context).isZh;
    final extracted = _extractBackendErrorMessage(error.response?.data);
    if (extracted != null) {
      if (extracted.hasMessage) {
        return extracted.text;
      }
      return statusCode != null
          ? (isZh
                ? '请求被拒绝（HTTP $statusCode）：${extracted.text}'
                : 'Request rejected (HTTP $statusCode): ${extracted.text}')
          : extracted.text;
    }
    if (statusCode != null) {
      return isZh
          ? '请求被拒绝（HTTP $statusCode）：${context.myPlanL10n.syncChangesFailed}'
          : '${context.myPlanL10n.syncChangesFailed} (HTTP $statusCode)';
    }
    return context.myPlanL10n.syncChangesFailed;
  }

  ({String text, bool hasMessage})? _extractBackendErrorMessage(Object? data) {
    Object? parsed = data;
    if (parsed is String) {
      final trimmed = parsed.trim();
      if (trimmed.isEmpty) {
        return null;
      }
      if (trimmed.startsWith('{')) {
        try {
          parsed = jsonDecode(trimmed);
        } catch (_) {
          if (!trimmed.toLowerCase().startsWith('<')) {
            return (text: trimmed, hasMessage: true);
          }
          return null;
        }
      } else {
        if (!trimmed.toLowerCase().startsWith('<')) {
          return (text: trimmed, hasMessage: true);
        }
        return null;
      }
    }
    if (parsed is Map) {
      final msg =
          parsed['message'] ?? parsed['msg'] ?? parsed['error_description'];
      if (msg is String && msg.trim().isNotEmpty) {
        return (text: msg.trim(), hasMessage: true);
      }
      final err = parsed['error'];
      if (err is String && err.trim().isNotEmpty) {
        return (text: err.trim(), hasMessage: false);
      }
    }
    return null;
  }

  Future<void> _createProfile(List<MyPlanRoutingProfile> profiles) async {
    final strings = myPlanProfileStrings(context);
    final created = await showFormSheet<MyPlanRoutingProfile>(
      context: context,
      builder: (_) => MyPlanCreateProfileSheet(
        existingSlugs: {for (final item in profiles) item.slug},
        currentPorts: ref.read(myPlanPortSettingsProvider),
      ),
    );
    if (created == null || !mounted) {
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
      _notice = null;
    });
    MyPlanRoutingProfile saved = created;
    var synced = true;
    try {
      saved = await ref
          .read(myPlanProfileRepositoryProvider)
          .createProfile(widget.session, created);
    } on DioException catch (e) {
      if (!_isOfflineOrServerFailure(e)) {
        if (mounted) {
          setState(() {
            _isBusy = false;
            _error = _formatDioError(e, context);
          });
        }
        return;
      }
      synced = false;
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _error = e.message;
        });
      }
      return;
    }

    if (!mounted) return;
    final nextList = <MyPlanRoutingProfile>[
      for (final item in profiles)
        saved.isDefault ? item.copyWith(isDefault: false) : item,
      saved,
    ];
    setState(() {
      _localProfiles = nextList;
      _dirty = !synced;
      _fromCache = !synced;
      _isBusy = false;
      _notice = synced
          ? strings.profileCreatedTip
          : (strings.isZh
                ? '已在本地创建（待云端恢复后同步）'
                : 'Created locally (pending sync)');
    });
    _applyProfileLocally(saved, syncPorts: false);
    unawaited(
      ref
          .read(myPlanProfileRepositoryProvider)
          .writeCachedProfiles(widget.session, nextList),
    );
  }

  Future<void> _syncProfile(MyPlanRoutingProfile active) async {
    if (_isBusy) return;
    final strings = myPlanProfileStrings(context);
    final payload = active.copyWith(
      portSettings: MyPlanProfilePortSettings.fromPortSettings(
        ref.read(myPlanPortSettingsProvider),
      ),
      updatedAt: DateTime.now().toUtc(),
    );
    setState(() {
      _isBusy = true;
      _error = null;
      _notice = null;
    });
    try {
      final repo = ref.read(myPlanProfileRepositoryProvider);
      MyPlanRoutingProfile saved;
      try {
        saved = await repo.updateProfile(widget.session, active.slug, payload);
      } on DioException catch (e) {
        if (e.response?.statusCode == 404) {
          saved = await repo.createProfile(widget.session, payload);
        } else {
          rethrow;
        }
      }
      if (!mounted) return;
      final nextList = [
        for (final item in _localProfiles ?? const <MyPlanRoutingProfile>[])
          item.slug == active.slug ? saved : item,
      ];
      if (!nextList.any((item) => item.slug == saved.slug)) {
        nextList.add(saved);
      }
      setState(() {
        _localProfiles = nextList;
        _dirty = false;
        _fromCache = false;
        _notice = strings.cloudSyncSuccessTip;
      });
      _applyProfileLocally(saved, syncPorts: false);
      await widget.onSyncMatchedProfile();
    } on DioException catch (e) {
      if (mounted) {
        setState(() => _error = _formatDioError(e, context));
      }
    } on FormatException catch (e) {
      if (mounted) {
        setState(() => _error = e.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isBusy = false);
      }
    }
  }

  Future<void> _shareJson(MyPlanRoutingProfile active) async {
    final strings = myPlanProfileStrings(context);
    final text = active.toExportJsonString(pretty: true);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() {
      _error = null;
      _notice = strings.copiedJsonTip;
    });
    dialogs.showBanner(strings.copiedJsonTip, level: BannerLevel.success);
  }

  Future<void> _importJson(List<MyPlanRoutingProfile> profiles) async {
    final strings = myPlanProfileStrings(context);
    final parsed = await showFormSheet<MyPlanRoutingProfile>(
      context: context,
      builder: (_) => const MyPlanImportProfileJsonSheet(),
    );
    if (parsed == null || !mounted) {
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
      _notice = null;
    });
    MyPlanRoutingProfile saved = parsed;
    var synced = true;
    try {
      saved = await ref
          .read(myPlanProfileRepositoryProvider)
          .importProfile(widget.session, parsed);
    } on DioException catch (e) {
      if (!_isOfflineOrServerFailure(e)) {
        if (mounted) {
          setState(() {
            _isBusy = false;
            _error = _formatDioError(e, context);
          });
        }
        return;
      }
      synced = false;
    } on FormatException catch (e) {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _error = e.message;
        });
      }
      return;
    }

    if (!mounted) return;
    final nextList = <MyPlanRoutingProfile>[];
    var replaced = false;
    for (final item in profiles) {
      if (item.slug == saved.slug) {
        nextList.add(saved);
        replaced = true;
      } else {
        nextList.add(saved.isDefault ? item.copyWith(isDefault: false) : item);
      }
    }
    if (!replaced) {
      nextList.add(saved);
    }
    setState(() {
      _localProfiles = nextList;
      _dirty = !synced;
      _fromCache = !synced;
      _isBusy = false;
      _notice = synced
          ? strings.profileImportedTip
          : (strings.isZh
                ? '已在本地导入（待云端恢复后同步）'
                : 'Imported locally (pending sync)');
    });
    _applyProfileLocally(saved, syncPorts: true);
    unawaited(
      ref
          .read(myPlanProfileRepositoryProvider)
          .writeCachedProfiles(widget.session, nextList),
    );
  }

  Future<void> _deleteProfile(
    MyPlanRoutingProfile active,
    List<MyPlanRoutingProfile> profiles,
  ) async {
    final strings = myPlanProfileStrings(context);
    final confirmed = await dialogs.showMessage(
      title: strings.confirmDeleteTitle,
      message: TextSpan(text: strings.confirmDeleteMessage(active.name)),
      destructive: true,
      confirmText: strings.deleteProfile,
    );
    if (confirmed != true || !mounted) {
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
      _notice = null;
    });
    var synced = true;
    try {
      await ref
          .read(myPlanProfileRepositoryProvider)
          .deleteProfile(widget.session, active.slug);
    } on DioException catch (e) {
      if (!_isOfflineOrServerFailure(e)) {
        if (mounted) {
          setState(() {
            _isBusy = false;
            _error = _formatDioError(e, context);
          });
        }
        return;
      }
      synced = false;
    }
    if (!mounted) return;
    final nextList = profiles.where((p) => p.slug != active.slug).toList();
    setState(() {
      _localProfiles = nextList;
      _dirty = !synced;
      _fromCache = !synced;
      _isBusy = false;
      if (!synced) {
        _notice = strings.isZh
            ? '已在本地移除（待云端恢复后同步）'
            : 'Removed locally (pending sync)';
      }
    });
    final nextActive = _resolveActiveProfile(nextList);
    if (nextActive != null) {
      _applyProfileLocally(nextActive, syncPorts: false);
    } else {
      ref.read(myPlanPortSettingsProvider.notifier).update((state) {
        return state.copyWith(
          localRouting: state.localRouting.withActiveProfile(
            null,
            nodeDisplayNames: _nodeDisplayNames,
          ),
        );
      });
    }
    unawaited(
      ref
          .read(myPlanProfileRepositoryProvider)
          .writeCachedProfiles(widget.session, nextList),
    );
  }

  Future<void> _addOrEditRule(
    MyPlanRoutingProfile active, {
    MyPlanRoutingProfileRule? existing,
    int? index,
  }) async {
    final result = await showFormSheet<MyPlanRoutingProfileRule>(
      context: context,
      builder: (_) => MyPlanRuleEditorSheet(
        initialRule: existing,
        nodes: widget.nodes,
        isAndroidOverride: widget.isAndroidOverride,
        isDesktopOverride: widget.isDesktopOverride,
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    final nextRules = List<MyPlanRoutingProfileRule>.from(active.rules);
    if (index != null && index >= 0 && index < nextRules.length) {
      nextRules[index] = result;
    } else {
      nextRules.add(result);
    }
    _updateActiveProfileRules(active, nextRules);
  }

  void _moveRule(MyPlanRoutingProfile active, int from, int to) {
    if (to < 0 || to >= active.rules.length) {
      return;
    }
    final nextRules = List<MyPlanRoutingProfileRule>.from(active.rules);
    final item = nextRules.removeAt(from);
    nextRules.insert(to, item);
    _updateActiveProfileRules(active, nextRules);
  }

  void _toggleRule(MyPlanRoutingProfile active, int index, bool enabled) {
    final nextRules = List<MyPlanRoutingProfileRule>.from(active.rules);
    nextRules[index] = nextRules[index].copyWith(enabled: enabled);
    _updateActiveProfileRules(active, nextRules);
  }

  void _deleteRule(MyPlanRoutingProfile active, int index) {
    final nextRules = List<MyPlanRoutingProfileRule>.from(active.rules)
      ..removeAt(index);
    _updateActiveProfileRules(active, nextRules);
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

  @override
  Widget build(BuildContext context) {
    final strings = myPlanProfileStrings(context);
    final colorScheme = context.colorScheme;

    ref.listen(myPlanRoutingProfilesProvider(widget.session), (_, next) {
      if (next case AsyncData(:final value)) {
        _hydrateFromRemote(value);
      }
    });

    final asyncProfiles = ref.watch(
      myPlanRoutingProfilesProvider(widget.session),
    );
    final profiles =
        _localProfiles ??
        asyncProfiles.value?.profiles ??
        const <MyPlanRoutingProfile>[];
    final active = _resolveActiveProfile(profiles);

    Widget? statusChip;
    if (_fromCache) {
      statusChip = TonalChip(
        label: strings.offlineCacheTag,
        color: colorScheme.warning.withValues(alpha: 0.2),
        foregroundColor: colorScheme.warning,
      );
    } else if (_dirty) {
      statusChip = TonalChip(
        label: strings.unsavedTag,
        color: colorScheme.tertiaryContainer,
        foregroundColor: colorScheme.onTertiaryContainer,
      );
    } else if (profiles.isNotEmpty) {
      statusChip = TonalChip(
        label: strings.syncedTag,
        color: colorScheme.success.withValues(alpha: 0.2),
        foregroundColor: colorScheme.success,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(message: _error),
        if (_notice != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                child: Text(
                  _notice!,
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(color: colorScheme.onPrimaryContainer),
                ),
              ),
            ),
          ),
        generateSection(
          title: strings.advancedWorkbenchTitle,
          items: [
            if (asyncProfiles.isLoading && profiles.isEmpty)
              const DecorationListItem(title: LinearProgressIndicator()),
            if (profiles.isEmpty)
              DecorationListItem(
                title: Text(strings.emptyProfilesTitle),
                trailing: statusChip,
              )
            else
              DecorationListItem(
                title: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    spacing: 8,
                    children: [
                      for (final profile in profiles)
                        MyPlanProfileCapsule(
                          key: ValueKey('my_plan_profile_pill_${profile.slug}'),
                          profile: profile,
                          selected: active?.slug == profile.slug,
                          defaultLabel: strings.defaultProfileTag,
                          onTap: () => _selectProfile(profile),
                        ),
                    ],
                  ),
                ),
                trailing: statusChip,
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              TonalButton(
                key: const ValueKey('my_plan_profile_new_btn'),
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.addCircle,
                label: strings.createProfile,
                onPressed: _isBusy
                    ? null
                    : () => unawaited(_createProfile(profiles)),
              ),
              if (active != null)
                TonalButton(
                  key: const ValueKey('my_plan_profile_sync_btn'),
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.cloudSync,
                  label: strings.syncAndSave,
                  onPressed: _isBusy
                      ? null
                      : () => unawaited(_syncProfile(active)),
                ),
              if (active != null)
                TonalButton(
                  key: const ValueKey('my_plan_profile_share_btn'),
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.copy,
                  label: strings.shareJson,
                  onPressed: () => unawaited(_shareJson(active)),
                ),
              TonalButton(
                key: const ValueKey('my_plan_profile_import_btn'),
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.importFile,
                label: strings.importJson,
                onPressed: _isBusy
                    ? null
                    : () => unawaited(_importJson(profiles)),
              ),
              if (active != null && !active.isDefault)
                TonalButton(
                  key: const ValueKey('my_plan_profile_delete_btn'),
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.delete,
                  label: strings.deleteProfile,
                  onPressed: _isBusy
                      ? null
                      : () => unawaited(_deleteProfile(active, profiles)),
                ),
            ],
          ),
        ),
        if (active != null) ...[
          generateSection(
            title: '${strings.isZh ? '规则' : 'Rules'} (${active.rules.length})',
            items: [
              if (active.rules.isEmpty)
                DecorationListItem(title: Text(strings.emptyRulesTitle))
              else
                for (var i = 0; i < active.rules.length; i++)
                  MyPlanRuleCapsuleCard(
                    key: ValueKey(
                      'my_plan_rule_card_${active.rules[i].id}',
                    ),
                    rule: active.rules[i],
                    strings: strings,
                    nodeNameOf: _nodeNameOf,
                    canMoveUp: i > 0,
                    canMoveDown: i < active.rules.length - 1,
                    onToggle: (val) => _toggleRule(active, i, val),
                    onMoveUp: () => _moveRule(active, i, i - 1),
                    onMoveDown: () => _moveRule(active, i, i + 1),
                    onEdit: () => unawaited(
                      _addOrEditRule(
                        active,
                        existing: active.rules[i],
                        index: i,
                      ),
                    ),
                    onDelete: () => _deleteRule(active, i),
                  ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: TonalButton(
              key: const ValueKey('my_plan_add_rule_btn'),
              size: TonalButtonSize.bar,
              glyph: AppGlyphs.addCircle,
              label: strings.addRule,
              onPressed: () => unawaited(_addOrEditRule(active)),
            ),
          ),
        ],
      ],
    );
  }
}
