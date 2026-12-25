import 'dart:io';

import 'cf_settings.dart';

const cfOverridesKey = 'cf-proxy-server-overrides';

String cfNodeIdOfPlan(String plan) {
  final idx = plan.indexOf('/');
  return (idx > 0 ? plan.substring(0, idx) : plan).trim();
}

String cfHostDisplayName(String proxyName) {
  final idx = proxyName.indexOf(' · ');
  if (idx > 0) return proxyName.substring(0, idx).trim();
  final dash = proxyName.indexOf(' - ');
  if (dash > 0) return proxyName.substring(0, dash).trim();
  return proxyName.trim();
}

typedef CfHostGroup = ({
  String nodeId,
  String displayName,
  List<CfPlan> plans,
});

List<CfHostGroup> cfHostGroupsFromPlans(Iterable<CfPlan> plans) {
  final byNode = <String, List<CfPlan>>{};
  final labels = <String, String>{};
  for (final plan in plans) {
    final nid = cfNodeIdOfPlan(plan.plan);
    if (nid.isEmpty) continue;
    byNode.putIfAbsent(nid, () => []).add(plan);
    labels.putIfAbsent(nid, () => cfHostDisplayName(plan.name));
  }
  return [
    for (final entry in byNode.entries)
      (
        nodeId: entry.key,
        displayName: labels[entry.key] ?? entry.key,
        plans: List<CfPlan>.unmodifiable(entry.value),
      ),
  ];
}

void applyNodeIpVersionOverridesToRawConfig({
  required Map rawConfig,
  required bool ipv6MasterEnabled,
  required Map<String, String> nodeIpVersionOverrides,
  Map<String, String> nodeDisplayNames = const {},
}) {
  if (!ipv6MasterEnabled) {
    rawConfig['ipv6'] = false;
    final dns = rawConfig['dns'];
    if (dns is Map) {
      final dnsCopy = Map<String, dynamic>.from(dns);
      dnsCopy['ipv6'] = false;
      rawConfig['dns'] = dnsCopy;
    }
  }
  final proxies = rawConfig['proxies'];
  if (proxies is! List) return;
  if (ipv6MasterEnabled && nodeIpVersionOverrides.isEmpty) return;

  final nameToNodeId = <String, String>{
    for (final entry in nodeDisplayNames.entries)
      entry.value.trim(): entry.key.trim(),
  };

  final updated = List<dynamic>.of(proxies);
  var changed = false;
  for (final (index, proxy) in proxies.indexed) {
    if (proxy is! Map) continue;
    String? nextVersion;
    if (!ipv6MasterEnabled) {
      nextVersion = 'ipv4-only';
    } else {
      String? nodeId;
      final meta = proxy['x-horizon-cf'];
      if (meta is Map && meta['plan'] is String) {
        nodeId = cfNodeIdOfPlan(meta['plan'] as String);
      }
      if ((nodeId == null || !nodeIpVersionOverrides.containsKey(nodeId)) &&
          proxy['name'] is String) {
        final hostLabel = cfHostDisplayName(proxy['name'] as String);
        final mapped = nameToNodeId[hostLabel];
        if (mapped != null && nodeIpVersionOverrides.containsKey(mapped)) {
          nodeId = mapped;
        }
      }
      if (nodeId != null) {
        nextVersion = nodeIpVersionOverrides[nodeId];
      }
    }
    if (nextVersion != null && proxy['ip-version'] != nextVersion) {
      final copy = Map<String, dynamic>.from(proxy);
      copy['ip-version'] = nextVersion;
      updated[index] = copy;
      changed = true;
    }
  }
  if (changed) {
    rawConfig['proxies'] = updated;
  }
}

String? _pickProfileIp({
  required String? ipv4,
  required String? ipv6,
  required bool ipv6MasterEnabled,
  required String? effectiveIpVersion,
}) {
  final v4 = (ipv4 != null && InternetAddress.tryParse(ipv4) != null)
      ? ipv4
      : null;
  final v6 = (ipv6 != null && InternetAddress.tryParse(ipv6) != null)
      ? ipv6
      : null;
  if (!ipv6MasterEnabled || effectiveIpVersion == 'ipv4-only') {
    return v4;
  }
  if (effectiveIpVersion == 'ipv6-only') {
    return v6;
  }
  if (effectiveIpVersion == 'ipv6-prefer') {
    return v6 ?? v4;
  }
  return v4 ?? v6;
}

