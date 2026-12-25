import 'dart:async';
import 'dart:io';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/cf_auto_probe.dart';
import 'package:fl_clash/my_plan/cf_auto_quality.dart';
import 'package:fl_clash/my_plan/cf_auto_selection.dart';
import 'package:fl_clash/my_plan/cf_optimizer.dart';
import 'package:fl_clash/my_plan/cf_optimizer_sheet.dart';
import 'package:fl_clash/my_plan/cf_selection.dart';
import 'package:fl_clash/my_plan/models.dart' show MyPlanSession;
import 'package:fl_clash/my_plan/port_state.dart';
import 'package:fl_clash/my_plan/state.dart';
import 'package:fl_clash/my_plan/subscription_sync.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _Core extends Mock implements CoreHandlerInterface {}

const _proxy = <String, dynamic>{
  'name': 'edge',
  'type': 'vless',
  'network': 'xhttp',
  'server': 'up.example',
  'tls': true,
  'servername': 'up.example',
  'port': 443,
  'x-horizon-cf': {
    'version': 1,
    'plan': 'main',
    'revision': 1,
    'upload': true,
    'download': true,
    'split': true,
  },
  'xhttp-opts': {
    'mode': 'stream-up',
    'host': 'up.example',
    'download-settings': {
      'server': 'down.example',
      'tls': true,
      'servername': 'down.example',
      'host': 'down.example',
      'port': 8443,
    },
  },
};

