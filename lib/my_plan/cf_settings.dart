import 'package:collection/collection.dart';

const defaultCloudflarePreferredCnames = <String>[
  'www.wto.org',
  'icook.hk',
  'cfsaas.080112.xyz',
];

const allCloudflareRegionTags = <String>['HK', 'JP', 'SG', 'US'];
const defaultCloudflarePreferredRegions = <String>['HK', 'JP', 'SG', 'US'];
const defaultCfProfileId = 'default';
const defaultCfProfileName = '默认优选';

const cfAutoCooldownMinuteOptions = <int>[30, 60, 120, 180, 360, 1440];
const defaultCfAutoCooldownMinutes = 60;
const cfMinAcceptableMbpsOptions = <double>[0, 10, 15, 20, 30];
const defaultCfMinAcceptableMbps = 0.0;
const defaultCfDownloadTestHost = 'speed.cloudflare.com';
const defaultCfDownloadTestPath = '/__down?bytes=1048576';

const allowedNodeIpVersions = <String>[
  'ipv6-prefer',
  'ipv4-prefer',
  'ipv4-only',
  'ipv6-only',
];

String formatNodeIpVersionLabel(String? version) => switch (version) {
  'ipv6-prefer' => '优先 IPv6',
  'ipv4-prefer' => '优先 IPv4',
  'ipv4-only' => '仅 IPv4',
  'ipv6-only' => '仅 IPv6',
  _ => '跟随订阅默认',
};

const _strListEq = ListEquality<String>();
const _profileListEq = ListEquality<CfProfile>();
const _overrideMapEq = MapEquality<String, CfNodeOverride>();

String formatCfCooldownLabel(int minutes) => switch (minutes) {
  30 => '30 分钟',
  60 => '1 小时',
  120 => '2 小时',
  180 => '3 小时',
  360 => '6 小时',
  1440 => '24 小时',
  _ => '$minutes 分钟',
};

String formatCfRegionLabel(String code) => switch (code.toUpperCase()) {
  'HK' => '香港 (HK)',
  'JP' => '日本 (JP)',
  'SG' => '新加坡 (SG)',
  'US' => '美国 (US)',
  _ => code.toUpperCase(),
};

String formatCfMinSpeedLabel(double mbps) =>
    mbps <= 0 ? '仅验活（非 0 速）' : '${mbps.toStringAsFixed(0)} Mbps';

List<String> normalizePreferredRegions(Iterable<String> raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final item in raw) {
    final cleaned = item.trim().toUpperCase();
    if (allCloudflareRegionTags.contains(cleaned) && seen.add(cleaned)) {
      out.add(cleaned);
    }
  }
  return List.unmodifiable(out);
}

List<String> normalizePreferredCnames(Iterable<String> raw) {
  final seen = <String>{};
  final out = <String>[];
  for (final item in raw) {
    final cleaned = item.trim().toLowerCase();
    if (cleaned.isEmpty ||
        cleaned.contains(RegExp(r'[\s/@?#:]')) ||
        !seen.add(cleaned)) {
      continue;
    }
    out.add(cleaned);
  }
  return List.unmodifiable(out);
}

enum CfNodeOverrideMode { followDefault, profile, fixed, domain }

String formatCfNodeOverrideMode(CfNodeOverrideMode mode) => switch (mode) {
  CfNodeOverrideMode.followDefault => '跟随默认档案',
  CfNodeOverrideMode.profile => '指定档案',
  CfNodeOverrideMode.fixed => '固定 IP',
  CfNodeOverrideMode.domain => '原生域名（不优选）',
};

class CfProfile {
  final String id;
  final String name;
  final List<String> preferredRegions;
  final bool enableCnameHybrid;
  final List<String> preferredCnames;
  final String? pinnedIpv4;
  final String? pinnedIpv6;
  final String? lastColo;
  final String? lastRegion;
  final int? lastTtfbMs;
  final int? lastJitterMs;
  final double? lastLossRate;
  final bool? lastH3Ok;
  final double? lastDownloadMbps;

  const CfProfile({
    this.id = defaultCfProfileId,
    this.name = defaultCfProfileName,
    this.preferredRegions = defaultCloudflarePreferredRegions,
    this.enableCnameHybrid = true,
    this.preferredCnames = defaultCloudflarePreferredCnames,
    this.pinnedIpv4,
    this.pinnedIpv6,
    this.lastColo,
    this.lastRegion,
    this.lastTtfbMs,
    this.lastJitterMs,
    this.lastLossRate,
    this.lastH3Ok,
    this.lastDownloadMbps,
  });

