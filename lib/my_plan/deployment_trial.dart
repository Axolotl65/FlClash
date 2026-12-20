import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'profile_integrity.dart';
import 'state.dart';
import 'subscription_sync.dart';

const _plans = '/api/v1/user/deployment-plans';
const _activeKey = 'my_plan_active_trial_v1';

class DeploymentTrial {
  const DeploymentTrial({
    required this.planId,
    required this.revision,
    required this.nodeId,
    required this.name,
    required this.expiresAt,
    required this.managedAvailable,
  });

  final String planId;
  final int revision;
  final String nodeId;
  final String name;
  final DateTime expiresAt;
  final bool managedAvailable;

  bool get expired => !DateTime.now().isBefore(expiresAt);

  bool matches(DeploymentTrial other) =>
      planId == other.planId &&
      revision == other.revision &&
      nodeId == other.nodeId;

  factory DeploymentTrial.fromJson(Map<String, dynamic> row) => DeploymentTrial(
    planId: row['plan_id'] as String,
    revision: row['revision'] as int,
    nodeId: row['node_id'] as String,
    name: row['name'] as String,
    expiresAt: DateTime.fromMillisecondsSinceEpoch(row['expires_at'] as int),
    managedAvailable: row['managed_available'] == true,
  );

  Uri subscriptionUri(MyPlanSession session) => session.server.resolve(
    '$_plans/${Uri.encodeComponent(planId)}/nodes/${Uri.encodeComponent(nodeId)}'
    '/subscription?revision=$revision&format=mihomo',
  );
}

class ActiveTrial {
  const ActiveTrial({
    required this.profileId,
    required this.previousProfileId,
    required this.trial,
    required this.accountKey,
    this.customCidrs = const [],
  });

  final int profileId;
  final int? previousProfileId;
  final DeploymentTrial trial;
  final String accountKey;
  final List<String> customCidrs;

  factory ActiveTrial.fromJson(Map<String, dynamic> map) => ActiveTrial(
    profileId: map['profile_id'] as int,
    previousProfileId: map['previous_profile_id'] as int?,
    trial: DeploymentTrial.fromJson(map),
    accountKey: map['account_key'] as String,
    customCidrs: (map['cidrs'] as List).cast<String>(),
  );

  Map<String, Object?> toJson() => {
    'profile_id': profileId,
    'previous_profile_id': previousProfileId,
    'account_key': accountKey,
    'cidrs': customCidrs,
    'plan_id': trial.planId,
    'node_id': trial.nodeId,
    'revision': trial.revision,
    'name': trial.name,
    'expires_at': trial.expiresAt.millisecondsSinceEpoch,
    'managed_available': trial.managedAvailable,
  };
}

final deploymentTrialsProvider = FutureProvider.autoDispose
    .family<List<DeploymentTrial>, MyPlanSession>((ref, session) async {
      final cancel = CancelToken();
      ref.onDispose(cancel.cancel);
      final response = await sendMyPlanRequest(
        request.dio,
        createMyPlanDirectDio(ref.read),
        (client) => client.getUri<List<dynamic>>(
          session.server.resolve(_plans),
          options: myPlanAuthOptions(session)..followRedirects = false,
          cancelToken: cancel,
        ),
      );
      return [
        for (final item in response.data!)
          DeploymentTrial.fromJson(item as Map<String, dynamic>),
      ];
    }, retry: (_, _) => null);

final activeTrialProvider =
    AsyncNotifierProvider<ActiveTrialNotifier, ActiveTrial?>(
      ActiveTrialNotifier.new,
    );

class ActiveTrialNotifier extends AsyncNotifier<ActiveTrial?> {
  bool _busy = false;
  int? _restoringId;

  bool restoring(int? id) => id != null && _restoringId == id;

