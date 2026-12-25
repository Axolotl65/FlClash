import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/api.dart';
import 'package:fl_clash/my_plan/forms.dart';
import 'package:fl_clash/my_plan/l10n.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/plan_sections.dart';
import 'package:fl_clash/my_plan/port_state.dart';
import 'package:fl_clash/my_plan/ports.dart';
import 'package:fl_clash/my_plan/profile_api.dart';
import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:fl_clash/my_plan/routing_sheets.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:fl_clash/my_plan/state.dart';
import 'package:fl_clash/my_plan/traffic_breakdown_sheet.dart';
import 'package:fl_clash/my_plan/view.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/navigation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _FakeRepository implements MyPlanRepository {
  _FakeRepository({
    this.plan,
    this.subscriptionUrl,
    this.nodes = const [],
    this.usageUsedBytes = 1024,
    this.usageQuotaBytes,
    this.edgeBillableBytes = 0,
    this.egressBillableBytes = 0,
    this.trafficBreakdownValue,
    this.loginError,
    this.dashboardError,
    this.loginCompleter,
    this.mfaChallenge,
    this.verifyError,
    this.verifyCompleter,
  });

  final MyPlanSummary? plan;
  final Uri? subscriptionUrl;
  final List<MyPlanNodeSummary> nodes;
  final int usageUsedBytes;
  final int? usageQuotaBytes;
  final int edgeBillableBytes;
  final int egressBillableBytes;
  final MyPlanTrafficBreakdown? trafficBreakdownValue;
  final Exception? loginError;
  final Exception? dashboardError;
  final Completer<MyPlanSession>? loginCompleter;
  MyPlanMfaChallenge? mfaChallenge;
  Exception? verifyError;
  Completer<MyPlanSession>? verifyCompleter;
  Uri? loginServer;
  CancelToken? loginCancelToken;
  Uri? verifyServer;
  String? verifiedChallengeToken;
  String? verifiedCode;
  CancelToken? verifyCancelToken;
  var verifyCalls = 0;
  CancelToken? dashboardCancelToken;
  var dashboardCalls = 0;
  var trafficBreakdownCalls = 0;
  var preference = const MyPlanWorkspacePreference(
    mappedUserId: 'mu_1',
    workspaceMode: 'basic',
    localRouterDnsMode: 'default',
  );
  var chain = const MyPlanClientChain(enabled: false);
  var smartRoutingValue = const MyPlanSmartRouting();
  var routingTreeValue = const MyPlanRoutingTree();
  var externalNodesValue = <MyPlanExternalNode>[];
  var privacyAuditValue = const MyPlanPrivacyAuditReport();
  final savedWorkspaceModes = <String>[];
  final savedDnsModes = <String>[];
  final savedSmartRoutings = <MyPlanSmartRouting>[];
  final savedRoutingTrees = <MyPlanRoutingTree>[];
  var runPrivacyAuditCalls = 0;

  @override
  Future<MyPlanSession> login({
    required Uri server,
    required String username,
    required String password,
    CancelToken? cancelToken,
  }) async {
    loginServer = server;
    loginCancelToken = cancelToken;
    if (loginError case final error?) throw error;
    if (loginCompleter != null) return loginCompleter!.future;
    if (mfaChallenge case final challenge?) {
      throw MyPlanMfaRequiredException(challenge);
    }
    return MyPlanSession(
      server: server,
      username: username,
      userAccessToken: 'memory-token',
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
    verifyServer = server;
    verifiedChallengeToken = challengeToken;
    verifiedCode = code;
    verifyCancelToken = cancelToken;
    if (verifyError case final error?) throw error;
    if (verifyCompleter != null) return verifyCompleter!.future;
    return MyPlanSession(
      server: server,
      username: mfaChallenge?.username ?? 'alice',
      userAccessToken: 'mfa-memory-token',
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
    dashboardCancelToken = cancelToken;
    if (dashboardError case final error?) throw error;
    return MyPlanDashboard(
      usage: MyPlanUsage(
        periodUsedBillableBytes: usageUsedBytes,
        periodQuotaBillableBytes: usageQuotaBytes,
        periodStart: DateTime.utc(2026, 10),
        periodEnd: DateTime.utc(2026, 11),
        resetMode: 'monthly_fixed_day',
        resetDay: null,
        edgeBillableBytes: edgeBillableBytes,
        egressBillableBytes: egressBillableBytes,
      ),
      mihomoSubscriptionUrl: subscriptionUrl,
      nodes: nodes,
    );
  }

  @override
  Future<MyPlanTrafficBreakdown?> fetchUserTrafficBreakdown(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    trafficBreakdownCalls++;
    return trafficBreakdownValue;
  }

  @override
  Future<MyPlanWorkspacePreference> preferences(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => preference;

  @override
  Future<MyPlanWorkspacePreference> saveWorkspaceMode(
    MyPlanSession session,
    String workspaceMode, {
    CancelToken? cancelToken,
  }) async {
    savedWorkspaceModes.add(workspaceMode);
    preference = MyPlanWorkspacePreference(
      mappedUserId: preference.mappedUserId,
      workspaceMode: workspaceMode,
      localRouterDnsMode: preference.localRouterDnsMode,
    );
    return preference;
  }

  @override
  Future<MyPlanWorkspacePreference> saveLocalRouterDnsMode(
    MyPlanSession session,
    String dnsMode, {
    CancelToken? cancelToken,
  }) async {
    savedDnsModes.add(dnsMode);
    preference = MyPlanWorkspacePreference(
      mappedUserId: preference.mappedUserId,
      workspaceMode: preference.workspaceMode,
      localRouterDnsMode: dnsMode,
    );
    return preference;
  }

  @override
  Future<MyPlanClientChain> clientChain(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => chain;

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
  }) async {
    chain = nextChain;
    return chain;
  }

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
  }) async => smartRoutingValue;

  @override
  Future<MyPlanSmartRouting> saveSmartRouting(
    MyPlanSession session,
    MyPlanSmartRouting routing, {
    CancelToken? cancelToken,
  }) async {
    savedSmartRoutings.add(routing);
    smartRoutingValue = routing;
    return smartRoutingValue;
  }

  @override
  Future<MyPlanRoutingTree> routingTree(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => routingTreeValue;

  @override
  Future<MyPlanRoutingTree> saveRoutingTree(
    MyPlanSession session,
    MyPlanRoutingTree tree, {
    CancelToken? cancelToken,
  }) async {
    savedRoutingTrees.add(tree);
    routingTreeValue = tree;
    return routingTreeValue;
  }

  @override
  Future<MyPlanPrivacyAuditReport> runPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    runPrivacyAuditCalls++;
    return privacyAuditValue;
  }

  @override
  Future<MyPlanPrivacyAuditReport> latestPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => privacyAuditValue;

  @override
  Future<List<MyPlanExternalNode>> listExternalNodes(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => List<MyPlanExternalNode>.from(externalNodesValue);

  @override
  Future<MyPlanExternalNode> createExternalNode(
    MyPlanSession session,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  }) async {
    final created = MyPlanExternalNode(
      id: input.id ?? 'ext_${externalNodesValue.length + 1}',
      name: input.name,
      protocol: input.protocol,
      server: input.server,
      port: input.port,
      canActAsEgress: input.canActAsEgress,
      params: input.params,
      hasCredentials: input.credentials != null && !input.credentials!.isEmpty,
    );
    externalNodesValue = [...externalNodesValue, created];
    return created;
  }

  @override
  Future<MyPlanExternalNode> updateExternalNode(
    MyPlanSession session,
    String id,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  }) async {
    final updated = MyPlanExternalNode(
      id: id,
      name: input.name,
      protocol: input.protocol,
      server: input.server,
      port: input.port,
      canActAsEgress: input.canActAsEgress,
      params: input.params,
      hasCredentials: input.replaceCredentials
          ? (input.credentials != null && !input.credentials!.isEmpty)
          : true,
    );
    externalNodesValue = [
      for (final item in externalNodesValue)
        if (item.id == id) updated else item,
    ];
    return updated;
  }

  @override
  Future<void> deleteExternalNode(
    MyPlanSession session,
    String id, {
    CancelToken? cancelToken,
  }) async {
    externalNodesValue = [
      for (final item in externalNodesValue)
        if (item.id != id) item,
    ];
  }
}