  bool get hasPinnedIp =>
      (pinnedIpv4 != null && pinnedIpv4!.isNotEmpty) ||
      (pinnedIpv6 != null && pinnedIpv6!.isNotEmpty);

  CfProfile copyWith({
    String? id,
    String? name,
    List<String>? preferredRegions,
    bool? enableCnameHybrid,
    List<String>? preferredCnames,
    String? pinnedIpv4,
    bool clearPinnedIpv4 = false,
    String? pinnedIpv6,
    bool clearPinnedIpv6 = false,
    String? lastColo,
    String? lastRegion,
    int? lastTtfbMs,
    int? lastJitterMs,
    double? lastLossRate,
    bool? lastH3Ok,
    double? lastDownloadMbps,
    bool clearMetrics = false,
  }) {
    final nextName = (name ?? this.name).trim();
    final nextV4 = clearPinnedIpv4
        ? null
        : (pinnedIpv4 ?? this.pinnedIpv4)?.trim();
    final nextV6 = clearPinnedIpv6
        ? null
        : (pinnedIpv6 ?? this.pinnedIpv6)?.trim();
    return CfProfile(
      id: (id ?? this.id).trim().isEmpty ? defaultCfProfileId : (id ?? this.id).trim(),
      name: nextName.isEmpty ? defaultCfProfileName : nextName,
      preferredRegions: preferredRegions != null
          ? normalizePreferredRegions(preferredRegions)
          : this.preferredRegions,
      enableCnameHybrid: enableCnameHybrid ?? this.enableCnameHybrid,
      preferredCnames: preferredCnames != null
          ? normalizePreferredCnames(preferredCnames)
          : this.preferredCnames,
      pinnedIpv4: (nextV4 != null && nextV4.isNotEmpty) ? nextV4 : null,
      pinnedIpv6: (nextV6 != null && nextV6.isNotEmpty) ? nextV6 : null,
      lastColo: clearMetrics ? null : (lastColo ?? this.lastColo),
      lastRegion: clearMetrics ? null : (lastRegion ?? this.lastRegion),
      lastTtfbMs: clearMetrics ? null : (lastTtfbMs ?? this.lastTtfbMs),
      lastJitterMs: clearMetrics ? null : (lastJitterMs ?? this.lastJitterMs),
      lastLossRate: clearMetrics ? null : (lastLossRate ?? this.lastLossRate),
      lastH3Ok: clearMetrics ? null : (lastH3Ok ?? this.lastH3Ok),
      lastDownloadMbps: clearMetrics
          ? null
          : (lastDownloadMbps ?? this.lastDownloadMbps),
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'preferredRegions': preferredRegions,
    'enableCnameHybrid': enableCnameHybrid,
    'preferredCnames': preferredCnames,
    if (pinnedIpv4 != null) 'pinnedIpv4': pinnedIpv4,
    if (pinnedIpv6 != null) 'pinnedIpv6': pinnedIpv6,
    if (lastColo != null) 'lastColo': lastColo,
    if (lastRegion != null) 'lastRegion': lastRegion,
    if (lastTtfbMs != null) 'lastTtfbMs': lastTtfbMs,
    if (lastJitterMs != null) 'lastJitterMs': lastJitterMs,
    if (lastLossRate != null) 'lastLossRate': lastLossRate,
    if (lastH3Ok != null) 'lastH3Ok': lastH3Ok,
    if (lastDownloadMbps != null) 'lastDownloadMbps': lastDownloadMbps,
  };

  factory CfProfile.fromJson(Map<String, Object?> json) {
    final rawId = (json['id'] as String? ?? '').trim();
    final rawName = (json['name'] as String? ?? '').trim();
    final rawRegions = json['preferredRegions'];
    final rawCnames = json['preferredCnames'];
    final v4 = (json['pinnedIpv4'] as String?)?.trim();
    final v6 = (json['pinnedIpv6'] as String?)?.trim();
    return CfProfile(
      id: rawId.isEmpty ? defaultCfProfileId : rawId,
      name: rawName.isEmpty ? defaultCfProfileName : rawName,
      preferredRegions: rawRegions is List
          ? normalizePreferredRegions(rawRegions.whereType<String>())
          : defaultCloudflarePreferredRegions,
      enableCnameHybrid: json['enableCnameHybrid'] is bool
          ? json['enableCnameHybrid'] as bool
          : true,
      preferredCnames: rawCnames is List
          ? normalizePreferredCnames(rawCnames.whereType<String>())
          : defaultCloudflarePreferredCnames,
      pinnedIpv4: (v4 != null && v4.isNotEmpty) ? v4 : null,
      pinnedIpv6: (v6 != null && v6.isNotEmpty) ? v6 : null,
      lastColo: (json['lastColo'] as String?)?.trim(),
      lastRegion: (json['lastRegion'] as String?)?.trim(),
      lastTtfbMs: (json['lastTtfbMs'] as num?)?.toInt(),
      lastJitterMs: (json['lastJitterMs'] as num?)?.toInt(),
      lastLossRate: (json['lastLossRate'] as num?)?.toDouble(),
      lastH3Ok: json['lastH3Ok'] is bool ? json['lastH3Ok'] as bool : null,
      lastDownloadMbps: (json['lastDownloadMbps'] as num?)?.toDouble(),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CfProfile &&
        other.id == id &&
        other.name == name &&
        _strListEq.equals(other.preferredRegions, preferredRegions) &&
        other.enableCnameHybrid == enableCnameHybrid &&
        _strListEq.equals(other.preferredCnames, preferredCnames) &&
        other.pinnedIpv4 == pinnedIpv4 &&
        other.pinnedIpv6 == pinnedIpv6 &&
        other.lastColo == lastColo &&
        other.lastRegion == lastRegion &&
        other.lastTtfbMs == lastTtfbMs &&
        other.lastJitterMs == lastJitterMs &&
        other.lastLossRate == lastLossRate &&
        other.lastH3Ok == lastH3Ok &&
        other.lastDownloadMbps == lastDownloadMbps;
  }

  @override
  int get hashCode => Object.hash(
    id,
    name,
    _strListEq.hash(preferredRegions),
    enableCnameHybrid,
    _strListEq.hash(preferredCnames),
    pinnedIpv4,
    pinnedIpv6,
    lastColo,
    lastRegion,
    lastTtfbMs,
    lastJitterMs,
    lastLossRate,
    lastH3Ok,
    lastDownloadMbps,
  );
}

class CfNodeOverride {
  final CfNodeOverrideMode mode;
  final String? profileId;
  final String? fixedIpv4;
  final String? fixedIpv6;

  const CfNodeOverride({
    this.mode = CfNodeOverrideMode.followDefault,
    this.profileId,
    this.fixedIpv4,
    this.fixedIpv6,
  });

  bool get isDefault => mode == CfNodeOverrideMode.followDefault;

  CfNodeOverride copyWith({
    CfNodeOverrideMode? mode,
    String? profileId,
    String? fixedIpv4,
    String? fixedIpv6,
  }) => CfNodeOverride(
    mode: mode ?? this.mode,
    profileId: profileId ?? this.profileId,
    fixedIpv4: fixedIpv4 ?? this.fixedIpv4,
    fixedIpv6: fixedIpv6 ?? this.fixedIpv6,
  );

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    if (profileId != null && profileId!.isNotEmpty) 'profileId': profileId,
    if (fixedIpv4 != null && fixedIpv4!.isNotEmpty) 'fixedIpv4': fixedIpv4,
    if (fixedIpv6 != null && fixedIpv6!.isNotEmpty) 'fixedIpv6': fixedIpv6,
  };

  factory CfNodeOverride.fromJson(Map<String, Object?> json) {
    final modeName = (json['mode'] as String? ?? '').trim();
    final mode = CfNodeOverrideMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => CfNodeOverrideMode.followDefault,
    );
    final pid = (json['profileId'] as String?)?.trim();
    final v4 = (json['fixedIpv4'] as String?)?.trim();
    final v6 = (json['fixedIpv6'] as String?)?.trim();
    return CfNodeOverride(
      mode: mode,
      profileId: (pid != null && pid.isNotEmpty) ? pid : null,
      fixedIpv4: (v4 != null && v4.isNotEmpty) ? v4 : null,
      fixedIpv6: (v6 != null && v6.isNotEmpty) ? v6 : null,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CfNodeOverride &&
        other.mode == mode &&
        other.profileId == profileId &&
        other.fixedIpv4 == fixedIpv4 &&
        other.fixedIpv6 == fixedIpv6;
  }

  @override
  int get hashCode => Object.hash(mode, profileId, fixedIpv4, fixedIpv6);
}

class CfOptimizerSettings {
  final int autoCooldownMinutes;
  final bool enableCnameHybrid;
  final List<String> preferredCnames;
  final List<String> preferredRegions;
  final double minAcceptableMbps;
  final bool autoFallbackEnabled;
  final String downloadTestHost;
  final String downloadTestPath;
  final String activeProfileId;
  final List<CfProfile> profiles;
  final Map<String, CfNodeOverride> nodeOverrides;

