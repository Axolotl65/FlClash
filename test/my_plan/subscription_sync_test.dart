import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/deployment_trial.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/profile_integrity.dart';
import 'package:fl_clash/my_plan/state.dart';
import 'package:fl_clash/my_plan/subscription_sync.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_profiles.dart';

class _TrialCore extends Mock implements CoreHandlerInterface {}

class _TrialSetup extends SetupAction {
  bool succeeds = true;
  int calls = 0;

  @override
  Future<bool> fullSetup() async {
    calls++;
    return succeeds;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final alice = MyPlanSession(
    server: Uri.parse('https://panel.example.test'),
    username: 'alice',
    userAccessToken: 'test',
    plan: null,
  );
  final bob = MyPlanSession(
    server: alice.server,
    username: 'bob',
    userAccessToken: 'test',
    plan: null,
  );
  final v1 = 'a' * 64;
  final v2 = 'b' * 64;
  late ProviderContainer container;
  late MyPlanSubscriptionSync sync;
  late Profile profile;
  late File yaml;
  late HttpServer server;
  late String version;
  late int status;
  late _TrialCore core;
  late _TrialSetup setup;
  late List<HttpRequest> trialRequests;

  setUp(() async {
    final overrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = overrides);
    SharedPreferences.setMockInitialValues({});
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '1.0.0',
      buildNumber: '1',
    );
    final directory = await Directory.systemTemp.createTemp('subscription-');
    addTearDown(() => directory.delete(recursive: true));
    await useAppPaths(directory);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    status = 200;
    version = v1;
    trialRequests = [];
    server.listen((request) async {
      if (request.uri.path.startsWith('/api/v1/user/deployment-plans')) {
        trialRequests.add(request);
      }
      request.response
        ..statusCode = status
        ..headers.set('X-Horizon-Subscription-Version', version)
        ..write('proxies: []\n# $version');
      await request.response.close();
    });
    final url = Uri.parse(
      'http://${server.address.address}:${server.port}/plan',
    );
    profile = Profile.normal(label: 'Horizon', url: url.toString());
    yaml = File(await appPath.getProfilePath(profile.id.toString()));
    core = _TrialCore();
    setup = _TrialSetup();
    when(() => core.validateConfig(any())).thenAnswer((_) async => null);
    when(() => core.clearEffect(any())).thenAnswer((_) async {});
    final dashboard = myPlanDashboardProvider(alice);
    container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        setupActionProvider.overrideWith(() => setup),
        myPlanProfileBytesReaderProvider.overrideWithValue(
          (p) async => (await p.file).readAsBytes(),
        ),
        dashboard.overrideWith(
          (_) async => MyPlanDashboard(
            usage: MyPlanUsage(
              periodUsedBillableBytes: 0,
              periodQuotaBillableBytes: null,
              periodStart: DateTime.utc(2026),
              periodEnd: DateTime.utc(2027),
              resetMode: 'manual',
              resetDay: null,
            ),
            mihomoSubscriptionUrl: url,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(myPlanSessionProvider.notifier).signIn(alice);
    container.listen(dashboard, (_, _) {});
    await container.read(dashboard.future);
    sync = container.read(myPlanSubscriptionSyncProvider.notifier);
  });

  test(
    'trial is a separate authenticated file and restores the original',
    () async {
      final session = MyPlanSession(
        server: Uri.parse(profile.url),
        username: alice.username,
        userAccessToken: alice.userAccessToken,
        plan: null,
      );
      final login = container.read(myPlanSessionProvider.notifier);
      login.signIn(session);
      container.read(currentProfileIdProvider.notifier).value = profile.id;
      DeploymentTrial trial(int minutes) => DeploymentTrial(
        planId: 'trial-1',
        revision: 2,
        nodeId: 'edge-1',
        name: 'Edge',
        expiresAt: DateTime.now().add(Duration(minutes: minutes)),
        managedAvailable: true,
      );
      final action = container.read(activeTrialProvider.notifier);
      await expectLater(action.enter(session, trial(-1)), throwsStateError);
      expect(trialRequests, isEmpty);
      await action.enter(session, trial(2));
      final request = trialRequests.single;
      expect(request.uri.queryParameters, {
        'revision': '2',
        'format': 'mihomo',
      });
      expect(request.headers.value('X-Horizon-CF-Directions'), '1');
      expect(request.headers.value('Authorization'), 'Bearer test');
      final local = container.read(currentProfileProvider)!;
      expect(local.url, isEmpty);
      expect(local.autoUpdate, isFalse);
      expect(local.id, isNot(profile.id));
      final receipt = await sync.candidate(local);
      expect(receipt?.downloadedVersion, v1);
      await sync.complete(receipt, success: true);
      expect(
        container.read(myPlanAppliedSubscriptionProvider)?.profileId,
        local.id,
      );
      container.invalidate(activeTrialProvider);
      final resumed = await container.read(activeTrialProvider.future);
      expect(resumed?.previousProfileId, profile.id);
      expect(resumed?.trial.matches(trial(30)), isTrue);
      login.signIn(bob);
      final next = container.read(activeTrialProvider.notifier);
      await expectLater(next.enter(bob, trial(30)), throwsStateError);
      expect(trialRequests, hasLength(1));
      expect(container.read(myPlanAppliedSubscriptionProvider), isNull);
      setup.succeeds = false;
      await expectLater(next.exit(), throwsStateError);
      expect(container.read(currentProfileIdProvider), local.id);
      expect(
        (await container.read(activeTrialProvider.future))?.profileId,
        local.id,
      );
      expect(await (await local.file).readAsString(), contains(v1));
      setup.succeeds = true;
      await next.exit();
      expect(setup.calls, 2);
      expect(container.read(currentProfileIdProvider), profile.id);
      expect(container.read(profilesProvider), [profile]);
      expect(await container.read(activeTrialProvider.future), isNull);
    },
  );

  test('a missing trial file clears the saved trial after restart', () async {
    final session = MyPlanSession(
      server: Uri.parse(profile.url),
      username: alice.username,
      userAccessToken: alice.userAccessToken,
      plan: null,
    );
    container.read(myPlanSessionProvider.notifier).signIn(session);
    await container
        .read(activeTrialProvider.notifier)
        .enter(
          session,
          DeploymentTrial(
            planId: 'trial-1',
            revision: 2,
            nodeId: 'edge-1',
            name: 'Edge',
            expiresAt: DateTime.now().add(const Duration(minutes: 5)),
            managedAvailable: true,
          ),
        );
    final trial = container.read(currentProfileProvider)!;
    await (await trial.file).delete();
    container.invalidate(activeTrialProvider);
    expect(await container.read(activeTrialProvider.future), isNull);
    expect(
      (await SharedPreferences.getInstance()).containsKey(
        'my_plan_active_trial_v1',
      ),
      isFalse,
    );
  });

  Future<bool> refresh() async {
    final result = await sync.download(profile, validate: (_, _) async => null);
    profile = result.profile;
    container.read(profilesProvider.notifier).put(profile);
    return result.alreadyApplied;
  }

  test(
    'persists only a confirmed apply and keeps retrying after failures',
    () async {
      expect(await refresh(), isFalse);
      final input = await sync.candidate(profile);
      expect(input?.downloadedVersion, v1);
      expect(container.read(myPlanAppliedSubscriptionProvider), isNull);
      container.read(currentProfileIdProvider.notifier).value = profile.id;
      await sync.complete(input, success: false);
      expect(container.read(myPlanAppliedSubscriptionProvider), isNull);
      expect(await refresh(), isFalse);
      await sync.complete(await sync.candidate(profile), success: true);
      expect(await refresh(), isTrue);
      final saved = await MyPlanProfileIntegrityStore().load(profile.id);
      expect(saved?.appliedVersion, v1);
      status = 503;
      await expectLater(refresh(), throwsException);
      expect(container.read(myPlanAppliedSubscriptionProvider)?.version, v1);
      status = 200;
      version = v2;
      expect(await refresh(), isFalse);
      await sync.complete(input, success: true);
      expect(container.read(myPlanAppliedSubscriptionProvider), isNull);
      final current = await sync.candidate(profile);
      expect(current?.downloadedVersion, v2);
      expect(current?.appliedVersion, v1);
    },
  );

  test(
    'rejects changes during validation, sign-out, and a different account without a dashboard',
    () async {
      await refresh();
      container.read(currentProfileIdProvider.notifier).value = profile.id;
      await sync.complete(await sync.candidate(profile), success: true);
      final original = await yaml.readAsString();
      version = v2;
      await expectLater(
        sync.download(
          profile,
          validate: (_, _) async {
            container.read(myPlanSessionProvider.notifier).signOut();
            return null;
          },
        ),
        throwsStateError,
      );
      expect(container.read(myPlanAppliedSubscriptionProvider), isNull);
      container.read(myPlanSessionProvider.notifier).signIn(bob);
      await expectLater(refresh(), throwsStateError);
      expect(await yaml.readAsString(), original);
      container.read(myPlanSessionProvider.notifier).signIn(alice);
      await expectLater(
        sync.download(
          profile,
          validate: (_, _) async {
            await yaml.writeAsString('local change');
            return null;
          },
        ),
        throwsStateError,
      );
      expect(await yaml.readAsString(), 'local change');
      expect(await sync.candidate(profile), isNull);
    },
  );

  test('a late download cannot overwrite a newer response', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    final old = sync.download(
      profile,
      validate: (_, _) async {
        started.complete();
        await release.future;
        return null;
      },
    );
    await started.future;
    version = v2;
    await refresh();
    release.complete();
    await expectLater(old, throwsStateError);
    expect(await yaml.readAsString(), contains(v2));
    expect((await sync.candidate(profile))?.downloadedVersion, v2);
  });
}
