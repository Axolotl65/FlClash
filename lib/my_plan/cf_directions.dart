import 'dart:io';

const cfOverridesKey = 'cf-proxy-server-overrides';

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
}) {
  rawConfig.remove(cfOverridesKey);
  if (effectiveCfMode != 'opt_in' && effectiveCfMode != 'force_global') return;
  final choices = {
    for (final choice in preferences)
      if (choice.profileId == profileId &&
          choice.mode != CfMode.domain &&
          (choice.upload != null || choice.download != null))
        choice.plan: choice,
  };
  if (choices.isEmpty) return;
  final proxies = rawConfig['proxies'];
  if (proxies is! List) {
    rawConfig[cfOverridesKey] = [
      for (final choice in choices.values)
        {
          'plan': choice.plan,
          'revision': choice.revision,
          'upload': ?choice.upload,
          'download': ?choice.download,
        },
    ];
    return;
  }
  final plans = cfPlans(proxies);
  final updated = List<dynamic>.of(proxies);
  for (final (index, proxy) in proxies.indexed) {
    if (proxy is! Map) continue;
    final target = plans[proxy['name']];
    if (target == null) continue;
    final choice = choices[target.plan];
    if (choice == null ||
        target.revision != choice.revision ||
        (target.upload == null) != (choice.upload == null) ||
        (target.download == null) != (choice.download == null) ||
        (!target.split && choice.upload != choice.download)) {
      continue;
    }
    final copy = Map<String, dynamic>.from(proxy);
    if (choice.upload != null) copy['server'] = choice.upload;
    if (target.split && choice.download != null) {
      final opts = Map<String, dynamic>.from(proxy['xhttp-opts'] as Map);
      opts['download-settings'] = {
        ...opts['download-settings'] as Map,
        'server': choice.download,
      };
      copy['xhttp-opts'] = opts;
    }
    updated[index] = copy;
  }
  rawConfig['proxies'] = updated;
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
  save(fallback);
  final restored = await apply(fallback);
  if (!current(fallback)) return CfApplyResult.stale;
  if (restored == null) return CfApplyResult.unknown;
  return restored ? CfApplyResult.restored : CfApplyResult.restoreFailed;
}
