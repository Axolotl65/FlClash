import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/method_channel_shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'cf_optimizer.dart';
import 'deployment_trial.dart';
import 'models.dart';
import 'profile_integrity.dart';

const myPlanTrustedDevicePrefKey = 'my_plan_trusted_device_v1';
const myPlanSavedSessionPrefKey = 'my_plan_saved_session_v1';
const myPlanWipeProfilesOnExitPrefKey = 'my_plan_wipe_profiles_on_exit_v1';
const myPlanManagedProfileIdsPrefKey = 'my_plan_managed_profile_ids_v1';

const _intListEq = ListEquality<int>();

class MyPlanDeviceTrustState {
  final bool trustedDevice;
  final bool wipePending;
  final MyPlanSession? savedSession;
  final List<int> managedProfileIds;

  const MyPlanDeviceTrustState({
    this.trustedDevice = false,
    this.wipePending = false,
    this.savedSession,
    this.managedProfileIds = const [],
  });

  @override
  bool operator ==(Object other) {
    return other is MyPlanDeviceTrustState &&
        other.trustedDevice == trustedDevice &&
        other.wipePending == wipePending &&
        other.savedSession?.server == savedSession?.server &&
        other.savedSession?.username == savedSession?.username &&
        other.savedSession?.userAccessToken == savedSession?.userAccessToken &&
        other.savedSession?.totpEnabled == savedSession?.totpEnabled &&
        other.savedSession?.mfaVerified == savedSession?.mfaVerified &&
        other.savedSession?.plan?.id == savedSession?.plan?.id &&
        other.savedSession?.plan?.label == savedSession?.plan?.label &&
        other.savedSession?.plan?.periodQuotaBytes ==
            savedSession?.plan?.periodQuotaBytes &&
        _intListEq.equals(other.managedProfileIds, managedProfileIds);
  }

  @override
  int get hashCode => Object.hash(
    trustedDevice,
    wipePending,
    savedSession?.server,
    savedSession?.username,
    savedSession?.userAccessToken,
    savedSession?.totpEnabled,
    savedSession?.mfaVerified,
    savedSession?.plan?.id,
    savedSession?.plan?.label,
    savedSession?.plan?.periodQuotaBytes,
    _intListEq.hash(managedProfileIds),
  );
}

Map<String, Object?> encodeMyPlanSessionForTrustStore(MyPlanSession session) {
  return <String, Object?>{
    'server': session.server.toString(),
    'username': session.username,
    'userAccessToken': session.userAccessToken,
    'totpEnabled': session.totpEnabled,
    'mfaVerified': session.mfaVerified,
    if (session.plan case final plan?)
      'plan': <String, Object?>{
        'id': plan.id,
        'label': plan.label,
        'periodQuotaBytes': plan.periodQuotaBytes,
      },
  };
}

MyPlanSession? decodeMyPlanSessionFromTrustStore(String? raw) {
  if (raw == null || raw.trim().isEmpty) {
    return null;
  }
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      return null;
    }
    final rawServer = decoded['server'];
    if (rawServer is! String || rawServer.trim().isEmpty) {
      return null;
    }
    final server = Uri.tryParse(rawServer.trim());
    if (server == null || !server.hasScheme || server.host.isEmpty) {
      return null;
    }
    final rawUsername = decoded['username'];
    if (rawUsername is! String || rawUsername.trim().isEmpty) {
      return null;
    }
    final rawToken = decoded['userAccessToken'] ?? decoded['user_access_token'];
    if (rawToken is! String || rawToken.isEmpty) {
      return null;
    }
    final totpEnabled =
        decoded['totpEnabled'] == true || decoded['totp_enabled'] == true;
    final mfaVerified =
        decoded['mfaVerified'] == true || decoded['mfa_verified'] == true;

    MyPlanSummary? plan;
    final rawPlan = decoded['plan'];
    if (rawPlan is Map) {
      final planId = rawPlan['id'];
      final planLabel = rawPlan['label'];
      final rawQuota =
          rawPlan['periodQuotaBytes'] ?? rawPlan['period_quota_bytes'];
      final quotaBytes = switch (rawQuota) {
        final int value => value,
        final num value => value.toInt(),
        _ => null,
      };
      if (planId is String &&
          planId.isNotEmpty &&
          planLabel is String &&
          quotaBytes != null) {
        plan = MyPlanSummary(
          id: planId,
          label: planLabel,
          periodQuotaBytes: quotaBytes,
        );
      }
    }

    return MyPlanSession(
      server: server,
      username: rawUsername.trim(),
      userAccessToken: rawToken,
      plan: plan,
      totpEnabled: totpEnabled,
      mfaVerified: mfaVerified,
    );
  } catch (_) {
    return null;
  }
}