  const CfOptimizerSettings({
    this.autoCooldownMinutes = defaultCfAutoCooldownMinutes,
    this.enableCnameHybrid = true,
    this.preferredCnames = defaultCloudflarePreferredCnames,
    this.preferredRegions = defaultCloudflarePreferredRegions,
    this.minAcceptableMbps = defaultCfMinAcceptableMbps,
    this.autoFallbackEnabled = true,
    this.downloadTestHost = defaultCfDownloadTestHost,
    this.downloadTestPath = defaultCfDownloadTestPath,
    this.activeProfileId = defaultCfProfileId,
    this.profiles = const [CfProfile()],
    this.nodeOverrides = const {},
  });

  Duration get autoCooldown => Duration(minutes: autoCooldownMinutes);

  List<CfProfile> get effectiveProfiles =>
      profiles.isEmpty ? const [CfProfile()] : profiles;

  CfProfile get activeProfile {
    final list = effectiveProfiles;
    return list.firstWhere(
      (p) => p.id == activeProfileId,
      orElse: () => list.first,
    );
  }

  CfProfile? profileById(String? id) {
    if (id == null || id.isEmpty) return null;
    return effectiveProfiles.firstWhereOrNull((p) => p.id == id);
  }

  bool get hasAnyProfileSelection =>
      effectiveProfiles.any((p) => p.hasPinnedIp) ||
      nodeOverrides.values.any((o) => !o.isDefault);