void main() {
  final plan = cfPlans([_proxy]).values.single;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MyPlanCfHeaderCache.instance.clearMemory();
  });

  testWidgets('keep recent samples on same-route refresh, discard on switch', (
    tester,
  ) async {
    await useAppPaths(Directory.systemTemp);
    final profile = Profile.normal(url: 'https://panel.example.test/sub');
    final container = ProviderContainer(
      overrides: [
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        localIpProvider.overrideWithBuild((_, _) => '192.0.2.1'),
      ],
    );
    addTearDown(container.dispose);
    void login(String name) => container
        .read(myPlanSessionProvider.notifier)
        .signIn(
          MyPlanSession(
            server: Uri.parse('https://panel.example.test'),
            username: name,
            userAccessToken: '',
            plan: null,
          ),
        );
    login('one');
    final route = container.read(cfSelectionRouteProvider);
    final history = container.read(cfCandidateHistoryProvider);
    const direction = CfProbeDirection.shared;
    history.remember(plan, direction, false, [
      for (var i = 1; i < 6; i++)
        MyPlanCfProbeResult(
          ip: '198.51.100.$i',
          cidr: 'test',
          reachable: true,
          probeCount: 2,
          successCount: i == 1 ? 1 : 2,
        ),
    ]);
    final samples = history.sample(
      plan: plan,
      direction: direction,
      ipv6: false,
      count: 24,
      customCidrs: const ['198.51.100.0/24'],
      current: '198.51.100.2',
    );
    expect(samples, hasLength(24));
    expect(samples.take(3).map((c) => c.ip), [
      '198.51.100.2',
      '198.51.100.3',
      '198.51.100.4',
    ]);
    expect(samples.map((c) => c.ip).toSet(), hasLength(24));
    login('one');
    container
        .read(profilesProvider.notifier)
        .put(profile.copyWith(lastUpdateDate: DateTime.utc(2026)));
    final tracker = container.read(routeTrackerProvider.notifier);
    tracker.markPicked();
    if (Platform.isMacOS) {
      container.read(localIpProvider.notifier).value = null;
      tracker.bumpHostEpoch();
      container.read(localIpProvider.notifier).value = '192.0.2.1';
    }
    await tester.pump();
    expect(container.read(cfSelectionRouteProvider), route);
    expect(container.read(cfCandidateHistoryProvider), same(history));
    login('two');
    final switched = container.read(cfCandidateHistoryProvider);
    expect(switched, isNot(same(history)));
    if (Platform.isMacOS) {
      container.read(localIpProvider.notifier).value = '192.0.2.2';
    } else {
      tracker.bumpHostEpoch();
    }
    expect(
      container.read(cfSelectionRouteProvider).epoch,
      greaterThan(route.epoch),
    );
    expect(container.read(cfCandidateHistoryProvider), isNot(same(switched)));
  });

  testWidgets('recheck the selected plan immediately before writing', (
    tester,
  ) async {
    await useAppPaths(Directory.systemTemp);
    final core = _Core();
    when(() => core.readConfig(any())).thenAnswer(
      (_) async => {
        'proxies': [
          {..._proxy, 'port': 8443},
        ],
      },
    );
    final container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
      ],
    );
    addTearDown(container.dispose);
    final result = await applyCfSelection(
      container,
      plan: plan,
      previous: null,
      next: cfChoice(1, plan, CfMode.fixed, '192.0.2.1'),
      current: () => true,
    );
    expect(result, CfApplyResult.stale);
    expect(
      container.read(myPlanPortSettingsProvider).choiceFor(1, plan),
      isNull,
    );
  });

  testWidgets(
    'interruption preserves measured results without selecting them',
    (tester) async {
      tester.view.physicalSize = const Size(360, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? issue;
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: MyPlanCfOptimizerSheet(
            plan: plan,
            issue: () => issue,
            twoStageProbeRunner:
                ({
                  required ipv6,
                  required sampleCount,
                  required enableDownloadTest,
                  required sniHost,
                  required customCidrs,
                  required onProgress,
                }) async {
                  const measured = MyPlanCfProbeResult(
                    ip: '192.0.2.42',
                    cidr: 'test',
                    reachable: true,
                    probeCount: 2,
                    avgRttMs: 22,
                  );
                  onProgress(
                    MyPlanCfProbeStage.latency,
                    1,
                    sampleCount,
                    measured,
                  );
                  issue = '网络已切换，请重新打开优选';
                  throw const FormatException('stopped');
                },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final start = find.byKey(const Key('cf_probe_start_btn'));
      await tester.ensureVisible(start);
      await tester.pumpAndSettle();
      await tester.tap(start);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('192.0.2.42'));
      await tester.pumpAndSettle();
      expect(find.text(issue!), findsOneWidget);
      expect(find.text('已完成 1 个，仅供参考'), findsOneWidget);
      expect(find.text('22 ms'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'only sustained quality loss after 24 hours can restart an automatic attempt',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final start = DateTime.utc(2026, 1, 1);
      final budget = CfAutoBudget(prefs, 1, plan);
      expect(budget.due(start, degraded: false), isFalse);
      await budget.start(start);
      final restarted = CfAutoBudget(
        await SharedPreferences.getInstance(),
        1,
        plan,
      );
      expect(
        restarted.due(
          start.add(const Duration(minutes: 59)),
          degraded: true,
        ),
        isFalse,
      );
      final later = start.add(const Duration(hours: 1));
      expect(restarted.due(later, degraded: false), isFalse);
      expect(restarted.due(later, degraded: true), isTrue);
      expect(CfAutoBudget(prefs, 2, plan).due(start, degraded: true), isTrue);
      final quality = CfAutoQuality();
      for (final sample in [
        1200,
        1300,
        1400,
        1200,
        1200,
        1500,
        3000,
        1200,
        2900,
        3000,
      ]) {
        expect(quality.delay(sample), isFalse);
      }
      expect(quality.delay(-1), isTrue);
      expect(quality.delay(1100), isFalse);
    },
  );

  for (final change in [
    'mode',
    'network',
    'selection',
    'delays',
    'recovered',
    'slow',
    'preflight',
    'healthy-domain',
    'only-url',
    'direct-down',
    'changed-address',
  ]) {
    testWidgets('uses effective groups, discards stale results on $change', (
      tester,
    ) async {
      await useAppPaths(Directory.systemTemp);
      final profile = Profile.normal(
        url: 'https://panel.example.test/sub',
      ).copyWith(currentGroupName: 'browse');
      final id = profile.id;
      await MyPlanCfHeaderCache.instance.save(
        profileId: id,
        metadata: const MyPlanCfSubscriptionMetadata(mode: 'opt_in'),
      );
      final budget = CfAutoBudget(
        await SharedPreferences.getInstance(),
        id,
        plan,
      );
      const currentIp = '192.0.2.1';
      final degraded = const {
        'delays',
        'recovered',
        'slow',
        'only-url',
        'direct-down',
        'changed-address',
      }.contains(change);
      final prior = cfChoice(id, plan, CfMode.auto, currentIp);
      final runningConfig = <String, dynamic>{
        'proxies': [_proxy],
      };
      if (degraded) {
        applyCloudflareServerOverridesToRawConfig(
          rawConfig: runningConfig,
          preferences: [prior],
          profileId: id,
          effectiveCfMode: 'opt_in',
        );
        await budget.start(DateTime.now().subtract(const Duration(days: 2)));
      }
      final core = _Core();
      var evidence = !degraded && change != 'healthy-domain';
      when(() => core.cfQuality(any(), any())).thenAnswer(
        (_) async => {
          if (evidence) 'edge': true,
          if (change == 'direct-down') 'DIRECT': true,
        },
      );
      const url = 'https://probe.example.test';
      const sample = TestDelayParams(
        proxyName: 'edge',
        testUrl: url,
        timeout: 1000,
      );
      registerFallbackValue(sample);
      when(() => core.testDelay(any(), verifyHttps: true)).thenAnswer(
        (_) async => Delay(
          name: 'edge',
          url: url,
          value: change == 'recovered'
              ? 40
              : change == 'slow'
              ? 1500
              : -2,
        ),
      );
      when(() => core.readConfig(any())).thenAnswer(
        (_) async => {
          'proxies': [_proxy],
        },
      );
      final preflight = Completer<void>();
      when(() => core.getProxyDefinition('edge')).thenAnswer((_) async {
        if (change == 'preflight') await preflight.future;
        return (runningConfig['proxies'] as List).single
            as Map<String, dynamic>;
      });
      final pending = Completer<void>();
      var calls = 0;
      final container = ProviderContainer(
        overrides: [
          currentProfileIdProvider.overrideWithBuild((_, _) => id),
          profilesProvider.overrideWith(() => TestProfiles([profile])),
          isStartProvider.overrideWithValue(true),
          suspendProvider.overrideWithValue(false),
          groupsProvider.overrideWithBuild(
            (_, _) => const [
              Group(name: 'browse', type: GroupType.Selector, now: 'edge'),
              Group(name: 'GLOBAL', type: GroupType.Selector, now: 'DIRECT'),
              Group(name: 'PROXY', type: GroupType.Selector, now: 'nested'),
              Group(name: 'nested', type: GroupType.Selector, now: 'edge'),
            ],
          ),
          coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
          myPlanAppliedSubscriptionProvider.overrideWithValue((
            profileId: id,
            version: 'v1',
          )),
          cfCnameLookupProvider.overrideWithValue(
            (_, {required bool ipv6}) async => const [],
          ),
          cfAutoSweepProvider.overrideWithValue(null),
          cfAutoBandwidthProbeProvider.overrideWithValue(null),
          cfAutoProbeProvider.overrideWithValue(
            (targets, current) => (ip, cidr, sni, timeout) async {
              if (!current()) throw const FormatException('stale');
              expectSync(targets, {plan.upload, plan.download});
              if (degraded) expectSync(ip, isNot(currentIp));
              calls++;
              await pending.future;
              return MyPlanCfProbeResult(ip: ip, cidr: cidr, reachable: true);
            },
          ),
        ],
      );
      addTearDown(container.dispose);
      if (degraded) {
        container
            .read(myPlanPortSettingsProvider.notifier)
            .update((s) => s.withCfChoice(prior));
      }
      final visible = container.read(appVisibleProvider.notifier);
      visible.shown = false;
      registerCfAutoSelection(container);
      await tester.pump(const Duration(seconds: 2));
      expect(calls, 0);
      visible.shown = true;
      Future<void> switchTo(Mode mode) async {
        container
            .read(patchClashConfigProvider.notifier)
            .update((c) => c.copyWith(mode: mode));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
      }

      await switchTo(Mode.direct);
      expect(container.read(cfSelectionRouteProvider).name, isNull);
      expect(calls, 0);
      await switchTo(Mode.global);
      expect(container.read(cfSelectionRouteProvider).name, 'DIRECT');
      expect(calls, 0);
      await switchTo(Mode.rule);
      expect(container.read(cfSelectionRouteProvider).name, 'edge');
      if (change == 'preflight') {
        await switchTo(Mode.direct);
        preflight.complete();
        await tester.pump();
        expect(calls, 0);
        expect(budget.due(DateTime.now(), degraded: true), isTrue);
        await switchTo(Mode.rule);
      }
      if (change == 'healthy-domain') {
        verifyNever(() => core.testDelay(any(), verifyHttps: true));
        expect(calls, 0);
        expect(budget.due(DateTime.now(), degraded: true), isTrue);
        return;
      }
      if (degraded) {
        expect(calls, 0);
        final sampleMs = change == 'slow' ? 1500 : -1;
        final report = container.read(cfRouteDelayReporterProvider)!;
        for (final value in [80, 90, 80, 85, 90, sampleMs, sampleMs]) {
          report(value);
          await tester.pump();
          expect(calls, 0);
        }
        if (change == 'changed-address') {
          container
              .read(myPlanPortSettingsProvider.notifier)
              .update(
                (s) => s.withCfChoice(
                  cfChoice(id, plan, CfMode.auto, '192.0.2.2'),
                ),
              );
        }
        evidence = change != 'only-url';
        report(sampleMs);
        await tester.pump();
      }
      if (change == 'direct-down' || change == 'changed-address') {
        verifyNever(() => core.testDelay(any(), verifyHttps: true));
        expect(calls, 0);
        expect(budget.due(DateTime.now(), degraded: true), isTrue);
        return;
      }
      if (change == 'recovered' || change == 'only-url') {
        expect(calls, 0);
        verify(() => core.testDelay(any(), verifyHttps: true)).called(1);
        expect(budget.due(DateTime.now(), degraded: true), isFalse);
        return;
      }
      expect(calls, 3);
      if (change == 'mode') {
        await switchTo(Mode.direct);
      } else if (change == 'selection') {
        container.read(groupsProvider.notifier).value = const [
          Group(name: 'PROXY', type: GroupType.Selector, now: 'DIRECT'),
        ];
      } else {
        container.read(routeTrackerProvider.notifier).bumpHostEpoch();
      }
      await tester.pump();
      pending.complete();
      await tester.pump(const Duration(seconds: 2));
      expect(calls, 3);
      expect(
        container.read(myPlanPortSettingsProvider).choiceFor(id, plan),
        degraded ? prior : null,
      );
    });
  }

  testWidgets('manual split test selects both endpoints and returns one pair', (
    tester,
  ) async {
    MyPlanCfSelectionResult? selected;
    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        locale: const Locale('zh'),
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selected = await Navigator.of(context)
                  .push<MyPlanCfSelectionResult>(
                    HostPageRoute(
                      builder: (_) => MyPlanCfOptimizerSheet(
                        plan: plan,
                        advanced: true,
                        issue: () => null,
                        probeRunner: ({required sniHost}) async => [
                          MyPlanCfProbeResult(
                            ip: sniHost == 'up.example'
                                ? '192.0.2.1'
                                : '192.0.2.2',
                            cidr: 'test',
                            reachable: true,
                            probeCount: 2,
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
    for (final text in ['open', '上下行分别测速', '立即测速']) {
      final item = find.text(text);
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }
    expect(selected, (
      mode: CfMode.auto,
      ip: '192.0.2.1',
      downloadIp: '192.0.2.2',
    ));
    expect(
      await chooseAutomaticCfPair(
        plan: plan,
        previous: null,
        independent: true,
        pick: (targets, _, _) async =>
            targets.contains(plan.upload) ? '192.0.2.1' : null,
      ),
      isNull,
    );
  });
}
