import 'dart:io';

import 'cf_optimizer.dart';

typedef CfCnameLookupFn =
    Future<List<InternetAddress>> Function(
      String domain, {
      InternetAddressType type,
    });

Future<List<CloudflareProbeCandidate>> resolveCloudflareCnameCandidates(
  List<String> domains, {
  required bool ipv6,
  Duration timeout = const Duration(seconds: 3),
  CfCnameLookupFn? lookupFn,
}) async {
  final addrType = ipv6 ? InternetAddressType.IPv6 : InternetAddressType.IPv4;
  final lookup = lookupFn ?? InternetAddress.lookup;
  final seen = <String>{};
  final results = <CloudflareProbeCandidate>[];
  await Future.wait([
    for (final raw in domains)
      () async {
        final domain = raw.trim().toLowerCase();
        if (domain.isEmpty) return;
        try {
          final addrs = await lookup(domain, type: addrType).timeout(timeout);
          for (final addr in addrs) {
            if (addr.type != addrType) continue;
            final ip = addr.address;
            if (validateCustomCfIp(ip) != null) continue;
            if (seen.add(ip)) {
              results.add((ip: ip, cidr: 'CNAME ($domain)'));
            }
          }
        } catch (_) {
          // Individual CNAME lookup failure must not block the rest of the pool.
        }
      }(),
  ]);
  return results;
}

enum CfProbeDirection { shared, upload, download }

/// Only fully successful candidates are retained, and each is tested again.
class CfCandidateHistory {
  final _recent = <(CfPlan, CfProbeDirection, bool), List<String>>{};

  void remember(
    CfPlan plan,
    CfProbeDirection direction,
    bool ipv6,
    List<MyPlanCfProbeResult> results,
  ) {
    _recent[(plan, direction, ipv6)] = results
        .where((r) => r.stable && r.ip.contains(':') == ipv6)
        .take(3)
        .map((r) => r.ip)
        .toList();
  }

  List<CloudflareProbeCandidate> sample({
    required CfPlan plan,
    required CfProbeDirection direction,
    required bool ipv6,
    required int count,
    String? current,
    List<String> customCidrs = const [],
  }) {
    final seen = <String>{};
    final cached = _recent[(plan, direction, ipv6)] ?? const [];
    return <CloudflareProbeCandidate>[
      if (current != null && current.contains(':') == ipv6 && seen.add(current))
        (ip: current, cidr: '当前地址'),
      for (final ip in cached)
        if (seen.add(ip) &&
            isOfficialCloudflareCidrIp(ip, customCidrs: customCidrs))
          (ip: ip, cidr: '近期优选'),
      for (final candidate in sampleCloudflareIpsFromCidrs(
        ipv6: ipv6,
        count: count,
        customCidrs: customCidrs,
      ))
        if (seen.add(candidate.ip)) candidate,
    ].take(count).toList();
  }

  /// Hybrid pool ordered by priority: current IP -> recent stable IPs ->
  /// CNAME-resolved candidates -> official/custom CIDR random samples.
  List<CloudflareProbeCandidate> sampleHybrid({
    required CfPlan plan,
    required CfProbeDirection direction,
    required bool ipv6,
    required int count,
    String? current,
    List<CloudflareProbeCandidate> cnameCandidates = const [],
    List<String> customCidrs = const [],
  }) {
    final seen = <String>{};
    final cached = _recent[(plan, direction, ipv6)] ?? const [];
    return <CloudflareProbeCandidate>[
      if (current != null && current.contains(':') == ipv6 && seen.add(current))
        (ip: current, cidr: '当前地址'),
      for (final ip in cached)
        if (seen.add(ip) &&
            isOfficialCloudflareCidrIp(ip, customCidrs: customCidrs))
          (ip: ip, cidr: '近期优选'),
      for (final candidate in cnameCandidates)
        if (candidate.ip.contains(':') == ipv6 && seen.add(candidate.ip))
          candidate,
      for (final candidate in sampleCloudflareIpsFromCidrs(
        ipv6: ipv6,
        count: count,
        customCidrs: customCidrs,
      ))
        if (seen.add(candidate.ip)) candidate,
    ].take(count).toList();
  }
}

