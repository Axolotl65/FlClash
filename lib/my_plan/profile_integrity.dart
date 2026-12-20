import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/method_channel_shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

const myPlanDefaultProfileLabel = 'Horizon';
const myPlanProfileBaselineStorageKey = 'my_plan_profile_baselines_v1';
const _profileBaselineStorageKey = myPlanProfileBaselineStorageKey;
const _stringListEq = ListEquality<String>();

bool isLegacyDefaultMyPlanProfileLabel(String label) {
  final normalized = label.trim().toLowerCase();
  return normalized.isEmpty ||
      normalized == 'mihomo' ||
      normalized == 'mihomo.yaml' ||
      normalized == 'mihomo.yml';
}

class MyPlanProfileBaseline {
  final int profileId;
  final String url;
  final String label;
  final String yamlSha256;
  final String metaDigest;
  final String remoteTreeUpdatedAt;
  final String accountKey;
  final String downloadedVersion;
  final String appliedVersion;
  final String syncedAtIso;

  const MyPlanProfileBaseline({
    required this.profileId,
    required this.url,
    required this.label,
    required this.yamlSha256,
    required this.metaDigest,
    this.remoteTreeUpdatedAt = '',
    this.accountKey = '',
    this.downloadedVersion = '',
    this.appliedVersion = '',
    required this.syncedAtIso,
  });

  factory MyPlanProfileBaseline.fromJson(Map<String, dynamic> json) {
    final rawId = json['profile_id'] ?? json['profileId'];
    final profileId = switch (rawId) {
      final int v => v,
      final num v => v.toInt(),
      final String v => int.tryParse(v.trim()) ?? 0,
      _ => 0,
    };

    String readStr(String snake, String camel) {
      final value = json[snake] ?? json[camel];
      return value is String ? value : '';
    }

    return MyPlanProfileBaseline(
      profileId: profileId,
      url: readStr('url', 'url'),
      label: readStr('label', 'label'),
      yamlSha256: readStr('yaml_sha256', 'yamlSha256'),
      metaDigest: readStr('meta_digest', 'metaDigest'),
      remoteTreeUpdatedAt: readStr(
        'remote_tree_updated_at',
        'remoteTreeUpdatedAt',
      ),
      accountKey: readStr('account_key', 'accountKey'),
      downloadedVersion: readStr('downloaded_version', 'downloadedVersion'),
      appliedVersion: readStr('applied_version', 'appliedVersion'),
      syncedAtIso: readStr('synced_at_iso', 'syncedAtIso'),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'profile_id': profileId,
    'url': url,
    'label': label,
    'yaml_sha256': yamlSha256,
    'meta_digest': metaDigest,
    'remote_tree_updated_at': remoteTreeUpdatedAt,
    if (accountKey.isNotEmpty) 'account_key': accountKey,
    if (downloadedVersion.isNotEmpty) 'downloaded_version': downloadedVersion,
    if (appliedVersion.isNotEmpty) 'applied_version': appliedVersion,
    'synced_at_iso': syncedAtIso,
  };

  MyPlanProfileBaseline copyWith({
    int? profileId,
    String? url,
    String? label,
    String? yamlSha256,
    String? metaDigest,
    String? remoteTreeUpdatedAt,
    String? accountKey,
    String? downloadedVersion,
    String? appliedVersion,
    String? syncedAtIso,
  }) {
    return MyPlanProfileBaseline(
      profileId: profileId ?? this.profileId,
      url: url ?? this.url,
      label: label ?? this.label,
      yamlSha256: yamlSha256 ?? this.yamlSha256,
      metaDigest: metaDigest ?? this.metaDigest,
      remoteTreeUpdatedAt: remoteTreeUpdatedAt ?? this.remoteTreeUpdatedAt,
      accountKey: accountKey ?? this.accountKey,
      downloadedVersion: downloadedVersion ?? this.downloadedVersion,
      appliedVersion: appliedVersion ?? this.appliedVersion,
      syncedAtIso: syncedAtIso ?? this.syncedAtIso,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanProfileBaseline &&
        other.profileId == profileId &&
        other.url == url &&
        other.label == label &&
        other.yamlSha256 == yamlSha256 &&
        other.metaDigest == metaDigest &&
        other.remoteTreeUpdatedAt == remoteTreeUpdatedAt &&
        other.accountKey == accountKey &&
        other.downloadedVersion == downloadedVersion &&
        other.appliedVersion == appliedVersion &&
        other.syncedAtIso == syncedAtIso;
  }

  @override
  int get hashCode => Object.hash(
    profileId,
    url,
    label,
    yamlSha256,
    metaDigest,
    remoteTreeUpdatedAt,
    accountKey,
    downloadedVersion,
    appliedVersion,
    syncedAtIso,
  );
}

Object? _canonicalizeJsonValue(Object? value) {
  if (value is Map) {
    final entries = value.entries.toList()
      ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
    return <String, Object?>{
      for (final entry in entries)
        entry.key.toString(): _canonicalizeJsonValue(entry.value),
    };
  }
  if (value is List) {
    return <Object?>[for (final item in value) _canonicalizeJsonValue(item)];
  }
  return value;
}

String computeProfileMetaDigest(Profile profile) {
  final raw = <String, Object?>{
    'url': profile.url,
    'label': profile.label,
    'exitTargets': profile.exitTargets,
    'scriptId': profile.scriptId,
    'overrides': profile.overrides.toJson(),
  };
  final normalized = _canonicalizeJsonValue(jsonDecode(jsonEncode(raw)));
  final canonicalJson = jsonEncode(normalized);
  return sha256.convert(utf8.encode(canonicalJson)).toString();
}

typedef MyPlanProfileBytesReader = Future<Uint8List?> Function(Profile profile);

Future<Uint8List?> defaultProfileBytesReader(Profile profile) async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    return null;
  }
  try {
    final path = await appPath.getProfilePath(profile.id.toString());
    final file = File(path);
    if (!await file.exists()) {
      return null;
    }
    return await file.readAsBytes();
  } catch (_) {
    return null;
  }
}