({bool skipDomain, String? ip}) resolveCfOverrideForNode({
  required CfOptimizerSettings settings,
  required String nodeId,
  required bool ipv6MasterEnabled,
  required String? effectiveIpVersion,
}) {
  final ov = settings.nodeOverrides[nodeId];
  if (ov != null) {
    switch (ov.mode) {
      case CfNodeOverrideMode.domain:
        return (skipDomain: true, ip: null);
      case CfNodeOverrideMode.fixed:
        return (
          skipDomain: false,
          ip: _pickProfileIp(
            ipv4: ov.fixedIpv4,
            ipv6: ov.fixedIpv6,
            ipv6MasterEnabled: ipv6MasterEnabled,
            effectiveIpVersion: effectiveIpVersion,
          ),
        );
      case CfNodeOverrideMode.profile:
        final prof = settings.profileById(ov.profileId) ?? settings.activeProfile;
        return (
          skipDomain: false,
          ip: _pickProfileIp(
            ipv4: prof.pinnedIpv4,
            ipv6: prof.pinnedIpv6,
            ipv6MasterEnabled: ipv6MasterEnabled,
            effectiveIpVersion: effectiveIpVersion,
          ),
        );
      case CfNodeOverrideMode.followDefault:
        break;
    }
  }
  final active = settings.activeProfile;
  return (
    skipDomain: false,
    ip: _pickProfileIp(
      ipv4: active.pinnedIpv4,
      ipv6: active.pinnedIpv6,
      ipv6MasterEnabled: ipv6MasterEnabled,
      effectiveIpVersion: effectiveIpVersion,
    ),
  );
}

enum CfMode { auto, fixed, domain }

typedef CfPreference = ({
  int profileId,
  String plan,
  int revision,
  CfMode mode,
  String? upload,
  String? download,
});

typedef CfTarget = ({String sni, String host, int port});

typedef CfPlan = ({
  String name,
  String plan,
  int revision,
  bool split,
  String server,
  String? downloadServer,
  CfTarget? upload,
  CfTarget? download,
});

CfPreference cfChoice(
  int profileId,
  CfPlan plan,
  CfMode mode,
  String? ip, {
  String? downloadIp,
}) => (
  profileId: profileId,
  plan: plan.plan,
  revision: plan.revision,
  mode: mode,
  upload: plan.upload == null ? null : ip,
  download: plan.download == null ? null : downloadIp ?? ip,
);

Map<String, Object> encodeCfPreference(CfPreference choice) => {
  'profileId': choice.profileId,
  'plan': choice.plan,
  'revision': choice.revision,
  'mode': choice.mode.name,
  if (choice.mode == CfMode.fixed) ...{
    'upload': ?choice.upload,
    'download': ?choice.download,
  },
};

CfPreference parseCfPreference(Map raw) {
  final mode = CfMode.values.byName(raw['mode'] as String);
  final upload = raw['upload'] as String?;
  final download = raw['download'] as String?;
  if ((mode == CfMode.fixed) != (upload != null || download != null) ||
      [
        upload,
        download,
      ].nonNulls.any((ip) => InternetAddress.tryParse(ip) == null)) {
    throw const FormatException('Invalid CF address selection');
  }
  return (
    profileId: raw['profileId'] as int,
    plan: raw['plan'] as String,
    revision: raw['revision'] as int,
    mode: mode,
    upload: upload,
    download: download,
  );
}

CfTarget? _target(Map endpoint, Object? host, Object? reality) {
  final sni = endpoint['servername'];
  final port = endpoint['port'];
  if (sni is! String ||
      sni.trim().isEmpty ||
      host is! String ||
      host.trim().isEmpty ||
      host.contains(RegExp(r'[\r\n]')) ||
      port is! int ||
      port < 1 ||
      port > 65535 ||
      endpoint['tls'] != true ||
      (reality != null && (reality is! Map || reality.isNotEmpty))) {
    return null;
  }
  return (sni: sni, host: host, port: port);
}

bool _hasServer(Map endpoint) =>
    endpoint['server'] is String &&
    (endpoint['server'] as String).trim().isNotEmpty;

