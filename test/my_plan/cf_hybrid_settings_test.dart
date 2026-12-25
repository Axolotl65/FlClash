import 'dart:io';

import 'package:fl_clash/my_plan/cf_auto_probe.dart';
import 'package:fl_clash/my_plan/cf_auto_quality.dart';
import 'package:fl_clash/my_plan/cf_optimizer.dart';
import 'package:fl_clash/my_plan/cf_selection.dart';
import 'package:fl_clash/my_plan/ports.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('CfOptimizerSettings defaults to 1h cooldown, CNAME hybrid, and fallback', () {
    const settings = CfOptimizerSettings();
    expect(settings.autoCooldownMinutes, 60);
    expect(settings.autoCooldown, const Duration(hours: 1));
    expect(settings.enableCnameHybrid, isTrue);
    expect(settings.autoFallbackEnabled, isTrue);
    expect(settings.preferredCnames, contains('www.wto.org'));
    expect(settings.downloadTestHost, 'speed.cloudflare.com');

    final encoded = settings.toJson();
    expect(CfOptimizerSettings.fromJson(encoded), settings);

    final ports = const MyPlanPortSettings().copyWith(
      cfOptimizerSettings: settings.copyWith(autoCooldownMinutes: 30),
    );
    expect(ports.hasAnyActiveOverlay, isFalse);
    expect(
      MyPlanPortSettings.fromJson(ports.toJson()).cfOptimizerSettings.autoCooldownMinutes,
      30,
    );
  });

  test('CfAutoBudget defaults to 1 hour cooldown and supports custom cooldown', () async {
    final prefs = await SharedPreferences.getInstance();
    final plan = cfPlans([
      {
        'name': 'edge-cf',
        'type': 'vless',
        'network': 'xhttp',
        'server': 'edge.example.test',
        'tls': true,
        'servername': 'edge.example.test',
        'port': 443,
        'x-horizon-cf': {
          'version': 1,
          'plan': 'p1',
          'revision': 1,
          'upload': true,
          'download': true,
          'split': false,
        },
        'xhttp-opts': {'mode': 'packet-up', 'host': 'edge.example.test'},
      },
    ]).values.single;

    final start = DateTime.utc(2026, 12, 25, 10, 0);
    final budget = CfAutoBudget(prefs, 1, plan);
    expect(budget.due(start, degraded: true), isTrue);
    await budget.start(start);
    expect(budget.due(start.add(const Duration(minutes: 59)), degraded: true), isFalse);
    expect(budget.due(start.add(const Duration(hours: 1)), degraded: true), isTrue);

    final halfHour = CfAutoBudget(prefs, 1, plan, cooldown: const Duration(minutes: 30));
    expect(halfHour.due(start.add(const Duration(minutes: 31)), degraded: true), isTrue);
  });

  test('resolveCloudflareCnameCandidates and sampleHybrid prioritize correctly', () async {
    final cnameResults = await resolveCloudflareCnameCandidates(
      const ['good.example.test', 'fail.example.test'],
      ipv6: false,
      lookupFn: (domain, {InternetAddressType type = InternetAddressType.any}) async {
        if (domain == 'fail.example.test') {
          throw const SocketException('lookup failed');
        }
        return [
          InternetAddress('104.16.132.229'),
          InternetAddress('198.18.0.119'),
          InternetAddress('127.0.0.1'),
          InternetAddress('2606:4700::1'),
        ];
      },
    );
    expect(cnameResults, hasLength(1));
    expect(cnameResults.single.ip, '104.16.132.229');
    expect(cnameResults.single.cidr, 'CNAME (good.example.test)');

    final plan = cfPlans([
      {
        'name': 'edge-cf',
        'type': 'vless',
        'network': 'xhttp',
        'server': 'edge.example.test',
        'tls': true,
        'servername': 'edge.example.test',
        'port': 443,
        'x-horizon-cf': {
          'version': 1,
          'plan': 'p1',
          'revision': 1,
          'upload': true,
          'download': true,
          'split': false,
        },
        'xhttp-opts': {'mode': 'packet-up', 'host': 'edge.example.test'},
      },
    ]).values.single;

    final history = CfCandidateHistory();
    final samples = history.sampleHybrid(
      plan: plan,
      direction: CfProbeDirection.shared,
      ipv6: false,
      count: 10,
      current: '172.67.74.226',
      cnameCandidates: cnameResults,
    );
    expect(samples, hasLength(10));
    expect(samples[0].ip, '172.67.74.226');
    expect(samples[0].cidr, '当前地址');
    expect(samples[1].ip, '104.16.132.229');
    expect(samples[1].cidr, 'CNAME (good.example.test)');
  });

  test('parseCfRayColoFromHeaders and cfRegionForColo classify HK/JP/SG/US', () {
    expect(
      parseCfRayColoFromHeaders('HTTP/1.1 200 OK\r\nCF-Ray: 8f123456-HKG\r\n'),
      'HKG',
    );
    expect(cfRegionForColo('HKG'), 'HK');
    expect(cfRegionForColo('NRT'), 'JP');
    expect(cfRegionForColo('SIN'), 'SG');
    expect(cfRegionForColo('LAX'), 'US');
    expect(cfRegionForColo('FRA'), 'OTHER');
  });

  test('compareCfProbeResults ranks zero-loss, non-zero liveness, preferred region, and lowest TTFB ahead of raw download speed', () {
    const fastUs = MyPlanCfProbeResult(
      ip: '104.16.0.1',
      cidr: 'test',
      colo: 'LAX',
      ttfbMs: 145,
      httpsRttMs: 145,
      probeCount: 4,
      successCount: 4,
      reachable: true,
      downloadMbps: 120.0,
      downloadStatus: 'ok',
    );
    const lowRttHk = MyPlanCfProbeResult(
      ip: '104.16.0.2',
      cidr: 'test',
      colo: 'HKG',
      ttfbMs: 80,
      httpsRttMs: 80,
      probeCount: 4,
      successCount: 4,
      reachable: true,
      downloadMbps: 5.0,
      downloadStatus: 'ok',
    );
    const deadZeroHk = MyPlanCfProbeResult(
      ip: '104.16.0.4',
      cidr: 'test',
      colo: 'HKG',
      ttfbMs: 35,
      httpsRttMs: 35,
      probeCount: 4,
      successCount: 4,
      reachable: true,
      downloadMbps: 0.0,
      downloadStatus: 'zero',
    );
    const euFast = MyPlanCfProbeResult(
      ip: '104.16.0.3',
      cidr: 'test',
      colo: 'FRA',
      ttfbMs: 60,
      httpsRttMs: 60,
      probeCount: 4,
      successCount: 4,
      reachable: true,
      downloadMbps: 200.0,
      downloadStatus: 'ok',
    );

    final sorted = [euFast, deadZeroHk, fastUs, lowRttHk]
      ..sort(
        (a, b) => compareCfProbeResults(
          a,
          b,
          preferredRegions: const ['HK', 'JP', 'SG', 'US'],
        ),
      );
    expect(sorted.map((r) => r.ip).toList(), [
      '104.16.0.2', // preferred region + lowest TTFB + alive
      '104.16.0.1', // preferred region + higher TTFB + alive
      '104.16.0.3', // non-preferred EU region + alive
      '104.16.0.4', // proven 0-speed dead IP sinks to bottom
    ]);
  });

  test('runQualityDrivenCfSelection short-circuits on healthy CNAME and falls back to CIDR when slow', () async {
    final plan = cfPlans([
      {
        'name': 'edge-cf',
        'type': 'vless',
        'network': 'xhttp',
        'server': 'edge.example.test',
        'tls': true,
        'servername': 'edge.example.test',
        'port': 443,
        'x-horizon-cf': {
          'version': 1,
          'plan': 'p1',
          'revision': 1,
          'upload': true,
          'download': true,
          'split': false,
        },
        'xhttp-opts': {'mode': 'packet-up', 'host': 'edge.example.test'},
      },
    ]).values.single;

    // 1. Healthy CNAME meets 15 Mbps threshold -> early exit without CIDR sweep.
    final probedFast = <String>[];
    final fastOutcome = await runQualityDrivenCfSelection(
      plan: plan,
      direction: CfProbeDirection.shared,
      ipv6: false,
      sniHost: 'edge.example.test',
      history: CfCandidateHistory(),
      cnameCandidates: const [
        (ip: '104.16.132.229', cidr: 'CNAME (www.wto.org)'),
      ],
      preferredRegions: const ['HK', 'JP', 'SG', 'US'],
      minAcceptableMbps: 15.0,
      cidrSampleCount: 6,
      probeFn: (ip, cidr, sni, timeout) async {
        probedFast.add(ip);
        return MyPlanCfProbeResult(
          ip: ip,
          cidr: cidr,
          colo: 'HKG',
          httpsRttMs: 42,
          reachable: true,
        );
      },
      bandwidthProbeFn: (ip, host, timeout, maxBytes) async {
        expect(maxBytes, cloudflareAutoBandwidthCapBytes);
        return const MyPlanCfBandwidthProbeResult(
          ok: true,
          downloadMbps: 35.0,
          bytes: 524288,
          elapsedMs: 120,
        );
      },
    );
    expect(fastOutcome.usedCidrSweep, isFalse);
    expect(fastOutcome.selectedIp, '104.16.132.229');
    expect(probedFast.toSet(), {'104.16.132.229'});

    // 2. Slow CNAME (< 15 Mbps) -> triggers L2 CIDR sweep and stops early once 1st CIDR hits >= 15 Mbps.
    var bwCalls = 0;
    final slowOutcome = await runQualityDrivenCfSelection(
      plan: plan,
      direction: CfProbeDirection.shared,
      ipv6: false,
      sniHost: 'edge.example.test',
      history: CfCandidateHistory(),
      cnameCandidates: const [
        (ip: '104.16.132.229', cidr: 'CNAME (www.wto.org)'),
      ],
      preferredRegions: const ['HK', 'JP', 'SG', 'US'],
      minAcceptableMbps: 15.0,
      cidrSampleCount: 4,
      probeFn: (ip, cidr, sni, timeout) async {
        return MyPlanCfProbeResult(
          ip: ip,
          cidr: cidr,
          colo: ip == '104.16.132.229' ? 'HKG' : 'NRT',
          httpsRttMs: 55,
          reachable: true,
        );
      },
      bandwidthProbeFn: (ip, host, timeout, maxBytes) async {
        bwCalls++;
        final mbps = ip == '104.16.132.229' ? 4.0 : 48.0;
        return MyPlanCfBandwidthProbeResult(
          ok: true,
          downloadMbps: mbps,
          bytes: maxBytes,
          elapsedMs: 100,
        );
      },
    );
    expect(slowOutcome.usedCidrSweep, isTrue);
    expect(slowOutcome.selectedIp, isNot('104.16.132.229'));
    // 1 call for L1 CNAME + 1 early-stop call for first qualifying L2 CIDR IP.
    expect(bwCalls, 2);
  });

  test('cfSiblingPlans pairs H3 and H2 leaves sharing identical CF endpoints', () {
    final parsed = cfPlans([
      {
        'name': 'US Node · Cloudflare 中转 (H3)',
        'type': 'vless',
        'network': 'xhttp',
        'server': 'edge.example.test',
        'tls': true,
        'servername': 'edge.example.test',
        'port': 443,
        'alpn': ['h3'],
        'x-horizon-cf': {
          'version': 1,
          'plan': 'cf-h3',
          'revision': 1,
          'upload': true,
          'download': true,
          'split': false,
        },
        'xhttp-opts': {'mode': 'packet-up', 'host': 'edge.example.test'},
      },
      {
        'name': 'US Node · Cloudflare 中转 (H2)',
        'type': 'vless',
        'network': 'xhttp',
        'server': 'edge.example.test',
        'tls': true,
        'servername': 'edge.example.test',
        'port': 443,
        'alpn': ['h2'],
        'x-horizon-cf': {
          'version': 1,
          'plan': 'cf-h2',
          'revision': 1,
          'upload': true,
          'download': true,
          'split': false,
        },
        'xhttp-opts': {'mode': 'packet-up', 'host': 'edge.example.test'},
      },
      {
        'name': 'Other Node · Cloudflare 中转 (H2)',
        'type': 'vless',
        'network': 'xhttp',
        'server': 'other.example.test',
        'tls': true,
        'servername': 'other.example.test',
        'port': 443,
        'x-horizon-cf': {
          'version': 1,
          'plan': 'other-cf',
          'revision': 1,
          'upload': true,
          'download': true,
          'split': false,
        },
        'xhttp-opts': {'mode': 'packet-up', 'host': 'other.example.test'},
      },
    ]);
    final h3 = parsed['US Node · Cloudflare 中转 (H3)']!;
    final siblings = cfSiblingPlans(h3, parsed.values);
    expect(siblings.map((p) => p.plan).toList(), ['cf-h2']);
  });
}