Future<String> computeProfileYamlSha256(
  Profile profile, {
  Future<Uint8List?> Function(Profile)? readBytes,
}) async {
  if (readBytes == null && Platform.environment.containsKey('FLUTTER_TEST')) {
    return '';
  }
  try {
    final bytes = await (readBytes ?? defaultProfileBytesReader)(profile);
    if (bytes == null) {
      return '';
    }
    return sha256.convert(bytes).toString();
  } catch (_) {
    return '';
  }
}

enum MyPlanProfileIntegrityStatus {
  synced,
  locallyModified,
  remoteOutdated,
  noBaseline,
}

class MyPlanProfileIntegrityReport {
  final MyPlanProfileIntegrityStatus status;
  final List<String> reasons;
  final MyPlanProfileBaseline? baseline;
  final String currentYamlSha256;
  final String currentMetaDigest;
  final String? remoteTreeUpdatedAt;

  const MyPlanProfileIntegrityReport({
    required this.status,
    this.reasons = const [],
    this.baseline,
    required this.currentYamlSha256,
    required this.currentMetaDigest,
    this.remoteTreeUpdatedAt,
  });

  bool get isModified => status == MyPlanProfileIntegrityStatus.locallyModified;

  bool get isOutdated => status == MyPlanProfileIntegrityStatus.remoteOutdated;

  bool get hasIssue => isModified || isOutdated;

  @override
  bool operator ==(Object other) {
    return other is MyPlanProfileIntegrityReport &&
        other.status == status &&
        _stringListEq.equals(other.reasons, reasons) &&
        other.baseline == baseline &&
        other.currentYamlSha256 == currentYamlSha256 &&
        other.currentMetaDigest == currentMetaDigest &&
        other.remoteTreeUpdatedAt == remoteTreeUpdatedAt;
  }