CfPlan? _cfPlan(Map proxy) {
  final name = proxy['name'];
  final meta = proxy['x-horizon-cf'];
  final opts = proxy['xhttp-opts'];
  if (name is! String ||
      name.trim().isEmpty ||
      proxy['type'] != 'vless' ||
      proxy['network'] != 'xhttp' ||
      !_hasServer(proxy) ||
      opts is! Map ||
      meta is! Map ||
      meta['version'] is! int ||
      meta['version'] != 1) {
    return null;
  }

  final plan = meta['plan'];
  final revision = meta['revision'];
  final up = meta['upload'];
  final down = meta['download'];
  final split = meta['split'];
  final ds = opts['download-settings'];
  if (plan is! String ||
      plan.trim().isEmpty ||
      revision is! int ||
      revision <= 0 ||
      up is! bool ||
      down is! bool ||
      (!up && !down) ||
      split is! bool ||
      split != opts.containsKey('download-settings')) {
    return null;
  }
  if (split) {
    // Missing download.server inherits the upload address in the core.
    if (ds is! Map ||
        !_hasServer(ds) ||
        !const {'packet-up', 'stream-up'}.contains(opts['mode'])) {
      return null;
    }
  } else if (up != down) {
    return null;
  }

  final upload = up
      ? _target(proxy, opts['host'], proxy['reality-opts'])
      : null;
  final download = !split
      ? upload
      : down
      ? _target(ds, ds['host'], ds['reality-opts'] ?? proxy['reality-opts'])
      : null;
  if (up && upload == null || down && download == null) return null;
  return (
    name: name,
    plan: plan,
    revision: revision,
    split: split,
    server: proxy['server'] as String,
    downloadServer: split ? ds['server'] as String : null,
    upload: upload,
    download: download,
  );
}

bool matchesCfChoice(Map? proxy, CfPlan original, CfPreference choice) {
  if (proxy == null) return false;
  final applied = _cfPlan(proxy);
  return applied != null &&
      applied.plan == original.plan &&
      applied.revision == original.revision &&
      applied.name == original.name &&
      applied.upload == original.upload &&
      applied.download == original.download &&
      applied.split == original.split &&
      applied.server == (choice.upload ?? original.server) &&
      applied.downloadServer ==
          (original.split ? choice.download ?? original.downloadServer : null);
}

Map<String, CfPlan> cfPlans(List proxies) {
  final plans = <String, CfPlan>{};
  final names = <String>{};
  final ambiguous = <String>{};
  for (final proxy in proxies.whereType<Map>()) {
    final name = proxy['name'];
    if (name is! String) continue;
    if (!names.add(name)) ambiguous.add(name);
    final plan = _cfPlan(proxy);
    if (plan != null) plans[name] = plan;
  }
  plans.removeWhere((name, _) => ambiguous.contains(name));
  return plans;
}

/// The large-profile path leaves the proxy list in Go. Carry only complete
/// choices, then check each against the actual proxy at merge time.
void applyCloudflareServerOverridesToRawConfig({
  required Map rawConfig,
  required Iterable<CfPreference> preferences,
  required int profileId,
  required String effectiveCfMode,
  CfOptimizerSettings? cfSettings,
  bool ipv6MasterEnabled = true,
}) {
  rawConfig.remove(cfOverridesKey);
  if (effectiveCfMode != 'opt_in' && effectiveCfMode != 'force_global') return;
  final legacyChoices = {
    for (final choice in preferences)
      if (choice.profileId == profileId &&
          choice.mode != CfMode.domain &&
          (choice.upload != null || choice.download != null))
        choice.plan: choice,
  };
  final hasProfileSystem =
      cfSettings != null && cfSettings.hasAnyProfileSelection;
  if (legacyChoices.isEmpty && !hasProfileSystem) return;
  final proxies = rawConfig['proxies'];
  if (proxies is! List) {
    if (legacyChoices.isNotEmpty) {
      rawConfig[cfOverridesKey] = [
        for (final choice in legacyChoices.values)
          {
            'plan': choice.plan,
            'revision': choice.revision,
            'upload': ?choice.upload,
            'download': ?choice.download,
          },
      ];
    }
    return;
  }
  final plans = cfPlans(proxies);
  final updated = List<dynamic>.of(proxies);
  var anyUpdated = false;
  for (final (index, proxy) in proxies.indexed) {
    if (proxy is! Map) continue;
    final target = plans[proxy['name']];
    if (target == null) continue;

    String? uploadIp;
    String? downloadIp;
    bool handledByProfile = false;

    if (hasProfileSystem) {
      final nodeId = cfNodeIdOfPlan(target.plan);
      final effectiveIpVer = proxy['ip-version'] as String?;
      final resolved = resolveCfOverrideForNode(
        settings: cfSettings,
        nodeId: nodeId,
        ipv6MasterEnabled: ipv6MasterEnabled,
        effectiveIpVersion: effectiveIpVer,
      );
      if (resolved.skipDomain) {
        handledByProfile = true;
      } else if (resolved.ip != null) {
        handledByProfile = true;
        if (target.upload != null) uploadIp = resolved.ip;
        if (target.download != null) downloadIp = resolved.ip;
      }
    }

    if (!handledByProfile) {
      final choice = legacyChoices[target.plan];
      if (choice == null ||
          target.revision != choice.revision ||
          (target.upload == null) != (choice.upload == null) ||
          (target.download == null) != (choice.download == null) ||
          (!target.split && choice.upload != choice.download)) {
        continue;
      }
      uploadIp = choice.upload;
      downloadIp = choice.download;
      if (!ipv6MasterEnabled) {
        if (uploadIp != null && uploadIp.contains(':')) uploadIp = null;
        if (downloadIp != null && downloadIp.contains(':')) downloadIp = null;
      }
    }

    if (uploadIp == null && downloadIp == null) continue;
    final copy = Map<String, dynamic>.from(proxy);
    if (uploadIp != null) copy['server'] = uploadIp;
    if (target.split && downloadIp != null) {
      final opts = Map<String, dynamic>.from(proxy['xhttp-opts'] as Map);
      opts['download-settings'] = {
        ...opts['download-settings'] as Map,
        'server': downloadIp,
      };
      copy['xhttp-opts'] = opts;
    }
    updated[index] = copy;
    anyUpdated = true;
  }
  if (anyUpdated) {
    rawConfig['proxies'] = updated;
  }
}

