import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/api.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/profile_integrity.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:fl_clash/my_plan/state.dart';
import 'package:fl_clash/my_plan/view.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _IntegrityFakeRepository implements MyPlanRepository {
  _IntegrityFakeRepository({this.subscriptionUrl, this.routingTreeUpdatedAt});

  final Uri? subscriptionUrl;
  String? routingTreeUpdatedAt;

  @override
  Future<MyPlanSession> login({
    required Uri server,
    required String username,
    required String password,
    CancelToken? cancelToken,
  }) async => MyPlanSession(
    server: server,
    username: username,
    userAccessToken: 'tok',
    plan: null,
  );

  @override
  Future<MyPlanSession> verifyTwoFactorLogin({
    required Uri server,
    required String challengeToken,
    required String code,
    CancelToken? cancelToken,
  }) async => throw UnimplementedError();

  @override
  Future<MyPlanDashboard> dashboard(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => MyPlanDashboard(
    usage: MyPlanUsage(
      periodUsedBillableBytes: 0,
      periodQuotaBillableBytes: null,
      periodStart: DateTime.utc(2026, 10),
      periodEnd: DateTime.utc(2026, 11),
      resetMode: 'manual',
      resetDay: null,
    ),
    mihomoSubscriptionUrl: subscriptionUrl,
    nodes: const [],
  );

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
    MyPlanClientChain chain, {
    CancelToken? cancelToken,
  }) async => chain;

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
  }) async => MyPlanRoutingTree(updatedAt: routingTreeUpdatedAt);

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
  }) async => MyPlanExternalNode(
    id: 'ext_stub',
    name: input.name,
    protocol: input.protocol,
    server: input.server,
    port: input.port,
    canActAsEgress: input.canActAsEgress,
    params: input.params,
  );

  @override
  Future<MyPlanExternalNode> updateExternalNode(
    MyPlanSession session,
    String id,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  }) async => MyPlanExternalNode(
    id: id,
    name: input.name,
    protocol: input.protocol,
    server: input.server,
    port: input.port,
    canActAsEgress: input.canActAsEgress,
    params: input.params,
  );

  @override
  Future<void> deleteExternalNode(
    MyPlanSession session,
    String id, {
    CancelToken? cancelToken,
  }) async {}
}

class _FakeIntegrityProfilesAction extends ProfilesAction {
  _FakeIntegrityProfilesAction({this.onAddLink, this.onUpdateProfile});

  final void Function(String link, String? label)? onAddLink;
  final void Function(Profile profile)? onUpdateProfile;
  var addCalls = 0;
  var updateCalls = 0;
  String? lastAddedLabel;
  Profile? lastUpdatedProfile;

  @override
  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async {
    addCalls++;
    lastAddedLabel = label;
    onAddLink?.call(link, label);
  }