class MyPlanDeviceTrustStore {
  MyPlanDeviceTrustStore({Future<SharedPreferences?> Function()? prefsProvider})
    : _prefsProvider = prefsProvider ?? _defaultPrefsProvider;

  static final MyPlanDeviceTrustStore instance = MyPlanDeviceTrustStore();

  final Future<SharedPreferences?> Function() _prefsProvider;
  Future<void>? _activeTail;
  final Set<int> _memoryManagedProfileIds = <int>{};

  Set<int> get cachedManagedProfileIds =>
      Set.unmodifiable(_memoryManagedProfileIds);

  static Future<SharedPreferences?> _defaultPrefsProvider() async {
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        SharedPreferencesStorePlatform.instance
            is MethodChannelSharedPreferencesStore) {
      return null;
    }
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<void> flush() => _activeTail ?? Future<void>.value();

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final previous = _activeTail;
    final completer = Completer<T>();
    Future<void> run() async {
      if (previous != null) {
        try {
          await previous;
        } catch (_) {}
      }
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    }

    late final Future<void> tail;
    tail = run().whenComplete(() {
      if (identical(_activeTail, tail)) {
        _activeTail = null;
      }
    });
    _activeTail = tail;
    return completer.future;
  }

  Future<SharedPreferences?> _safePrefs() async {
    try {
      return await _prefsProvider();
    } catch (_) {
      return null;
    }
  }

  bool _readBool(SharedPreferences prefs, String key) {
    try {
      return prefs.getBool(key) ?? false;
    } catch (_) {
      return false;
    }
  }

  String? _readString(SharedPreferences prefs, String key) {
    try {
      return prefs.getString(key);
    } catch (_) {
      return null;
    }
  }

  List<int> _readManagedProfileIds(SharedPreferences prefs) {
    try {
      final raw = prefs.getStringList(myPlanManagedProfileIdsPrefKey);
      if (raw == null || raw.isEmpty) {
        return const [];
      }
      final seen = <int>{};
      final parsed = <int>[];
      for (final entry in raw) {
        final id = int.tryParse(entry.trim());
        if (id != null && seen.add(id)) {
          parsed.add(id);
        }
      }
      return List.unmodifiable(parsed);
    } catch (_) {
      return const [];
    }
  }

  Set<int> _readIntegrityProfileIds(SharedPreferences prefs) {
    try {
      final raw = prefs.getString(myPlanProfileBaselineStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        return const {};
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return const {};
      }
      final ids = <int>{};
      for (final key in decoded.keys) {
        final id = int.tryParse(key.toString());
        if (id != null) {
          ids.add(id);
        }
      }
      return ids;
    } catch (_) {
      return const {};
    }
  }

  Future<MyPlanDeviceTrustState> _loadFromPrefs(
    SharedPreferences? prefs,
  ) async {
    if (prefs == null) {
      return const MyPlanDeviceTrustState();
    }
    final managedIds = _readManagedProfileIds(prefs);
    _memoryManagedProfileIds
      ..clear()
      ..addAll(managedIds);
    return MyPlanDeviceTrustState(
      trustedDevice: _readBool(prefs, myPlanTrustedDevicePrefKey),
      wipePending: _readBool(prefs, myPlanWipeProfilesOnExitPrefKey),
      savedSession: decodeMyPlanSessionFromTrustStore(
        _readString(prefs, myPlanSavedSessionPrefKey),
      ),
      managedProfileIds: managedIds,
    );
  }

  Future<MyPlanDeviceTrustState> load() {
    return _enqueue(() async {
      final prefs = await _safePrefs();
      return _loadFromPrefs(prefs);
    });
  }

  Future<void> saveTrustedSession(MyPlanSession session) {
    return _enqueue(() async {
      final prefs = await _safePrefs();
      if (prefs == null) {
        return;
      }
      try {
        await Future.wait([
          prefs.setBool(myPlanTrustedDevicePrefKey, true),
          prefs.setBool(myPlanWipeProfilesOnExitPrefKey, false),
          prefs.setString(
            myPlanSavedSessionPrefKey,
            jsonEncode(encodeMyPlanSessionForTrustStore(session)),
          ),
        ]);
      } catch (_) {}
    });
  }

  Future<void> markUntrustedSession() {
    return _enqueue(() async {
      final prefs = await _safePrefs();
      if (prefs == null) {
        return;
      }
      try {
        await Future.wait([
          prefs.setBool(myPlanTrustedDevicePrefKey, false),
          prefs.setBool(myPlanWipeProfilesOnExitPrefKey, true),
          prefs.remove(myPlanSavedSessionPrefKey),
        ]);
      } catch (_) {}
    });
  }

  Future<void> clearSavedSession() {
    return _enqueue(() async {
      final prefs = await _safePrefs();
      if (prefs == null) {
        return;
      }
      try {
        await prefs.remove(myPlanSavedSessionPrefKey);
      } catch (_) {}
    });
  }

  Future<void> recordManagedProfileId(int profileId) {
    _memoryManagedProfileIds.add(profileId);
    return _enqueue(() async {
      final prefs = await _safePrefs();
      if (prefs == null) {
        return;
      }
      try {
        final current = _readManagedProfileIds(prefs);
        if (current.contains(profileId)) {
          return;
        }
        final next = <String>[for (final id in current) '$id', '$profileId'];
        await prefs.setStringList(myPlanManagedProfileIdsPrefKey, next);
      } catch (_) {}
    });
  }

  Future<int> wipeUntrustedProfilesIfNeeded({
    required List<Profile> profiles,
    required Future<void> Function(int id) deleteProfile,
    Future<void> Function(int id)? clearCaches,
    Set<int> extraManagedProfileIds = const {},
    bool force = false,
  }) async {
    final snapshot = await _enqueue(() async {
      final prefs = await _safePrefs();
      final state = await _loadFromPrefs(prefs);
      final integrityIds = prefs == null
          ? const <int>{}
          : _readIntegrityProfileIds(prefs);
      return (state: state, integrityIds: integrityIds);
    });

    final state = snapshot.state;
    if (!force && !(state.wipePending && !state.trustedDevice)) {
      return 0;
    }

    final managedIds = <int>{
      ...state.managedProfileIds,
      ...snapshot.integrityIds,
      ...extraManagedProfileIds,
    };

    final targetIds = <int>[];
    final targetIdSet = <int>{};
    for (final profile in profiles) {
      final isHorizonLabel = profile.label.trim() == myPlanDefaultProfileLabel;
      if (managedIds.contains(profile.id) || isHorizonLabel) {
        if (targetIdSet.add(profile.id)) {
          targetIds.add(profile.id);
        }
      }
    }
    final orphanIds = managedIds.difference(targetIdSet);

    var destroyed = 0;
    final failedIds = <int>[];
    for (final id in targetIds) {
      try {
        await deleteProfile(id);
        destroyed++;
      } catch (_) {
        failedIds.add(id);
      }
      if (clearCaches != null) {
        try {
          await clearCaches(id);
        } catch (_) {}
      }
    }
    if (clearCaches != null) {
      for (final id in orphanIds) {
        try {
          await clearCaches(id);
        } catch (_) {}
      }
    }

    await _enqueue(() async {
      final prefs = await _safePrefs();
      if (prefs == null) {
        return;
      }
      try {
        await prefs.remove(myPlanSavedSessionPrefKey);
        if (failedIds.isEmpty) {
          await prefs.remove(myPlanManagedProfileIdsPrefKey);
          await prefs.setBool(myPlanWipeProfilesOnExitPrefKey, false);
        } else {
          await prefs.setStringList(myPlanManagedProfileIdsPrefKey, [
            for (final id in failedIds) '$id',
          ]);
          await prefs.setBool(myPlanWipeProfilesOnExitPrefKey, true);
        }
      } catch (_) {}
    });

    return destroyed;
  }
}