  @override
  Future<ActiveTrial?> build() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_activeKey);
    if (raw == null) return null;
    final active = ActiveTrial.fromJson(
      jsonDecode(raw) as Map<String, dynamic>,
    );
    // The profile stream can still be empty during startup.
    final path = await appPath.getProfilePath(active.profileId.toString());
    if (await File(path).exists()) return active;
    await prefs.remove(_activeKey);
    return null;
  }

  Future<void> enter(MyPlanSession session, DeploymentTrial trial) async {
    if (_busy) throw StateError('Trial in progress');
    _busy = true;
    try {
      final active = await future;
      final account = myPlanAccountKey(session);
      if (active != null &&
          (!active.trial.matches(trial) || active.accountKey != account)) {
        throw StateError('Exit the current trial first');
      }
      final selected = ref.read(currentProfileIdProvider);
      final existing = ref.read(profilesProvider).getProfile(active?.profileId);
      if (active != null && existing?.type != ProfileType.file) {
        throw StateError('Trial profile was removed');
      }
      void check() {
        if (!ref.mounted ||
            !trial.managedAvailable ||
            trial.expired ||
            ref.read(myPlanSessionProvider) != session ||
            ref.read(currentProfileIdProvider) != selected ||
            ref.read(profilesProvider).getProfile(active?.profileId) !=
                existing) {
          throw StateError('Trial is no longer current');
        }
      }

      check();
      final options = myPlanAuthOptions(session)
        ..followRedirects = false
        ..responseType = ResponseType.bytes;
      options.headers!['X-Horizon-CF-Directions'] = '1';
      final response = await sendMyPlanRequest(
        request.dio,
        createMyPlanDirectDio(ref.read),
        (client) => client.getUri<List<int>>(
          trial.subscriptionUri(session),
          options: options,
        ),
      );
      check();
      final headers = response.headers.map;
      final version = subscriptionVersion(headers);
      if (version.isEmpty || response.data!.isEmpty) {
        throw const FormatException('Missing trial profile or version');
      }
      final bytes = Uint8List.fromList(response.data!);
      final profiles = ref.read(profilesProvider.notifier);
      final source =
          existing ??
          profiles.labeled(
            Profile.normal(
              label: 'Trial · ${trial.name}',
            ).copyWith(autoUpdate: false),
          );
      final sync = ref.read(myPlanSubscriptionSyncProvider.notifier);
      final profile = await source.saveFile(
        bytes,
        validate: ref.read(coreHandlerProvider).validateProfile,
        beforeWrite: () async {
          if (existing != null && await sync.candidate(existing) == null) {
            throw StateError('Trial profile modified locally');
          }
          check();
        },
      );
      final next = ActiveTrial(
        profileId: profile.id,
        previousProfileId: active == null ? selected : active.previousProfileId,
        accountKey: account,
        trial: trial,
        customCidrs: [
          for (final header
              in response.headers['x-horizon-cf-cidrs'] ?? const <String>[])
            for (final cidr in header.split(','))
              if (cidr.trim().isNotEmpty) cidr.trim(),
        ],
      );
      final prefs = await SharedPreferences.getInstance();
      await onProfileResponseHeaders?.call(profile.id, '', headers);
      ref.invalidate(myPlanCfHeaderMetaProvider);
      await ref
          .read(myPlanProfileIntegrityStoreProvider)
          .save(
            MyPlanProfileBaseline(
              profileId: profile.id,
              url: '',
              label: profile.label,
              yamlSha256: sha256.convert(bytes).toString(),
              metaDigest: computeProfileMetaDigest(profile),
              accountKey: account,
              downloadedVersion: version,
              syncedAtIso: DateTime.now().toUtc().toIso8601String(),
            ),
          );
      check();
      if (!await prefs.setString(_activeKey, jsonEncode(next))) {
        throw StateError('Could not remember trial');
      }
      state = AsyncData(next);
      check();
      sync.forget(profile.id);
      profiles.put(profile);
      ref.read(myPlanProfileIntegrityTickProvider.notifier).bump();
      if (selected != profile.id) {
        // CoreManager runs fullSetup on a profile switch.
        ref.read(currentProfileIdProvider.notifier).value = profile.id;
      } else if (!await ref
          .read(setupActionProvider.notifier)
          .applyProfile(force: true)) {
        throw StateError('Trial could not be applied');
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> exit() async {
    if (_busy) throw StateError('Trial in progress');
    _busy = true;
    try {
      final active = await future;
      if (active == null) return;
      final profiles = ref.read(profilesProvider);
      final id = active.profileId;
      final profile = profiles.getProfile(id);
      final sync = ref.read(myPlanSubscriptionSyncProvider.notifier);
      final clean =
          profile != null &&
          profile.type == ProfileType.file &&
          await sync.candidate(profile) != null;
      if (ref.read(currentProfileIdProvider) == id) {
        final original = ref
            .read(profilesProvider)
            .getProfile(active.previousProfileId);
        if (original == null && ref.read(isStartProvider)) {
          if (!await ref.read(setupActionProvider.notifier).setRunning(false)) {
            throw StateError('Could not stop trial');
          }
        }
        if (ref.read(currentProfileIdProvider) == id) {
          final selected = ref.read(currentProfileIdProvider.notifier);
          _restoringId = original?.id;
          try {
            selected.value = original?.id;
          } finally {
            _restoringId = null;
          }
          if (original != null &&
              !await ref.read(setupActionProvider.notifier).fullSetup()) {
            if (ref.read(currentProfileIdProvider) == original.id) {
              selected.value = id;
            }
            throw StateError('Could not restore previous profile');
          }
        }
      }
      if (clean && ref.read(profilesProvider).getProfile(id) == profile) {
        await ref.read(profilesActionProvider.notifier).deleteProfile(id);
      }
      sync.forget(id);
      await ref.read(myPlanProfileIntegrityStoreProvider).remove(id);
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_activeKey);
      state = const AsyncData(null);
    } finally {
      _busy = false;
    }
  }
}
