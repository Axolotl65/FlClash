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
import 'package:fl_clash/my_plan/port_state.dart';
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

  test(
    'only sustained quality loss after 24 hours can restart an automatic attempt',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final start = DateTime.utc(2026, 1, 1);
      final budget = CfAutoBudget(prefs, 1, plan);
      expect(budget.due(start, degraded: false), isTrue);
      await budget.start(start);
      final restarted = CfAutoBudget(
        await SharedPreferences.getInstance(),
        1,
        plan,
      );
      expect(
        restarted.due(
          start.add(const Duration(hours: 23, minutes: 59)),
          degraded: true,
        ),
        isFalse,
      );
      final tomorrow = start.add(const Duration(days: 1));
      expect(restarted.due(tomorrow, degraded: false), isFalse);
      expect(restarted.due(tomorrow, degraded: true), isTrue);
      expect(CfAutoBudget(prefs, 2, plan).due(start, degraded: false), isTrue);
      final quality = CfAutoQuality();
      for (final sample in [1200, -1, 80, 1001, 1100]) {
        expect(quality.delay(sample), isFalse);
      }
      expect(quality.delay(-1), isTrue);
      for (final failure in [
        ConnectionFailureKind.timeout,
        ConnectionFailureKind.handshake,
        ConnectionFailureKind.refused,
        ConnectionFailureKind.unreachable,
      ]) {
        expect(quality.dial(failure), isFalse);
      }
      expect(quality.dial(ConnectionFailureKind.timeout), isTrue);
      expect(quality.dial(null), isFalse);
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
      final degraded = const {'delays', 'recovered', 'slow'}.contains(change);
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
        expect(budget.due(DateTime.now(), degraded: false), isTrue);
        await switchTo(Mode.rule);
      }
      if (degraded) {
        expect(calls, 0);
        const url = 'https://probe.example.test';
        const sample = TestDelayParams(
          proxyName: 'edge',
          testUrl: url,
          timeout: 1000,
        );
        registerFallbackValue(sample);
        final sampleMs = change == 'slow' ? 1500 : -1;
        when(() => core.testDelay(any())).thenAnswer(
          (_) async => Delay(name: 'edge', url: url, value: sampleMs),
        );
        for (var i = 0; i < 2; i++) {
          await container.read(proxiesActionProvider.notifier).delayTest(const [
            Proxy(name: 'edge', type: 'vless'),
          ], url);
          await tester.pump();
          expect(calls, 0);
        }
        if (change == 'recovered') {
          when(() => core.testDelay(any())).thenAnswer(
            (_) async => const Delay(name: 'edge', url: url, value: 40),
          );
        }
        container.read(cfRouteDelayReporterProvider)!(sampleMs);
        await tester.pump();
      }
      if (change == 'recovered') {
        expect(calls, 0);
        verify(() => core.testDelay(any())).called(3);
        return;
      }
      expect(calls, 2);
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
      expect(calls, 2);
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
                        isCurrent: () => true,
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
        pick: (targets, _) async =>
            targets.contains(plan.upload) ? '192.0.2.1' : null,
      ),
      isNull,
    );
  });
}