  @override
  int get hashCode => Object.hash(
    status,
    _stringListEq.hash(reasons),
    baseline,
    currentYamlSha256,
    currentMetaDigest,
    remoteTreeUpdatedAt,
  );
}

MyPlanProfileIntegrityReport evaluateProfileIntegrity({
  required Profile profile,
  required MyPlanProfileBaseline? baseline,
  required String currentYamlSha256,
  required String currentMetaDigest,
  String? remoteTreeUpdatedAt,
  bool isZh = true,
}) {
  final cleanRemote = remoteTreeUpdatedAt?.trim() ?? '';
  if (baseline != null) {
    final yamlChanged =
        baseline.yamlSha256.isNotEmpty &&
        currentYamlSha256.isNotEmpty &&
        currentYamlSha256 != baseline.yamlSha256;
    final metaChanged = currentMetaDigest != baseline.metaDigest;
    if (yamlChanged || metaChanged) {
      final reasons = <String>[
        if (yamlChanged)
          isZh ? 'YAML 文件内容已被修改' : 'YAML file contents were modified',
        if (metaChanged)
          isZh
              ? '配置名称、脚本或覆盖规则已被修改'
              : 'Profile label, script, or overrides were modified',
      ];
      return MyPlanProfileIntegrityReport(
        status: MyPlanProfileIntegrityStatus.locallyModified,
        reasons: List.unmodifiable(reasons),
        baseline: baseline,
        currentYamlSha256: currentYamlSha256,
        currentMetaDigest: currentMetaDigest,
        remoteTreeUpdatedAt: cleanRemote.isEmpty ? null : cleanRemote,
      );
    }
  }

  final remoteDt = cleanRemote.isEmpty
      ? null
      : DateTime.tryParse(cleanRemote)?.toUtc();
  if (remoteDt != null) {
    var drifted = false;
    if (baseline != null) {
      final cleanBaselineRemote = baseline.remoteTreeUpdatedAt.trim();
      final baselineRemoteDt = cleanBaselineRemote.isEmpty
          ? null
          : DateTime.tryParse(cleanBaselineRemote)?.toUtc();
      if (baselineRemoteDt != null) {
        drifted = remoteDt.isAfter(
          baselineRemoteDt.add(const Duration(seconds: 1)),
        );
      } else {
        final syncedDt = DateTime.tryParse(
          baseline.syncedAtIso.trim(),
        )?.toUtc();
        if (syncedDt != null) {
          drifted = remoteDt.isAfter(syncedDt.add(const Duration(seconds: 2)));
        }
      }
    } else if (profile.lastUpdateDate != null) {
      drifted = remoteDt.isAfter(
        profile.lastUpdateDate!.toUtc().add(const Duration(seconds: 2)),
      );
    }
    if (drifted) {
      return MyPlanProfileIntegrityReport(
        status: MyPlanProfileIntegrityStatus.remoteOutdated,
        reasons: List.unmodifiable([
          isZh
              ? '云端分流配置有新版本，请同步最新订阅'
              : 'Remote Horizon configuration has a newer update',
        ]),
        baseline: baseline,
        currentYamlSha256: currentYamlSha256,
        currentMetaDigest: currentMetaDigest,
        remoteTreeUpdatedAt: cleanRemote,
      );
    }
  }

  return MyPlanProfileIntegrityReport(
    status: baseline == null
        ? MyPlanProfileIntegrityStatus.noBaseline
        : MyPlanProfileIntegrityStatus.synced,
    reasons: const [],
    baseline: baseline,
    currentYamlSha256: currentYamlSha256,
    currentMetaDigest: currentMetaDigest,
    remoteTreeUpdatedAt: cleanRemote.isEmpty ? null : cleanRemote,
  );
}

class MyPlanProfileIntegrityStore {
  MyPlanProfileIntegrityStore({
    Future<SharedPreferences?> Function()? prefsProvider,
  }) : _prefsProvider = prefsProvider ?? _defaultPrefsProvider;

