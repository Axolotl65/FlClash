import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:fl_clash/my_plan/cf_optimizer.dart';
import 'package:fl_clash/my_plan/cf_optimizer_sheet.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_app.dart';

void main() {
  const CfPlan plan = (
    name: 'demo', plan: 'demo/main', revision: 7, split: true,
    server:'origin.example', downloadServer:'down.example',
    upload: null, download:(sni:'down.example',host:'down.example',port:8443),
  );
  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
    MyPlanCfHeaderCache.instance.clearMemory();
  });

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  test('validates official Cloudflare IPv4 & IPv6 CIDRs and rejects external IPs', () {
    expect(isOfficialCloudflareCidrIp('104.16.0.1'), isTrue);
    expect(isOfficialCloudflareCidrIp('104.24.5.9'), isTrue);
    expect(isOfficialCloudflareCidrIp('172.64.0.1'), isTrue);
    expect(isOfficialCloudflareCidrIp('162.158.0.1'), isTrue);
    expect(isOfficialCloudflareCidrIp('162.159.135.42'), isTrue);
    expect(isOfficialCloudflareCidrIp('188.114.96.1'), isTrue);
    expect(isOfficialCloudflareCidrIp('2606:4700::1'), isTrue);
    expect(isOfficialCloudflareCidrIp('2a06:98c0:312::1'), isTrue);
    expect(isOfficialCloudflareCidrIp('2400:cb00:2048::1'), isTrue);

    expect(
      isOfficialCloudflareCidrIp(
        '198.51.100.42',
        customCidrs: const ['198.51.100.0/24'],
      ),
      isTrue,
    );

    expect(isOfficialCloudflareCidrIp('8.8.8.8'), isFalse);
    expect(isOfficialCloudflareCidrIp('192.168.1.1'), isFalse);
    expect(isOfficialCloudflareCidrIp('2001:4860:4860::8888'), isFalse);
    expect(isOfficialCloudflareCidrIp('not-an-ip'), isFalse);

    expect(validateCustomCfIp('104.16.132.229'), isNull);
    expect(validateCustomCfIp('2606:4700::1'), isNull);
    expect(validateCustomCfIp(''), isNotNull);
    expect(validateCustomCfIp('192.168.1.1'), isNotNull);
    expect(validateCustomCfIp('127.0.0.1'), isNotNull);
    expect(validateCustomCfIp('fc00::1'), isNotNull);
    expect(validateCustomCfIp('fe80::1'), isNotNull);
    expect(validateCustomCfIp('not-an-ip'), isNotNull);
  });

  test('sampleCloudflareIpsFromCidrs deterministically samples IPv4 & IPv6 valid hosts and respects customCidrs', () {
    final runA = sampleCloudflareIpsFromCidrs(
      ipv6: false,
      count: 48,
      customCidrs: const ['198.51.100.0/24', '127.0.0.0/8', '192.168.1.0/24'],
      random: Random(42),
    );
    final runB = sampleCloudflareIpsFromCidrs(
      ipv6: false,
      count: 48,
      customCidrs: const ['198.51.100.0/24', '127.0.0.0/8', '192.168.1.0/24'],
      random: Random(42),
    );
    expect(runA, hasLength(48));
    expect(runA, equals(runB));
    for (final candidate in runA) {
      expect(validateCustomCfIp(candidate.ip), isNull);
      expect(
        isOfficialCloudflareCidrIp(
          candidate.ip,
          customCidrs: const ['198.51.100.0/24'],
        ),
        isTrue,
      );
    }
    expect(runA.any((c) => c.cidr == '198.51.100.0/24'), isTrue);

    // Exhaustive /30 sampling excludes network (.0) and broadcast (.3) addresses.
    final tinyV4 = sampleCloudflareIpsFromCidrs(
      ipv6: false,
      count: 10,
      customCidrs: const ['198.51.100.0/30'],
      includeOfficial: false,
      random: Random(7),
    );
    expect(tinyV4.map((c) => c.ip).toSet(), {'198.51.100.1', '198.51.100.2'});

    // IPv6 deterministic sampling stays within official/custom IPv6 CIDRs with non-zero host suffix.
    final v6RunA = sampleCloudflareIpsFromCidrs(
      ipv6: true,
      count: 48,
      customCidrs: const ['2606:4700:4700::/48'],
      random: Random(99),
    );
    final v6RunB = sampleCloudflareIpsFromCidrs(
      ipv6: true,
      count: 48,
      customCidrs: const ['2606:4700:4700::/48'],
      random: Random(99),
    );
    expect(v6RunA, hasLength(48));
    expect(v6RunA, equals(v6RunB));
    for (final candidate in v6RunA) {
      expect(validateCustomCfIp(candidate.ip), isNull);
      expect(
        isOfficialCloudflareCidrIp(
          candidate.ip,
          customCidrs: const ['2606:4700:4700::/48'],
        ),
        isTrue,
      );
      expect(candidate.ip.endsWith('::'), isFalse);
    }
  });

  test('Stage 1 probes Cloudflare candidates concurrently with multi-probe RTT & loss ranking', () async {
    var active = 0;
    var maxActive = 0;
    final probeAttempts = <String, int>{};

    final results = await probeCloudflareCandidates(
      candidates: const [
        (ip: '104.16.0.1', cidr: '104.16.0.0/13'),
        (ip: '172.64.0.1', cidr: '172.64.0.0/13'),
        (ip: '162.159.1.1', cidr: '162.159.0.0/16'),
        (ip: '104.24.0.1', cidr: '104.24.0.0/14'),
      ],
      sniHost: 'cf.example.com',
      concurrency: 2,
      probesPerIp: 2,
      probeFn: (ip, cidr, sniHost, timeout) async {
        expect(sniHost, 'cf.example.com');
        active++;
        if (active > maxActive) {
          maxActive = active;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
        active--;
        final attempt = (probeAttempts[ip] ?? 0) + 1;
        probeAttempts[ip] = attempt;

        return switch (ip) {
          // 104.16.0.1: 1/2 reachable -> 50% loss, even with fast 15ms RTT it loses to 0%-loss nodes.
          '104.16.0.1' => attempt == 1
              ? MyPlanCfProbeResult(
                  ip: ip,
                  cidr: cidr,
                  tcpRttMs: 8,
                  httpsRttMs: 15,
                  reachable: true,
                )
              : MyPlanCfProbeResult(
                  ip: ip,
                  cidr: cidr,
                  reachable: false,
                  error: 'timeout',
                ),
          '172.64.0.1' => MyPlanCfProbeResult(
            ip: ip,
            cidr: cidr,
            reachable: false,
            error: 'timeout',
          ),
          '162.159.1.1' => MyPlanCfProbeResult(
            ip: ip,
            cidr: cidr,
            tcpRttMs: 20,
            httpsRttMs: attempt == 1 ? 38 : 46,
            reachable: true,
          ),
          _ => MyPlanCfProbeResult(
            ip: ip,
            cidr: cidr,
            tcpRttMs: 30,
            httpsRttMs: 65,
            reachable: true,
          ),
        };
      },
    );

    expect(maxActive, lessThanOrEqualTo(2));
    expect(results.map((r) => r.ip).toList(), [
      '162.159.1.1',
      '104.24.0.1',
      '104.16.0.1',
      '172.64.0.1',
    ]);
    expect(results[0].avgRttMs, 42);
    expect(results[0].lossRate, 0.0);
    expect(results[2].avgRttMs, 15);
    expect(results[2].lossRate, 0.5);
    expect(results.last.reachable, isFalse);
    expect(results.last.lossRate, 1.0);
  });

  test('Stage 2 skips download when disabled and caps Top-3 download probe strictly at 1 MB when enabled', () async {
    const candidates = [
      (ip: '104.16.0.1', cidr: '104.16.0.0/13'),
      (ip: '104.16.0.2', cidr: '104.16.0.0/13'),
      (ip: '104.16.0.3', cidr: '104.16.0.0/13'),
      (ip: '104.16.0.4', cidr: '104.16.0.0/13'),
      (ip: '104.16.0.5', cidr: '104.16.0.0/13'),
    ];
    final rtts = {
      '104.16.0.1': 20,
      '104.16.0.2': 30,
      '104.16.0.3': 40,
      '104.16.0.4': 50,
      '104.16.0.5': 60,
    };

    var downloadCalls = 0;
    final stage1Only = await runCloudflareTwoStageProbe(
      candidates: candidates,
      enableDownloadTest: false,
      probeFn: (ip, cidr, sniHost, timeout) async => MyPlanCfProbeResult(
        ip: ip,
        cidr: cidr,
        tcpRttMs: 10,
        httpsRttMs: rtts[ip],
        reachable: true,
      ),
      bandwidthProbeFn: (ip, host, timeout, maxBytes) async {
        downloadCalls++;
        return const MyPlanCfBandwidthProbeResult(ok: true, downloadMbps: 10);
      },
    );
    expect(downloadCalls, 0);
    expect(stage1Only.every((r) => r.downloadMbps == null), isTrue);

    final testedIps = <String>[];
    final stageEvents = <MyPlanCfProbeStage>[];
    final withDownload = await runCloudflareTwoStageProbe(
      candidates: candidates,
      enableDownloadTest: true,
      downloadMaxBytes: 99999999, // Caller attempt above 1 MB must still clamp to 1 MB.
      probeFn: (ip, cidr, sniHost, timeout) async => MyPlanCfProbeResult(
        ip: ip,
        cidr: cidr,
        tcpRttMs: 10,
        httpsRttMs: rtts[ip],
        reachable: true,
      ),
      bandwidthProbeFn: (ip, host, timeout, maxBytes) async {
        expect(maxBytes, lessThanOrEqualTo(cloudflareBandwidthCapBytes));
        expect(host, defaultCloudflareDownloadHost);
        testedIps.add(ip);
        final mbps = switch (ip) {
          '104.16.0.1' => 16.0, // 2.0 MB/s
          '104.16.0.2' => 64.0, // 8.0 MB/s
          '104.16.0.3' => 40.0, // 5.0 MB/s
          _ => 0.0,
        };
        return MyPlanCfBandwidthProbeResult(
          ok: true,
          downloadMbps: mbps,
          bytes: maxBytes,
          elapsedMs: 200,
        );
      },
      onStageProgress: (stage, completed, total, latest) {
        stageEvents.add(stage);
      },
    );

    expect(testedIps, ['104.16.0.1', '104.16.0.2', '104.16.0.3']);
    expect(stageEvents, contains(MyPlanCfProbeStage.latency));
    expect(stageEvents, contains(MyPlanCfProbeStage.bandwidth));
    // Lowest TTFB/RTT ranks first when all candidates are zero-loss and non-zero speed;
    // download throughput is preserved as an auxiliary metric.
    expect(withDownload[0].ip, '104.16.0.1');
    expect(selectAutomaticCfIp(withDownload), '104.16.0.1');
    expect(selectAutomaticCfIp(withDownload, current: '104.16.0.1'), '104.16.0.1');
    expect(selectAutomaticCfIp([withDownload.first.copyWith(successCount: 1)]), isNull);
    expect(withDownload[0].downloadMbps, 16.0);
    expect(withDownload[0].downloadMBps, 2.0);
    expect(withDownload[1].ip, '104.16.0.2');
    expect(withDownload[1].downloadMbps, 64.0);
    expect(withDownload[1].downloadMBps, 8.0);
    expect(withDownload[2].ip, '104.16.0.3');
    expect(withDownload[0].downloadBytes, cloudflareBandwidthCapBytes);
    expect(withDownload[3].downloadMbps, isNull);
    expect(withDownload[4].downloadMbps, isNull);
  });

  test('readCappedHttpDownloadStream hard-aborts at 1 MB even when stream sends 5 MB', () async {
    final controller = StreamController<List<int>>();
    var aborted = false;
    final future = readCappedHttpDownloadStream(
      controller.stream,
      maxBytes: cloudflareBandwidthCapBytes,
      timeout: const Duration(seconds: 4),
      onAbort: () => aborted = true,
    );

    // Send split HTTP headers across two chunks, then 5 MB body chunks.
    controller.add(ascii.encode('HTTP/1.1 206 Partial Content\r\nContent-Length: 5242880\r'));
    controller.add(ascii.encode('\n\r\n'));
    final block64k = List<int>.filled(65536, 65);
    for (var i = 0; i < 80; i++) {
      if (controller.isClosed || aborted) break;
      controller.add(block64k);
      await Future<void>.delayed(Duration.zero);
    }

    final result = await future;
    expect(result.ok, isTrue);
    expect(result.bytes, cloudflareBandwidthCapBytes);
    expect(aborted, isTrue);
    await controller.close();
  });

  test('caches CF metadata by profile without reusing names across profiles', () async {
    final meta = MyPlanCfSubscriptionMetadata(
      mode: MyPlanCfSubscriptionMetadata.normalizeMode('OPT_IN'),
      proxies: MyPlanCfSubscriptionMetadata.parseProxyHeader(
        'Edge-A, Edge-B , Edge-A',
      ),
    );
    await MyPlanCfHeaderCache.instance.save(
      profileId: 7,
      url: 'https://panel.example/sub/token',
      metadata: meta,
    );

    MyPlanCfHeaderCache.instance.clearMemory();
    final loaded = await MyPlanCfHeaderCache.instance.load(7);
    expect(loaded, meta);
    expect(loaded?.mode, 'opt_in');
    expect(loaded?.proxies, ['Edge-A', 'Edge-B']);

    expect(await MyPlanCfHeaderCache.instance.load(8, url:'https://panel.example/sub/token'),isNull);
  });

  testWidgets('MyPlanCfOptimizerSheet probes candidates, validates custom IP, and resets', (
    tester,
  ) async {
    MyPlanCfSelectionResult? popped;
    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        locale: const Locale('zh'),
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              popped = await Navigator.of(context).push<MyPlanCfSelectionResult>(
                HostPageRoute(
                  builder: (_) => MyPlanCfOptimizerSheet(
                    plan:plan,
                    previous: cfChoice(1,plan,CfMode.fixed,'192.0.2.10'),
                    issue: () => null,
                    probeRunner: ({required sniHost}) async => const [
                      MyPlanCfProbeResult(
                        ip: '162.159.1.1',
                        cidr: '162.159.0.0/16',
                        tcpRttMs: 18,
                        httpsRttMs: 36,
                        reachable: true,
                      ),
                      MyPlanCfProbeResult(
                        ip: '172.64.0.2',
                        cidr: '172.64.0.0/13',
                        reachable: false,
                        error: 'timeout',
                      ),
                    ],
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Rejects private/invalid custom IP cleanly before popping.
    await tester.scrollUntilVisible(
      find.byKey(const Key('cf_custom_ip_field')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('cf_custom_ip_field')),
      '192.168.1.1',
    );
    await tapVisible(tester, find.byKey(const Key('cf_custom_ip_apply_btn')));
    expect(popped, isNull);

    // Runs concurrent probe and selects the fastest reachable IP.
    await tapVisible(tester, find.byKey(const Key('cf_probe_start_btn')));
    await tester.ensureVisible(find.byKey(const Key('cf_result_162.159.1.1')));
    await tester.pumpAndSettle();
    expect(find.text('36 ms'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('cf_result_162.159.1.1')));
    expect(popped, (mode:CfMode.fixed,ip: '162.159.1.1', downloadIp: null));

    // Reopen and verify one-tap Reset clears selection.
    popped = null;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('跟随域名'));
    await tapVisible(tester, find.text('立即测速'));
    expect(popped, isNull);
    expect(find.text('测速结果'), findsOneWidget);
    await tapVisible(tester, find.byKey(const Key('cf_reset_btn')));
    expect(popped, (mode:CfMode.domain,ip:null,downloadIp:null));
  });

  testWidgets('MyPlanCfOptimizerSheet exposes IPv4/IPv6 toggle, sample selector, download switch, stage progress, and renders without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    bool? capturedIpv6;
    int? capturedCount;
    bool? capturedDownload;
    List<String>? capturedCustomCidrs;
    final completer = Completer<List<MyPlanCfProbeResult>>();
    late void Function(
      MyPlanCfProbeStage stage,
      int completed,
      int total,
      MyPlanCfProbeResult? latest,
    )
    emitProgress;

    MyPlanCfSelectionResult? popped;

    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        locale: const Locale('zh'),
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              popped = await Navigator.of(context).push<MyPlanCfSelectionResult>(
                HostPageRoute(
                  builder: (_) => MyPlanCfOptimizerSheet(
                    plan:plan,
                    previous: cfChoice(1,plan,CfMode.fixed,'192.0.2.10'),
                    issue: () => null,
                    customCidrs: const ['2606:4700:4700::/48'],
                    twoStageProbeRunner: ({
                      required ipv6,
                      required sampleCount,
                      required enableDownloadTest,
                      required sniHost,
                      required customCidrs,
                      required onProgress,
                    }) {
                      capturedIpv6 = ipv6;
                      capturedCount = sampleCount;
                      capturedDownload = enableDownloadTest;
                      capturedCustomCidrs = customCidrs;
                      emitProgress = onProgress;
                      return completer.future;
                    },
                  ),
                ),
              );
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // Default download switch is OFF, sample count is 48, stack is IPv4.
    expect(find.text('标准（48 个）'), findsOneWidget);
    expect(find.text('下载测速'), findsOneWidget);
    expect(find.text('立即测速'), findsOneWidget);

    // Toggle IPv6, change sample count to 96, and enable download switch.
    await tapVisible(tester, find.text('IPv6'));
    await tapVisible(tester, find.byKey(const Key('cf_sample_count_selector')));
    await tapVisible(tester, find.text('深度（96 个）').last);
    await tapVisible(tester, find.byKey(const Key('cf_download_test_switch')));
    expect(find.text('深度（96 个）'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const Key('cf_probe_start_btn')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('cf_probe_start_btn')));
    await tester.pump();

    expect(capturedIpv6, isTrue);
    expect(capturedCount, 96);
    expect(capturedDownload, isTrue);
    expect(capturedCustomCidrs, ['2606:4700:4700::/48']);

    emitProgress(MyPlanCfProbeStage.latency, 18, 96, null);
    await tester.pump();
    await tester.ensureVisible(find.byKey(const Key('cf_probe_progress')));
    expect(find.text('延迟筛查 18/96'), findsOneWidget);

    emitProgress(MyPlanCfProbeStage.bandwidth, 1, 3, null);
    await tester.pump();
    expect(find.text('吞吐校验 1/3'), findsOneWidget);

    completer.complete(const [
      MyPlanCfProbeResult(
        ip: '2606:4700:4700::1234',
        cidr: '2606:4700:4700::/48',
        tcpRttMs: 22,
        httpsRttMs: 41,
        avgRttMs: 41,
        lossRate: 0.0,
        reachable: true,
        downloadMbps: 64.0,
        downloadBytes: 1048576,
      ),
    ]);
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const Key('cf_result_2606:4700:4700::1234')),
    );
    await tester.pumpAndSettle();
    expect(find.text('41 ms'), findsOneWidget);
    expect(find.textContaining('探测成功 1/1'), findsOneWidget);
    expect(find.textContaining('8.0 MB/s'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tapVisible(
      tester,
      find.byKey(const Key('cf_result_2606:4700:4700::1234')),
    );
    expect(popped, (mode:CfMode.fixed,ip:'2606:4700:4700::1234',downloadIp:null));
  });
}
