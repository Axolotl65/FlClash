import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/path.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yaml/yaml.dart';

import 'models.dart';
import 'profile_integrity.dart';
import 'state.dart';

const myPlanVersionHeader = 'x-horizon-subscription-version';
final _version = RegExp(r'^[0-9a-f]{64}$');

String myPlanAccountKey(MyPlanSession session) => sha256
    .convert(
      utf8.encode(jsonEncode([session.server.toString(), session.username])),
    )
    .toString();

String subscriptionVersion(Map<String, List<String>> headers) {
  for (final header in headers.entries) {
    if (header.key.toLowerCase() != myPlanVersionHeader) continue;
    final value = header.value.singleOrNull?.trim();
    if (value == null || !_version.hasMatch(value)) {
      throw const FormatException('Invalid subscription version');
    }
    return value;
  }
  return '';
}

// A direct XHTTP route also carries a plan, even with both CF flags off.
Map<String, String> _proxyRenames((Uint8List, Uint8List) files) {
  ({Map<String, String?> plans, Set<String> names}) index(Uint8List bytes) {
    final yaml = loadYaml(utf8.decode(bytes));
    final plans = <String, String?>{};
    final names = <String>{};
    final duplicates = <String>{};
    if (yaml case {'proxies': final List proxies}) {
      for (final proxy in proxies) {
        if (proxy case {'name': final String name}) {
          if (!names.add(name)) duplicates.add(name);
          if (proxy case {
            'network': 'xhttp',
            'x-horizon-cf': {'version': 1, 'plan': final String plan},
          } when plan.trim().isNotEmpty && name.trim().isNotEmpty) {
            plans[plan] = plans.containsKey(plan) ? null : name;
          }
        }
      }
    }
    plans.removeWhere((_, name) => duplicates.contains(name));
    return (plans: plans, names: names);
  }

  try {
    final old = index(files.$1);
    final next = index(files.$2);
    return {
      for (final plan in old.plans.keys)
        if ((old.plans[plan], next.plans[plan]) case (
          final String from,
          final String to,
        ) when !next.names.contains(from))
          from: to,
    };
  } on YamlException {
    // A core-accepted file outside the Dart YAML dialect has no safe mapping.
    return const {};
  } on FormatException {
    // Encrypted profiles do not expose proxy names here.
    return const {};
  }
}

typedef MyPlanAppliedSubscription = ({int profileId, String version});

final myPlanAppliedSubscriptionProvider = Provider<MyPlanAppliedSubscription?>((
  ref,
) {
  final outcome = ref.watch(myPlanSubscriptionSyncProvider);
  final applied = outcome?.success == true ? outcome!.input : null;
  if (applied == null ||
      applied.profileId != ref.watch(currentProfileIdProvider)) {
    return null;
  }
  final session = ref.watch(myPlanSessionProvider);
  if (session == null || applied.accountKey != myPlanAccountKey(session)) {
    return null;
  }
  return (profileId: applied.profileId, version: applied.downloadedVersion);
});

typedef MyPlanApplyOutcome = ({MyPlanProfileBaseline input, bool success});

final myPlanSubscriptionSyncProvider =
    NotifierProvider<MyPlanSubscriptionSync, MyPlanApplyOutcome?>(
      MyPlanSubscriptionSync.new,
    );

class MyPlanSubscriptionSync extends Notifier<MyPlanApplyOutcome?> {
  final _requests = <int, Object>{};

  @override
  MyPlanApplyOutcome? build() {
    ref.listen(currentProfileIdProvider, (before, after) {
      if (before != after) state = null;
    });
    return null;
  }

  void forget(int id) {
    _requests.remove(id);
    if (state?.input.profileId == id) state = null;
  }