  final Future<SharedPreferences?> Function() _prefsProvider;
  final Map<int, MyPlanProfileBaseline> _cache = <int, MyPlanProfileBaseline>{};
  Future<void>? _loadFuture;
  Future<void> _persistQueue = Future<void>.value();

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

  Future<void> _ensureLoaded() {
    return _loadFuture ??= _loadFromPrefs();
  }

  Future<void> _loadFromPrefs() async {
    try {
      final prefs = await _prefsProvider();
      final raw = prefs?.getString(_profileBaselineStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        return;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return;
      }
      for (final entry in decoded.entries) {
        final keyId = int.tryParse(entry.key.toString());
        if (keyId == null || entry.value is! Map) {
          continue;
        }
        final baseline = MyPlanProfileBaseline.fromJson(
          Map<String, dynamic>.from(entry.value as Map),
        );
        if (baseline.profileId >= 0) {
          _cache.putIfAbsent(keyId, () => baseline);
        }
      }
    } catch (_) {
      // Ignore corrupt or unavailable preferences storage.
    }
  }

  Future<void> _persistAll() {
    final snapshot = <String, Object?>{
      for (final entry in _cache.entries) '${entry.key}': entry.value.toJson(),
    };
    final encoded = jsonEncode(snapshot);
    final run = _persistQueue.then((_) async {
      try {
        final prefs = await _prefsProvider();
        if (prefs == null) {
          return;
        }
        if (snapshot.isEmpty) {
          await prefs.remove(_profileBaselineStorageKey);
        } else {
          await prefs.setString(_profileBaselineStorageKey, encoded);
        }
      } catch (_) {
        // Ignore storage write errors so sync flows never fail.
      }
    });
    _persistQueue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<MyPlanProfileBaseline?> load(int profileId) async {
    await _ensureLoaded();
    return _cache[profileId];
  }

  Future<void> save(MyPlanProfileBaseline baseline) async {
    await _ensureLoaded();
    _cache[baseline.profileId] = baseline;
    await _persistAll();
  }

  Future<void> remove(int profileId) async {
    await _ensureLoaded();
    _cache.remove(profileId);
    await _persistAll();
  }

  Future<Set<int>> allProfileIds() async {
    await _ensureLoaded();
    return _cache.keys.toSet();
  }
}

final myPlanProfileIntegrityStoreProvider =
    Provider<MyPlanProfileIntegrityStore>(
      (ref) => MyPlanProfileIntegrityStore(),
    );

final myPlanProfileBytesReaderProvider = Provider<MyPlanProfileBytesReader>(
  (ref) => defaultProfileBytesReader,
);

class MyPlanProfileIntegrityTickNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() {
    state = state + 1;
  }
}

final myPlanProfileIntegrityTickProvider =
    NotifierProvider<MyPlanProfileIntegrityTickNotifier, int>(
      MyPlanProfileIntegrityTickNotifier.new,
    );

typedef MyPlanProfileIntegrityParams = ({
  Profile profile,
  String? remoteUpdatedAt,
  bool isZh,
});

final myPlanProfileIntegrityProvider = FutureProvider.autoDispose
    .family<MyPlanProfileIntegrityReport, MyPlanProfileIntegrityParams>((
      ref,
      params,
    ) async {
      ref.watch(myPlanProfileIntegrityTickProvider);
      final store = ref.watch(myPlanProfileIntegrityStoreProvider);
      final readBytes = ref.watch(myPlanProfileBytesReaderProvider);
      final baseline = await store.load(params.profile.id);
      final yamlSha256 = await computeProfileYamlSha256(
        params.profile,
        readBytes: readBytes,
      );
      final metaDigest = computeProfileMetaDigest(params.profile);
      return evaluateProfileIntegrity(
        profile: params.profile,
        baseline: baseline,
        currentYamlSha256: yamlSha256,
        currentMetaDigest: metaDigest,
        remoteTreeUpdatedAt: params.remoteUpdatedAt,
        isZh: params.isZh,
      );
    });