  CfOptimizerSettings upsertProfile(CfProfile profile) {
    final list = List<CfProfile>.from(effectiveProfiles);
    final idx = list.indexWhere((p) => p.id == profile.id);
    if (idx >= 0) {
      list[idx] = profile;
    } else {
      list.add(profile);
    }
    final isActive = profile.id == activeProfileId || list.length == 1;
    return copyWith(
      profiles: list,
      enableCnameHybrid: isActive ? profile.enableCnameHybrid : null,
      preferredCnames: isActive ? profile.preferredCnames : null,
      preferredRegions: isActive ? profile.preferredRegions : null,
    );
  }

  CfOptimizerSettings deleteProfile(String id) {
    if (id == defaultCfProfileId) return this;
    final nextList = effectiveProfiles.where((p) => p.id != id).toList();
    if (nextList.isEmpty) nextList.add(const CfProfile());
    final nextActive = activeProfileId == id ? nextList.first.id : activeProfileId;
    final nextOverrides = <String, CfNodeOverride>{
      for (final entry in nodeOverrides.entries)
        if (entry.value.mode == CfNodeOverrideMode.profile &&
            entry.value.profileId == id)
          entry.key: const CfNodeOverride(mode: CfNodeOverrideMode.followDefault)
        else
          entry.key: entry.value,
    }..removeWhere((_, v) => v.isDefault);
    return copyWith(
      activeProfileId: nextActive,
      profiles: nextList,
      nodeOverrides: nextOverrides,
    );
  }

  CfOptimizerSettings withNodeOverride(String nodeId, CfNodeOverride override) {
    final key = nodeId.trim();
    if (key.isEmpty) return this;
    final next = Map<String, CfNodeOverride>.from(nodeOverrides);
    if (override.isDefault) {
      next.remove(key);
    } else {
      next[key] = override;
    }
    return copyWith(nodeOverrides: next);
  }