enum CfApplyResult {
  stale,
  unchanged,
  rejected,
  applied,
  verified,
  failed,
  unknown,
  restored,
  restoreFailed,
}

/// A null confirmation is inconclusive. Only an explicit failure can trigger
/// the single automatic recovery, and only on the same network and profile.
Future<CfApplyResult> commitCfChoice({
  required CfPreference? previous,
  required CfPreference next,
  required bool Function(CfPreference?) current,
  required void Function(CfPreference) save,
  Future<bool> Function()? confirmPlan,
  required Future<bool> Function(CfPreference) running,
  required Future<bool?> Function(CfPreference) apply,
  required Future<bool?> Function() verify,
  Future<({bool accepted, bool previousHealthy})> Function()? checkCandidate,
}) async {
  if (!current(previous)) return CfApplyResult.stale;
  final sameAddress =
      previous?.upload == next.upload && previous?.download == next.download;
  // A failed manual apply keeps the preference, not a receipt from the core.
  final alreadyApplied = sameAddress && await running(next);
  if (!current(previous)) return CfApplyResult.stale;
  var restorePreviousAuto = false;
  if (!alreadyApplied && checkCandidate != null) {
    final check = await checkCandidate();
    if (!current(previous)) return CfApplyResult.stale;
    if (!check.accepted) return CfApplyResult.rejected;
    if (check.previousHealthy &&
        previous != null &&
        previous.mode == CfMode.auto) {
      restorePreviousAuto = await running(previous);
      if (!current(previous)) return CfApplyResult.stale;
    }
  }
  if (confirmPlan != null && (!await confirmPlan() || !current(previous))) {
    return CfApplyResult.stale;
  }
  if (previous != next) save(next);
  if (alreadyApplied) return CfApplyResult.unchanged;
  final applied = await apply(next);
  if (!current(next)) return CfApplyResult.stale;
  if (applied == null) return CfApplyResult.unknown;
  if (next.mode != CfMode.auto) {
    return applied ? CfApplyResult.applied : CfApplyResult.failed;
  }
  if (applied) {
    final connected = await verify();
    if (!current(next)) return CfApplyResult.stale;
    if (connected == null) return CfApplyResult.applied;
    if (connected) return CfApplyResult.verified;
  }
  final fallback =
      previous != null && (previous.mode != CfMode.auto || restorePreviousAuto)
      ? previous
      : (
          profileId: next.profileId,
          plan: next.plan,
          revision: next.revision,
          mode: CfMode.auto,
          upload: null,
          download: null,
        );
  if (confirmPlan != null && (!await confirmPlan() || !current(next))) {
    return CfApplyResult.stale;
  }
  save(fallback);
  final restored = await apply(fallback);
  if (!current(fallback)) return CfApplyResult.stale;
  if (restored == null) return CfApplyResult.unknown;
  return restored ? CfApplyResult.restored : CfApplyResult.restoreFailed;
}