typedef CfAddressPair = ({String ip, String? downloadIp});

/// Shared mode requires the same candidate to pass every distinct endpoint.
/// Split mode decides each direction separately, then publishes one complete pair.
Future<CfAddressPair?> chooseAutomaticCfPair({
  required CfPlan plan,
  required CfPreference? previous,
  required bool independent,
  required Future<String?> Function(
    Set<CfTarget> targets,
    String? current,
    CfProbeDirection direction,
  )
  pick,
}) async {
  final current = previous?.mode == CfMode.auto ? previous : null;
  if (independent &&
      plan.split &&
      plan.upload != null &&
      plan.download != null) {
    final up = await pick(
      {plan.upload!},
      current?.upload,
      CfProbeDirection.upload,
    );
    if (up == null) return null;
    final down = await pick(
      {plan.download!},
      current?.download,
      CfProbeDirection.download,
    );
    return down == null ? null : (ip: up, downloadIp: down);
  }
  final ip = await pick(
    {?plan.upload, ?plan.download},
    current?.upload ?? current?.download,
    CfProbeDirection.shared,
  );
  return ip == null ? null : (ip: ip, downloadIp: null);
}

typedef QualityDrivenCfResult = ({
  String? selectedIp,
  bool usedCidrSweep,
  List<MyPlanCfProbeResult> results,
});

