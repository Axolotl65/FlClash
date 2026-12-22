import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/api.dart';
import 'package:fl_clash/my_plan/l10n.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/port_state.dart';
import 'package:fl_clash/my_plan/process_picker.dart';
import 'package:fl_clash/my_plan/profile_api.dart';
import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:fl_clash/my_plan/profile_rule_editor_sheet.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:fl_clash/my_plan/state.dart';
import 'package:fl_clash/my_plan/view.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

import '../helpers/test_app.dart';
import '../helpers/test_profiles.dart';

class _FakeMainRepository implements MyPlanRepository {
  _FakeMainRepository({
    this.workspaceMode = 'basic',
    this.nodes = const [],
  });

  String workspaceMode;
  final List<MyPlanNodeSummary> nodes;
  final savedWorkspaceModes = <String>[];

  @override
  Future<MyPlanSession> login({
    required Uri server,
    required String username,
    required String password,
    CancelToken? cancelToken,
  }) async => MyPlanSession(
    server: server,
    username: username,
    userAccessToken: 'token-1',
    plan: null,
  );

  @override
  Future<MyPlanSession> verifyTwoFactorLogin({
    required Uri server,
    required String challengeToken,
    required String code,
    CancelToken? cancelToken,
  }) async => MyPlanSession(
    server: server,
    username: 'alice',
    userAccessToken: 'token-1',
    plan: null,
  );

  @override
  Future<MyPlanDashboard> dashboard(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => MyPlanDashboard(
    usage: MyPlanUsage(
      periodUsedBillableBytes: 1024,
      periodQuotaBillableBytes: 10240,
      periodStart: DateTime.utc(2026, 10),
      periodEnd: DateTime.utc(2026, 11),
      resetMode: 'monthly_fixed_day',
      resetDay: 1,
    ),
    mihomoSubscriptionUrl: null,
    nodes: nodes,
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
  }) async => MyPlanWorkspacePreference(
    mappedUserId: 'mu_1',
    workspaceMode: workspaceMode,
    localRouterDnsMode: 'default',
  );

  @override
  Future<MyPlanWorkspacePreference> saveWorkspaceMode(
    MyPlanSession session,
    String mode, {
    CancelToken? cancelToken,
  }) async {
    workspaceMode = mode;
    savedWorkspaceModes.add(mode);
    return MyPlanWorkspacePreference(
      mappedUserId: 'mu_1',
      workspaceMode: mode,
      localRouterDnsMode: 'default',
    );
  }

  @override
  Future<MyPlanWorkspacePreference> saveLocalRouterDnsMode(
    MyPlanSession session,
    String dnsMode, {
    CancelToken? cancelToken,
  }) async => MyPlanWorkspacePreference(
    mappedUserId: 'mu_1',
    workspaceMode: workspaceMode,
    localRouterDnsMode: dnsMode,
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
  }) async => const MyPlanPrivacyAuditReport(
    id: 'pa_stub',
    hasReport: true,
    overallStatus: 'pass',
  );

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

class _FakeProfileRepository implements MyPlanProfileRepository {
  _FakeProfileRepository(this.profiles);

  final List<MyPlanRoutingProfile> profiles;
  final updatedProfiles = <MyPlanRoutingProfile>[];
  final createdProfiles = <MyPlanRoutingProfile>[];
  final importedProfiles = <MyPlanRoutingProfile>[];
  DioException Function(MyPlanRoutingProfile profile)? createErrorBuilder;
  DioException Function(String slug, MyPlanRoutingProfile profile)?
  updateErrorBuilder;
  DioException Function(MyPlanRoutingProfile profile)? importErrorBuilder;
  DioException Function(String slug)? deleteErrorBuilder;

  @override
  Future<MyPlanProfileListResult> listProfiles(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async => MyPlanProfileListResult(profiles: List.of(profiles));

  @override
  Future<MyPlanRoutingProfile> createProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async {
    final err = createErrorBuilder?.call(profile);
    if (err != null) {
      throw err;
    }
    createdProfiles.add(profile);
    profiles.add(profile);
    return profile;
  }

  @override
  Future<MyPlanRoutingProfile> updateProfile(
    MyPlanSession session,
    String slug,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async {
    final err = updateErrorBuilder?.call(slug, profile);
    if (err != null) {
      throw err;
    }
    updatedProfiles.add(profile);
    final idx = profiles.indexWhere((p) => p.slug == slug);
    if (idx >= 0) {
      profiles[idx] = profile;
    } else {
      profiles.add(profile);
    }
    return profile;
  }

  @override
  Future<void> deleteProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  }) async {
    final err = deleteErrorBuilder?.call(slug);
    if (err != null) {
      throw err;
    }
    profiles.removeWhere((p) => p.slug == slug);
  }