class _StubProfileRepository implements MyPlanProfileRepository {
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

class _RecordingProfilesAction extends ProfilesAction {
  _RecordingProfilesAction({this.importCompleter});

  final Completer<void>? importCompleter;
  String? importedUrl;
  String? importedLabel;
  var calls = 0;
  var updateCalls = 0;
  final refreshedProfiles = <Profile>[];
  final updateShowLoading = <bool>[];

  @override
  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    calls++;
    importedUrl = link;
    importedLabel = label;
    if (importCompleter != null) await importCompleter!.future;
  }

  @override
  Future<void> updateProfile(
    Profile profile, {
    bool showLoading = false,
    bool restore = false,
  }) async {
    updateCalls++;
    refreshedProfiles.add(profile);
    updateShowLoading.add(showLoading);
  }
}

void main() {
  ProviderContainer buildContainer(
    WidgetTester tester, {
    required _FakeRepository repository,
    MyPlanProfileRepository? profileRepository,
    _RecordingProfilesAction? profilesAction,
    List<Profile> profiles = const [],
    VpnProps? initialVpnProps,
    Size size = const Size(360, 800),
  }) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [
        myPlanRepositoryProvider.overrideWithValue(repository),
        if (profileRepository != null)
          myPlanProfileRepositoryProvider.overrideWithValue(profileRepository),
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        if (profilesAction != null)
          profilesActionProvider.overrideWith(() => profilesAction),
        if (initialVpnProps != null)
          vpnSettingProvider.overrideWithBuild((_, _) => initialVpnProps),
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
    bool? isDesktopOverride,
    bool? isAndroidOverride,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: locale,
          child: MyPlanView(
            isDesktopOverride: isDesktopOverride,
            isAndroidOverride: isAndroidOverride,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> signIn(WidgetTester tester, String server) async {
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), server);
    await tester.enterText(fields.at(1), 'alice');
    await tester.enterText(fields.at(2), 'secret');
    await tester.tap(find.text(MyPlanL10n.current.signIn));
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await Scrollable.ensureVisible(
      tester.element(finder),
      alignment: 0.5,
    );
    await tester.pumpAndSettle();
    await tester.tap(finder);
  }

  Future<void> selectTab(WidgetTester tester, String label) async {
    await tapVisible(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows an unconfigured plan without inventing quota or link', (
    tester,
  ) async {
    final repository = _FakeRepository();
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');

    expect(
      find.text(MyPlanL10n.current.planNotConfigured),
      findsNWidgets(2),
    );
    expect(find.text(currentAppLocalizations.addProfile), findsNothing);
    expect(find.textContaining('Unlimited'), findsNothing);
    expect(container.read(myPlanSessionProvider)?.plan, isNull);
    expect(repository.loginServer, Uri.parse('https://proxy.example'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('loads assigned plan and adds the server subscription profile', (
    tester,
  ) async {
    final repository = _FakeRepository(
      plan: const MyPlanSummary(
        id: 'basic-300g',
        label: '300G 月套餐',
        periodQuotaBytes: 322122547200,
      ),
      subscriptionUrl: Uri.parse('https://proxy.example/sub/token/mihomo.yaml'),
    );
    final profilesAction = _RecordingProfilesAction();
    final container = buildContainer(
      tester,
      repository: repository,
      profilesAction: profilesAction,
    );
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');

    expect(find.textContaining('basic-300g'), findsOneWidget);
    final addProfile = find.text(currentAppLocalizations.addProfile);
    await tester.ensureVisible(find.text(MyPlanL10n.current.signOut));
    await tester.pumpAndSettle();
    await tapVisible(tester, addProfile);
    await tester.pump();

    expect(
      profilesAction.importedUrl,
      'https://proxy.example/sub/token/mihomo.yaml',
    );
    expect(profilesAction.calls, 1);
    expect(profilesAction.updateCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('refreshes an existing subscription profile in place', (
    tester,
  ) async {
    const subscriptionUrl = 'https://proxy.example/sub/token/mihomo.yaml';
    final existing = Profile.normal(label: 'Horizon', url: subscriptionUrl);
    final repository = _FakeRepository(
      plan: const MyPlanSummary(
        id: 'basic-300g',
        label: '300G 月套餐',
        periodQuotaBytes: 322122547200,
      ),
      subscriptionUrl: Uri.parse(subscriptionUrl),
    );
    final profilesAction = _RecordingProfilesAction();
    final container = buildContainer(
      tester,
      repository: repository,
      profilesAction: profilesAction,
      profiles: [existing],
    );
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');

    await tapVisible(tester, find.text('Sync subscription'));
    await tester.pumpAndSettle();

    expect(profilesAction.calls, 0);
    expect(profilesAction.updateCalls, 1);
    expect(profilesAction.refreshedProfiles, [existing]);
    expect(profilesAction.updateShowLoading, [true]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('expires an unauthorized dashboard session', (tester) async {
    final repository = _FakeRepository(
      dashboardError: DioException(
        requestOptions: RequestOptions(path: '/api/v1/user/dashboard'),
        response: Response(
          requestOptions: RequestOptions(path: '/api/v1/user/dashboard'),
          statusCode: 401,
        ),
      ),
    );
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');

    expect(container.read(myPlanSessionProvider), isNull);
    expect(find.text(MyPlanL10n.current.sessionExpired), findsOneWidget);
    expect(find.text(MyPlanL10n.current.signIn), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('discards and cancels a login after the view is disposed', (
    tester,
  ) async {
    final loginCompleter = Completer<MyPlanSession>();
    final repository = _FakeRepository(loginCompleter: loginCompleter);
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'https://proxy.example');
    await tester.enterText(fields.at(1), 'alice');
    await tester.enterText(fields.at(2), 'secret');
    await tester.tap(find.text(MyPlanL10n.current.signIn));
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    expect(repository.loginCancelToken?.isCancelled, isTrue);
    loginCompleter.complete(
      MyPlanSession(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        userAccessToken: 'late-token',
        plan: null,
      ),
    );
    await tester.pump();

    expect(container.read(myPlanSessionProvider), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not restore a pending login after the session changes', (
    tester,
  ) async {
    final loginCompleter = Completer<MyPlanSession>();
    final repository = _FakeRepository(loginCompleter: loginCompleter);
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'https://proxy.example');
    await tester.enterText(fields.at(1), 'alice');
    await tester.enterText(fields.at(2), 'secret');
    await tester.tap(find.text(MyPlanL10n.current.signIn));
    await tester.pump();

    final replacement = MyPlanSession(
      server: Uri.parse('https://proxy.example'),
      username: 'bob',
      userAccessToken: 'replacement-token',
      plan: null,
    );
    container.read(myPlanSessionProvider.notifier).signIn(replacement);
    await tester.pump();
    container.read(myPlanSessionProvider.notifier).signOut(replacement);
    await tester.pump();
    expect(repository.loginCancelToken?.isCancelled, isTrue);

    loginCompleter.complete(
      MyPlanSession(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        userAccessToken: 'stale-token',
        plan: null,
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(myPlanSessionProvider), isNull);
    expect(find.text(MyPlanL10n.current.signIn), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prevents repeated taps while importing a subscription', (
    tester,
  ) async {
    final repository = _FakeRepository(
      subscriptionUrl: Uri.parse('https://proxy.example/sub/token/mihomo.yaml'),
    );
    final importCompleter = Completer<void>();
    final profilesAction = _RecordingProfilesAction(
      importCompleter: importCompleter,
    );
    final container = buildContainer(
      tester,
      repository: repository,
      profilesAction: profilesAction,
    );
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');
    final addProfile = find.text(currentAppLocalizations.addProfile);

    await tapVisible(tester, addProfile);
    await tester.pump();
    await tester.tap(addProfile);
    expect(profilesAction.calls, 1);

    importCompleter.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('sign-out invalidates the dashboard session', (tester) async {
    final repository = _FakeRepository();
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');
    final session = container.read(myPlanSessionProvider)!;
    final dashboardProvider = myPlanDashboardProvider(session);

    expect(container.exists(dashboardProvider), isTrue);
    await tapVisible(tester, find.text(MyPlanL10n.current.signOut));
    await tester.pumpAndSettle();

    expect(container.read(myPlanSessionProvider), isNull);
    expect(container.exists(dashboardProvider), isFalse);
    expect(repository.dashboardCalls, 1);
    expect(repository.dashboardCancelToken?.isCancelled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clears a failed login password and reports the error', (
    tester,
  ) async {
    final repository = _FakeRepository(
      loginError: DioException(
        requestOptions: RequestOptions(path: '/api/v1/auth/login'),
      ),
    );
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'https://proxy.example');
    await tester.enterText(fields.at(1), 'alice');
    await tester.enterText(fields.at(2), 'secret');
    await tester.tap(find.text(MyPlanL10n.current.signIn));
    await tester.pumpAndSettle();

    expect(find.text(MyPlanL10n.current.loginFailed), findsOneWidget);
    expect(tester.widget<EditableText>(fields.at(2)).controller.text, isEmpty);
    expect(container.read(myPlanSessionProvider), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'marks server row invalid and renders ErrorBanner on invalid server URL, then clears invalid on edit',
    (tester) async {
      final repository = _FakeRepository();
      final container = buildContainer(tester, repository: repository);
      await pumpView(tester, container);
      await signIn(tester, 'http://insecure.example');

      expect(find.byType(ErrorBanner), findsOneWidget);
      expect(
        find.text(MyPlanL10n.current.invalidServerAddress),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FormRow>(
              find.widgetWithText(FormRow, currentAppLocalizations.server),
            )
            .invalid,
        isTrue,
      );

      await tester.enterText(
        find.byType(EditableText).at(0),
        'https://proxy.example',
      );
      await tester.pump();

      expect(
        tester
            .widget<FormRow>(
              find.widgetWithText(FormRow, currentAppLocalizations.server),
            )
            .invalid,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders native NullStatus on non-401 dashboard load failure and supports retry and sign-out',
    (tester) async {
      final repository = _FakeRepository(
        dashboardError: DioException(
          requestOptions: RequestOptions(path: '/api/v1/user/dashboard'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/v1/user/dashboard'),
            statusCode: 503,
          ),
        ),
      );
      final container = buildContainer(tester, repository: repository);
      await pumpView(tester, container);
      await signIn(tester, 'https://proxy.example');

      expect(find.byType(NullStatus), findsOneWidget);
      expect(find.text(MyPlanL10n.current.planLoadFailed), findsOneWidget);
      expect(repository.dashboardCalls, 1);

      await tester.tap(find.text(currentAppLocalizations.retry));
      await tester.pumpAndSettle();
      expect(repository.dashboardCalls, 2);

      await tester.tap(find.text(MyPlanL10n.current.signOut));
      await tester.pumpAndSettle();
      expect(container.read(myPlanSessionProvider), isNull);
      expect(find.text(MyPlanL10n.current.signIn), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'shows matched profile section with runtimeConfig entry and preserves local profiles on sign-out',
    (tester) async {
      const subscriptionUrl = 'https://proxy.example/sub/token/mihomo.yaml';
      final matched = Profile.normal(
        url: subscriptionUrl,
        label: 'JP-PH Chain',
      );
      final local = Profile.normal(
        url: 'https://other.example/sub.yaml',
        label: 'Personal',
      );
      final repository = _FakeRepository(
        subscriptionUrl: Uri.parse(subscriptionUrl),
      );
      final container = buildContainer(
        tester,
        repository: repository,
        profiles: [matched, local],
      );
      await pumpView(tester, container);
      await signIn(tester, 'https://proxy.example');
      await selectTab(tester, '本机');

      await tester.ensureVisible(
        find.text(currentAppLocalizations.runtimeConfig),
      );
      await tester.pumpAndSettle();
      expect(find.text('JP-PH Chain'), findsOneWidget);
      expect(find.text(currentAppLocalizations.runtimeConfig), findsOneWidget);

      await tapVisible(tester, find.text(MyPlanL10n.current.signOut));
      await tester.pumpAndSettle();

      expect(container.read(myPlanSessionProvider), isNull);
      expect(container.read(profilesProvider).map((item) => item.id).toList(), [
        matched.id,
        local.id,
      ]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'toggles strict DNS without altering workspace mode and updates matched profile in place',
    (tester) async {
      const subscriptionUrl = 'https://proxy.example/sub/token/mihomo.yaml';
      final matched = Profile.normal(
        url: subscriptionUrl,
        label: 'JP-PH Chain',
      );
      final repository = _FakeRepository(
        subscriptionUrl: Uri.parse(subscriptionUrl),
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'node_jp',
            name: 'JP Edge',
            role: 'edge',
            healthSummary: 'good',
          ),
        ],
      );
      final profilesAction = _RecordingProfilesAction();
      final container = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction,
        profiles: [matched],
      );
      await pumpView(tester, container);
      await signIn(tester, 'https://proxy.example');
      await selectTab(tester, '本机');

      await tapVisible(tester, find.text(MyPlanL10n.current.strictDns));
      await tester.pumpAndSettle();

      expect(repository.savedWorkspaceModes, isEmpty);
      expect(repository.savedDnsModes, ['strict']);
      expect(profilesAction.updateCalls, 1);
      expect(profilesAction.calls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'toggles exclusive ports, edits mixedPort via 规则端口, and blocks port conflicting with core mixed port',
    (tester) async {
      final repository = _FakeRepository();
      final container = buildContainer(tester, repository: repository);
      await pumpView(
        tester,
        container,
        locale: const Locale('zh'),
        isDesktopOverride: true,
        isAndroidOverride: false,
      );
      await signIn(tester, 'https://proxy.example');
      await selectTab(tester, '本机');

      expect(find.byKey(const Key('exclusive_port_row_mixed')), findsOneWidget);
      expect(find.byKey(const Key('exclusive_port_row_rule')), findsNothing);
      expect(find.byKey(const Key('exclusive_port_switch_rule')), findsNothing);
      expect(
        find.byKey(const Key('exclusive_ports_exceptions_toggle')),
        findsNothing,
      );
      expect(find.text('规则端口'), findsOneWidget);
      expect(find.text('127.0.0.1:7890'), findsOneWidget);

      await tapVisible(
        tester,
        find.byKey(const Key('exclusive_port_row_mixed')),
      );
      await tester.pumpAndSettle();
      final mixedField = find.descendant(
        of: find.byType(InputDialog),
        matching: find.byType(EditableText),
      );
      await tester.enterText(mixedField.first, '7891');
      final mixedDialogCtx = tester.element(find.byType(InputDialog));
      await tester.tap(find.text(UiLocalizations.of(mixedDialogCtx).submit));
      await tester.pumpAndSettle();
      expect(container.read(patchClashConfigProvider).mixedPort, 7891);
      expect(find.text('127.0.0.1:7891'), findsOneWidget);

      await tapVisible(
        tester,
        find.byKey(const Key('exclusive_port_switch_direct')),
      );
      await tester.pumpAndSettle();
      expect(container.read(myPlanPortSettingsProvider).directEnabled, isTrue);

      container
          .read(myPlanPortSettingsProvider.notifier)
          .update((state) => state.copyWith(globalPort: 7891));
      await tester.pumpAndSettle();
      await tapVisible(
        tester,
        find.byKey(const Key('exclusive_port_switch_global')),
      );
      await tester.pumpAndSettle();

      expect(container.read(myPlanPortSettingsProvider).globalEnabled, isFalse);
      expect(
        find.text(currentAppLocalizations.portConflictTip),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('edits exclusive port numbers via native InputDialog on row tap', (
    tester,
  ) async {
    final repository = _FakeRepository();
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');
    await selectTab(tester, '本机');

    await tapVisible(
      tester,
      find.byKey(const Key('exclusive_port_row_global')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(InputDialog), findsOneWidget);
    final field = find.descendant(
      of: find.byType(InputDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field.first, '18891');
    final dialogContext = tester.element(find.byType(InputDialog));
    await tester.tap(find.text(UiLocalizations.of(dialogContext).submit));
    await tester.pumpAndSettle();

    expect(
      container.read(myPlanPortSettingsProvider),
      const MyPlanPortSettings(globalPort: 18891),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'shows Tier-1 global smart routing scope notice, saves remote rules, and syncs matched profile',
    (tester) async {
      const subscriptionUrl = 'https://proxy.example/sub/token/mihomo.yaml';
      final matched = Profile.normal(
        url: subscriptionUrl,
        label: 'Cloud Sub',
      );
      final repository = _FakeRepository(
        subscriptionUrl: Uri.parse(subscriptionUrl),
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'node_jp',
            name: 'JP Edge',
            role: 'edge',
            healthSummary: 'good',
          ),
        ],
      );
      final profilesAction = _RecordingProfilesAction();
      final container = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction,
        profiles: [matched],
      );
      await pumpView(
        tester,
        container,
        locale: const Locale('zh'),
        isDesktopOverride: true,
        isAndroidOverride: false,
      );
      await signIn(tester, 'https://proxy.example');
      await selectTab(tester, '本机');

      expect(find.text('名单与本机分流'), findsOneWidget);
      await tapVisible(tester, find.text('全局智能分流'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('全局生效：此处的免代理、强制代理、隐私隔离与 AI 默认路由会同步到云端面板'),
        findsOneWidget,
      );
      final entryField = find.byKey(
        const ValueKey('my_plan_global_direct_entries'),
      );
      await tester.enterText(entryField, 'git.example.com\ndev.example.com:2222');
      final proxyEntryField = find.byKey(
        const ValueKey('my_plan_global_proxy_entries'),
      );
      await tester.scrollUntilVisible(
        proxyEntryField,
        120,
        scrollable: find
            .descendant(
              of: find.byType(FormPage),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.enterText(proxyEntryField, 'forced.example.com');
      await tester.tap(find.byTooltip('保存'));
      await tester.pumpAndSettle();

      expect(repository.savedSmartRoutings, hasLength(1));
      expect(repository.savedSmartRoutings.single.directEntries, [
        'git.example.com',
        'dev.example.com:2222',
      ]);
      expect(repository.savedSmartRoutings.single.proxyEntries, [
        'forced.example.com',
      ]);
      expect(profilesAction.updateCalls, 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'configures desktop SSH process direct and omits redundant local override and exception rows',
    (tester) async {
      final repository = _FakeRepository();
      final container = buildContainer(tester, repository: repository);
      await pumpView(
        tester,
        container,
        locale: const Locale('zh'),
        isDesktopOverride: true,
        isAndroidOverride: false,
      );
      await signIn(tester, 'https://proxy.example');
      await selectTab(tester, '本机');

      expect(find.text('名单与本机分流'), findsOneWidget);
      expect(find.text('本机覆盖与 AI 规则'), findsNothing);
      expect(find.text('端口例外规则'), findsNothing);
      expect(find.text('强制规则'), findsNothing);
      expect(
        find.text('强制全局与强制直连无视一切配置，其中强制全局始终走默认代理配置。'),
        findsOneWidget,
      );

      await tapVisible(tester, find.text('终端 SSH 进程免代理'));
      await tester.pumpAndSettle();
      expect(
        container.read(myPlanPortSettingsProvider).localRouting.sshProcessDirect,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'detects Android default VPN access control conflict, disables it in one tap, and configures forced global/direct apps',
    (tester) async {
      final repository = _FakeRepository();
      final container = buildContainer(
        tester,
        repository: repository,
        initialVpnProps: const VpnProps(
          accessControlProps: AccessControlProps(enable: true),
        ),
      );
      await pumpView(
        tester,
        container,
        locale: const Locale('zh'),
        isDesktopOverride: false,
        isAndroidOverride: true,
      );
      await signIn(tester, 'https://proxy.example');

      expect(find.text('17891 / 17892 / 17893'), findsNothing);
      expect(
        find.text(
          '当前应用分流设置与系统默认 VPN 访问控制发生冲突，请先关闭默认 VPN 访问控制后再使用三档应用分流',
        ),
        findsOneWidget,
      );
      expect(find.byType(ErrorBanner), findsWidgets);

      await tapVisible(tester, find.text('一键关闭默认 VPN 访问控制'));
      await tester.pumpAndSettle();

      expect(
        container.read(vpnSettingProvider).accessControlProps.enable,
        isFalse,
      );
      expect(
        find.text(
          '当前应用分流设置与系统默认 VPN 访问控制发生冲突，请先关闭默认 VPN 访问控制后再使用三档应用分流',
        ),
        findsNothing,
      );

      await selectTab(tester, '本机');
      expect(
        find.byKey(const Key('my_plan_android_global_override_entry')),
        findsNothing,
      );
      expect(find.text('应用三档分流'), findsNothing);
      expect(find.text('本机覆盖与 AI 规则'), findsNothing);
      expect(find.text('终端 SSH 进程免代理'), findsNothing);
      expect(find.byKey(const Key('exclusive_port_row_mixed')), findsNothing);
      expect(find.text('专属分流应用'), findsOneWidget);
      expect(
        find.text('强制全局应用与强制直连应用无视一切配置，其中强制全局始终走默认代理配置。'),
        findsOneWidget,
      );

      // Configure 强制全局应用
      await tapVisible(
        tester,
        find.byKey(const Key('android_forced_global_apps_entry')),
      );
      await tester.pumpAndSettle();
      expect(find.text('强制全局应用'), findsWidgets);

      final globalPkgRow = find.widgetWithText(FormRow, '应用包名');
      await tester.enterText(
        find.descendant(
          of: globalPkgRow,
          matching: find.byType(EditableText),
        ),
        'org.telegram.messenger',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        container
            .read(myPlanPortSettingsProvider)
            .localRouting
            .appModeOf('org.telegram.messenger'),
        'global',
      );

      Navigator.of(
        tester.element(find.byType(MyPlanAppRoutingSheet)),
      ).pop();
      await tester.pumpAndSettle();
      expect(find.text('1 个应用'), findsOneWidget);

      // Configure 强制直连应用 and verify ListItem.toggle switches back to 'rule'
      await tapVisible(
        tester,
        find.byKey(const Key('android_forced_direct_apps_entry')),
      );
      await tester.pumpAndSettle();
      expect(find.text('强制直连应用'), findsWidgets);

      final directPkgRow = find.widgetWithText(FormRow, '应用包名');
      await tester.enterText(
        find.descendant(
          of: directPkgRow,
          matching: find.byType(EditableText),
        ),
        'com.termux',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(
        container
            .read(myPlanPortSettingsProvider)
            .localRouting
            .appModeOf('com.termux'),
        'direct',
      );

      final termuxRow = find.byKey(const ValueKey('my_plan_app_com.termux'));
      expect(termuxRow, findsOneWidget);
      await tester.tap(termuxRow);
      await tester.pumpAndSettle();
      expect(
        container
            .read(myPlanPortSettingsProvider)
            .localRouting
            .appModeOf('com.termux'),
        'rule',
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'transitions to 2FA step, distinguishes 401/429 errors, submits on done action, and completes login',
    (tester) async {
      final challenge = MyPlanMfaChallenge(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        challengeToken: 'mfa-challenge-token-xyz',
        methods: const ['totp', 'recovery_code'],
      );
      final repository = _FakeRepository(
        mfaChallenge: challenge,
        plan: const MyPlanSummary(
          id: 'pro-1t',
          label: '1T 套餐',
          periodQuotaBytes: 1099511627776,
        ),
      );
      final container = buildContainer(tester, repository: repository);
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      expect(find.text('二次验证'), findsOneWidget);
      expect(find.text('alice'), findsOneWidget);
      expect(find.textContaining('6 位动态口令'), findsOneWidget);
      expect(find.textContaining('XXXX-XXXX'), findsOneWidget);
      expect(find.textContaining('secret'), findsNothing);
      expect(find.textContaining('mfa-challenge-token-xyz'), findsNothing);
      expect(find.text('验证并登录'), findsOneWidget);
      expect(find.text('返回账号密码登录'), findsOneWidget);

      // 空验证码提交被本地拦截
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();
      expect(find.text('请输入验证码或恢复码'), findsOneWidget);
      expect(repository.verifyCalls, 0);

      // 400 invalid_totp_code (格式有误如 5 位数字)
      final codeInput = find.byKey(const ValueKey('my_plan_totp_code_input'));
      repository.verifyError = DioException(
        requestOptions: RequestOptions(path: '/api/v1/auth/login/2fa'),
        type: DioExceptionType.badResponse,
        response: Response<Object?>(
          requestOptions: RequestOptions(path: '/api/v1/auth/login/2fa'),
          statusCode: 400,
          data: const {'error': 'invalid_totp_code'},
        ),
      );
      await tester.enterText(codeInput, '12345');
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();

      expect(find.text('验证码或恢复码错误，请核对后重试'), findsOneWidget);
      expect(
        tester
            .widget<FormRow>(find.widgetWithText(FormRow, '验证码'))
            .invalid,
        isTrue,
      );

      // 401 totp_auth_failed
      repository.verifyError = const MyPlanAuthException(
        kind: MyPlanAuthFailureKind.invalidTotpCode,
        errorCode: 'totp_auth_failed',
        statusCode: 401,
      );
      await tester.enterText(codeInput, '000000');
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();

      expect(find.text('验证码或恢复码错误，请核对后重试'), findsOneWidget);
      expect(
        tester
            .widget<FormRow>(find.widgetWithText(FormRow, '验证码'))
            .invalid,
        isTrue,
      );
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: codeInput,
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        isEmpty,
      );

      // 401 unauthorized (挑战过期)
      repository.verifyError = const MyPlanAuthException(
        kind: MyPlanAuthFailureKind.invalidTotpCode,
        errorCode: 'unauthorized',
        statusCode: 401,
      );
      await tester.enterText(codeInput, '111111');
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();
      expect(find.text('二次验证会话已过期，请返回账号密码重新登录'), findsOneWidget);

      // 429 totp_rate_limited
      repository.verifyError = const MyPlanAuthException(
        kind: MyPlanAuthFailureKind.rateLimited,
        errorCode: 'totp_rate_limited',
        statusCode: 429,
      );
      await tester.enterText(codeInput, '222222');
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();
      expect(find.text('尝试次数过多，请 5 分钟后再试'), findsOneWidget);

      // 恢复码通过 TextInputAction.done 回车提交成功
      repository.verifyError = null;
      await tester.enterText(codeInput, 'ABCD-EFGH');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(repository.verifyServer, Uri.parse('https://proxy.example'));
      expect(repository.verifiedChallengeToken, 'mfa-challenge-token-xyz');
      expect(repository.verifiedCode, 'ABCD-EFGH');
      expect(container.read(myPlanSessionProvider)?.mfaVerified, isTrue);
      expect(find.textContaining('pro-1t'), findsOneWidget);

      // 登出后回到账号密码登录页，不残留 2FA 挑战状态
      await tapVisible(tester, find.text('退出'));
      await tester.pumpAndSettle();
      expect(container.read(myPlanSessionProvider), isNull);
      expect(find.text('二次验证'), findsNothing);
      expect(find.text('登录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'prevents duplicate 2FA submissions, cancels stale verification on back navigation, and clears code',
    (tester) async {
      final challenge = MyPlanMfaChallenge(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        challengeToken: 'mfa-tok-stale',
        methods: const ['totp'],
      );
      final verifyCompleter = Completer<MyPlanSession>();
      final repository = _FakeRepository(
        mfaChallenge: challenge,
        verifyCompleter: verifyCompleter,
      );
      final container = buildContainer(tester, repository: repository);
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      // 只有 totp 方法时提示动态口令
      expect(find.textContaining('6 位动态口令'), findsOneWidget);

      final codeInput = find.byKey(const ValueKey('my_plan_totp_code_input'));
      await tester.enterText(codeInput, '654321');
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pump();

      // 请求进行中再次触发提交不会重复调用接口
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(repository.verifyCalls, 1);

      // 点击返回账号密码登录：取消请求并切回第一页
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_back_btn')));
      await tester.pumpAndSettle();

      expect(repository.verifyCancelToken?.isCancelled, isTrue);
      expect(find.text('二次验证'), findsNothing);
      expect(find.text('登录'), findsOneWidget);

      // 延迟完成的旧 2FA 响应不得恢复登录状态
      verifyCompleter.complete(
        MyPlanSession(
          server: Uri.parse('https://proxy.example'),
          username: 'alice',
          userAccessToken: 'late-2fa-jwt',
          plan: null,
        ),
      );
      await tester.pumpAndSettle();
      expect(container.read(myPlanSessionProvider), isNull);

      // 重新进入 2FA 时输入框必须为空
      repository.verifyCompleter = null;
      await tester.enterText(find.byType(EditableText).at(2), 'secret');
      await tester.tap(find.text('登录'));
      await tester.pumpAndSettle();
      expect(find.text('二次验证'), findsOneWidget);
      expect(
        tester
            .widget<EditableText>(
              find.descendant(
                of: find.byKey(const ValueKey('my_plan_totp_code_input')),
                matching: find.byType(EditableText),
              ),
            )
            .controller
            .text,
        isEmpty,
      );

      // 验证销毁时安全清理而不抛出异常
      await tester.enterText(
        find.byKey(const ValueKey('my_plan_totp_code_input')),
        '123',
      );
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders English 2FA copy, clears invalid highlight on edit, and handles network/server errors',
    (tester) async {
      final repository = _FakeRepository(
        mfaChallenge: MyPlanMfaChallenge(
          server: Uri.parse('https://proxy.example'),
          username: 'alice',
          challengeToken: 'mfa-en-tok',
          methods: const ['totp', 'recovery_code'],
        ),
        verifyError: const MyPlanAuthException(
          kind: MyPlanAuthFailureKind.networkOrServer,
          statusCode: 503,
        ),
      );
      final container = buildContainer(tester, repository: repository);
      await pumpView(tester, container, locale: const Locale('en'));
      await signIn(tester, 'https://proxy.example');

      expect(find.text('Two-Factor Authentication'), findsOneWidget);
      expect(find.text('Verify and Sign In'), findsOneWidget);
      expect(find.text('Back to Password Sign In'), findsOneWidget);

      final codeInput = find.byKey(const ValueKey('my_plan_totp_code_input'));
      await tester.enterText(codeInput, '123456');
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();

      expect(
        find.text('Network or server error. Please try again later.'),
        findsOneWidget,
      );

      // 401 后标记 invalid，重新输入字符即清除 invalid
      repository.verifyError = const MyPlanAuthException(
        kind: MyPlanAuthFailureKind.invalidTotpCode,
        errorCode: 'totp_auth_failed',
        statusCode: 401,
      );
      await tester.enterText(codeInput, '000000');
      await tester.tap(find.byKey(const ValueKey('my_plan_mfa_verify_btn')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FormRow>(
              find.widgetWithText(FormRow, 'Verification Code'),
            )
            .invalid,
        isTrue,
      );

      await tester.enterText(codeInput, '1');
      await tester.pump();
      expect(
        tester
            .widget<FormRow>(
              find.widgetWithText(FormRow, 'Verification Code'),
            )
            .invalid,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders mind-map by default without inline mode switcher and unlocks advanced mode from Settings AlertDialog',
    (tester) async {
      final repository = _FakeRepository(
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            healthSummary: 'good',
          ),
        ],
      );
      final container = buildContainer(
        tester,
        repository: repository,
        profileRepository: _StubProfileRepository(),
      );
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      expect(find.text('工作台模式'), findsNothing);
      expect(find.byKey(const ValueKey('my_plan_enter_advanced_btn')), findsNothing);
      expect(find.text('分流概览'), findsOneWidget);
      expect(find.byKey(const Key('routing_add_outbound_button')), findsOneWidget);
      expect(find.byKey(const Key('narrow_basic_scene_AdBlock')), findsOneWidget);
      expect(find.byKey(const Key('narrow_basic_scene_YouTube')), findsOneWidget);
      expect(find.byKey(const Key('narrow_basic_scene_Media')), findsOneWidget);
      expect(find.byKey(const Key('narrow_admin_managed_summary')), findsOneWidget);
      expect(find.byKey(const Key('narrow_scene_AI-OpenAI')), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('规则'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('隐私'),
        ),
        findsNothing,
      );
      expect(find.text('本机规则方案'), findsNothing);

      await Scrollable.ensureVisible(
        tester.element(
          find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
        ),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      expect(find.text('普通模式'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('开启进阶模式'), findsOneWidget);
      expect(
        find.text(
          '开启后将显示多 Profile 工作台、桌面进程规则与链式多跳详情。',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('确认开启'));
      await tester.pumpAndSettle();

      expect(repository.savedWorkspaceModes, ['advanced']);
      expect(find.text('进阶模式'), findsOneWidget);
      expect(find.byKey(const Key('narrow_folder_ai_overseas')), findsOneWidget);
      expect(find.byKey(const Key('narrow_scene_AI-OpenAI')), findsNothing);
      await tapVisible(tester, find.byKey(const Key('narrow_folder_ai_overseas')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('narrow_scene_AI-OpenAI')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('规则'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('隐私'),
        ),
        findsOneWidget,
      );

      await selectTab(tester, '规则');
      expect(find.text('云端自定义规则集'), findsOneWidget);
      expect(find.text('本机规则方案'), findsOneWidget);

      await Scrollable.ensureVisible(
        tester.element(
          find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
        ),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
      );
      await tester.pumpAndSettle();
      expect(find.text('关闭进阶模式'), findsOneWidget);
      await tester.tap(find.text('确认'));
      await tester.pumpAndSettle();

      expect(repository.savedWorkspaceModes, ['advanced', 'basic']);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('规则'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('隐私'),
        ),
        findsNothing,
      );
      expect(find.text('本机规则方案'), findsNothing);
      expect(find.text('普通模式'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'renders desktop summary header, segmented tabs, and visual mind-map canvas without overflow at wide viewport',
    (tester) async {
      final repository = _FakeRepository(
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            countryEmoji: '🇯🇵',
            healthSummary: 'good',
          ),
          MyPlanNodeSummary(
            nodeId: 'egress_ph',
            name: 'PH Egress',
            role: 'egress',
            countryEmoji: '🇵🇭',
            healthSummary: 'good',
          ),
        ],
      );
      repository.routingTreeValue = const MyPlanRoutingTree(
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            supportsWarp: true,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'egress_ph',
            name: 'PH Egress',
            role: 'egress',
            canActAsEgress: true,
          ),
        ],
      );
      final container = buildContainer(
        tester,
        repository: repository,
        profileRepository: _StubProfileRepository(),
        size: const Size(1200, 900),
      );
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      expect(find.byType(MyPlanSummaryHeader), findsOneWidget);
      expect(find.byType(MyPlanSegmentedTabBar), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('概览'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('规则'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('隐私'),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('本机'),
        ),
        findsOneWidget,
      );

      // Normal mode wide desktop renders 2-column visual overview canvas.
      expect(find.byKey(const Key('routing_mindmap_canvas')), findsOneWidget);
      expect(find.byKey(const Key('narrow_no_outbounds')), findsNothing);
      expect(find.byKey(const Key('canvas_terminal_direct')), findsOneWidget);
      expect(find.byKey(const Key('canvas_terminal_reject')), findsOneWidget);
      expect(find.byKey(const Key('canvas_target_direct')), findsNothing);

      // Unlock Advanced mode -> 3-column canvas & 4 segmented tabs appear.
      await tester.tap(
        find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认开启'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('routing_mindmap_canvas')), findsOneWidget);
      expect(find.byKey(const Key('canvas_folder_ai_overseas')), findsOneWidget);
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsNothing);
      await tapVisible(tester, find.byKey(const Key('routing_expand_all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsOneWidget);
      expect(find.text('使用入口节点出口'), findsOneWidget);
      expect(find.text('Cloudflare WARP'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('规则'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
          matching: find.text('隐私'),
        ),
        findsOneWidget,
      );

      // Switch across all 4 segmented tabs cleanly without overflow.
      await selectTab(tester, '规则');
      expect(find.text('云端自定义规则集'), findsOneWidget);
      expect(find.text('本机规则方案'), findsOneWidget);

      await selectTab(tester, '隐私');
      expect(find.text('隐私泄漏检测'), findsOneWidget);
      expect(find.text('隐私与解析策略'), findsOneWidget);

      await selectTab(tester, '本机');
      expect(find.text('连接策略'), findsOneWidget);
      expect(find.text('名单与本机分流'), findsOneWidget);

      await selectTab(tester, '概览');
      expect(find.byKey(const Key('routing_mindmap_canvas')), findsOneWidget);
      // Expanded folder state persists immediately across tab switches without flicker.
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'surfaces HTTP status and sanitized server error code on failed login without leaking secrets',
    (tester) async {
      final repository = _FakeRepository(
        loginError: DioException.badResponse(
          statusCode: 404,
          requestOptions: RequestOptions(path: '/api/v1/auth/login'),
          response: Response(
            requestOptions: RequestOptions(path: '/api/v1/auth/login'),
            statusCode: 404,
            data: const {
              'error': 'account_not_found',
              'message': 'account 不存在',
            },
          ),
        ),
      );
      final container = buildContainer(tester, repository: repository);
      await pumpView(tester, container);
      final fields = find.byType(EditableText);
      await tester.enterText(fields.at(0), 'https://proxy.example');
      await tester.enterText(fields.at(1), 'admin');
      await tester.enterText(fields.at(2), 'super-secret-password');
      await tester.tap(find.text(MyPlanL10n.current.signIn));
      await tester.pumpAndSettle();

      expect(
        find.text(
          '${MyPlanL10n.current.loginFailed} (HTTP 404 (account_not_found): account 不存在)',
        ),
        findsOneWidget,
      );
      expect(tester.widget<EditableText>(fields.at(2)).controller.text, isEmpty);
      expect(container.read(myPlanSessionProvider), isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('surfaces FormatException reason on malformed login response', (
    tester,
  ) async {
    final repository = _FakeRepository(
      loginError: const FormatException('Missing traffic_plan'),
    );
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container);
    await signIn(tester, 'https://proxy.example');

    expect(
      find.text(
        '${MyPlanL10n.current.loginFailed} (响应解析失败: Missing traffic_plan)',
      ),
      findsOneWidget,
    );
    expect(container.read(myPlanSessionProvider), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'places Horizon item immediately below dashboard in navigation and uses Horizon title in zh and en',
    (tester) async {
      final items = Navigation().getItems(hasProxies: true);
      expect(items[0].label, PageLabel.dashboard);
      expect(items[1].label, PageLabel.myPlan);

      for (final locale in [const Locale('zh', 'CN'), const Locale('en')]) {
        final repository = _FakeRepository();
        final container = buildContainer(tester, repository: repository);
        await pumpView(tester, container, locale: locale);

        expect(PageLabel.myPlan.label, 'Horizon');
        expect(MyPlanL10n.current.myPlan, 'Horizon');
        expect(find.text('Horizon'), findsOneWidget);
        expect(find.text('我的套餐'), findsNothing);
        expect(find.text('My plan'), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets('shows entry and egress billable traffic on one line', (
    tester,
  ) async {
    final repository = _FakeRepository(
      usageUsedBytes: 3072,
      edgeBillableBytes: 2048,
      egressBillableBytes: 1024,
    );
    final container = buildContainer(tester, repository: repository);
    await pumpView(tester, container, locale: const Locale('zh'));
    await signIn(tester, 'https://proxy.example');

    final breakdown = tester.widget<Text>(
      find.text('入口段 ${2048.traffic.show} / 落地段 ${1024.traffic.show}'),
    );
    expect(breakdown.maxLines, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'always renders traffic progress bar without quota and defaults subscription profile label to Horizon',
    (tester) async {
      final profilesAction = _RecordingProfilesAction();
      final repository = _FakeRepository(
        plan: null,
        edgeBillableBytes: 1024,
        subscriptionUrl: Uri.parse('https://proxy.example/sub/token/mihomo.yaml'),
      );
      final container = buildContainer(
        tester,
        repository: repository,
        profilesAction: profilesAction,
      );
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      expect(
        find.byKey(const ValueKey('my_plan_traffic_progress_bar')),
        findsOneWidget,
      );
      final indicator = tester.widget<LinearProgressIndicator>(
        find.byKey(const ValueKey('my_plan_traffic_progress_bar')),
      );
      expect(indicator.value, 0.0);
      expect(find.text('Unlimited'), findsNothing);
      expect(find.text('未限额'), findsOneWidget);
      expect(find.textContaining('落地段'), findsNothing);

      await tapVisible(tester, find.text(currentAppLocalizations.addProfile));
      await tester.pumpAndSettle();

      expect(profilesAction.calls, 1);
      expect(profilesAction.importedLabel, 'Horizon');
      expect(profilesAction.updateCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'shows Android-specific advanced mode dialog text and opens MyPlanNodesSheet with telemetry',
    (tester) async {
      final repository = _FakeRepository(
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            countryEmoji: '🇯🇵',
            healthSummary: 'good',
            statusText: '在线',
            recentPingMs: 42.0,
            trafficPercent: 24.0,
          ),
        ],
      );
      final container = buildContainer(tester, repository: repository);
      await pumpView(
        tester,
        container,
        locale: const Locale('zh'),
        isDesktopOverride: false,
        isAndroidOverride: true,
      );
      await signIn(tester, 'https://proxy.example');

      await tapVisible(
        tester,
        find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('开启后将显示多 Profile 工作台、应用直连/全局分流与链式多跳详情。'),
        findsOneWidget,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tapVisible(
        tester,
        find.text(MyPlanL10n.current.nodeStatusSummary(1, 1)),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(MyPlanNodesSheet),
          matching: find.text('延迟 42 ms / 流量 24%'),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Rules tab manages cloud custom_rule_groups and syncs matched Horizon profile on save',
    (tester) async {
      final matchedProfile = Profile(
        id: 101,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://proxy.example/sub/tok/mihomo.yaml',
        autoUpdateDuration: const Duration(days: 1),
        lastUpdateDate: DateTime(2026, 12, 1),
      );
      final profilesAction = _RecordingProfilesAction();
      final repository = _FakeRepository(
        subscriptionUrl: Uri.parse('https://proxy.example/sub/tok/mihomo.yaml'),
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            healthSummary: 'good',
          ),
        ],
      );
      repository.preference = const MyPlanWorkspacePreference(
        mappedUserId: 'mu_1',
        workspaceMode: 'advanced',
        localRouterDnsMode: 'default',
      );
      repository.routingTreeValue = const MyPlanRoutingTree(
        defaultOutboundId: 'ob-jp',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-jp',
            name: 'JP 主线',
            entryId: 'edge_jp',
          ),
        ],
      );

      final container = buildContainer(
        tester,
        repository: repository,
        profileRepository: _StubProfileRepository(),
        profilesAction: profilesAction,
        profiles: [matchedProfile],
        size: const Size(1000, 860),
      );
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      await selectTab(tester, '规则');
      expect(find.text('云端自定义规则集'), findsOneWidget);
      expect(find.text('本机规则方案'), findsOneWidget);

      await tapVisible(tester, find.byKey(const Key('cloud_rule_add_button')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('cloud_rule_sheet_name_input')),
        'Cloud Dev MRS',
      );
      await tester.enterText(
        find.byKey(const Key('cloud_rule_sheet_url_input')),
        'https://rules.example.com/dev.mrs',
      );
      await tapVisible(tester, find.byKey(const Key('cloud_rule_sheet_action_custom')));
      await tester.pumpAndSettle();
      final saveTooltip = find.byTooltip('保存');
      await tester.tap(
        saveTooltip.evaluate().isNotEmpty ? saveTooltip : find.text('保存'),
      );
      await tester.pumpAndSettle();

      expect(repository.savedRoutingTrees, hasLength(1));
      final savedGroup = repository.savedRoutingTrees.last.customRuleGroups.single;
      expect(savedGroup.name, 'Cloud Dev MRS');
      expect(savedGroup.format, 'mrs');
      expect(savedGroup.action, 'custom');
      expect(savedGroup.outboundId, 'ob-jp');
      expect(profilesAction.updateCalls, 1);

      // Delete the added cloud rule group and verify profile re-syncs cleanly.
      await tapVisible(tester, find.byKey(Key('cloud_rule_delete_${savedGroup.id}')));
      await tester.pumpAndSettle();
      expect(repository.savedRoutingTrees, hasLength(2));
      expect(repository.savedRoutingTrees.last.customRuleGroups, isEmpty);
      expect(profilesAction.updateCalls, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'tapping summary traffic bar opens MyPlanTrafficBreakdownSheet with segments and expands protocol details',
    (tester) async {
      final breakdown = MyPlanTrafficBreakdown(
        periodStart: DateTime.utc(2026, 12, 1),
        periodEnd: DateTime.utc(2027, 1, 1),
        quotaBytes: 214748364800,
        usedBytes: 73400320000,
        remainingBytes: 141348044800,
        usedPercent: 34.2,
        segments: const [
          MyPlanTrafficBreakdownSegment(
            key: 'node:node_jp',
            nodeId: 'node_jp',
            label: 'JP-Tokyo-01',
            kind: 'node',
            bytes: 45200000000,
            percent: 21.0,
            uplinkBytes: 5200000000,
            downlinkBytes: 40000000000,
            protocols: [
              MyPlanTrafficBreakdownProtocol(
                protocol: 'xhttp',
                bytes: 41000000000,
              ),
            ],
          ),
          MyPlanTrafficBreakdownSegment(
            key: 'node:node_sg',
            nodeId: 'node_sg',
            label: 'SG-01',
            kind: 'node',
            bytes: 28200320000,
            percent: 13.2,
            uplinkBytes: 3200320000,
            downlinkBytes: 25000000000,
            protocols: [
              MyPlanTrafficBreakdownProtocol(
                protocol: 'mieru',
                bytes: 28200320000,
              ),
            ],
          ),
        ],
      );

      final repository = _FakeRepository(
        plan: const MyPlanSummary(
          id: 'pro-200g',
          label: 'Pro 200G',
          periodQuotaBytes: 214748364800,
        ),
        usageUsedBytes: 73400320000,
        usageQuotaBytes: 214748364800,
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'node_jp',
            name: 'JP-Tokyo-01',
            role: 'edge',
            healthSummary: 'good',
            trafficPercent: 92.0,
            quotaProtectionState: 'throttled',
          ),
        ],
        trafficBreakdownValue: breakdown,
      );

      final container = buildContainer(
        tester,
        repository: repository,
        size: const Size(360, 800),
      );
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      expect(find.text('详情'), findsOneWidget);
      await tapVisible(
        tester,
        find.byKey(const ValueKey('my_plan_traffic_breakdown_entry')),
      );
      await tester.pumpAndSettle();

      expect(repository.trafficBreakdownCalls, 1);
      expect(find.byType(MyPlanTrafficBreakdownSheet), findsOneWidget);
      expect(find.text('本期已用 34.2%'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('traffic_breakdown_bar')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('traffic_breakdown_swatch_node:node_jp')),
        findsOneWidget,
      );
      expect(find.text('JP-Tokyo-01'), findsOneWidget);
      expect(find.text('限速'), findsOneWidget);
      expect(find.text('SG-01'), findsOneWidget);

      await tapVisible(
        tester,
        find.byKey(const Key('traffic_breakdown_segment_node:node_jp')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('traffic_breakdown_details_node:node_jp')),
        findsOneWidget,
      );
      expect(find.textContaining('上行'), findsOneWidget);
      expect(find.textContaining('XHTTP:'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MyPlanTrafficBreakdownSheet renders clean fallback when server returns null (404)',
    (tester) async {
      final repository = _FakeRepository(
        plan: const MyPlanSummary(
          id: 'basic-200g',
          label: 'Basic 200G',
          periodQuotaBytes: 214748364800,
        ),
        usageUsedBytes: 53687091200,
        usageQuotaBytes: 214748364800,
        trafficBreakdownValue: null,
      );

      final container = buildContainer(
        tester,
        repository: repository,
        size: const Size(1000, 860),
      );
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      await tapVisible(
        tester,
        find.byKey(const ValueKey('my_plan_traffic_breakdown_entry')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MyPlanTrafficBreakdownSheet), findsOneWidget);
      expect(find.text('本期已用 25.0%'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('traffic_breakdown_fallback_used')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('traffic_breakdown_fallback_remaining')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('traffic_breakdown_fallback_quota')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MyPlanTrafficBreakdownSheet shows billable weighting raw note when weighted and clean 不限额 fallback without quota',
    (tester) async {
      final weightedUnlimited = MyPlanTrafficBreakdown(
        periodStart: DateTime.utc(2026, 12, 1),
        periodEnd: DateTime.utc(2027, 1, 1),
        quotaBytes: null,
        usedBytes: 64424509440, // 60 GiB
        usedRawBytes: 32212254720, // 30 GiB
        isBillableWeighted: true,
        remainingBytes: null,
        usedPercent: 0,
        segments: const [
          MyPlanTrafficBreakdownSegment(
            key: 'node:node_jp',
            nodeId: 'node_jp',
            label: 'JP-Tokyo-01',
            kind: 'node',
            bytes: 64424509440,
            percent: 100.0,
          ),
        ],
      );

      final weightedRepo = _FakeRepository(
        plan: null,
        usageUsedBytes: 64424509440,
        usageQuotaBytes: null,
        trafficBreakdownValue: weightedUnlimited,
      );
      final container = buildContainer(
        tester,
        repository: weightedRepo,
        size: const Size(360, 800),
      );
      await pumpView(tester, container, locale: const Locale('zh'));
      await signIn(tester, 'https://proxy.example');

      await tapVisible(
        tester,
        find.byKey(const ValueKey('my_plan_traffic_breakdown_entry')),
      );
      await tester.pumpAndSettle();

      final sheet = find.byType(MyPlanTrafficBreakdownSheet);
      expect(sheet, findsOneWidget);
      expect(
        find.byKey(const ValueKey('traffic_breakdown_billable_weighted_note')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('按倍率计费（原始 30GB）')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('不限额')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('未配置')),
        findsNothing,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('未限额')),
        findsNothing,
      );
      expect(find.textContaining('\u00B7'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MyPlanTrafficBreakdownSheet suppresses raw note when unweighted or equal and renders 不限额 in 404 fallback',
    (tester) async {
      final session = MyPlanSession(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        userAccessToken: 'tok',
        plan: null,
      );
      final usage = MyPlanUsage(
        periodUsedBillableBytes: 32212254720,
        periodQuotaBillableBytes: null,
        periodStart: DateTime.utc(2026, 12, 1),
        periodEnd: DateTime.utc(2027, 1, 1),
        resetMode: 'monthly_fixed_day',
        resetDay: 1,
      );

      // Equal raw & billable bytes suppresses the note even when isBillableWeighted is true.
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: MyPlanTrafficBreakdownSheet(
            key: const ValueKey('breakdown_equal_raw'),
            session: session,
            usage: usage,
            loadBreakdown: (_) async => MyPlanTrafficBreakdown(
              periodStart: DateTime.utc(2026, 12, 1),
              periodEnd: DateTime.utc(2027, 1, 1),
              quotaBytes: null,
              usedBytes: 32212254720,
              usedRawBytes: 32212254720,
              isBillableWeighted: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('traffic_breakdown_billable_weighted_note')),
        findsNothing,
      );
      expect(find.text('不限额'), findsOneWidget);
      expect(find.text('未配置'), findsNothing);
      expect(tester.takeException(), isNull);

      // isBillableWeighted == false suppresses the note even when usedRawBytes != usedBytes.
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: MyPlanTrafficBreakdownSheet(
            key: const ValueKey('breakdown_unweighted'),
            session: session,
            usage: usage,
            loadBreakdown: (_) async => MyPlanTrafficBreakdown(
              periodStart: DateTime.utc(2026, 12, 1),
              periodEnd: DateTime.utc(2027, 1, 1),
              quotaBytes: 107374182400,
              usedBytes: 64424509440,
              usedRawBytes: 32212254720,
              isBillableWeighted: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('traffic_breakdown_billable_weighted_note')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);

      // 404 fallback (null breakdown) renders 不限额 cleanly when quotaBytes == null.
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: MyPlanTrafficBreakdownSheet(
            key: const ValueKey('breakdown_null_fallback'),
            session: session,
            usage: usage,
            loadBreakdown: (_) async => null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('traffic_breakdown_fallback_quota')),
        findsOneWidget,
      );
      expect(find.text('不限额'), findsNWidgets(2));
      expect(find.text('未配置'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'widens MyPlanSignInSection & MyPlanTwoFactorSection to 540, sets last: true on 2FA footer, and applies 32 + bottomInset ListView padding',
    (tester) async {
      final challenge = MyPlanMfaChallenge(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        challengeToken: 'tok-540',
        methods: const ['totp'],
      );
      final repository = _FakeRepository(mfaChallenge: challenge);

      // 1. Wide desktop sign-in card has maxWidth == 540 and >= 32 bottom ListView padding.
      final desktopContainer = buildContainer(
        tester,
        repository: repository,
        size: const Size(1200, 900),
      );
      await pumpView(tester, desktopContainer, locale: const Locale('zh'));

      final signInBox = tester
          .widgetList<ConstrainedBox>(
            find.ancestor(
              of: find.byKey(const Key('my_plan_trust_device_switch')),
              matching: find.byType(ConstrainedBox),
            ),
          )
          .firstWhere((box) => box.constraints.maxWidth == 540);
      expect(signInBox.constraints.maxWidth, 540);
      expect(
        find.text('未开启时，关闭软件或下次启动将自动销毁本机配置文件'),
        findsOneWidget,
      );

      final signInListView = tester.widget<ListView>(find.byType(ListView).first);
      final signInPadding = signInListView.padding as EdgeInsets;
      expect(signInPadding.bottom, greaterThanOrEqualTo(32));

      // 2. 2FA card also has maxWidth == 540 and ListFooter(last: true) without overlapping verify button.
      await signIn(tester, 'https://proxy.example');
      final twoFaBox = tester
          .widgetList<ConstrainedBox>(
            find.ancestor(
              of: find.byKey(const ValueKey('my_plan_totp_code_input')),
              matching: find.byType(ConstrainedBox),
            ),
          )
          .firstWhere((box) => box.constraints.maxWidth == 540);
      expect(twoFaBox.constraints.maxWidth, 540);

      final twoFaFooterFinder = find.byType(ListFooter);
      expect(twoFaFooterFinder, findsOneWidget);
      expect(tester.widget<ListFooter>(twoFaFooterFinder).last, isTrue);
      final footerRect = tester.getRect(twoFaFooterFinder);
      final verifyBtnRect = tester.getRect(
        find.byKey(const ValueKey('my_plan_mfa_verify_btn')),
      );
      expect(footerRect.bottom, lessThanOrEqualTo(verifyBtnRect.top));

      // 3. Narrow mobile viewport also renders sign-in cleanly without overflow.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      final narrowRepo = _FakeRepository();
      final narrowContainer = buildContainer(
        tester,
        repository: narrowRepo,
        size: const Size(360, 800),
      );
      await pumpView(tester, narrowContainer, locale: const Locale('zh'));
      expect(find.byType(MyPlanSignInSection), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