  CfOptimizerSettings copyWith({
    int? autoCooldownMinutes,
    bool? enableCnameHybrid,
    List<String>? preferredCnames,
    List<String>? preferredRegions,
    double? minAcceptableMbps,
    bool? autoFallbackEnabled,
    String? downloadTestHost,
    String? downloadTestPath,
    String? activeProfileId,
    List<CfProfile>? profiles,
    Map<String, CfNodeOverride>? nodeOverrides,
  }) {
    final nextCooldown = autoCooldownMinutes ?? this.autoCooldownMinutes;
    final nextMinMbps = minAcceptableMbps ?? this.minAcceptableMbps;
    final nextHost = (downloadTestHost ?? this.downloadTestHost).trim();
    final nextPath = (downloadTestPath ?? this.downloadTestPath).trim();
    final nextCnameHybrid = enableCnameHybrid ?? this.enableCnameHybrid;
    final nextCnames = preferredCnames != null
        ? normalizePreferredCnames(preferredCnames)
        : this.preferredCnames;
    final nextRegions = preferredRegions != null
        ? normalizePreferredRegions(preferredRegions)
        : this.preferredRegions;
    final baseProfiles = profiles != null && profiles.isNotEmpty
        ? List<CfProfile>.from(profiles)
        : List<CfProfile>.from(effectiveProfiles);
    final nextActiveId = (activeProfileId ?? this.activeProfileId).trim();
    final resolvedActiveId = baseProfiles.any((p) => p.id == nextActiveId)
        ? nextActiveId
        : baseProfiles.first.id;
    // Keep active profile synchronized when top-level region/CNAME fields are edited directly.
    if (profiles == null &&
        (enableCnameHybrid != null ||
            preferredCnames != null ||
            preferredRegions != null)) {
      final idx = baseProfiles.indexWhere((p) => p.id == resolvedActiveId);
      if (idx >= 0) {
        baseProfiles[idx] = baseProfiles[idx].copyWith(
          enableCnameHybrid: nextCnameHybrid,
          preferredCnames: nextCnames,
          preferredRegions: nextRegions,
        );
      }
    }
    final activeProf = baseProfiles.firstWhere(
      (p) => p.id == resolvedActiveId,
      orElse: () => baseProfiles.first,
    );
    return CfOptimizerSettings(
      autoCooldownMinutes: cfAutoCooldownMinuteOptions.contains(nextCooldown)
          ? nextCooldown
          : defaultCfAutoCooldownMinutes,
      enableCnameHybrid: enableCnameHybrid ?? activeProf.enableCnameHybrid,
      preferredCnames: preferredCnames != null
          ? nextCnames
          : activeProf.preferredCnames,
      preferredRegions: preferredRegions != null
          ? nextRegions
          : activeProf.preferredRegions,
      minAcceptableMbps: nextMinMbps.isFinite && nextMinMbps >= 0
          ? nextMinMbps
          : defaultCfMinAcceptableMbps,
      autoFallbackEnabled: autoFallbackEnabled ?? this.autoFallbackEnabled,
      downloadTestHost: nextHost.isEmpty ? defaultCfDownloadTestHost : nextHost,
      downloadTestPath: nextPath.isEmpty
          ? defaultCfDownloadTestPath
          : (nextPath.startsWith('/') ? nextPath : '/$nextPath'),
      activeProfileId: resolvedActiveId,
      profiles: List.unmodifiable(baseProfiles),
      nodeOverrides: Map.unmodifiable(nodeOverrides ?? this.nodeOverrides),
    );
  }

  Map<String, Object?> toJson() => {
    'autoCooldownMinutes': autoCooldownMinutes,
    'enableCnameHybrid': enableCnameHybrid,
    'preferredCnames': preferredCnames,
    'preferredRegions': preferredRegions,
    'minAcceptableMbps': minAcceptableMbps,
    'autoFallbackEnabled': autoFallbackEnabled,
    'downloadTestHost': downloadTestHost,
    'downloadTestPath': downloadTestPath,
    'activeProfileId': activeProfileId,
    'profiles': effectiveProfiles.map((p) => p.toJson()).toList(),
    if (nodeOverrides.isNotEmpty)
      'nodeOverrides': {
        for (final entry in nodeOverrides.entries)
          entry.key: entry.value.toJson(),
      },
  };

