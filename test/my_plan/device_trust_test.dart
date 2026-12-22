import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/api.dart';
import 'package:fl_clash/my_plan/cf_optimizer.dart';
import 'package:fl_clash/my_plan/device_trust.dart';
import 'package:fl_clash/my_plan/l10n.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/profile_api.dart';
import 'package:fl_clash/my_plan/profile_integrity.dart';
import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:fl_clash/my_plan/state.dart';
import 'package:fl_clash/my_plan/view.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/app_paths.dart';
import '../helpers/preferences.dart';
import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _FakeDeviceTrustRepository implements MyPlanRepository {
  _FakeDeviceTrustRepository({
    this.plan,
    this.subscriptionUrl,
    this.dashboardError,
    this.mfaChallenge,
  });

  final MyPlanSummary? plan;
  final Uri? subscriptionUrl;
  Exception? dashboardError;
  MyPlanMfaChallenge? mfaChallenge;
  var loginCalls = 0;
  var verifyCalls = 0;
  var dashboardCalls = 0;
  String? lastLoginPassword;

  @override
  Future<MyPlanSession> login({
    required Uri server,
    required String username,
    required String password,
    CancelToken? cancelToken,
  }) async {
    loginCalls++;
    lastLoginPassword = password;
    if (mfaChallenge case final challenge?) {
      throw MyPlanMfaRequiredException(challenge);
    }
    return MyPlanSession(
      server: server,
      username: username,
      userAccessToken: 'tok-login-$loginCalls',
      plan: plan,
    );
  }

  @override
  Future<MyPlanSession> verifyTwoFactorLogin({
    required Uri server,
    required String challengeToken,
    required String code,
    CancelToken? cancelToken,
  }) async {
    verifyCalls++;
    return MyPlanSession(
      server: server,
      username: mfaChallenge?.username ?? 'alice',
      userAccessToken: 'tok-mfa-$verifyCalls',
      plan: plan,
      totpEnabled: true,
      mfaVerified: true,
    );
  }

  @override
  Future<MyPlanDashboard> dashboard(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    dashboardCalls++;
    if (dashboardError case final error?) {
      throw error;
    }
    return MyPlanDashboard(
      usage: MyPlanUsage(
        periodUsedBillableBytes: 1024,
        periodQuotaBillableBytes: plan?.periodQuotaBytes,
        periodStart: DateTime.utc(2026, 12, 1),
        periodEnd: DateTime.utc(2027, 1, 1),
        resetMode: 'monthly_fixed_day',
        resetDay: 1,
      ),
      mihomoSubscriptionUrl: subscriptionUrl,
      nodes: const [],
    );
  }

  @override
  Future<MyPlanTrafficBreakdown?> fetchUserTrafficBreakdown(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => null;

  @override
  Future<MyPlanWorkspacePreference> preferences(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const MyPlanWorkspacePreference(
    mappedUserId: 'mu_1',
    workspaceMode: 'basic',
    localRouterDnsMode: 'default',
  );

  @override
  Future<MyPlanWorkspacePreference> saveWorkspaceMode(
    MyPlanSession session,
    String workspaceMode, {
    CancelToken? cancelToken,
  }) async => const MyPlanWorkspacePreference(
    mappedUserId: 'mu_1',
    workspaceMode: 'basic',
    localRouterDnsMode: 'default',
  );

  @override
  Future<MyPlanWorkspacePreference> saveLocalRouterDnsMode(
    MyPlanSession session,
    String dnsMode, {
    CancelToken? cancelToken,
  }) async => const MyPlanWorkspacePreference(
    mappedUserId: 'mu_1',
    workspaceMode: 'basic',
    localRouterDnsMode: 'default',
  );

  @override
  Future<MyPlanClientChain> clientChain(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const MyPlanClientChain(enabled: false);

  @override
  Future<void> saveConnectionPlan(
    MyPlanSession session,
    String nodeId,
    String planId,
  ) => throw UnimplementedError();

  @override
  Future<List<MyPlanNodePlans>> connectionMethods(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<MyPlanClientChain> saveClientChain(
    MyPlanSession session,
    MyPlanClientChain nextChain, {
    CancelToken? cancelToken,
  }) async => nextChain;

  @override
  Future<MyPlanRouteCapabilities> routeCapabilities(
    MyPlanSession session,
    String nodeId, {
    CancelToken? cancelToken,
  }) async => MyPlanRouteCapabilities(
    nodeId: nodeId,
    presets: const [],
    allowedEgresses: const ['direct'],
  );

  @override
  Future<MyPlanRouteChoice> routeChoice(
    MyPlanSession session,
    String nodeId, {
    CancelToken? cancelToken,
  }) async => MyPlanRouteChoice(
    nodeId: nodeId,
    defaultEgress: 'direct',
    enabledPresets: const [],
  );

  @override
  Future<MyPlanRouteChoice> saveRouteChoice(
    MyPlanSession session,
    String nodeId,
    MyPlanRouteChoice choice, {
    CancelToken? cancelToken,
  }) async => choice;

  @override
  Future<MyPlanSmartRouting> smartRouting(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const MyPlanSmartRouting();

  @override
  Future<MyPlanSmartRouting> saveSmartRouting(
    MyPlanSession session,
    MyPlanSmartRouting routing, {
    CancelToken? cancelToken,
  }) async => routing;

  @override
  Future<MyPlanRoutingTree> routingTree(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const MyPlanRoutingTree();

  @override
  Future<MyPlanRoutingTree> saveRoutingTree(
    MyPlanSession session,
    MyPlanRoutingTree tree, {
    CancelToken? cancelToken,
  }) async => tree;

  @override
  Future<MyPlanPrivacyAuditReport> runPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const MyPlanPrivacyAuditReport();

  @override
  Future<MyPlanPrivacyAuditReport> latestPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const MyPlanPrivacyAuditReport();

  @override
  Future<List<MyPlanExternalNode>> listExternalNodes(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Future<MyPlanExternalNode> createExternalNode(
    MyPlanSession session,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  }) async => throw UnimplementedError();

  @override
  Future<MyPlanExternalNode> updateExternalNode(
    MyPlanSession session,
    String id,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  }) async => throw UnimplementedError();

  @override
  Future<void> deleteExternalNode(
    MyPlanSession session,
    String id, {
    CancelToken? cancelToken,
  }) async {}
}

class _StubDeviceTrustProfileRepository implements MyPlanProfileRepository {
  @override
  Future<MyPlanProfileListResult> listProfiles(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => const MyPlanProfileListResult(profiles: []);

  @override
  Future<MyPlanRoutingProfile> createProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async => profile;

  @override
  Future<MyPlanRoutingProfile> updateProfile(
    MyPlanSession session,
    String slug,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async => profile;

  @override
  Future<void> deleteProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  }) async {}

  @override
  Future<MyPlanRoutingProfile> exportProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  }) async => throw UnimplementedError();

  @override
  Future<MyPlanRoutingProfile> importProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async => profile;

  @override
  Future<List<MyPlanRoutingProfile>?> readCachedProfiles(
    MyPlanSession session,
  ) async => const [];

  @override
  Future<void> writeCachedProfiles(
    MyPlanSession session,
    List<MyPlanRoutingProfile> profiles,
  ) async {}
}

class _RecordingDeleteProfilesAction extends ProfilesAction {
  _RecordingDeleteProfilesAction({this.addedProfile});

  final Profile? addedProfile;
  final List<int> deletedIds = <int>[];
  var addCalls = 0;

  @override
  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    addCalls++;
    if (addedProfile case final profile?) {
      ref.read(profilesProvider.notifier).put(profile);
    }
  }

  @override
  Future<void> deleteProfile(int id) async {
    deletedIds.add(id);
    await ref.read(profilesProvider.notifier).del(id);
  }
}

class _TestableSystemAction extends SystemAction {
  Future<void> runCleanupExit(bool needSave) => cleanupExitResources(needSave);

  @override
  Future<void> savePreferences() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(const {});
    MyPlanCfHeaderCache.instance.clearMemory();
  });

  group('MyPlanDeviceTrustStore', () {
    test('defaults to untrusted with wipePending false on empty prefs', () async {
      final store = MyPlanDeviceTrustStore.instance;
      final state = await store.load();
      expect(state.trustedDevice, isFalse);
      expect(state.wipePending, isFalse);
      expect(state.savedSession, isNull);
      expect(state.managedProfileIds, isEmpty);

      final deleted = <int>[];
      final count = await store.wipeUntrustedProfilesIfNeeded(
        profiles: [
          Profile.normal(label: 'Horizon', url: 'https://proxy.example/sub'),
          Profile.normal(label: 'Personal', url: 'https://other.example/sub'),
        ],
        deleteProfile: (id) async => deleted.add(id),
      );
      expect(count, 0);
      expect(deleted, isEmpty);
    });

    test('saves and restores session without storing password, and clears cleanly', () async {
      final store = MyPlanDeviceTrustStore.instance;
      final session = MyPlanSession(
        server: Uri.parse('https://proxy.example:8443'),
        username: 'alice',
        userAccessToken: 'jwt-token-xyz',
        plan: const MyPlanSummary(
          id: 'pro-200g',
          label: 'Pro 200G',
          periodQuotaBytes: 214748364800,
        ),
        totpEnabled: true,
        mfaVerified: true,
      );

      await store.saveTrustedSession(session);
      final prefs = await SharedPreferences.getInstance();
      final rawJson = prefs.getString(myPlanSavedSessionPrefKey);
      expect(rawJson, isNotNull);
      expect(rawJson, isNot(contains('password')));

      final loaded = await store.load();
      expect(loaded.trustedDevice, isTrue);
      expect(loaded.wipePending, isFalse);
      expect(loaded.savedSession?.server, Uri.parse('https://proxy.example:8443'));
      expect(loaded.savedSession?.username, 'alice');
      expect(loaded.savedSession?.userAccessToken, 'jwt-token-xyz');
      expect(loaded.savedSession?.totpEnabled, isTrue);
      expect(loaded.savedSession?.mfaVerified, isTrue);
      expect(loaded.savedSession?.plan?.id, 'pro-200g');

      await store.clearSavedSession();
      final afterClear = await store.load();
      expect(afterClear.trustedDevice, isTrue);
      expect(afterClear.savedSession, isNull);
    });

    test('marks untrusted session, deduplicates managed IDs, and wipes Horizon/managed profiles while keeping unrelated ones', () async {
      final store = MyPlanDeviceTrustStore.instance;
      await store.saveTrustedSession(
        MyPlanSession(
          server: Uri.parse('https://proxy.example'),
          username: 'alice',
          userAccessToken: 'tok',
          plan: null,
        ),
      );
      await store.markUntrustedSession();
      await store.recordManagedProfileId(101);
      await store.recordManagedProfileId(101);
      await store.recordManagedProfileId(102);

      final integrityStore = MyPlanProfileIntegrityStore();
      await integrityStore.save(
        const MyPlanProfileBaseline(
          profileId: 103,
          url: 'https://proxy.example/sub/legacy',
          label: 'Synced Legacy',
          yamlSha256: 'abc',
          metaDigest: 'def',
          syncedAtIso: '2026-12-04T00:00:00Z',
        ),
      );

      final state = await store.load();
      expect(state.trustedDevice, isFalse);
      expect(state.wipePending, isTrue);
      expect(state.savedSession, isNull);
      expect(state.managedProfileIds, [101, 102]);

      final profiles = [
        const Profile(
          id: 101,
          type: ProfileType.url,
          label: 'Renamed Horizon',
          url: 'https://proxy.example/sub/a',
          autoUpdateDuration: defaultUpdateDuration,
        ),
        const Profile(
          id: 103,
          type: ProfileType.url,
          label: 'Synced Legacy',
          url: 'https://proxy.example/sub/legacy',
          autoUpdateDuration: defaultUpdateDuration,
        ),
        const Profile(
          id: 104,
          type: ProfileType.url,
          label: 'Horizon',
          url: 'https://proxy.example/sub/b',
          autoUpdateDuration: defaultUpdateDuration,
        ),
        const Profile(
          id: 202,
          type: ProfileType.url,
          label: 'Personal VPN',
          url: 'https://personal.example/sub.yaml',
          autoUpdateDuration: defaultUpdateDuration,
        ),
      ];

      final deleted = <int>[];
      final cleared = <int>[];
      final count = await store.wipeUntrustedProfilesIfNeeded(
        profiles: profiles,
        deleteProfile: (id) async => deleted.add(id),
        clearCaches: (id) async => cleared.add(id),
      );

      expect(count, 3);
      expect(deleted, [101, 103, 104]);
      expect(cleared, containsAll([101, 102, 103, 104]));

      final afterWipe = await store.load();
      expect(afterWipe.wipePending, isFalse);
      expect(afterWipe.savedSession, isNull);
      expect(afterWipe.managedProfileIds, isEmpty);
    });

    test('tolerates corrupted prefs gracefully', () async {
      SharedPreferences.setMockInitialValues({
        myPlanTrustedDevicePrefKey: 'not-a-bool',
        myPlanWipeProfilesOnExitPrefKey: true,
        myPlanSavedSessionPrefKey: '{corrupt-json',
        myPlanManagedProfileIdsPrefKey: ['bad', '42', '42'],
      });
      final state = await MyPlanDeviceTrustStore.instance.load();
      expect(state.trustedDevice, isFalse);
      expect(state.wipePending, isTrue);
      expect(state.savedSession, isNull);
      expect(state.managedProfileIds, [42]);
    });

    test('wipeUntrustedMyPlanProfilesWithContainer(skipCoreEffect: true) deletes YAML file, updates currentProfileId, and clears caches', () async {
      final tempDir = await Directory.systemTemp.createTemp('flclash_trust_');
      addTearDown(() => tempDir.delete(recursive: true));
      await useAppPaths(tempDir);
      await mockPreferences();

      const horizonProfile = Profile(
        id: 501,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      const personalProfile = Profile(
        id: 502,
        type: ProfileType.url,
        label: 'Work',
        url: 'https://work.example/sub.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );

      final yamlFile = File(await appPath.getProfilePath('501'));
      await yamlFile.create(recursive: true);
      await yamlFile.writeAsString('proxies: []');
      final workFile = File(await appPath.getProfilePath('502'));
      await workFile.create(recursive: true);
      await workFile.writeAsString('proxies: []');

      await MyPlanCfHeaderCache.instance.save(
        profileId: 501,
        url: horizonProfile.url,
        metadata: const MyPlanCfSubscriptionMetadata(mode: 'auto'),
      );
      await MyPlanDeviceTrustStore.instance.markUntrustedSession();
      await MyPlanDeviceTrustStore.instance.recordManagedProfileId(501);

      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(
            () => TestProfiles([horizonProfile, personalProfile]),
          ),
          currentProfileIdProvider.overrideWithBuild((_, _) => 501),
        ],
      );
      addTearDown(container.dispose);

      await container.read(myPlanProfileIntegrityStoreProvider).save(
        MyPlanProfileBaseline(
          profileId: 501,
          url: horizonProfile.url,
          label: horizonProfile.label,
          yamlSha256: 'hash',
          metaDigest: 'meta',
          syncedAtIso: '2026-12-04T00:00:00Z',
        ),
      );

      final wiped = await wipeUntrustedMyPlanProfilesWithContainer(
        container,
        skipCoreEffect: true,
      );

      expect(wiped, 1);
      expect(container.read(profilesProvider).map((p) => p.id).toList(), [502]);
      expect(container.read(currentProfileIdProvider), 502);
      expect(await yamlFile.exists(), isFalse);
      expect(await workFile.exists(), isTrue);
      expect(MyPlanCfHeaderCache.instance.getMemoryByProfileId(501), isNull);
      expect(
        await container.read(myPlanProfileIntegrityStoreProvider).load(501),
        isNull,
      );
      final after = await MyPlanDeviceTrustStore.instance.load();
      expect(after.wipePending, isFalse);
      expect(after.managedProfileIds, isEmpty);
    });

    test('SystemAction.cleanupExitResources wipes untrusted Horizon profiles on exit', () async {
      const horizonProfile = Profile(
        id: 601,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      const personalProfile = Profile(
        id: 602,
        type: ProfileType.url,
        label: 'Personal',
        url: 'https://other.example/sub.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      await MyPlanDeviceTrustStore.instance.markUntrustedSession();
      await MyPlanDeviceTrustStore.instance.recordManagedProfileId(601);

      final profilesAction = _RecordingDeleteProfilesAction();
      final systemAction = _TestableSystemAction();
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(
            () => TestProfiles([horizonProfile, personalProfile]),
          ),
          profilesActionProvider.overrideWith(() => profilesAction),
          systemActionProvider.overrideWith(() => systemAction),
        ],
      );
      addTearDown(container.dispose);

      container.read(systemActionProvider.notifier);
      await systemAction.runCleanupExit(true);

      expect(profilesAction.deletedIds, [601]);
      expect(container.read(profilesProvider).map((p) => p.id).toList(), [602]);
      expect((await MyPlanDeviceTrustStore.instance.load()).wipePending, isFalse);
    });
  });

  group('MyPlanView device trust and auto sign-in', () {
    ProviderContainer buildContainer(
      WidgetTester tester, {
      required _FakeDeviceTrustRepository repository,
      _RecordingDeleteProfilesAction? profilesAction,
      List<Profile> profiles = const [],
    }) {
      const size = Size(420, 820);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final container = ProviderContainer(
        overrides: [
          myPlanRepositoryProvider.overrideWithValue(repository),
          myPlanProfileRepositoryProvider.overrideWithValue(
            _StubDeviceTrustProfileRepository(),
          ),
          profilesProvider.overrideWith(() => TestProfiles(profiles)),
          if (profilesAction != null)
            profilesActionProvider.overrideWith(() => profilesAction),
        ],
      );
      addTearDown(container.dispose);
      globalState.container = container;
      container.read(viewSizeProvider.notifier).update((_) => size);
      return container;
    }

    Future<void> pumpView(
      WidgetTester tester,
      ProviderContainer container, {
      Locale? locale,
    }) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: locale ?? const Locale('zh'),
            child: const MyPlanView(
              isDesktopOverride: true,
              isAndroidOverride: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> fillAndSignIn(
      WidgetTester tester, {
      required String password,
      bool toggleTrustOn = false,
    }) async {
      final fields = find.byType(EditableText);
      await tester.enterText(fields.at(0), 'https://proxy.example');
      await tester.enterText(fields.at(1), 'alice');
      await tester.enterText(fields.at(2), password);
      if (toggleTrustOn) {
        final switchFinder = find.byKey(
          const Key('my_plan_trust_device_switch'),
        );
        await Scrollable.ensureVisible(tester.element(switchFinder));
        await tester.pumpAndSettle();
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();
      }
      final signInFinder = find.text(MyPlanL10n.current.signIn);
      await Scrollable.ensureVisible(tester.element(signInFinder));
      await tester.pumpAndSettle();
      await tester.tap(signInFinder);
      await tester.pumpAndSettle();
    }

    testWidgets('renders bilingual trust toggle right below password defaulting to off', (tester) async {
      final repository = _FakeDeviceTrustRepository();
      final containerZh = buildContainer(tester, repository: repository);
      await pumpView(tester, containerZh, locale: const Locale('zh'));

      expect(
        find.byKey(const Key('my_plan_trust_device_switch')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Switch>(
              find.byKey(const Key('my_plan_trust_device_switch')),
            )
            .value,
        isFalse,
      );
      expect(find.text('信任本设备，今后自动登录'), findsOneWidget);
      expect(
        find.text('未开启时，关闭软件或下次启动将自动销毁本机配置文件'),
        findsOneWidget,
      );

      final containerEn = buildContainer(tester, repository: repository);
      await pumpView(tester, containerEn, locale: const Locale('en'));

      expect(find.text('Trust this device (auto sign-in)'), findsOneWidget);
      expect(
        find.text(
          'When off, local config files are wiped on exit or next launch',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('sign in with trust ON persists session without password and auto signs in on remount', (tester) async {
      final repository = _FakeDeviceTrustRepository(
        plan: const MyPlanSummary(
          id: 'pro-200g',
          label: 'Pro 200G',
          periodQuotaBytes: 214748364800,
        ),
      );
      final container1 = buildContainer(tester, repository: repository);
      await pumpView(tester, container1);
      await MyPlanDeviceTrustStore.instance.flush();
      await fillAndSignIn(
        tester,
        password: 'super-secret-password',
        toggleTrustOn: true,
      );

      expect(container1.read(myPlanSessionProvider), isNotNull);
      expect(repository.loginCalls, 1);

      await MyPlanDeviceTrustStore.instance.flush();
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(myPlanTrustedDevicePrefKey), isTrue);
      expect(prefs.getBool(myPlanWipeProfilesOnExitPrefKey), isFalse);
      final savedSessionRaw = prefs.getString(myPlanSavedSessionPrefKey);
      expect(savedSessionRaw, isNotNull);
      for (final key in prefs.getKeys()) {
        final val = prefs.get(key)?.toString() ?? '';
        expect(val, isNot(contains('super-secret-password')));
      }

      // Unmount first view and remount in a brand-new ProviderContainer (app restart).
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final container2 = buildContainer(tester, repository: repository);
      expect(container2.read(myPlanSessionProvider), isNull);
      await pumpView(tester, container2);

      expect(repository.loginCalls, 1);
      expect(container2.read(myPlanSessionProvider)?.username, 'alice');
      expect(
        container2.read(myPlanSessionProvider)?.userAccessToken,
        'tok-login-1',
      );
      expect(find.textContaining('pro-200g'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('sign in with trust OFF marks wipePending and destroys Horizon profiles on restart while preserving unrelated profiles', (tester) async {
      const horizonProfile = Profile(
        id: 701,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      const unrelatedProfile = Profile(
        id: 702,
        type: ProfileType.url,
        label: 'Unrelated Personal',
        url: 'https://other.example/sub.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      final repository = _FakeDeviceTrustRepository(
        subscriptionUrl: Uri.parse('https://proxy.example/sub/tok/mihomo.yaml'),
      );
      final profilesAction1 = _RecordingDeleteProfilesAction();
      final container1 = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction1,
        profiles: [horizonProfile, unrelatedProfile],
      );
      await pumpView(tester, container1);
      await MyPlanDeviceTrustStore.instance.flush();
      await fillAndSignIn(tester, password: 'secret', toggleTrustOn: false);

      expect(container1.read(myPlanSessionProvider), isNotNull);
      final trustState = await MyPlanDeviceTrustStore.instance.load();
      expect(trustState.trustedDevice, isFalse);
      expect(trustState.wipePending, isTrue);
      expect(trustState.savedSession, isNull);

      // Simulate force kill (unmount without sign-out) and next launch.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final profilesAction2 = _RecordingDeleteProfilesAction();
      final container2 = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction2,
        profiles: [horizonProfile, unrelatedProfile],
      );
      await pumpView(tester, container2);

      expect(profilesAction2.deletedIds, [701]);
      expect(container2.read(profilesProvider).map((p) => p.id).toList(), [702]);
      expect(container2.read(myPlanSessionProvider), isNull);
      expect((await MyPlanDeviceTrustStore.instance.load()).wipePending, isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('untrusted session destroys Horizon profile on AppLifecycleState.detached while keeping unrelated profiles', (tester) async {
      const syncedCustomProfile = Profile(
        id: 801,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      const unrelatedProfile = Profile(
        id: 802,
        type: ProfileType.url,
        label: 'Keep Me',
        url: 'https://other.example/sub.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      final repository = _FakeDeviceTrustRepository(
        subscriptionUrl: Uri.parse('https://proxy.example/sub/tok/mihomo.yaml'),
      );
      final profilesAction = _RecordingDeleteProfilesAction(
        addedProfile: syncedCustomProfile,
      );
      final container = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction,
        profiles: [unrelatedProfile],
      );
      await pumpView(tester, container);
      await fillAndSignIn(tester, password: 'secret', toggleTrustOn: false);

      final addButton = find.text(currentAppLocalizations.addProfile);
      await Scrollable.ensureVisible(
        tester.element(addButton),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(addButton);
      await tester.pumpAndSettle();

      expect(profilesAction.addCalls, 1);
      expect(container.read(profilesProvider).map((p) => p.id).toList(), [802, 801]);
      expect((await MyPlanDeviceTrustStore.instance.load()).managedProfileIds, [801]);

      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
      await tester.pumpAndSettle();
      await MyPlanDeviceTrustStore.instance.flush();

      expect(profilesAction.deletedIds, [801]);
      expect(container.read(profilesProvider).map((p) => p.id).toList(), [802]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('manual sign-out clears saved trusted session while keeping Horizon profile', (tester) async {
      const horizonProfile = Profile(
        id: 901,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      final repository = _FakeDeviceTrustRepository(
        subscriptionUrl: Uri.parse('https://proxy.example/sub/tok/mihomo.yaml'),
      );
      final profilesAction = _RecordingDeleteProfilesAction();
      final container = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction,
        profiles: [horizonProfile],
      );
      await pumpView(tester, container);
      await fillAndSignIn(tester, password: 'secret', toggleTrustOn: true);

      expect((await MyPlanDeviceTrustStore.instance.load()).savedSession, isNotNull);

      final signOutButton = find.text(MyPlanL10n.current.signOut);
      await Scrollable.ensureVisible(tester.element(signOutButton));
      await tester.pumpAndSettle();
      await tester.tap(signOutButton);
      await tester.pumpAndSettle();
      await MyPlanDeviceTrustStore.instance.flush();

      expect(container.read(myPlanSessionProvider), isNull);
      final afterSignOut = await MyPlanDeviceTrustStore.instance.load();
      expect(afterSignOut.trustedDevice, isTrue);
      expect(afterSignOut.savedSession, isNull);
      expect(profilesAction.deletedIds, isEmpty);
      expect(container.read(profilesProvider).map((p) => p.id).toList(), [901]);
      expect(
        tester
            .widget<Switch>(
              find.byKey(const Key('my_plan_trust_device_switch')),
            )
            .value,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('401 session expired clears saved trusted session and untrusted 401 wipes Horizon profiles', (tester) async {
      // 1) Trusted session receiving 401 clears savedSession but keeps trusted profile.
      await MyPlanDeviceTrustStore.instance.saveTrustedSession(
        MyPlanSession(
          server: Uri.parse('https://proxy.example'),
          username: 'alice',
          userAccessToken: 'expired-tok',
          plan: null,
        ),
      );
      const horizonProfile = Profile(
        id: 951,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      const unrelatedProfile = Profile(
        id: 952,
        type: ProfileType.url,
        label: 'Other',
        url: 'https://other.example/sub.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      final repository401 = _FakeDeviceTrustRepository(
        dashboardError: DioException(
          requestOptions: RequestOptions(path: '/api/v1/user/dashboard'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/v1/user/dashboard'),
            statusCode: 401,
          ),
        ),
      );
      final profilesAction1 = _RecordingDeleteProfilesAction();
      final container1 = buildContainer(
        tester,
        repository: repository401,
        profilesAction: profilesAction1,
        profiles: [horizonProfile, unrelatedProfile],
      );
      await pumpView(tester, container1);
      await MyPlanDeviceTrustStore.instance.flush();

      expect(container1.read(myPlanSessionProvider), isNull);
      expect(find.text(MyPlanL10n.current.sessionExpired), findsOneWidget);
      final trustedAfter401 = await MyPlanDeviceTrustStore.instance.load();
      expect(trustedAfter401.trustedDevice, isTrue);
      expect(trustedAfter401.savedSession, isNull);
      expect(profilesAction1.deletedIds, isEmpty);

      // 2) Untrusted sign-in receiving 401 immediately destroys Horizon profile and preserves unrelated profile.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      SharedPreferences.setMockInitialValues(const {});

      final profilesAction2 = _RecordingDeleteProfilesAction();
      final container2 = buildContainer(
        tester,
        repository: repository401,
        profilesAction: profilesAction2,
        profiles: [horizonProfile, unrelatedProfile],
      );
      await pumpView(tester, container2);
      await fillAndSignIn(tester, password: 'secret', toggleTrustOn: false);
      await MyPlanDeviceTrustStore.instance.flush();

      expect(container2.read(myPlanSessionProvider), isNull);
      expect(find.text(MyPlanL10n.current.sessionExpired), findsOneWidget);
      expect(profilesAction2.deletedIds, [951]);
      expect(container2.read(profilesProvider).map((p) => p.id).toList(), [952]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('2FA sign-in with trust ON persists verified session and auto signs in on remount', (tester) async {
      final repository = _FakeDeviceTrustRepository(
        mfaChallenge: MyPlanMfaChallenge(
          server: Uri.parse('https://proxy.example'),
          username: 'alice',
          challengeToken: 'chal-123',
          methods: const ['totp'],
        ),
      );
      final container1 = buildContainer(tester, repository: repository);
      await pumpView(tester, container1);
      await MyPlanDeviceTrustStore.instance.flush();
      await fillAndSignIn(
        tester,
        password: 'mfa-secret-password',
        toggleTrustOn: true,
      );

      expect(find.byKey(const ValueKey('my_plan_totp_code_input')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('my_plan_totp_code_input')),
        '123456',
      );
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();

      expect(repository.verifyCalls, 1);
      expect(container1.read(myPlanSessionProvider)?.mfaVerified, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();

      final container2 = buildContainer(tester, repository: repository);
      await pumpView(tester, container2);

      expect(repository.loginCalls, 1);
      expect(repository.verifyCalls, 1);
      expect(container2.read(myPlanSessionProvider)?.totpEnabled, isTrue);
      expect(container2.read(myPlanSessionProvider)?.mfaVerified, isTrue);
      expect(
        container2.read(myPlanSessionProvider)?.userAccessToken,
        'tok-mfa-1',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('untrusted manual sign-out immediately destroys Horizon profile while keeping unrelated profiles', (tester) async {
      const horizonProfile = Profile(
        id: 981,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      const unrelatedProfile = Profile(
        id: 982,
        type: ProfileType.url,
        label: 'Personal',
        url: 'https://other.example/sub.yaml',
        autoUpdateDuration: defaultUpdateDuration,
      );
      final repository = _FakeDeviceTrustRepository();
      final profilesAction = _RecordingDeleteProfilesAction();
      final container = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction,
        profiles: [horizonProfile, unrelatedProfile],
      );
      await pumpView(tester, container);
      await fillAndSignIn(tester, password: 'secret', toggleTrustOn: false);

      final signOutButton = find.text(MyPlanL10n.current.signOut);
      await Scrollable.ensureVisible(
        tester.element(signOutButton),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(signOutButton);
      await tester.pumpAndSettle();
      await MyPlanDeviceTrustStore.instance.flush();

      expect(container.read(myPlanSessionProvider), isNull);
      expect(profilesAction.deletedIds, [981]);
      expect(container.read(profilesProvider).map((p) => p.id).toList(), [982]);
      expect(tester.takeException(), isNull);
    });
  });
}