/// Quality-triggered 3-layer low-traffic selector:
/// - Layer 1: Probe preferred CNAME candidates first. If a stable candidate
///   passes latency + optional lightweight (512 KB) bandwidth threshold, stop
///   immediately without scanning CIDR ranges.
/// - Layer 2: Only when Layer 1 has no qualifying IP, sweep sampled CIDR IPs
///   prioritizing target regions (e.g. HK/JP/SG/US) with early-stop bandwidth
///   check on Top 3.
Future<QualityDrivenCfResult> runQualityDrivenCfSelection({
  required CfPlan plan,
  required CfProbeDirection direction,
  required bool ipv6,
  required String sniHost,
  required CfCandidateHistory history,
  required MyPlanCfProbeFn probeFn,
  String? currentIp,
  List<CloudflareProbeCandidate> cnameCandidates = const [],
  List<String> preferredRegions = const [],
  double minAcceptableMbps = 0,
  int cidrSampleCount = 24,
  int concurrency = 3,
  String downloadHost = defaultCloudflareDownloadHost,
  MyPlanCfBandwidthProbeFn? bandwidthProbeFn,
  bool Function()? isCurrent,
}) async {
  bool alive() => isCurrent == null || isCurrent();
  final testedIps = <String>{?currentIp};
  final combined = <MyPlanCfProbeResult>[];

  final l1Candidates = <CloudflareProbeCandidate>[
    for (final c in cnameCandidates)
      if (c.ip.contains(':') == ipv6 && testedIps.add(c.ip)) c,
  ];

  if (l1Candidates.isNotEmpty) {
    final l1Latency = await probeCloudflareCandidates(
      candidates: l1Candidates,
      sniHost: sniHost,
      concurrency: concurrency,
      probeFn: probeFn,
    );
    if (!alive()) {
      return (
        selectedIp: null,
        usedCidrSweep: false,
        results: const <MyPlanCfProbeResult>[],
      );
    }
    final l1Sorted = List<MyPlanCfProbeResult>.from(l1Latency)
      ..sort(
        (a, b) =>
            compareCfProbeResults(a, b, preferredRegions: preferredRegions),
      );
    final l1WinnerIp = selectAutomaticCfIp(
      l1Sorted,
      preferredRegions: preferredRegions,
    );
    if (l1WinnerIp != null) {
      final idx = l1Sorted.indexWhere((r) => r.ip == l1WinnerIp);
      var winner = l1Sorted[idx];
      if (bandwidthProbeFn != null && minAcceptableMbps > 0) {
        final bw = await bandwidthProbeFn(
          winner.ip,
          downloadHost,
          const Duration(seconds: 3),
          cloudflareAutoBandwidthCapBytes,
        );
        if (!alive()) {
          return (
            selectedIp: null,
            usedCidrSweep: false,
            results: const <MyPlanCfProbeResult>[],
          );
        }
        winner = winner.copyWith(
          downloadMbps: bw.ok ? bw.downloadMbps : null,
          downloadBytes: bw.bytes.clamp(0, cloudflareAutoBandwidthCapBytes),
          downloadError: bw.ok ? null : (bw.error ?? 'download_failed'),
        );
        l1Sorted[idx] = winner;
        if (bw.ok && (bw.downloadMbps ?? 0) >= minAcceptableMbps) {
          l1Sorted.sort(
            (a, b) =>
                compareCfProbeResults(a, b, preferredRegions: preferredRegions),
          );
          history.remember(plan, direction, ipv6, l1Sorted);
          return (
            selectedIp: winner.ip,
            usedCidrSweep: false,
            results: List<MyPlanCfProbeResult>.unmodifiable(l1Sorted),
          );
        }
      } else {
        history.remember(plan, direction, ipv6, l1Sorted);
        return (
          selectedIp: winner.ip,
          usedCidrSweep: false,
          results: List<MyPlanCfProbeResult>.unmodifiable(l1Sorted),
        );
      }
    }
    combined.addAll(l1Sorted);
  }

  final l2Candidates = history
      .sample(
        plan: plan,
        direction: direction,
        ipv6: ipv6,
        count: cidrSampleCount + testedIps.length,
        current: currentIp,
      )
      .where((c) => testedIps.add(c.ip))
      .take(cidrSampleCount)
      .toList();

  if (l2Candidates.isNotEmpty) {
    final l2Results = await runCloudflareTwoStageProbe(
      candidates: l2Candidates,
      ipv6: ipv6,
      preferredRegions: preferredRegions,
      sniHost: sniHost,
      concurrency: concurrency,
      enableDownloadTest: bandwidthProbeFn != null && minAcceptableMbps > 0,
      downloadHost: downloadHost,
      downloadTimeout: const Duration(seconds: 3),
      downloadMaxBytes: cloudflareAutoBandwidthCapBytes,
      stopAtMbps: minAcceptableMbps > 0 ? minAcceptableMbps : null,
      probeFn: probeFn,
      bandwidthProbeFn: bandwidthProbeFn ?? defaultCloudflareBandwidthProbe,
    );
    if (!alive()) {
      return (
        selectedIp: null,
        usedCidrSweep: true,
        results: const <MyPlanCfProbeResult>[],
      );
    }
    combined.addAll(l2Results);
  }

  combined.sort(
    (a, b) => compareCfProbeResults(a, b, preferredRegions: preferredRegions),
  );
  history.remember(plan, direction, ipv6, combined);
  final selected = selectAutomaticCfIp(
    combined,
    preferredRegions: preferredRegions,
  );
  return (
    selectedIp: selected,
    usedCidrSweep: l2Candidates.isNotEmpty,
    results: List<MyPlanCfProbeResult>.unmodifiable(combined),
  );
}

MyPlanCfProbeFn cfTargetProbe(Set<CfTarget> targets, bool Function() current) {
  return (ip, cidr, _, timeout) async {
    MyPlanCfProbeResult? slowest;
    for (final target in targets) {
      if (!current()) {
        throw const FormatException('测速已停止，请重新检测');
      }
      final result = await defaultCloudflareHttpsProbe(
        ip,
        cidr,
        target.sni,
        timeout,
        port: target.port,
        host: target.host,
      );
      if (!result.reachable) return result;
      if (slowest == null || result.effectiveRttMs > slowest.effectiveRttMs) {
        slowest = result;
      }
    }
    return slowest!;
  };
}