  @override
  Future<void> updateProfile(
    Profile profile, {
    bool showLoading = false,
    bool restore = false,
  }) async {
    updateCalls++;
    lastUpdatedProfile = profile;
    onUpdateProfile?.call(profile);
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  group('isLegacyDefaultMyPlanProfileLabel', () {
    test('detects empty and legacy mihomo filenames case-insensitively', () {
      expect(isLegacyDefaultMyPlanProfileLabel(''), isTrue);
      expect(isLegacyDefaultMyPlanProfileLabel('   '), isTrue);
      expect(isLegacyDefaultMyPlanProfileLabel('mihomo'), isTrue);
      expect(isLegacyDefaultMyPlanProfileLabel('mihomo.yaml'), isTrue);
      expect(isLegacyDefaultMyPlanProfileLabel('MIHOMO.YML'), isTrue);
      expect(isLegacyDefaultMyPlanProfileLabel('  Mihomo.Yaml  '), isTrue);
      expect(isLegacyDefaultMyPlanProfileLabel('Horizon'), isFalse);
      expect(isLegacyDefaultMyPlanProfileLabel('My Custom Profile'), isFalse);
    });
  });

  group('computeProfileMetaDigest', () {
    test(
      'is deterministic and sensitive to label, script, and overrides',
      () {
        const base = Profile(
          id: 101,
          type: ProfileType.url,
          label: myPlanDefaultProfileLabel,
          url: 'https://proxy.example/sub/token/mihomo.yaml',
          autoUpdateDuration: Duration(days: 1),
        );
        const sameMetadataDifferentId = Profile(
          id: 202,
          type: ProfileType.url,
          label: myPlanDefaultProfileLabel,
          url: 'https://proxy.example/sub/token/mihomo.yaml',
          autoUpdateDuration: Duration(hours: 6),
        );
        final changedLabel = base.copyWith(label: 'Renamed');
        final changedScript = base.copyWith(
          scriptId: 7,
        );
        final changedOverrides = base.copyWith(
          overrides: ProfileOverrides(
            dnsOverrideKeys: const {DnsOverrideKey.enable},
            dns: defaultDns.copyWith(enable: false),
          ),
        );

        final baseDigest = computeProfileMetaDigest(base);
        expect(baseDigest, hasLength(64));
        expect(computeProfileMetaDigest(sameMetadataDifferentId), baseDigest);
        expect(computeProfileMetaDigest(changedLabel), isNot(baseDigest));
        expect(computeProfileMetaDigest(changedScript), isNot(baseDigest));
        expect(computeProfileMetaDigest(changedOverrides), isNot(baseDigest));
      },
    );
  });

  group('computeProfileYamlSha256', () {
    test('hashes custom reader bytes and returns empty string in test mode', () async {
      const profile = Profile(
        id: 1,
        type: ProfileType.url,
        label: myPlanDefaultProfileLabel,
        url: 'https://proxy.example/sub/token/mihomo.yaml',
        autoUpdateDuration: Duration(days: 1),
      );
      expect(await computeProfileYamlSha256(profile), '');

      final yamlBytes = Uint8List.fromList(utf8.encode('proxies:\n  - name: a\n'));
      final digest = await computeProfileYamlSha256(
        profile,
        readBytes: (_) async => yamlBytes,
      );
      expect(digest, sha256.convert(yamlBytes).toString());

      expect(
        await computeProfileYamlSha256(profile, readBytes: (_) async => null),
        '',
      );
      expect(
        await computeProfileYamlSha256(
          profile,
          readBytes: (_) async => throw StateError('disk failure'),
        ),
        '',
      );
    });
  });

  group('evaluateProfileIntegrity', () {
    final profile = Profile(
      id: 42,
      type: ProfileType.url,
      label: myPlanDefaultProfileLabel,
      url: 'https://proxy.example/sub/token/mihomo.yaml',
      autoUpdateDuration: const Duration(days: 1),
      lastUpdateDate: DateTime.utc(2026, 12, 1, 10, 0, 0),
    );
    final metaDigest = computeProfileMetaDigest(profile);
    const yamlHash = 'abc123yaml';

    MyPlanProfileBaseline makeBaseline({
      String yamlSha256 = yamlHash,
      String? baselineMetaDigest,
      String remoteTreeUpdatedAt = '2026-12-01T10:00:00Z',
      String syncedAtIso = '2026-12-01T10:00:00Z',
    }) {
      return MyPlanProfileBaseline(
        profileId: profile.id,
        url: profile.url,
        label: profile.label,
        yamlSha256: yamlSha256,
        metaDigest: baselineMetaDigest ?? metaDigest,
        remoteTreeUpdatedAt: remoteTreeUpdatedAt,
        syncedAtIso: syncedAtIso,
      );
    }

    test('returns synced when baseline and remote timestamps match', () {
      final report = evaluateProfileIntegrity(
        profile: profile,
        baseline: makeBaseline(),
        currentYamlSha256: yamlHash,
        currentMetaDigest: metaDigest,
        remoteTreeUpdatedAt: '2026-12-01T10:00:01Z',
      );
      expect(report.status, MyPlanProfileIntegrityStatus.synced);
      expect(report.reasons, isEmpty);
      expect(report.isModified, isFalse);
      expect(report.isOutdated, isFalse);
      expect(report.hasIssue, isFalse);
    });

    test('returns locallyModified when YAML SHA-256 differs', () {
      final report = evaluateProfileIntegrity(
        profile: profile,
        baseline: makeBaseline(),
        currentYamlSha256: 'tampered_yaml_hash',
        currentMetaDigest: metaDigest,
        remoteTreeUpdatedAt: '2026-12-01T10:00:00Z',
      );
      expect(report.status, MyPlanProfileIntegrityStatus.locallyModified);
      expect(report.isModified, isTrue);
      expect(report.hasIssue, isTrue);
      expect(report.reasons, ['YAML 文件内容已被修改']);
    });

    test('returns locallyModified when metadata or overrides differ', () {
      final modifiedProfile = profile.copyWith(
        overrides: ProfileOverrides(
          tunOverrideKeys: const {TunOverrideKey.mtu},
          tun: defaultProfileTun.copyWith(mtu: 1400),
        ),
      );
      final report = evaluateProfileIntegrity(
        profile: modifiedProfile,
        baseline: makeBaseline(),
        currentYamlSha256: yamlHash,
        currentMetaDigest: computeProfileMetaDigest(modifiedProfile),
        remoteTreeUpdatedAt: '2026-12-01T10:00:00Z',
        isZh: false,
      );
      expect(report.status, MyPlanProfileIntegrityStatus.locallyModified);
      expect(report.isModified, isTrue);
      expect(report.reasons, [
        'Profile label, script, or overrides were modified',
      ]);
    });

    test('returns remoteOutdated when remoteTreeUpdatedAt is newer than baseline', () {
      final withBaselineTimestamp = evaluateProfileIntegrity(
        profile: profile,
        baseline: makeBaseline(remoteTreeUpdatedAt: '2026-12-01T10:00:00Z'),
        currentYamlSha256: yamlHash,
        currentMetaDigest: metaDigest,
        remoteTreeUpdatedAt: '2026-12-01T10:00:05Z',
      );
      expect(
        withBaselineTimestamp.status,
        MyPlanProfileIntegrityStatus.remoteOutdated,
      );
      expect(withBaselineTimestamp.isOutdated, isTrue);
      expect(withBaselineTimestamp.hasIssue, isTrue);

      final withSyncedAtFallback = evaluateProfileIntegrity(
        profile: profile,
        baseline: makeBaseline(
          remoteTreeUpdatedAt: '',
          syncedAtIso: '2026-12-01T10:00:00Z',
        ),
        currentYamlSha256: yamlHash,
        currentMetaDigest: metaDigest,
        remoteTreeUpdatedAt: '2026-12-01T10:00:05Z',
      );
      expect(
        withSyncedAtFallback.status,
        MyPlanProfileIntegrityStatus.remoteOutdated,
      );
    });

    test('returns remoteOutdated without baseline when newer than lastUpdateDate', () {
      final outdated = evaluateProfileIntegrity(
        profile: profile,
        baseline: null,
        currentYamlSha256: '',
        currentMetaDigest: metaDigest,
        remoteTreeUpdatedAt: '2026-12-01T10:00:05Z',
      );
      expect(outdated.status, MyPlanProfileIntegrityStatus.remoteOutdated);
      expect(outdated.isOutdated, isTrue);

      final withinTolerance = evaluateProfileIntegrity(
        profile: profile,
        baseline: null,
        currentYamlSha256: '',
        currentMetaDigest: metaDigest,
        remoteTreeUpdatedAt: '2026-12-01T10:00:02Z',
      );
      expect(withinTolerance.status, MyPlanProfileIntegrityStatus.noBaseline);
    });

    test('returns noBaseline when baseline and remoteTreeUpdatedAt are absent', () {
      final report = evaluateProfileIntegrity(
        profile: profile.copyWith(lastUpdateDate: null),
        baseline: null,
        currentYamlSha256: '',
        currentMetaDigest: metaDigest,
      );
      expect(report.status, MyPlanProfileIntegrityStatus.noBaseline);
      expect(report.hasIssue, isFalse);
      expect(report.reasons, isEmpty);
    });
  });

  group('MyPlanProfileIntegrityStore', () {
    test('persists, reloads across instances, and removes baselines', () async {
      const baseline = MyPlanProfileBaseline(
        profileId: 88,
        url: 'https://proxy.example/sub/token/mihomo.yaml',
        label: myPlanDefaultProfileLabel,
        yamlSha256: 'deadbeef',
        metaDigest: 'cafebabe',
        remoteTreeUpdatedAt: '2026-12-01T12:00:00Z',
        syncedAtIso: '2026-12-01T12:00:01Z',
      );

      final writer = MyPlanProfileIntegrityStore();
      await writer.save(baseline);

      final reader = MyPlanProfileIntegrityStore();
      final loaded = await reader.load(88);
      expect(loaded, baseline);
      expect(loaded?.copyWith(label: 'Other').label, 'Other');

      await reader.remove(88);
      final afterRemove = MyPlanProfileIntegrityStore();
      expect(await afterRemove.load(88), isNull);
    });

    test('tolerates corrupted JSON in SharedPreferences', () async {
      SharedPreferences.setMockInitialValues({
        'my_plan_profile_baselines_v1': '{invalid-json',
      });
      final store = MyPlanProfileIntegrityStore();
      expect(await store.load(1), isNull);
    });
  });

  group('MyPlanView integrity integration', () {
    testWidgets(
      'shows modified banner, restores overrides/label on tap, and updates status',
      (tester) async {
        tester.view.physicalSize = const Size(800, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const subscriptionUrl = 'https://proxy.example/sub/token/mihomo.yaml';
        const originalYaml = 'proxies:\n  - name: JP\n';
        var yamlText = 'proxies:\n  - name: LOCAL_EDIT\n';
        const originalProfile = Profile(
          id: 901,
          type: ProfileType.url,
          label: myPlanDefaultProfileLabel,
          url: subscriptionUrl,
          autoUpdateDuration: Duration(days: 1),
        );
        final modifiedProfile = originalProfile.copyWith(
          label: 'User Renamed',
          overrides: ProfileOverrides(
            dnsOverrideKeys: const {DnsOverrideKey.enable},
            dns: defaultDns.copyWith(enable: false),
          ),
        );

        final store = MyPlanProfileIntegrityStore();
        await store.save(
          MyPlanProfileBaseline(
            profileId: originalProfile.id,
            url: subscriptionUrl,
            label: myPlanDefaultProfileLabel,
            yamlSha256: sha256.convert(utf8.encode(originalYaml)).toString(),
            metaDigest: computeProfileMetaDigest(originalProfile),
            remoteTreeUpdatedAt: '2026-12-01T10:00:00Z',
            syncedAtIso: '2026-12-01T10:00:00Z',
          ),
        );

        final repository = _IntegrityFakeRepository(
          subscriptionUrl: Uri.parse(subscriptionUrl),
          routingTreeUpdatedAt: '2026-12-01T10:00:00Z',
        );
        final profilesAction = _FakeIntegrityProfilesAction(
          onUpdateProfile: (_) {
            yamlText = originalYaml;
          },
        );
        final container = ProviderContainer(
          overrides: [
            myPlanRepositoryProvider.overrideWithValue(repository),
            myPlanProfileIntegrityStoreProvider.overrideWithValue(store),
            myPlanProfileBytesReaderProvider.overrideWithValue(
              (_) async => Uint8List.fromList(utf8.encode(yamlText)),
            ),
            profilesProvider.overrideWith(
              () => TestProfiles([modifiedProfile]),
            ),
            profilesActionProvider.overrideWith(() => profilesAction),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container.read(viewSizeProvider.notifier).update(
          (_) => const Size(800, 900),
        );
        container.read(myPlanSessionProvider.notifier).signIn(
          MyPlanSession(
            server: Uri.parse('https://proxy.example'),
            username: 'alice',
            userAccessToken: 'tok',
            plan: null,
          ),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(
              locale: Locale('zh'),
              child: MyPlanView(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('my_plan_profile_modified_banner')),
          findsOneWidget,
        );
        expect(find.text('本地 Horizon 配置已被修改'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
            matching: find.text('本机'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('本地已被修改'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
            matching: find.text('概览'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('重新同步恢复'));
        await tester.pumpAndSettle();

        expect(profilesAction.updateCalls, 1);
        final restored = container
            .read(profilesProvider)
            .getProfile(originalProfile.id);
        expect(restored?.label, myPlanDefaultProfileLabel);
        expect(restored?.overrides, const ProfileOverrides());
        expect(
          find.byKey(const ValueKey('my_plan_profile_modified_banner')),
          findsNothing,
        );

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
            matching: find.text('本机'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('与下载内容一致'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'shows outdated banner, syncs latest, and re-evaluates on app resume',
      (tester) async {
        tester.view.physicalSize = const Size(800, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const subscriptionUrl = 'https://proxy.example/sub/token/mihomo.yaml';
        var yamlText = 'proxies:\n  - name: JP\n';
        const profile = Profile(
          id: 902,
          type: ProfileType.url,
          label: 'mihomo.yaml',
          url: subscriptionUrl,
          autoUpdateDuration: Duration(days: 1),
        );
        final normalizedProfile = profile.copyWith(
          label: myPlanDefaultProfileLabel,
        );

        final store = MyPlanProfileIntegrityStore();
        await store.save(
          MyPlanProfileBaseline(
            profileId: profile.id,
            url: subscriptionUrl,
            label: myPlanDefaultProfileLabel,
            yamlSha256: sha256.convert(utf8.encode(yamlText)).toString(),
            metaDigest: computeProfileMetaDigest(normalizedProfile),
            remoteTreeUpdatedAt: '2026-12-01T10:00:00Z',
            syncedAtIso: '2026-12-01T10:00:00Z',
          ),
        );

        final repository = _IntegrityFakeRepository(
          subscriptionUrl: Uri.parse(subscriptionUrl),
          routingTreeUpdatedAt: '2026-12-01T10:05:00Z',
        );
        final profilesAction = _FakeIntegrityProfilesAction();
        final profiles = TestProfiles([normalizedProfile]);
        final container = ProviderContainer(
          overrides: [
            myPlanRepositoryProvider.overrideWithValue(repository),
            myPlanProfileIntegrityStoreProvider.overrideWithValue(store),
            myPlanProfileBytesReaderProvider.overrideWithValue(
              (_) async => Uint8List.fromList(utf8.encode(yamlText)),
            ),
            profilesProvider.overrideWith(() => profiles),
            profilesActionProvider.overrideWith(() => profilesAction),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container.read(viewSizeProvider.notifier).update(
          (_) => const Size(800, 900),
        );
        container.read(myPlanSessionProvider.notifier).signIn(
          MyPlanSession(
            server: Uri.parse('https://proxy.example'),
            username: 'alice',
            userAccessToken: 'tok',
            plan: null,
          ),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(
              locale: Locale('zh'),
              child: MyPlanView(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('my_plan_profile_outdated_banner')),
          findsOneWidget,
        );
        expect(find.text('云端配置已有更新'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
            matching: find.text('本机'),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('云端有新版本'), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
            matching: find.text('概览'),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('同步最新'));
        await tester.pumpAndSettle();

        expect(profilesAction.updateCalls, 1);
        expect(
          find.byKey(const ValueKey('my_plan_profile_outdated_banner')),
          findsNothing,
        );

        // External file modification is detected on AppLifecycleState.resumed.
        yamlText = 'proxies:\n  - name: TAMPERED\n';
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('my_plan_profile_modified_banner')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'adds subscription with Horizon label, normalizes legacy mihomo.yaml, and records baseline',
      (tester) async {
        tester.view.physicalSize = const Size(800, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const subscriptionUrl = 'https://proxy.example/sub/token/mihomo.yaml';
        const yamlText = 'proxies:\n  - name: JP\n';
        final store = MyPlanProfileIntegrityStore();
        final repository = _IntegrityFakeRepository(
          subscriptionUrl: Uri.parse(subscriptionUrl),
          routingTreeUpdatedAt: '2026-12-01T10:00:00Z',
        );
        final profilesNotifier = TestProfiles(const []);
        final profilesAction = _FakeIntegrityProfilesAction(
          onAddLink: (link, label) {
            profilesNotifier.put(
              Profile(
                id: 903,
                type: ProfileType.url,
                label: 'mihomo.yaml',
                url: link,
                autoUpdateDuration: const Duration(days: 1),
              ),
            );
          },
        );
        final container = ProviderContainer(
          overrides: [
            myPlanRepositoryProvider.overrideWithValue(repository),
            myPlanProfileIntegrityStoreProvider.overrideWithValue(store),
            myPlanProfileBytesReaderProvider.overrideWithValue(
              (_) async => Uint8List.fromList(utf8.encode(yamlText)),
            ),
            profilesProvider.overrideWith(() => profilesNotifier),
            profilesActionProvider.overrideWith(() => profilesAction),
          ],
        );
        addTearDown(container.dispose);
        globalState.container = container;
        container.read(viewSizeProvider.notifier).update(
          (_) => const Size(800, 900),
        );
        container.read(myPlanSessionProvider.notifier).signIn(
          MyPlanSession(
            server: Uri.parse('https://proxy.example'),
            username: 'alice',
            userAccessToken: 'tok',
            plan: null,
          ),
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const TestApp(
              locale: Locale('zh'),
              child: MyPlanView(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(currentAppLocalizations.addProfile));
        await tester.pumpAndSettle();

        expect(profilesAction.addCalls, 1);
        expect(profilesAction.lastAddedLabel, myPlanDefaultProfileLabel);
        final savedProfile = container.read(profilesProvider).getProfile(903);
        expect(savedProfile?.label, myPlanDefaultProfileLabel);

        final savedBaseline = await store.load(903);
        expect(savedBaseline, isNotNull);
        expect(savedBaseline?.label, myPlanDefaultProfileLabel);
        expect(savedBaseline?.remoteTreeUpdatedAt, '2026-12-01T10:00:00Z');
        expect(
          savedBaseline?.yamlSha256,
          sha256.convert(utf8.encode(yamlText)).toString(),
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