  Future<({Profile profile, bool alreadyApplied, Map<String, String> renames})>
  download(
    Profile profile, {
    required ValidateConfig validate,
    bool importing = false,
    bool restore = false,
  }) async {
    final login = ref.read(myPlanSessionProvider.notifier);
    var current = ref.read(myPlanSessionProvider);
    final id = profile.id;
    final request = _requests[id] = Object();
    final store = ref.read(myPlanProfileIntegrityStoreProvider);
    final original = ref.read(profilesProvider).getProfile(id);
    void checkCurrent() {
      current ??= login.restoredSession;
      final latest = ref.read(profilesProvider).getProfile(id);
      if (_requests[id] != request ||
          current != ref.read(myPlanSessionProvider) ||
          (!importing &&
              (latest == null ||
                  latest.url != profile.url ||
                  latest.lastUpdateDate != original?.lastUpdateDate ||
                  computeProfileMetaDigest(latest) !=
                      computeProfileMetaDigest(original!)))) {
        throw StateError('Subscription changed during refresh');
      }
    }

    try {
      final previous = await store.load(id);
      final tracked = previous?.url == profile.url;
      if (tracked) checkCurrent();
      final trust = current == null && tracked && !importing
          ? await login.loadTrust()
          : null;
      if (trust != null) checkCurrent();
      final session =
          current ?? (trust == null ? null : login.trustedSession(trust));
      final dashboard = session == null
          ? null
          : myPlanDashboardProvider(session);
      MyPlanDashboard? dashboardValue;
      if (dashboard != null && ref.exists(dashboard)) {
        dashboardValue = ref.read(dashboard).value;
      }
      if (tracked &&
          previous?.accountKey.isEmpty == true &&
          dashboard != null &&
          dashboardValue == null) {
        final dashboardSubscription = ref.container.listen(
          dashboard,
          (_, _) {},
        );
        try {
          dashboardValue = await ref.read(dashboard.future);
        } catch (_) {
          // A dashboard failure leaves this profile unverified as managed.
        } finally {
          dashboardSubscription.close();
        }
      }
      final matched =
          dashboardValue?.mihomoSubscriptionUrl?.toString() == profile.url;
      if (!matched && !tracked) {
        return (
          profile: await profile.update(validate: validate),
          alreadyApplied: false,
          renames: const <String, String>{},
        );
      }
      if (session == null || (!matched && previous!.accountKey.isEmpty)) {
        throw StateError('Sign in to refresh this subscription');
      }
      final account = myPlanAccountKey(session);
      checkCurrent();
      if (previous != null &&
          previous.accountKey.isNotEmpty &&
          previous.accountKey != account) {
        throw StateError('Subscription belongs to another account');
      }
      if (trust != null) {
        login.restoreTrustedSession(trust);
        current = session;
        checkCurrent();
      }
      var version = '';
      var digest = '';
      var renames = const <String, String>{};
      final updated = await profile.update(
        validate: validate,
        beforeWrite: (headers, bytes) async {
          version = subscriptionVersion(headers);
          digest = sha256.convert(bytes).toString();
          if (!restore && previous != null && original != null) {
            final readBytes = ref.read(myPlanProfileBytesReaderProvider);
            Uint8List? originalBytes;
            final yaml = await computeProfileYamlSha256(
              original,
              readBytes: (p) async => originalBytes = await readBytes(p),
            );
            final missing =
                yaml.isEmpty &&
                !await File(
                  await appPath.getProfilePath(id.toString()),
                ).exists();
            if (!missing &&
                    previous.yamlSha256.isNotEmpty &&
                    previous.yamlSha256 != yaml ||
                previous.metaDigest != computeProfileMetaDigest(original)) {
              ref.read(myPlanProfileIntegrityTickProvider.notifier).bump();
              throw StateError('Local changes preserved');
            }
            final old = originalBytes;
            if (tracked &&
                previous.accountKey == account &&
                original.selectedMap.isNotEmpty &&
                old != null &&
                yaml == previous.yamlSha256 &&
                yaml != digest) {
              renames = await compute(_proxyRenames, (old, bytes));
            }
          }
          checkCurrent();
        },
      );
      checkCurrent();
      final same =
          !restore &&
          version.isNotEmpty &&
          version == previous?.downloadedVersion &&
          previous?.yamlSha256 == digest;
      final alreadyApplied =
          same &&
          state?.success == true &&
          state?.input.profileId == id &&
          state?.input.accountKey == account &&
          state?.input.downloadedVersion == version;
      if (!same && state?.input.profileId == id) state = null;
      await store.save(
        MyPlanProfileBaseline(
          profileId: id,
          url: profile.url,
          label: updated.label,
          yamlSha256: digest,
          metaDigest: computeProfileMetaDigest(updated),
          accountKey: account,
          downloadedVersion: version,
          appliedVersion: previous?.appliedVersion ?? '',
          remoteTreeUpdatedAt: previous?.remoteTreeUpdatedAt ?? '',
          syncedAtIso: DateTime.now().toUtc().toIso8601String(),
        ),
      );
      checkCurrent();
      ref.read(myPlanProfileIntegrityTickProvider.notifier).bump();
      return (
        profile: updated,
        alreadyApplied: alreadyApplied,
        renames: renames,
      );
    } finally {
      if (_requests[id] == request) _requests.remove(id);
    }
  }

  // Capture the exact input before building the overlay. A later refresh
  // cannot gain an apply receipt from a push already in progress.
  Future<MyPlanProfileBaseline?> candidate(Profile? profile) async {
    if (profile == null) return null;
    final baseline = await ref
        .read(myPlanProfileIntegrityStoreProvider)
        .load(profile.id);
    if (baseline == null ||
        !_version.hasMatch(baseline.downloadedVersion) ||
        baseline.url != profile.url ||
        baseline.accountKey.isEmpty ||
        baseline.metaDigest != computeProfileMetaDigest(profile)) {
      return null;
    }
    final digest = await computeProfileYamlSha256(
      profile,
      readBytes: ref.read(myPlanProfileBytesReaderProvider),
    );
    return digest == baseline.yamlSha256 ? baseline : null;
  }

  Future<void> complete(
    MyPlanProfileBaseline? input, {
    required bool success,
  }) async {
    if (!ref.mounted) return;
    if (input == null) {
      state = null;
      return;
    }
    final store = ref.read(myPlanProfileIntegrityStoreProvider);
    final current = await store.load(input.profileId);
    if (!ref.mounted) return;
    final profile = ref.read(currentProfileProvider);
    if (current == null ||
        current.profileId != profile?.id ||
        current.downloadedVersion != input.downloadedVersion ||
        current.accountKey != input.accountKey ||
        current.yamlSha256 != input.yamlSha256 ||
        current.metaDigest != computeProfileMetaDigest(profile!)) {
      state = null;
      return;
    }
    state = (input: current, success: success);
    if (!success) return;
    final applied = current.copyWith(appliedVersion: current.downloadedVersion);
    if (current != applied) {
      await store.save(applied);
      if (!ref.mounted) return;
      ref.read(myPlanProfileIntegrityTickProvider.notifier).bump();
    }
  }
}