  @override
  Future<MyPlanRoutingProfile> exportProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  }) async => profiles.firstWhere((p) => p.slug == slug);

  @override
  Future<MyPlanRoutingProfile> importProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async {
    final err = importErrorBuilder?.call(profile);
    if (err != null) {
      throw err;
    }
    importedProfiles.add(profile);
    profiles.add(profile);
    return profile;
  }

  @override
  Future<List<MyPlanRoutingProfile>?> readCachedProfiles(
    MyPlanSession session,
  ) async => List.of(profiles);

  @override
  Future<void> writeCachedProfiles(
    MyPlanSession session,
    List<MyPlanRoutingProfile> nextProfiles,
  ) async {
    profiles
      ..clear()
      ..addAll(nextProfiles);
  }
}

void main() {
  ProviderContainer buildContainer(
    WidgetTester tester, {
    required _FakeMainRepository repo,
    required _FakeProfileRepository profileRepo,
    MyPlanProcessPicker? processPicker,
    VpnProps? initialVpnProps,
  }) {
    const size = Size(480, 900);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final container = ProviderContainer(
      overrides: [
        myPlanRepositoryProvider.overrideWithValue(repo),
        myPlanProfileRepositoryProvider.overrideWithValue(profileRepo),
        profilesProvider.overrideWith(() => TestProfiles(const [])),
        if (processPicker != null)
          myPlanProcessPickerProvider.overrideWithValue(processPicker),
        if (initialVpnProps != null)
          vpnSettingProvider.overrideWithBuild((_, _) => initialVpnProps),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).update((_) => size);
    return container;
  }

  Future<void> pumpAndSignIn(
    WidgetTester tester,
    ProviderContainer container, {
    bool isDesktop = true,
    bool isAndroid = false,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: const Locale('zh'),
          child: MyPlanView(
            isDesktopOverride: isDesktop,
            isAndroidOverride: isAndroid,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final fields = find.byType(EditableText);
    await tester.enterText(fields.at(0), 'https://panel.example');
    await tester.enterText(fields.at(1), 'alice');
    await tester.enterText(fields.at(2), 'secret');
    await tester.tap(find.text(MyPlanL10n.current.signIn));
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    final target = tester.element(finder);
    if (Scrollable.maybeOf(target) != null) {
      await Scrollable.ensureVisible(target, alignment: 0.5);
    } else {
      await tester.ensureVisible(finder);
    }
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('basic mode hides workbench and guide card, then unlocks advanced profile workbench via settings confirmation dialog', (tester) async {
    final repo = _FakeMainRepository(
      workspaceMode: 'basic',
      nodes: const [
        MyPlanNodeSummary(
          nodeId: 'node_jp',
          name: 'JP Edge',
          role: 'edge',
          countryEmoji: '🇯🇵',
          healthSummary: 'good',
        ),
      ],
    );
    final profileRepo = _FakeProfileRepository([
      const MyPlanRoutingProfile(
        id: 'p1',
        slug: 'default',
        name: '默认分流',
        isDefault: true,
        rules: [
          MyPlanRoutingProfileRule(
            id: 'r1',
            type: 'DOMAIN-SUFFIX',
            value: 'claude.ai',
            action: 'node:node_jp',
            comment: 'Claude 走日本节点',
          ),
        ],
      ),
    ]);
    final container = buildContainer(
      tester,
      repo: repo,
      profileRepo: profileRepo,
    );

    await pumpAndSignIn(tester, container);

    expect(find.text('分流工作台（普通模式）'), findsNothing);
    expect(find.byKey(const ValueKey('my_plan_enter_advanced_btn')), findsNothing);
    expect(find.text('本机规则方案'), findsNothing);
    expect(find.text('普通模式'), findsOneWidget);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
    );

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('开启进阶模式'), findsOneWidget);
    expect(
      find.text(
        '开启后将显示多 Profile 工作台、桌面进程规则与链式多跳详情。',
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(repo.savedWorkspaceModes, isEmpty);
    expect(find.text('本机规则方案'), findsNothing);

    await tapVisible(
      tester,
      find.byKey(const ValueKey('my_plan_workspace_mode_setting')),
    );
    await tester.tap(find.text('确认开启'));
    await tester.pumpAndSettle();

    expect(repo.savedWorkspaceModes, ['advanced']);
    await tapVisible(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
        matching: find.text('规则'),
      ),
    );
    expect(find.text('本机规则方案'), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_profile_pill_default')), findsOneWidget);
    expect(find.text('claude.ai'), findsOneWidget);
    expect(find.text('🇯🇵 JP Edge'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('advanced workbench supports switching profiles, adding rules with instant validation & process picker, reordering, JSON copy/import, and cloud sync', (tester) async {
    String? clipboardText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        } else if (call.method == 'Clipboard.getData') {
          return {'text': clipboardText};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final repo = _FakeMainRepository(
      workspaceMode: 'advanced',
      nodes: const [
        MyPlanNodeSummary(
          nodeId: 'node_jp',
          name: 'JP Edge',
          role: 'edge',
          countryEmoji: '🇯🇵',
          healthSummary: 'good',
        ),
      ],
    );
    final profileRepo = _FakeProfileRepository([
      const MyPlanRoutingProfile(
        id: 'p1',
        slug: 'default',
        name: '默认方案',
        isDefault: true,
        rules: [
          MyPlanRoutingProfileRule(
            id: 'r1',
            type: 'DOMAIN',
            value: 'first.example.com',
            action: 'DIRECT',
          ),
          MyPlanRoutingProfileRule(
            id: 'r2',
            type: 'DST-PORT',
            value: '22',
            action: 'DIRECT',
          ),
        ],
      ),
      const MyPlanRoutingProfile(
        id: 'p2',
        slug: 'work',
        name: '办公方案',
        rules: [
          MyPlanRoutingProfileRule(
            id: 'w1',
            type: 'DOMAIN-SUFFIX',
            value: 'corp.internal',
            action: 'DIRECT',
          ),
        ],
      ),
    ]);
    final processPicker = MyPlanProcessPicker(
      platformOverride: MyPlanProcessPlatform.macos,
      runProcess: (_, _) async => ProcessResult(0, 0, '/usr/bin/ssh\n/usr/bin/curl\n', ''),
    );
    final container = buildContainer(
      tester,
      repo: repo,
      profileRepo: profileRepo,
      processPicker: processPicker,
    );

    await pumpAndSignIn(tester, container);
    await tapVisible(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
        matching: find.text('规则'),
      ),
    );

    // 切换 Profile 胶囊：从默认切到办公，再切回默认
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_pill_work')));
    expect(
      container.read(myPlanPortSettingsProvider).localRouting.activeProfileSlug,
      'work',
    );
    expect(find.text('corp.internal'), findsOneWidget);

    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_pill_default')));
    expect(
      container.read(myPlanPortSettingsProvider).localRouting.activeProfileSlug,
      'default',
    );

    // 上移第二条规则优先级
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_rule_up_r2')));
    expect(
      container
          .read(myPlanPortSettingsProvider)
          .localRouting
          .activeProfileRules
          .map((r) => r.id)
          .toList(),
      ['r2', 'r1'],
    );

    // 点击添加规则 -> 验证即时报错 -> 选择桌面进程名并从运行进程拾取 -> 选节点保存
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_add_rule_btn')));

    final valueInput = find.byKey(const ValueKey('my_plan_rule_value_input'));
    await tester.enterText(valueInput, 'bad,domain.com');
    await tester.pumpAndSettle();
    expect(find.textContaining('逗号'), findsWidgets);

    // 切到桌面进程并从运行进程拾取 'ssh'
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_rule_type_select')));
    await tester.tap(find.text('桌面进程').last);
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_pick_process_btn')));
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_process_item_ssh')));

    expect(
      tester
          .widget<EditableText>(
            find.descendant(
              of: valueInput,
              matching: find.byType(EditableText),
            ),
          )
          .controller
          .text,
      'ssh',
    );

    // 下拉选择等同于具体节点 🇯🇵 JP Edge
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_rule_proxy_equiv')));
    await tester.tap(find.text('🇯🇵 JP Edge').last);
    await tester.pumpAndSettle();

    // 保存规则
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();

    final updatedRules = container
        .read(myPlanPortSettingsProvider)
        .localRouting
        .activeProfileRules;
    expect(updatedRules.last.type, 'PROCESS-NAME');
    expect(updatedRules.last.value, 'ssh');
    expect(updatedRules.last.action, 'node:node_jp');

    // 云端同步保存
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_sync_btn')));
    expect(profileRepo.updatedProfiles, hasLength(1));

    // 复制 JSON 分享
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_share_btn')));
    expect(clipboardText, contains('"slug": "default"'));
    expect(clipboardText, contains('"ssh"'));

    // 导入 JSON（先验证错误提示，再导入成功）
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_import_btn')));
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_import_json_input')),
      '{bad',
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(find.textContaining('JSON 语法格式错误'), findsOneWidget);

    const validImport = '''
{
  "id": "p_import",
  "slug": "shared-ai",
  "name": "分享 AI 配置",
  "schema_version": 1,
  "rules": [
    {
      "id": "ri_1",
      "type": "DOMAIN-SUFFIX",
      "value": "openai.com",
      "action": "AI-OpenAI"
    }
  ]
}
''';
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_import_json_input')),
      validImport,
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();

    expect(profileRepo.importedProfiles.single.slug, 'shared-ai');
    expect(
      container.read(myPlanPortSettingsProvider).localRouting.activeProfileSlug,
      'shared-ai',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Android advanced profile ANDROID-PACKAGE syncs with appRoutingModes and VPN accessControl conflict banner', (tester) async {
    final repo = _FakeMainRepository(workspaceMode: 'advanced');
    final profileRepo = _FakeProfileRepository([
      const MyPlanRoutingProfile(
        id: 'p_android',
        slug: 'android-apps',
        name: '移动分流',
        isDefault: true,
        rules: [
          MyPlanRoutingProfileRule(
            id: 'ra_1',
            type: 'ANDROID-PACKAGE',
            value: 'com.termux',
            action: 'DIRECT',
          ),
        ],
      ),
    ]);
    final container = buildContainer(
      tester,
      repo: repo,
      profileRepo: profileRepo,
      initialVpnProps: const VpnProps(
        accessControlProps: AccessControlProps(enable: true),
      ),
    );

    await pumpAndSignIn(
      tester,
      container,
      isDesktop: false,
      isAndroid: true,
    );

    expect(
      container
          .read(myPlanPortSettingsProvider)
          .localRouting
          .appModeOf('com.termux'),
      'direct',
    );
    expect(
      find.text(
        '当前应用分流设置与系统默认 VPN 访问控制发生冲突，请先关闭默认 VPN 访问控制后再使用三档应用分流',
      ),
      findsOneWidget,
    );

    await tapVisible(tester, find.text('一键关闭默认 VPN 访问控制'));
    expect(
      container.read(vpnSettingProvider).accessControlProps.enable,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('surfaces HTTP 400/409/401 errors instead of swallowing as offline cache, and falls back only on offline/5xx', (tester) async {
    final repo = _FakeMainRepository(workspaceMode: 'advanced');
    final profileRepo = _FakeProfileRepository([
      const MyPlanRoutingProfile(
        id: 'p1',
        slug: 'default',
        name: '默认方案',
        isDefault: true,
        rules: [],
      ),
      const MyPlanRoutingProfile(
        id: 'p2',
        slug: 'work',
        name: '办公方案',
        isDefault: false,
        rules: [],
      ),
    ]);
    final container = buildContainer(
      tester,
      repo: repo,
      profileRepo: profileRepo,
    );

    await pumpAndSignIn(tester, container);
    await tapVisible(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
        matching: find.text('规则'),
      ),
    );

    DioException httpError(int statusCode, Map<String, Object?> body) {
      final options = RequestOptions(path: '/api/v1/user/routing-profiles');
      return DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        response: Response<Object?>(
          requestOptions: options,
          statusCode: statusCode,
          data: body,
        ),
      );
    }

    // 1) 新建 Profile 表单：超过 64 字符的 name 必须在客户端本地直接拦下；随后后端返回 409 时必须暴露错误且不能降级为本地创建
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_new_btn')));
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_create_profile_name')),
      List.filled(65, '测').join(),
    );
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_create_profile_slug')),
      'conflict-slug',
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(find.textContaining('不能超过 64 个字符'), findsOneWidget);

    profileRepo.createErrorBuilder = (_) => httpError(409, {
      'error': 'routing_profile_conflict',
      'message': '该 slug 的分流 Profile 已存在',
    });
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_create_profile_name')),
      '合法名称',
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();

    expect(find.text('该 slug 的分流 Profile 已存在'), findsOneWidget);
    expect(find.textContaining('已在本地创建'), findsNothing);
    expect(find.byKey(const ValueKey('my_plan_profile_pill_conflict-slug')), findsNothing);
    expect(
      container.read(myPlanPortSettingsProvider).localRouting.activeProfileSlug,
      'default',
    );

    // 2) 导入缺 id 的 JSON：当后端返回 400 时必须展示错误并终止导入，不能当成离线导入成功
    profileRepo.importErrorBuilder = (_) => httpError(400, {
      'error': 'invalid_routing_profile',
      'message': '规则 #1 的 value 无效（服务端拒绝）',
    });
    const missingIdImport = '''
{
  "slug": "no-id-import",
  "name": "导入测试",
  "schema_version": 1,
  "rules": [
    {
      "type": "DOMAIN",
      "value": "example.com",
      "action": "PROXY"
    }
  ]
}
''';
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_import_btn')));
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_import_json_input')),
      missingIdImport,
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();

    expect(find.text('规则 #1 的 value 无效（服务端拒绝）'), findsOneWidget);
    expect(find.textContaining('已在本地导入'), findsNothing);
    expect(find.byKey(const ValueKey('my_plan_profile_pill_no-id-import')), findsNothing);
    expect(
      container.read(myPlanPortSettingsProvider).localRouting.activeProfileSlug,
      'default',
    );

    // 3) 同一份缺 id 的 JSON 在服务端恢复后可成功导入并自动生成 local-no-id-import 与 rule-1
    profileRepo.importErrorBuilder = null;
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_import_btn')));
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_import_json_input')),
      missingIdImport,
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();

    expect(profileRepo.importedProfiles.single.id, 'local-no-id-import');
    expect(profileRepo.importedProfiles.single.rules.single.id, 'rule-1');
    expect(
      container.read(myPlanPortSettingsProvider).localRouting.activeProfileSlug,
      'no-id-import',
    );

    // 4) 删除非默认 Profile 时返回 409 不得删除本地记录且应显示后端错误；返回 401 走 sessionExpired
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_pill_work')));
    profileRepo.deleteErrorBuilder = (_) => httpError(409, {
      'error': 'routing_profile_conflict',
      'message': '当前 Profile 正在被引用，无法删除',
    });
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_delete_btn')));
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();

    expect(find.text('当前 Profile 正在被引用，无法删除'), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_profile_pill_work')), findsOneWidget);

    profileRepo.deleteErrorBuilder = (_) => httpError(401, {
      'error': 'invalid_user_token',
      'message': '登录凭证无效',
    });
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_delete_btn')));
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.text(MyPlanL10n.current.sessionExpired), findsOneWidget);

    // 5) 真正的断网超时（e.response == null）或 503 故障才安全降级为本地待同步缓存
    profileRepo.createErrorBuilder = (_) => DioException(
      requestOptions: RequestOptions(path: '/api/v1/user/routing-profiles'),
      type: DioExceptionType.connectionError,
    );
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_new_btn')));
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_create_profile_name')),
      '离线新建',
    );
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_create_profile_slug')),
      'offline-created',
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();

    expect(find.text('已在本地创建（待云端恢复后同步）'), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_profile_pill_offline-created')), findsOneWidget);
    expect(find.text('离线缓存'), findsOneWidget);

    // 5.1) 云端同步遇到 400 校验错误时暴露后端 message；导入遇到 503 服务端故障时安全降级本地缓存
    profileRepo.updateErrorBuilder = (_, _) => httpError(400, {
      'error': 'invalid_routing_profile',
      'message': '云端校验失败：规则数量超限',
    });
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_sync_btn')));
    expect(find.text('云端校验失败：规则数量超限'), findsOneWidget);
    profileRepo.updateErrorBuilder = null;

    profileRepo.importErrorBuilder = (_) => httpError(503, {
      'error': 'service_unavailable',
      'message': '服务维护中',
    });
    const offline503Import = '''
{
  "slug": "offline-503",
  "name": "503降级导入",
  "schema_version": 1,
  "rules": []
}
''';
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_profile_import_btn')));
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_import_json_input')),
      offline503Import,
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();
    expect(find.text('已在本地导入（待云端恢复后同步）'), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_profile_pill_offline-503')), findsOneWidget);

    // 6) 规则编辑页：PROCESS-NAME 输入含空格内容即时弹出中文报错提示
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_add_rule_btn')));
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_rule_type_select')));
    await tester.tap(find.text('桌面进程').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('my_plan_rule_value_input')),
      'Google Chrome',
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('不能包含空格'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MyPlanRuleEditorSheet follows L2 SegmentedControl + equivalent-proxy contract without overflow at narrow and wide viewports', (tester) async {
    const nodes = [
      MyPlanNodeSummary(
        nodeId: 'node_jp',
        name: 'JP Edge',
        role: 'edge',
        countryEmoji: '🇯🇵',
        healthSummary: 'good',
      ),
    ];
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    for (final viewport in [const Size(360, 800), const Size(1200, 900)]) {
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      globalState.container = container;
      container.read(viewSizeProvider.notifier).update((_) => viewport);

      MyPlanRoutingProfileRule? savedRule;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: const Locale('zh'),
            child: Scaffold(
              title: 'Test',
              body: Builder(
                builder: (context) => TextButton(
                  key: const ValueKey('open_rule_sheet_btn'),
                  onPressed: () async {
                    savedRule = await showFormSheet<MyPlanRoutingProfileRule>(
                      context: context,
                      builder: (_) => const MyPlanRuleEditorSheet(
                        nodes: nodes,
                        initialRule: null,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1) Open via showFormSheet and verify save returns concrete node action.
      await tester.tap(find.byKey(const ValueKey('open_rule_sheet_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('my_plan_rule_action_segment')), findsOneWidget);
      expect(find.byKey(const ValueKey('my_plan_rule_proxy_equiv')), findsOneWidget);
      expect(find.text('直连'), findsOneWidget);
      expect(find.text('默认代理'), findsOneWidget);
      expect(find.text('拒绝'), findsOneWidget);
      expect(find.text('不指定'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('my_plan_rule_value_input')),
        'claude.ai',
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('my_plan_rule_action_segment')),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_rule_action_segment')),
          matching: find.text('拒绝'),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(
        find.byKey(const ValueKey('my_plan_rule_proxy_equiv')),
      );
      await tester.tap(find.byKey(const ValueKey('my_plan_rule_proxy_equiv')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AI-Anthropic').last);
      await tester.pumpAndSettle();
      expect(find.text('AI-Anthropic'), findsWidgets);

      // Selecting 直连 clears specific proxy back to 不指定.
      await tester.ensureVisible(
        find.byKey(const ValueKey('my_plan_rule_action_segment')),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_rule_action_segment')),
          matching: find.text('直连'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('不指定'), findsOneWidget);

      // Select concrete node and tap Save inside showFormSheet.
      await tester.ensureVisible(
        find.byKey(const ValueKey('my_plan_rule_proxy_equiv')),
      );
      await tester.tap(find.byKey(const ValueKey('my_plan_rule_proxy_equiv')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('🇯🇵 JP Edge').last);
      await tester.pumpAndSettle();

      final tooltipSave = find.byTooltip(currentAppLocalizations.save);
      await tester.tap(
        tooltipSave.evaluate().isNotEmpty
            ? tooltipSave
            : find.text(currentAppLocalizations.save).last,
      );
      await tester.pumpAndSettle();
      expect(savedRule?.value, 'claude.ai');
      expect(savedRule?.action, 'node:node_jp');

      // 2) Re-open sheet and verify basic 3-way REJECT action saves cleanly.
      savedRule = null;
      await tester.tap(find.byKey(const ValueKey('open_rule_sheet_btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('my_plan_rule_value_input')),
        'ads.example',
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('my_plan_rule_action_segment')),
      );
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('my_plan_rule_action_segment')),
          matching: find.text('拒绝'),
        ),
      );
      await tester.pumpAndSettle();
      final rejectTooltipSave = find.byTooltip(currentAppLocalizations.save);
      await tester.tap(
        rejectTooltipSave.evaluate().isNotEmpty
            ? rejectTooltipSave
            : find.text(currentAppLocalizations.save).last,
      );
      await tester.pumpAndSettle();
      expect(savedRule?.value, 'ads.example');
      expect(savedRule?.action, 'REJECT');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('MyPlanRuleEditorSheet filters rule types and picker buttons by platform while keeping legacy cross-platform rules editable', (tester) async {
    var sheetIndex = 0;
    Future<void> pumpSheet({
      required bool isAndroid,
      required bool isDesktop,
      MyPlanRoutingProfileRule? initialRule,
    }) async {
      sheetIndex++;
      final container = ProviderContainer();
      addTearDown(container.dispose);
      globalState.container = container;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: TestApp(
            locale: const Locale('zh'),
            child: MyPlanRuleEditorSheet(
              key: ValueKey('rule_editor_sheet_$sheetIndex'),
              initialRule: initialRule,
              isAndroidOverride: isAndroid,
              isDesktopOverride: isDesktop,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    // 1) Desktop new rule: hides Android 应用, shows 桌面进程 + process picker.
    await pumpSheet(isAndroid: false, isDesktop: true);
    await tester.tap(find.byKey(const ValueKey('my_plan_rule_type_select')));
    await tester.pumpAndSettle();
    expect(find.text('Android 应用'), findsNothing);
    expect(find.text('桌面进程'), findsOneWidget);
    await tester.tap(find.text('桌面进程').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my_plan_pick_process_btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_pick_android_app_btn')), findsNothing);

    // 2) Desktop editing legacy ANDROID-PACKAGE rule: preserves type label, hides Android app picker.
    await pumpSheet(
      isAndroid: false,
      isDesktop: true,
      initialRule: const MyPlanRoutingProfileRule(
        id: 'legacy_android',
        type: 'ANDROID-PACKAGE',
        value: 'com.termux',
        action: 'DIRECT',
      ),
    );
    expect(find.text('Android 应用'), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_pick_android_app_btn')), findsNothing);
    expect(find.byKey(const ValueKey('my_plan_pick_process_btn')), findsNothing);

    // 3) Android new rule: hides 桌面进程, shows Android 应用 + app picker.
    await pumpSheet(isAndroid: true, isDesktop: false);
    await tester.tap(find.byKey(const ValueKey('my_plan_rule_type_select')));
    await tester.pumpAndSettle();
    expect(find.text('桌面进程'), findsNothing);
    expect(find.text('Android 应用'), findsOneWidget);
    await tester.tap(find.text('Android 应用').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('my_plan_pick_android_app_btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_pick_process_btn')), findsNothing);

    // 4) Android editing legacy PROCESS-NAME rule: preserves type label, hides desktop process picker.
    await pumpSheet(
      isAndroid: true,
      isDesktop: false,
      initialRule: const MyPlanRoutingProfileRule(
        id: 'legacy_process',
        type: 'PROCESS-NAME',
        value: 'ssh',
        action: 'DIRECT',
      ),
    );
    expect(find.text('桌面进程'), findsOneWidget);
    expect(find.byKey(const ValueKey('my_plan_pick_process_btn')), findsNothing);
    expect(find.byKey(const ValueKey('my_plan_pick_android_app_btn')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MyPlanView passes Android platform override through MyPlanProfileWorkbench into rule editor', (tester) async {
    final repo = _FakeMainRepository(workspaceMode: 'advanced');
    final profileRepo = _FakeProfileRepository([
      const MyPlanRoutingProfile(
        id: 'p_android',
        slug: 'default',
        name: '移动分流',
        isDefault: true,
        rules: [],
      ),
    ]);
    final container = buildContainer(
      tester,
      repo: repo,
      profileRepo: profileRepo,
    );
    await pumpAndSignIn(
      tester,
      container,
      isDesktop: false,
      isAndroid: true,
    );
    await tapVisible(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('my_plan_segmented_tabs')),
        matching: find.text('规则'),
      ),
    );
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_add_rule_btn')));
    await tapVisible(tester, find.byKey(const ValueKey('my_plan_rule_type_select')));

    expect(find.text('桌面进程'), findsNothing);
    expect(find.text('Android 应用'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