Future<int> wipeUntrustedMyPlanProfilesWithContainer(
  ProviderContainer container, {
  MyPlanDeviceTrustStore? store,
  bool force = false,
  bool skipCoreEffect = false,
}) async {
  try {
    final trustStore = store ?? MyPlanDeviceTrustStore.instance;
    final profiles = List<Profile>.of(container.read(profilesProvider));
    var integrityIds = const <int>{};
    try {
      integrityIds = await container
          .read(myPlanProfileIntegrityStoreProvider)
          .allProfileIds();
    } catch (_) {}

    final removed = await trustStore.wipeUntrustedProfilesIfNeeded(
      profiles: profiles,
      extraManagedProfileIds: integrityIds,
      force: force,
      deleteProfile: (id) async {
        if (skipCoreEffect) {
          await container.read(profilesProvider.notifier).del(id);
          try {
            final profilePath = await appPath.getProfilePath(id.toString());
            final profileFile = File(profilePath);
            if (await profileFile.exists()) {
              await profileFile.safeDelete(recursive: true);
            }
          } catch (_) {}
          try {
            final currentProfileId = container.read(currentProfileIdProvider);
            if (currentProfileId == id) {
              final remaining = container.read(profilesProvider);
              container.read(currentProfileIdProvider.notifier).value =
                  remaining.isNotEmpty ? remaining.first.id : null;
              await preferences.saveConfig(container.read(configProvider));
            }
          } catch (_) {}
          return;
        }

        var timedOut = false;
        try {
          await container
              .read(profilesActionProvider.notifier)
              .deleteProfile(id)
              .timeout(const Duration(seconds: 2));
        } on TimeoutException {
          timedOut = true;
        }
        if (timedOut) {
          try {
            if (container.read(currentProfileIdProvider) == id) {
              final remaining = container.read(profilesProvider);
              container.read(currentProfileIdProvider.notifier).value =
                  remaining.isNotEmpty ? remaining.first.id : null;
            }
          } catch (_) {}
        }
      },
      clearCaches: (id) async {
        try {
          await container.read(myPlanProfileIntegrityStoreProvider).remove(id);
        } catch (_) {}
        try {
          await MyPlanCfHeaderCache.instance.remove(id);
        } catch (_) {}
      },
    );
    if (removed != 0) container.invalidate(activeTrialProvider);
    return removed;
  } catch (_) {
    return 0;
  }
}

Future<int> wipeUntrustedMyPlanProfilesWithRef(
  Ref ref, {
  MyPlanDeviceTrustStore? store,
  bool force = false,
  bool skipCoreEffect = false,
}) {
  try {
    return wipeUntrustedMyPlanProfilesWithContainer(
      ref.container,
      store: store,
      force: force,
      skipCoreEffect: skipCoreEffect,
    );
  } catch (_) {
    return Future<int>.value(0);
  }
}