  factory CfOptimizerSettings.fromJson(Map<String, Object?> json) {
    final rawCooldown = json['autoCooldownMinutes'];
    final cooldown =
        rawCooldown is int && cfAutoCooldownMinuteOptions.contains(rawCooldown)
        ? rawCooldown
        : defaultCfAutoCooldownMinutes;
    final rawCnames = json['preferredCnames'];
    final cnames = rawCnames is List
        ? normalizePreferredCnames(rawCnames.whereType<String>())
        : defaultCloudflarePreferredCnames;
    final rawRegions = json['preferredRegions'];
    final regions = rawRegions is List
        ? normalizePreferredRegions(rawRegions.whereType<String>())
        : defaultCloudflarePreferredRegions;
    final rawMinMbps = json['minAcceptableMbps'];
    final minMbps = rawMinMbps is num && rawMinMbps.isFinite && rawMinMbps >= 0
        ? rawMinMbps.toDouble()
        : defaultCfMinAcceptableMbps;
    final rawHost = (json['downloadTestHost'] as String? ?? '').trim();
    final rawPath = (json['downloadTestPath'] as String? ?? '').trim();
    final enableCname = json['enableCnameHybrid'] is bool
        ? json['enableCnameHybrid'] as bool
        : true;

    final rawProfiles = json['profiles'];
    final parsedProfiles = <CfProfile>[];
    if (rawProfiles is List) {
      for (final item in rawProfiles) {
        if (item is Map) {
          parsedProfiles.add(
            CfProfile.fromJson(Map<String, Object?>.from(item)),
          );
        }
      }
    }
    if (parsedProfiles.isEmpty) {
      parsedProfiles.add(
        CfProfile(
          id: defaultCfProfileId,
          name: defaultCfProfileName,
          preferredRegions: regions,
          enableCnameHybrid: enableCname,
          preferredCnames: cnames,
        ),
      );
    }
    final rawActive = (json['activeProfileId'] as String? ?? '').trim();
    final activeId = parsedProfiles.any((p) => p.id == rawActive)
        ? rawActive
        : parsedProfiles.first.id;
    final rawOverrides = json['nodeOverrides'];
    final parsedOverrides = <String, CfNodeOverride>{};
    if (rawOverrides is Map) {
      for (final entry in rawOverrides.entries) {
        final key = entry.key.toString().trim();
        if (key.isEmpty || entry.value is! Map) continue;
        final ov = CfNodeOverride.fromJson(
          Map<String, Object?>.from(entry.value as Map),
        );
        if (!ov.isDefault) parsedOverrides[key] = ov;
      }
    }
    return CfOptimizerSettings(
      autoCooldownMinutes: cooldown,
      enableCnameHybrid: enableCname,
      preferredCnames: cnames,
      preferredRegions: regions,
      minAcceptableMbps: minMbps,
      autoFallbackEnabled: json['autoFallbackEnabled'] is bool
          ? json['autoFallbackEnabled'] as bool
          : true,
      downloadTestHost: rawHost.isEmpty ? defaultCfDownloadTestHost : rawHost,
      downloadTestPath: rawPath.isEmpty
          ? defaultCfDownloadTestPath
          : (rawPath.startsWith('/') ? rawPath : '/$rawPath'),
      activeProfileId: activeId,
      profiles: List.unmodifiable(parsedProfiles),
      nodeOverrides: Map.unmodifiable(parsedOverrides),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is CfOptimizerSettings &&
        other.autoCooldownMinutes == autoCooldownMinutes &&
        other.enableCnameHybrid == enableCnameHybrid &&
        _strListEq.equals(other.preferredCnames, preferredCnames) &&
        _strListEq.equals(other.preferredRegions, preferredRegions) &&
        other.minAcceptableMbps == minAcceptableMbps &&
        other.autoFallbackEnabled == autoFallbackEnabled &&
        other.downloadTestHost == downloadTestHost &&
        other.downloadTestPath == downloadTestPath &&
        other.activeProfileId == activeProfileId &&
        _profileListEq.equals(other.profiles, profiles) &&
        _overrideMapEq.equals(other.nodeOverrides, nodeOverrides);
  }

  @override
  int get hashCode => Object.hash(
    autoCooldownMinutes,
    enableCnameHybrid,
    _strListEq.hash(preferredCnames),
    _strListEq.hash(preferredRegions),
    minAcceptableMbps,
    autoFallbackEnabled,
    downloadTestHost,
    downloadTestPath,
    activeProfileId,
    _profileListEq.hash(profiles),
    _overrideMapEq.hash(nodeOverrides),
  );
}
