import 'cf_optimizer.dart';

typedef CfAddressPair = ({String ip, String? downloadIp});

/// Shared mode requires the same candidate to pass every distinct endpoint.
/// Split mode decides each direction separately, then publishes one complete pair.
Future<CfAddressPair?> chooseAutomaticCfPair({
  required CfPlan plan,
  required CfPreference? previous,
  required bool independent,
  required Future<String?> Function(Set<CfTarget> targets, String? current)
  pick,
}) async {
  final current = previous?.mode == CfMode.auto ? previous : null;
  if (independent &&
      plan.split &&
      plan.upload != null &&
      plan.download != null) {
    final up = await pick({plan.upload!}, current?.upload);
    if (up == null) return null;
    final down = await pick({plan.download!}, current?.download);
    return down == null ? null : (ip: up, downloadIp: down);
  }
  final ip = await pick({
    ?plan.upload,
    ?plan.download,
  }, current?.upload ?? current?.download);
  return ip == null ? null : (ip: ip, downloadIp: null);
}

MyPlanCfProbeFn cfTargetProbe(Set<CfTarget> targets, bool Function() current) {
  return (ip, cidr, _, timeout) async {
    MyPlanCfProbeResult? slowest;
    for (final target in targets) {
      if (!current()) {
        throw const FormatException('网络或订阅已变化，请重新检测');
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

/// Try the current address first. Even when it fails it consumes a sample.
Future<String?> probeAutomaticCfIp({
  required Set<CfTarget> targets,
  required String? current,
  required bool skipCurrent,
  required MyPlanCfProbeFn probe,
  required List<CloudflareProbeCandidate> candidates,
}) async {
  Future<String?> check(List<CloudflareProbeCandidate> batch) async {
    final results = await probeCloudflareCandidates(
      candidates: batch,
      sniHost: targets.first.sni,
      concurrency: 2,
      probeFn: probe,
    );
    return selectAutomaticCfIp(results);
  }

  if (!skipCurrent &&
      current != null &&
      await check([(ip: current, cidr: '当前地址')]) != null) {
    return current;
  }
  return check(
    candidates
        .where((c) => c.ip != current)
        .take(current == null ? 8 : 7)
        .toList(),
  );
}
