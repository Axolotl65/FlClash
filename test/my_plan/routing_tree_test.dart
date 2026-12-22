import 'dart:convert';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/my_plan/forms.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/plan_sections.dart';
import 'package:fl_clash/my_plan/port_state.dart';
import 'package:fl_clash/my_plan/ports.dart';
import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:fl_clash/my_plan/profile_strings.dart';
import 'package:fl_clash/my_plan/routing_cloud_rules_section.dart';
import 'package:fl_clash/my_plan/routing_outbound_sheets.dart';
import 'package:fl_clash/my_plan/routing_sheets.dart';
import 'package:fl_clash/my_plan/routing_strings.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:fl_clash/my_plan/routing_tree_view.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_app.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
  });

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    final target = tester.element(finder);
    final scrollable = Scrollable.maybeOf(target);
    if (scrollable != null) {
      await Scrollable.ensureVisible(target, alignment: 0.5);
      await tester.pumpAndSettle();
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      final center = tester.getCenter(finder);
      if (center.dy >= size.height || center.dy <= 0) {
        final toolBar = find.byType(SheetToolBar);
        final expandTarget = toolBar.evaluate().isNotEmpty
            ? toolBar.last
            : find.byElementPredicate((e) => identical(e, scrollable.context));
        await tester.fling(expandTarget, const Offset(0, -250), 2000);
        await tester.pumpAndSettle();
        await Scrollable.ensureVisible(tester.element(finder), alignment: 0.5);
        await tester.pumpAndSettle();
      }
    } else {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
    }
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  test('MyPlanRoutingTree serializes all 15 scenes, ignores legacy Apple/Microsoft, and parses optional admin_baseline', () {
    expect(myPlanRoutingTreeSceneKeys, hasLength(15));
    expect(myPlanNormalHiddenSceneKeys, hasLength(12));
    expect(myPlanRoutingTreeSceneKeys, [
      'AdBlock',
      'CN-Direct',
      'AI-Anthropic',
      'AI-OpenAI',
      'AI-Gemini',
      'AI-Others',
      'YouTube',
      'Google',
      'GitHub',
      'Academic',
      'CDN',
      'Telegram',
      'Social',
      'Media',
      'Games',
    ]);

    final raw = <String, Object?>{
      'default_outbound_id': 'ob-main',
      'cf_policy': {
        'effective_mode': 'force_global',
        'global_mode': 'force_global',
        'node_modes': {'edge_jp': 'force_global'},
        'custom_cidrs': ['198.51.100.0/24', '2606:4700:4700::/48'],
      },
      'outbound_profiles': [
        {
          'id': 'ob-main',
          'name': 'JP 主线',
          'entry_kind': 'managed',
          'entry_id': 'edge_jp',
          'protocol': 'xhttp-h3',
          'xhttp_mode': 'cf_cdn',
          'exit_mode': 'direct',
        },
        {
          'id': 'ob-us-egress',
          'name': 'US -> PH 落地',
          'entry_kind': 'managed',
          'entry_id': 'edge_us',
          'protocol': 'xhttp-cf',
          'xhttp_mode': 'remote_host',
          'exit_mode': 'egress',
          'exit_kind': 'managed',
          'exit_id': 'egress_ph',
        },
      ],
      'scenes': {
        'Apple': {'action': 'direct'},
        'Microsoft': {'action': 'direct'},
        'AI-Gemini': {
          'action': 'custom',
          'outbound_id': 'ob-us-egress',
        },
        'Media': {
          'action': 'direct',
        },
      },
      'admin_baseline': {
        'default_protocol': 'mieru',
        'default_exit_mode': 'direct',
        'scenes': {
          'Apple': {'action': 'direct'},
          'GitHub': {'action': 'direct'},
        },
        'updated_at': '2026-12-02T09:00:00Z',
      },
      'anthropic_guard': {
        'status': 'safe',
        'auto_blocked': false,
        'effective_action': 'proxy',
      },
      'updated_at': '2026-12-02T09:05:00Z',
    };
    final tree = MyPlanRoutingTree.fromJson(raw);
    expect(tree.defaultOutboundId, 'ob-main');
    expect(tree.cfPolicy.isSelectable, isTrue);
    expect(tree.cfPolicy.isForcedGlobal, isTrue);
    expect(tree.cfPolicy.customCfCidrs, [
      '198.51.100.0/24',
      '2606:4700:4700::/48',
    ]);
    expect(tree.defaultOutbound?.protocol, 'xhttp-h3');
    expect(tree.defaultOutbound?.xhttpMode, 'cf_cdn');
    expect(tree.outboundById('ob-us-egress')?.xhttpMode, 'remote_host');
    expect(tree.sceneOf('AdBlock').action, 'reject');
    expect(tree.sceneOf('CN-Direct').action, 'direct');
    expect(tree.scenes.containsKey('Apple'), isFalse);
    expect(tree.scenes.containsKey('Microsoft'), isFalse);
    expect(tree.sceneOf('AI-Gemini').action, 'custom');
    expect(tree.sceneOf('AI-Gemini').outboundId, 'ob-us-egress');
    expect(tree.sceneOf('Media').action, 'direct');
    expect(tree.sceneOf('GitHub').action, 'inherit');
    expect(tree.adminBaseline?.defaultProtocol, 'mieru');
    expect(tree.adminBaseline?.scenes.containsKey('Apple'), isFalse);
    expect(tree.adminBaseline?.sceneOf('GitHub').action, 'direct');
    expect(tree.updatedAt, '2026-12-02T09:05:00Z');

    // toPutJson omits read-only admin_baseline, anthropic_guard, and updated_at.
    final putEncoded = tree.toPutJson();
    expect(putEncoded.containsKey('admin_baseline'), isFalse);
    expect(putEncoded.containsKey('anthropic_guard'), isFalse);
    expect(putEncoded.containsKey('updated_at'), isFalse);
    expect((putEncoded['scenes'] as Map).keys, hasLength(15));

    final fullRoundTripped = MyPlanRoutingTree.fromJson(tree.toJson());
    expect(fullRoundTripped, tree);
    expect(fullRoundTripped.hashCode, tree.hashCode);

    // Backward compatibility: absent xhttp_mode and custom_cidrs stay empty and omitted in JSON.
    final legacyOb = MyPlanOutboundProfile.fromJson({
      'id': 'ob-legacy',
      'name': 'Legacy',
      'entry_kind': 'managed',
      'entry_id': 'edge_jp',
      'protocol': 'xhttp',
      'exit_mode': 'direct',
    });
    expect(legacyOb.xhttpMode, '');
    expect(legacyOb.toJson().containsKey('xhttp_mode'), isFalse);

    final defaultOb = MyPlanOutboundProfile.fromJson({
      'id': 'ob-default',
      'name': 'Default',
      'entry_kind': 'managed',
      'entry_id': 'edge_jp',
      'protocol': 'xhttp',
      'xhttp_mode': 'default',
      'exit_mode': 'direct',
    });
    expect(defaultOb.xhttpMode, 'default');
    expect(MyPlanOutboundProfile.fromJson(defaultOb.toJson()), defaultOb);

    final h3Ob = MyPlanOutboundProfile.fromJson({
      'id': 'ob-h3',
      'name': 'JP H3',
      'entry_kind': 'managed',
      'entry_id': 'edge_jp',
      'protocol': 'xhttp',
      'xhttp_mode': 'h3',
      'exit_mode': 'direct',
    });
    expect(kMyPlanOutboundXhttpModes, [
      'default',
      'local',
      'h3',
      'cf_cdn',
      'remote_host',
    ]);
    expect(h3Ob.protocol, 'xhttp');
    expect(h3Ob.xhttpMode, 'h3');
    expect(MyPlanOutboundProfile.fromJson(h3Ob.toJson()), h3Ob);
    expect(
      normalizeMyPlanOutboundDraftTransport(
        protocol: 'xhttp-h3',
        xhttpMode: '',
      ),
      (protocol: 'xhttp', xhttpMode: 'h3'),
    );
    expect(
      normalizeMyPlanOutboundDraftTransport(
        protocol: 'xhttp-cf',
        xhttpMode: 'local',
      ),
      (protocol: 'xhttp', xhttpMode: 'cf_cdn'),
    );
    expect(
      normalizeMyPlanOutboundDraftTransport(
        protocol: 'mieru',
        xhttpMode: 'h3',
      ),
      (protocol: 'mieru', xhttpMode: ''),
    );

    const legacyPolicy = MyPlanCfPolicy(
      effectiveMode: 'opt_in',
      globalMode: 'opt_in',
    );
    expect(legacyPolicy.customCfCidrs, isEmpty);
    expect(legacyPolicy.toJson().containsKey('custom_cidrs'), isFalse);
  });

  test('MyPlanSmartRouting round-trips extended fields with normalized defaults', () {
    const defaults = MyPlanSmartRouting();
    expect(defaults.proxyEntries, isEmpty);
    expect(defaults.stunPolicy, 'cn_direct_else_proxy');
    expect(defaults.cnGeoipMode, 'standard');
    expect(defaults.clientIpv6Enabled, isFalse);
    expect(defaults.privacyCheckIntervalHours, 24);

    final parsedInvalid = MyPlanSmartRouting.fromJson({
      'bypass_managed_node_ips': false,
      'ssh_port22_direct': false,
      'direct_entries': ['git.example.com', '  ', 'git.example.com'],
      'proxy_entries': ['api.example.com'],
      'stun_policy': 'unknown_stun',
      'cn_geoip_mode': 'unknown_geoip',
      'client_ipv6_enabled': true,
      'privacy_check_interval_hours': 999,
      'ai_routes': {'anthropic': 'direct'},
    });
    expect(parsedInvalid.bypassManagedNodeIps, isFalse);
    expect(parsedInvalid.sshPort22Direct, isFalse);
    expect(parsedInvalid.directEntries, ['git.example.com']);
    expect(parsedInvalid.proxyEntries, ['api.example.com']);
    expect(parsedInvalid.stunPolicy, 'cn_direct_else_proxy');
    expect(parsedInvalid.cnGeoipMode, 'standard');
    expect(parsedInvalid.clientIpv6Enabled, isTrue);
    expect(parsedInvalid.privacyCheckIntervalHours, 24);

    final roundTripped = MyPlanSmartRouting.fromJson({
      ...parsedInvalid
          .copyWith(
            stunPolicy: 'cn_direct_else_reject',
            cnGeoipMode: 'strict_geosite_only',
            privacyCheckIntervalHours: 168,
          )
          .toPutJson(),
    });
    expect(roundTripped.stunPolicy, 'cn_direct_else_reject');
    expect(roundTripped.cnGeoipMode, 'strict_geosite_only');
    expect(roundTripped.privacyCheckIntervalHours, 168);
  });

  testWidgets('picks only open plans and restores missing preferences', (
    tester,
  ) async {
    const plans = [
      MyPlanNodePlanOption(
        id: 'a',
        label: 'Standard',
        enabledForUsers: true,
        selected: true,
      ),
      MyPlanNodePlanOption(
        id: 'b',
        label: 'Backup',
        enabledForUsers: true,
        selected: false,
      ),
      MyPlanNodePlanOption(
        id: 'c',
        label: 'Private',
        enabledForUsers: false,
        selected: false,
      ),
    ];
    String? picked;
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        wrapInProviderScope: true,
        child: Scaffold(
          title: 'Connection plans',
          body: ListView(
            padding: const EdgeInsets.only(top: 90),
            children: [
              for (final node in [
                const MyPlanNodePlans(
                  nodeId: '1',
                  nodeName: 'Tokyo',
                  defaultPlanId: 'a',
                  plans: plans,
                ),
                const MyPlanNodePlans(
                  nodeId: '2',
                  nodeName: 'Osaka',
                  fixedPlanId: 'b',
                  plans: plans,
                ),
                MyPlanNodePlans(
                  nodeId: '3',
                  nodeName: 'Singapore',
                  plans: [plans.first],
                ),
                const MyPlanNodePlans(
                  nodeId: '4',
                  nodeName: 'Kyoto',
                  followsDefault: false,
                  hasMissingPlans: true,
                  plans: plans,
                ),
                MyPlanNodePlans(
                  nodeId: '5',
                  nodeName: 'Kobe',
                  defaultPlanId: 'a',
                  followsDefault: false,
                  plans: [
                    plans.first,
                    const MyPlanNodePlanOption(
                      id: 'b',
                      label: 'Disabled',
                      enabledForUsers: false,
                      selected: true,
                    ),
                  ],
                ),
              ])
                MyPlanConnectionPlanRow(
                  node: node,
                  onChanged: (value) => picked = value,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Fixed Backup'), findsOneWidget);
    expect(find.text('Standard'), findsNWidgets(2));
    expect(find.text('Disabled'), findsNothing);
    await tapVisible(tester, find.text('Reset'));
    expect(picked, '');
    await tapVisible(tester, find.text('Tokyo'));
    expect(find.text('Private'), findsNothing);
    await tapVisible(tester, find.text('Backup'));
    expect(picked, 'b');
    expect(find.text('Choose again'), findsOneWidget);
    await tapVisible(tester, find.text('Kyoto'));
    expect(find.text('Backup'), findsOneWidget);
    await tapVisible(tester, find.text('Default'));
    expect(picked, '');
  });

  testWidgets('restores defaults when all plans are disabled', (tester) async {
    const plans = [
      MyPlanNodePlanOption(
        id: 'a',
        label: 'Disabled',
        enabledForUsers: false,
        selected: false,
      ),
    ];
    String? picked;
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        wrapInProviderScope: true,
        child: Scaffold(
          title: 'Connection plans',
          body: ListView(
            padding: const EdgeInsets.only(top: 90),
            children: [
              for (final id in ['legacy', 'missing', 'default', 'fixed'])
                MyPlanConnectionPlanRow(
                  node: MyPlanNodePlans(
                    nodeId: id,
                    nodeName: id,
                    followsDefault: id == 'default' || id == 'fixed',
                    fixedPlanId: id == 'fixed' ? 'a' : null,
                    hasMissingPlans: id == 'missing',
                    plans: plans,
                  ),
                  onChanged: (value) => picked = '$id:$value',
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No available plans'), findsNWidgets(4));
    expect(find.text('Reset'), findsNWidgets(2));
    await tapVisible(tester, find.text('Reset').first);
    expect(picked, 'legacy:');
    await tapVisible(tester, find.text('Reset').last);
    expect(picked, 'missing:');
  });

  testWidgets(
    'Basic mode renders overview outbounds, AdBlock/YouTube/Media, and preserves hidden Advanced scene bindings',
    (tester) async {
      final saved = <MyPlanRoutingTree>[];
      var currentTree = MyPlanRoutingTree(
        defaultOutboundId: 'ob-hk',
        cfPolicy: const MyPlanCfPolicy(
          effectiveMode: 'opt_in',
          globalMode: 'opt_in',
        ),
        outboundProfiles: const [
          MyPlanOutboundProfile(
            id: 'ob-hk',
            name: 'HK 主线',
            entryKind: 'managed',
            entryId: 'edge_hk',
            protocol: 'xhttp-h3',
            exitMode: 'warp',
          ),
          MyPlanOutboundProfile(
            id: 'ob-jp',
            name: 'JP 备线',
            entryKind: 'managed',
            entryId: 'edge_jp',
            protocol: 'mieru',
            exitMode: 'direct',
          ),
        ],
        scenes: {
          for (final key in myPlanRoutingTreeSceneKeys)
            key: defaultMyPlanSceneRouteForKey(key),
          'GitHub': const MyPlanSceneRoute(
            action: 'custom',
            outboundId: 'ob-jp',
          ),
          'AI-OpenAI': const MyPlanSceneRoute(
            action: 'custom',
            outboundId: 'ob-hk',
          ),
        },
        nodeOptions: const [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_hk',
            name: 'HK Edge',
            role: 'edge',
            supportsWarp: true,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
          ),
        ],
      );
      const nodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_hk',
          name: 'HK Edge',
          role: 'edge',
          healthSummary: 'good',
        ),
        MyPlanNodeSummary(
          nodeId: 'edge_jp',
          name: 'JP Edge',
          role: 'edge',
          healthSummary: 'good',
        ),
      ];

      tester.view.physicalSize = const Size(400, 840);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: StatefulBuilder(
              builder: (context, setState) => ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: currentTree,
                    nodes: nodes,
                    isAdvancedMode: false,
                    onSaveTree: (next) async {
                      saved.add(next);
                      setState(() => currentTree = next);
                      return true;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('分流概览'), findsOneWidget);
      expect(find.byKey(const Key('narrow_outbound_ob-hk')), findsOneWidget);
      expect(find.byKey(const Key('narrow_outbound_ob-jp')), findsOneWidget);
      expect(find.text('广告拦截'), findsOneWidget);
      expect(find.text('YouTube'), findsOneWidget);
      expect(find.text('流媒体'), findsOneWidget);
      expect(find.byKey(const Key('narrow_admin_managed_summary')), findsOneWidget);
      expect(find.byKey(const Key('narrow_scene_GitHub')), findsNothing);

      // Switch default outbound chip to JP 备线.
      await tapVisible(tester, find.byKey(const Key('routing_default_chip_ob-jp')));
      expect(saved.last.defaultOutboundId, 'ob-jp');
      expect(saved.last.sceneOf('AI-OpenAI').outboundId, 'ob-hk');
      expect(saved.last.sceneOf('GitHub').outboundId, 'ob-jp');

      // Bind YouTube to ob-hk via MyPlanSceneRouteSheet.
      await tapVisible(tester, find.byKey(const Key('narrow_basic_YouTube_custom')));
      expect(find.byType(MyPlanSceneRouteSheet), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('scene_sheet_YouTube_outbound_ob-hk')));
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));
      expect(saved.last.sceneOf('YouTube').action, 'custom');
      expect(saved.last.sceneOf('YouTube').outboundId, 'ob-hk');
      expect(saved.last.sceneOf('GitHub').outboundId, 'ob-jp');

      // Switch Media to direct inline without opening sheet.
      await tapVisible(tester, find.byKey(const Key('narrow_basic_Media_direct')));
      expect(saved.last.sceneOf('Media').action, 'direct');
    },
  );

  testWidgets(
    'Advanced mode allows multiple OutboundProfiles per node, adding new OutboundProfile, and clean rule outbound binding',
    (tester) async {
      final saved = <MyPlanRoutingTree>[];
      var currentTree = const MyPlanRoutingTree(
        defaultOutboundId: 'ob-jp-direct',
        cfPolicy: MyPlanCfPolicy(
          effectiveMode: 'opt_in',
          globalMode: 'opt_in',
        ),
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-jp-direct',
            name: 'JP 直连',
            entryKind: 'managed',
            entryId: 'edge_jp',
            protocol: 'xhttp',
            exitMode: 'direct',
          ),
          MyPlanOutboundProfile(
            id: 'ob-jp-warp',
            name: 'JP WARP',
            entryKind: 'managed',
            entryId: 'edge_jp',
            protocol: 'mieru',
            exitMode: 'warp',
          ),
        ],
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
      const nodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_jp',
          name: 'JP Edge',
          role: 'edge',
          healthSummary: 'good',
        ),
        MyPlanNodeSummary(
          nodeId: 'egress_ph',
          name: 'PH Egress',
          role: 'egress',
          healthSummary: 'good',
        ),
      ];

      tester.view.physicalSize = const Size(420, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: StatefulBuilder(
              builder: (context, setState) => ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: currentTree,
                    nodes: nodes,
                    isAdvancedMode: true,
                    onSaveTree: (next) async {
                      saved.add(next);
                      setState(() => currentTree = next);
                      return true;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('分流概览'), findsOneWidget);
      expect(find.byKey(const Key('narrow_outbound_ob-jp-direct')), findsOneWidget);
      expect(find.byKey(const Key('narrow_outbound_ob-jp-warp')), findsOneWidget);
      // Folders start collapsed by default; expand them to inspect all 15 scenes.
      for (final sceneKey in myPlanRoutingTreeSceneKeys) {
        expect(find.byKey(Key('narrow_scene_$sceneKey')), findsNothing);
      }
      for (final folderId in const [
        'basic_cn',
        'ai_overseas',
        'google_services',
        'work_dev',
        'social_media',
      ]) {
        await tapVisible(tester, find.byKey(Key('narrow_folder_$folderId')));
      }
      for (final sceneKey in myPlanRoutingTreeSceneKeys) {
        expect(find.byKey(Key('narrow_scene_$sceneKey')), findsOneWidget);
      }

      // Add a 3rd OutboundProfile on the same managed entry (JP -> PH Egress).
      await tapVisible(tester, find.byKey(const Key('routing_add_outbound_button')));
      expect(find.byType(MyPlanOutboundProfileSheet), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('outbound_sheet_name_input')),
        'JP -> PH 落地',
      );
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_mode')));
      await tapVisible(tester, find.text('落地中继').last);
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_managed_egress_ph')));
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));

      expect(saved.last.outboundProfiles, hasLength(3));
      final addedOb = saved.last.outboundProfiles.last;
      expect(addedOb.name, 'JP -> PH 落地');
      expect(addedOb.entryId, 'edge_jp');
      expect(addedOb.exitMode, 'egress');
      expect(addedOb.exitId, 'egress_ph');

      // Bind AI-OpenAI via MyPlanSceneRouteSheet without any inline protocol/exit controls.
      await tapVisible(tester, find.byKey(const Key('narrow_scene_AI-OpenAI')));
      expect(find.byType(MyPlanSceneRouteSheet), findsOneWidget);
      expect(find.byKey(const Key('outbound_sheet_protocol')), findsNothing);
      await tapVisible(tester, find.byKey(const Key('scene_sheet_AI-OpenAI_action_custom')));
      await tapVisible(tester, find.byKey(Key('scene_sheet_AI-OpenAI_outbound_${addedOb.id}')));
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));

      expect(saved.last.sceneOf('AI-OpenAI').action, 'custom');
      expect(saved.last.sceneOf('AI-OpenAI').outboundId, addedOb.id);
    },
  );

  testWidgets('client chain keeps a legacy SS plan on an authorized edge', (tester) async {
    const entry = MyPlanNodePlanOption(
      id: 'xhttp', label: 'XHTTP', userProtocol: 'xhttp',
      enabledForUsers: true, selected: true,
    );
    const legacy = MyPlanNodePlanOption(
      id: 'ss-plan', label: 'Legacy SS', enabledForUsers: true, selected: false,
    );
    const other = MyPlanNodePlanOption(
      id: 'ss2', label: 'Other SS', userProtocol: 'shadowsocks',
      enabledForUsers: true, selected: true,
    );
    await tester.pumpWidget(TestApp(
      wrapInProviderScope: true,
      locale: const Locale('zh'),
      child: MyPlanClientChainFormSheet(
        session: MyPlanSession(
          server: Uri.parse('https://example.com'), username: 'example',
          userAccessToken: '', plan: null,
        ),
        initialChain: const MyPlanClientChain(
          enabled: true, entryNodeId: 'a', entryPlanId: 'xhttp',
          exitNodeId: 'b', exitPlanId: 'ss-plan',
        ),
        nodePlans: const [
          MyPlanNodePlans(nodeId: 'a', nodeName: 'Entry A', role: 'edge',
            canActAsEgress: true, plans: [entry], exitPlanOptions: [legacy]),
          MyPlanNodePlans(nodeId: 'c', nodeName: 'Entry C', role: 'edge',
            plans: [legacy]),
          MyPlanNodePlans(nodeId: 'b', nodeName: 'Exit B', role: 'edge',
            canActAsEgress: true, plans: [], exitPlanOptions: [other, legacy]),
          MyPlanNodePlans(nodeId: 'ph', nodeName: 'PH', role: 'egress',
            canActAsEgress: true, plans: [], exitPlanOptions: [other]),
        ],
        isAdvancedMode: true,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Legacy SS'), findsOneWidget);
    await tapVisible(tester, find.text('Exit B'));
    expect(find.text('PH'), findsOneWidget);
    expect(find.text('Entry C'), findsNothing);
    expect(find.text('Entry A'), findsOneWidget);
  });

  testWidgets(
    'MyPlanOutboundProfileSheet supports dual-role entries, cfPolicy off, external no-WARP, and HTTP exit rules',
    (tester) async {
      const nodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_us',
          name: 'US Edge',
          role: 'edge',
          healthSummary: 'good',
          canActAsEgress: true,
          hasSocks5Egress: true,
        ),
        MyPlanNodeSummary(
          nodeId: 'egress_ph',
          name: 'PH Egress',
          role: 'egress',
          healthSummary: 'good',
        ),
      ];
      const externalNodes = [
        MyPlanExternalNode(
          id: 'ext_http',
          name: 'Corporate HTTP',
          protocol: 'http',
          server: 'http.example.com',
          port: 8080,
          canActAsEgress: true,
        ),
        MyPlanExternalNode(
          id: 'ext_hy2',
          name: 'Tokyo Hy2',
          protocol: 'hysteria2',
          server: 'hy2.example.com',
          port: 443,
          canActAsEgress: true,
        ),
        MyPlanExternalNode(
          id: 'ext_trojan',
          name: 'SG Trojan',
          protocol: 'trojan',
          server: 'trojan.example.com',
          port: 443,
          canActAsEgress: true,
        ),
      ];
      const tree = MyPlanRoutingTree(
        cfPolicy: MyPlanCfPolicy(effectiveMode: 'off', globalMode: 'off'),
        externalNodes: externalNodes,
      );

      await tester.pumpWidget(
        const TestApp(
          wrapInProviderScope: true,
          locale: Locale('zh'),
          child: MyPlanOutboundProfileSheet(
            tree: tree,
            nodes: nodes,
            externalNodes: externalNodes,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Managed egress-only node must never appear as entry.
      expect(find.byKey(const Key('outbound_sheet_managed_entry_egress_ph')), findsNothing);
      expect(find.byKey(const Key('outbound_sheet_managed_entry_edge_us')), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_mode')));
      await tapVisible(tester, find.text('落地中继').last);
      expect(find.byKey(const Key('outbound_sheet_exit_managed_edge_us')), findsNothing);
      expect(find.byKey(const Key('outbound_sheet_exit_managed_egress_ph')), findsOneWidget);

      expect(find.byKey(const Key('outbound_sheet_protocol')), findsNothing);

      // Switch to external entry -> protocol hidden & WARP disabled.
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_entry_kind')));
      await tapVisible(tester, find.text('外部节点').last);
      expect(find.byKey(const Key('outbound_sheet_protocol')), findsNothing);

      // Non-HTTP external entry shows clean direct/egress hint without mentioning WARP.
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_external_entry_ext_trojan')));
      expect(find.text('外部节点作为入口时支持直连出海或落地中继'), findsOneWidget);
      expect(find.textContaining('WARP'), findsNothing);

      // HTTP external entry shows exit restriction hint and blocks managed & UDP/QUIC exits.
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_external_entry_ext_http')));
      expect(find.textContaining('HTTP 外部入口无法承载 UDP/QUIC'), findsOneWidget);
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_mode')));
      expect(find.text('CF WARP'), findsNothing);
      await tapVisible(tester, find.text('落地中继').last);

      expect(find.byKey(const Key('outbound_sheet_exit_managed_egress_ph')), findsNothing);
      expect(find.byKey(const Key('outbound_sheet_exit_external_ext_hy2')), findsNothing);
      expect(find.byKey(const Key('outbound_sheet_exit_external_ext_trojan')), findsOneWidget);
    },
  );

  testWidgets(
    'MyPlanOutboundProfileSheet preserves legacy preferences without protocol controls when editing',
    (tester) async {
      const nodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_jp',
          name: 'JP Edge',
          role: 'edge',
          healthSummary: 'good',
        ),
      ];
      const tree = MyPlanRoutingTree(
        cfPolicy: MyPlanCfPolicy(effectiveMode: 'opt_in', globalMode: 'opt_in'),
      );
      MyPlanOutboundProfileEditResult? savedResult;
      MyPlanOutboundProfile? editingProfile;

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                savedResult = await Navigator.of(context)
                    .push<MyPlanOutboundProfileEditResult>(
                      HostPageRoute(
                        builder: (_) => MyPlanOutboundProfileSheet(
                          tree: tree,
                          nodes: nodes,
                          initialProfile: editingProfile,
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

      expect(find.byKey(const Key('outbound_sheet_protocol')), findsNothing);
      expect(find.byKey(const Key('outbound_sheet_xhttp_mode')), findsNothing);
      Navigator.of(
        tester.element(find.byType(MyPlanOutboundProfileSheet)),
      ).pop();
      await tester.pumpAndSettle();

      // Legacy xhttp-h3 maps transparently to xhttp + h3 (HTTP/3) on edit.
      savedResult = null;
      editingProfile = const MyPlanOutboundProfile(
        id: 'ob-legacy-h3',
        name: 'Legacy H3',
        entryKind: 'managed',
        entryId: 'edge_jp',
        protocol: 'xhttp-h3',
        exitMode: 'direct',
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('XHTTP'), findsNothing);
      expect(find.text('HTTP/3'), findsNothing);
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));
      expect(savedResult?.profile.protocol, 'xhttp');
      expect(savedResult?.profile.xhttpMode, 'h3');

      // Legacy contradictory xhttp-cf + local maps transparently to xhttp + cf_cdn on edit.
      savedResult = null;
      editingProfile = const MyPlanOutboundProfile(
        id: 'ob-legacy-cf',
        name: 'Legacy CF',
        entryKind: 'managed',
        entryId: 'edge_jp',
        protocol: 'xhttp-cf',
        xhttpMode: 'local',
        exitMode: 'direct',
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('XHTTP'), findsNothing);
      expect(find.text('CF 代理'), findsNothing);
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));
      expect(savedResult?.profile.protocol, 'xhttp');
      expect(savedResult?.profile.xhttpMode, 'cf_cdn');

      // A saved preference does not establish the active transport.
      late MyPlanRoutingStrings zhStrings;
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Builder(
            builder: (context) {
              zhStrings = myPlanRoutingStrings(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final summary = describeMyPlanOutboundChainSummary(
        const MyPlanOutboundProfile(
          id: 'ob-h3-summary',
          name: 'H3 Line',
          entryKind: 'managed',
          entryId: 'edge_jp',
          protocol: 'xhttp',
          xhttpMode: 'h3',
          exitMode: 'direct',
        ),
        nodes: nodes,
        externalNodes: const [],
        strings: zhStrings,
      );
      expect(summary, isNot(contains('XHTTP')));
    },
  );

  testWidgets('MyPlanExclusivePortsSection renders 规则端口 + 强制全局 + 强制直连 without rule/exceptions, updates mixedPort, and ignores unused legacy rulePort', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: Consumer(
              builder: (context, ref, _) {
                final ports = ref.watch(myPlanPortSettingsProvider);
                return ListView(
                  children: [
                    MyPlanExclusivePortsSection(
                      ports: ports,
                      isAdvancedMode: false,
                      onToggle: (_, _) {},
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('exclusive_port_row_mixed')), findsOneWidget);
    expect(find.byKey(const Key('exclusive_port_row_global')), findsOneWidget);
    expect(find.byKey(const Key('exclusive_port_row_direct')), findsOneWidget);
    expect(find.byKey(const Key('exclusive_port_row_rule')), findsNothing);
    expect(
      find.byKey(const Key('exclusive_ports_exceptions_toggle')),
      findsNothing,
    );
    expect(find.text('规则端口'), findsOneWidget);
    expect(find.text('127.0.0.1:7890'), findsOneWidget);
    expect(
      find.text('强制全局与强制直连无视一切配置，其中强制全局始终走默认代理配置。'),
      findsOneWidget,
    );

    // Reject conflicts against globalPort/other active core ports and out-of-range ports on 规则端口.
    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(socksPort: 7895));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('exclusive_port_row_mixed')));
    await tester.pumpAndSettle();
    final mixedField = find.descendant(
      of: find.byType(InputDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(mixedField.first, '17891');
    await tester.pumpAndSettle();
    expect(find.text(currentAppLocalizations.portConflictTip), findsOneWidget);

    await tester.enterText(mixedField.first, '7895');
    await tester.pumpAndSettle();
    expect(find.text(currentAppLocalizations.portConflictTip), findsOneWidget);

    await tester.enterText(mixedField.first, '0');
    await tester.pumpAndSettle();
    expect(find.text('规则端口 必须在 1 到 65535 之间'), findsOneWidget);

    // Valid mixedPort updates patchClashConfigProvider.mixedPort directly.
    await tester.enterText(mixedField.first, '8890');
    final dialogCtx = tester.element(find.byType(InputDialog));
    await tester.tap(find.text(UiLocalizations.of(dialogCtx).submit));
    await tester.pumpAndSettle();
    expect(container.read(patchClashConfigProvider).mixedPort, 8890);
    expect(find.text('127.0.0.1:8890'), findsOneWidget);

    // Editing globalPort to legacy unused rulePort (17892) succeeds without false conflict.
    await tester.tap(find.byKey(const Key('exclusive_port_row_global')));
    await tester.pumpAndSettle();
    final globalField = find.descendant(
      of: find.byType(InputDialog),
      matching: find.byType(EditableText),
    );
    await tester.enterText(globalField.first, '17892');
    final globalDialogCtx = tester.element(find.byType(InputDialog));
    await tester.tap(find.text(UiLocalizations.of(globalDialogCtx).submit));
    await tester.pumpAndSettle();
    expect(container.read(myPlanPortSettingsProvider).globalPort, 17892);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MyPlanAndroidGlobalOverrideSheet configures mode, exceptions, and sync toggle', (
    tester,
  ) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(
          locale: Locale('zh'),
          child: MyPlanAndroidGlobalOverrideSheet(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const Key('android_override_mode_global_with_exceptions')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('android_global_direct_exceptions_field')),
      'bank.example.com\n192.168.0.0/16',
    );
    await tester.tap(find.byTooltip(currentAppLocalizations.save));
    await tester.pumpAndSettle();

    final local = container.read(myPlanPortSettingsProvider).localRouting;
    expect(local.androidGlobalOverride, 'global_with_exceptions');
    expect(local.androidGlobalDirectExceptions, [
      'bank.example.com',
      '192.168.0.0/16',
    ]);
  });

  testWidgets(
    'Highlights AI-Anthropic auto-block with error styling & reason on both canvas and sheet, and supports outbound backup ordering & cloud rule CRUD',
    (tester) async {
      final saved = <MyPlanRoutingTree>[];
      var currentTree = const MyPlanRoutingTree(
        defaultOutboundId: 'ob-jp-ph',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-jp-ph',
            name: 'JP -> PH 落地',
            entryKind: 'managed',
            entryId: 'edge_jp',
            protocol: 'xhttp',
            exitMode: 'egress',
            exitKind: 'managed',
            exitId: 'egress_ph',
            egressFallbackEnabled: true,
          ),
        ],
        scenes: {
          'AI-Anthropic': MyPlanSceneRoute(
            action: 'custom',
            outboundId: 'ob-jp-ph',
          ),
        },
        customRuleGroups: [
          MyPlanCustomRuleGroup(
            id: 'hosted-claude-srs',
            name: 'Hosted Claude',
            parentGroup: 'ai',
            format: 'srs',
            behavior: 'domain',
            url: 'https://plane.example.com/hosted-artifacts/rules/anthropic.srs',
            action: 'inherit',
          ),
        ],
        anthropicGuard: MyPlanAnthropicGuard(
          status: 'blocked_unsafe',
          autoBlocked: true,
          reason: '所选出站开启了故障转移，已自动阻止 Claude 出海',
          effectiveAction: 'reject',
        ),
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            canActAsEgress: false,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_us',
            name: 'US Edge',
            role: 'edge',
            canActAsEgress: true,
            hasSocks5Egress: true,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_sg',
            name: 'SG Edge',
            role: 'edge',
            canActAsEgress: true,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'egress_ph',
            name: 'PH Egress',
            role: 'egress',
            canActAsEgress: true,
          ),
        ],
      );

      tester.view.physicalSize = const Size(1080, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: StatefulBuilder(
              builder: (context, setState) => ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: currentTree,
                    nodes: const [],
                    isAdvancedMode: true,
                    onSaveTree: (next) async {
                      saved.add(next);
                      setState(() => currentTree = next);
                      return true;
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Folders start collapsed by default; expand ai_overseas to inspect AI-Anthropic.
      expect(find.byKey(const Key('canvas_folder_ai_overseas')), findsOneWidget);
      expect(find.byKey(const Key('canvas_scene_AI-Anthropic')), findsNothing);
      await tapVisible(tester, find.byKey(const Key('canvas_folder_ai_overseas')));

      // Auto-blocked AI-Anthropic highlights with badge + reason on desktop canvas.
      expect(find.byKey(const Key('canvas_scene_AI-Anthropic')), findsOneWidget);
      expect(find.text('已自动拦截'), findsOneWidget);
      expect(
        find.text('所选出站开启了故障转移，已自动阻止 Claude 出海'),
        findsOneWidget,
      );

      // Opening AI-Anthropic shows MyPlanAnthropicBlockedCallout inside MyPlanSceneRouteSheet.
      await tapVisible(tester, find.byKey(const Key('canvas_scene_AI-Anthropic')));
      expect(
        find.byKey(const Key('scene_sheet_AI-Anthropic_blocked_callout')),
        findsOneWidget,
      );
      expect(find.text('Claude (Anthropic) 已触发防风控自动拦截'), findsOneWidget);
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));

      // Edit OutboundProfile backup exits & reorder US Edge before SG Edge.
      await tapVisible(tester, find.byKey(const Key('canvas_edit_outbound_ob-jp-ph')));
      expect(find.byType(MyPlanOutboundProfileSheet), findsOneWidget);
      final obScrollable = find.descendant(
        of: find.byType(FormPage),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('outbound_sheet_backup_add_managed_edge_sg')),
        150,
        scrollable: obScrollable,
      );
      await tapVisible(
        tester,
        find.byKey(const Key('outbound_sheet_backup_add_managed_edge_sg')),
      );
      await tapVisible(
        tester,
        find.byKey(const Key('outbound_sheet_backup_add_managed_edge_us')),
      );
      await tapVisible(
        tester,
        find.byKey(const Key('outbound_sheet_backup_up_managed_edge_us')),
      );
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));

      expect(saved.last.outboundProfiles.single.fallbackExits, const [
        MyPlanFallbackExitRef(kind: 'managed', id: 'edge_us'),
        MyPlanFallbackExitRef(kind: 'managed', id: 'edge_sg'),
      ]);

      // Cloud custom rule sets section allows creating & saving a new cloud rule group.
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              children: [
                MyPlanCloudRuleSetsSection(
                  tree: currentTree,
                  nodes: const [],
                  onSaveTree: (next) async {
                    saved.add(next);
                    return true;
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tapVisible(tester, find.byKey(const Key('cloud_rule_add_button')));
      expect(find.byType(MyPlanCloudRuleGroupSheet), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('cloud_rule_sheet_name_input')),
        'Dev Domains',
      );
      await tester.enterText(
        find.byKey(const Key('cloud_rule_sheet_url_input')),
        'https://rules.example.com/dev.mrs',
      );
      await tapVisible(tester, find.byKey(const Key('cloud_rule_sheet_action_custom')));
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));

      expect(saved.last.customRuleGroups, hasLength(2));
      expect(saved.last.customRuleGroups.last.name, 'Dev Domains');
      expect(saved.last.customRuleGroups.last.format, 'mrs');
      expect(saved.last.customRuleGroups.last.outboundId, 'ob-jp-ph');
    },
  );

  testWidgets(
    'MyPlanExternalNodesSheet and MyPlanExternalNodeFormSheet support 9 protocols, masked creds, and 409 error feedback',
    (tester) async {
      var nodes = <MyPlanExternalNode>[
        const MyPlanExternalNode(
          id: 'ext_1',
          name: 'Tokyo Hy2',
          protocol: 'hysteria2',
          server: 'hy2.example.com',
          port: 443,
          canActAsEgress: true,
          hasCredentials: true,
          credentialHint: '***1234',
        ),
      ];

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: MyPlanExternalNodesSheet(
            initialNodes: nodes,
            onCreate: (input) async {
              final created = MyPlanExternalNode(
                id: 'ext_created',
                name: input.name,
                protocol: input.protocol,
                server: input.server,
                port: input.port,
                canActAsEgress: input.canActAsEgress,
                params: input.params,
                hasCredentials: true,
              );
              nodes = [...nodes, created];
              return created;
            },
            onUpdate: (id, input) async => MyPlanExternalNode(
              id: id,
              name: input.name,
              protocol: input.protocol,
              server: input.server,
              port: input.port,
              canActAsEgress: input.canActAsEgress,
              params: input.params,
              hasCredentials: true,
            ),
            onDelete: (id) async {
              if (id == 'ext_1') {
                throw StateError('external_node_in_use');
              }
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Existing external node delete failure displays ErrorBanner cleanly.
      await tapVisible(tester, find.byKey(const Key('external_node_delete_ext_1')));
      expect(find.byType(ErrorBanner), findsWidgets);

      // Edit existing external node: shows masked credential hint and keeps replaceCredentials off initially.
      await tapVisible(tester, find.byKey(const Key('external_node_item_ext_1')));
      await tester.scrollUntilVisible(
        find.text('已存凭据：***1234'),
        150,
        scrollable: find.descendant(
          of: find.byType(FormPage),
          matching: find.byType(Scrollable),
        ).first,
      );
      expect(find.text('已存凭据：***1234'), findsOneWidget);
      expect(find.byKey(const Key('external_node_password_input')), findsNothing);
      await tapVisible(tester, find.byKey(const Key('external_node_replace_creds_toggle')));
      final extEditScrollable = find.descendant(
        of: find.byType(FormPage),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('external_node_password_input')),
        150,
        scrollable: extEditScrollable,
      );
      expect(find.byKey(const Key('external_node_password_input')), findsOneWidget);
      Navigator.of(
        tester.element(find.byType(MyPlanExternalNodeFormSheet)),
      ).pop();
      await tester.pumpAndSettle();

      // Create new WireGuard external node verifying protocol-specific fields.
      await tapVisible(tester, find.byKey(const Key('external_nodes_add_button')));
      await tester.enterText(
        find.byKey(const Key('external_node_name_input')),
        'Office WG',
      );
      await tapVisible(tester, find.byKey(const Key('external_node_protocol_option')));
      await tapVisible(tester, find.text('WireGuard').last);
      expect(find.text('51820'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('external_node_server_input')),
        'wg.example.com',
      );
      final wgScrollable = find.descendant(
        of: find.byType(FormPage),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('external_node_wg_privkey_input')),
        150,
        scrollable: wgScrollable,
      );
      await tester.enterText(
        find.byKey(const Key('external_node_wg_privkey_input')),
        'privkey-abc',
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('external_node_wg_addr_input')),
        150,
        scrollable: wgScrollable,
      );
      await tester.enterText(
        find.byKey(const Key('external_node_wg_addr_input')),
        '10.0.0.2/32',
      );
      await tester.scrollUntilVisible(
        find.byKey(const Key('external_node_wg_pubkey_input')),
        150,
        scrollable: wgScrollable,
      );
      await tester.enterText(
        find.byKey(const Key('external_node_wg_pubkey_input')),
        'pubkey-xyz',
      );
      await tester.tap(find.byTooltip(currentAppLocalizations.save));
      await tester.pumpAndSettle();

      expect(find.text('Office WG'), findsOneWidget);
      expect(find.textContaining('wg.example.com:51820'), findsOneWidget);
    },
  );

  testWidgets(
    'switches between narrow progressive tree-flow (<720px) and wide Mind-Map canvas (>=720px) without overflow',
    (tester) async {
      const nodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_hk',
          name: 'HK Edge',
          role: 'edge',
          healthSummary: 'good',
        ),
        MyPlanNodeSummary(
          nodeId: 'egress_ph',
          name: 'PH Egress',
          role: 'egress',
          healthSummary: 'good',
        ),
      ];
      const tree = MyPlanRoutingTree(
        defaultOutboundId: 'ob-hk',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-hk',
            name: 'HK 主线',
            entryId: 'edge_hk',
          ),
        ],
      );

      for (final isAdvanced in [false, true]) {
        // Narrow viewport (< 720px)
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(
          TestApp(
            wrapInProviderScope: true,
            locale: const Locale('zh'),
            child: Scaffold(
              title: 'Test',
              body: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  MyPlanRoutingTreeSection(
                    tree: tree,
                    nodes: nodes,
                    isAdvancedMode: isAdvanced,
                    onSaveTree: (_) async => true,
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('routing_mindmap_narrow')), findsOneWidget);
        expect(find.byKey(const Key('routing_mindmap_canvas')), findsNothing);
        expect(tester.takeException(), isNull);

        // Wide viewport (>= 720px)
        tester.view.physicalSize = const Size(1080, 820);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('routing_mindmap_canvas')), findsOneWidget);
        expect(find.byKey(const Key('routing_mindmap_narrow')), findsNothing);
        expect(tester.takeException(), isNull);
      }

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    },
  );

  testWidgets('ListItem.options labels stay within 16 display-unit budget to prevent ellipsis clipping', (
    tester,
  ) async {
    int displayUnits(String text) {
      var units = 0;
      for (final rune in text.runes) {
        units += rune > 0x7F ? 2 : 1;
      }
      return units;
    }

    for (final locale in [const Locale('zh'), const Locale('en')]) {
      late MyPlanRoutingStrings routingStrings;
      late MyPlanProfileStrings profileStrings;
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: locale,
          child: Builder(
            builder: (context) {
              routingStrings = myPlanRoutingStrings(context);
              profileStrings = myPlanProfileStrings(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final isZh = locale.languageCode == 'zh';

      final optionLabels = <String>[
        for (final policy in myPlanStunPolicies)
          routingStrings.stunPolicyLabel(policy),
        for (final mode in myPlanCnGeoipModes)
          routingStrings.cnGeoipModeLabel(mode),
        for (final hours in myPlanPrivacyCheckIntervals)
          routingStrings.privacyCheckIntervalLabel(hours),
        for (final mode in myPlanAndroidGlobalOverrides)
          routingStrings.androidGlobalModeLabel(mode),
        for (final mode in myPlanLocalAiModes)
          routingStrings.localAiModeLabel(mode),
        for (final route in ['follow_proxy', 'direct', 'reject'])
          routingStrings.globalAiRouteLabel(route, (id) => id),
        for (final type in myPlanProfileRuleTypes)
          profileStrings.ruleTypeChipLabel(type),
        profileStrings.noSpecificNode,
        for (final action in myPlanProfileRuleBuiltInActions)
          profileStrings.actionLabel(action, (id) => id),
        for (final kind in myPlanOutboundEntryKinds)
          formatMyPlanEntryKindLabel(kind, isZh: isZh),
        for (final proto in myPlanRoutingTreeProtocols)
          formatMyPlanProtocolLabel(proto),
        for (final mode in kMyPlanOutboundXhttpModes)
          formatMyPlanXhttpModeLabel(mode, isZh: isZh),
        for (final mode in myPlanRoutingTreeExitModes)
          formatMyPlanExitModeLabel(mode),
        for (final proto in myPlanExternalProtocols)
          formatMyPlanExternalProtocolLabel(proto),
        for (final net in myPlanExternalVlessNetworks)
          formatMyPlanExternalNetworkOptionLabel(net, isZh: isZh),
        for (final c in myPlanExternalVmessCiphers)
          formatMyPlanVmessCipherOptionLabel(c),
        for (final c in myPlanExternalSsCiphers)
          formatMyPlanSsCipherOptionLabel(c),
        for (final o in myPlanExternalHy2ObfsModes)
          formatMyPlanHy2ObfsOptionLabel(o, isZh: isZh),
        for (final cc in myPlanExternalTuicCongestionControllers)
          formatMyPlanTuicCcOptionLabel(cc, isZh: isZh),
        for (final mode in myPlanExternalTuicUdpRelayModes)
          formatMyPlanTuicUdpModeOptionLabel(mode, isZh: isZh),
        for (final fmt in myPlanCustomRuleFormats)
          formatMyPlanCustomRuleFormatLabel(fmt),
        for (final b in myPlanCustomRuleBehaviors)
          formatMyPlanCustomRuleBehaviorLabel(b, isZh: isZh),
        for (final pg in myPlanCustomRuleParentGroups)
          formatMyPlanParentGroupOptionLabel(pg, isZh: isZh),
      ];

      for (final label in optionLabels) {
        expect(
          displayUnits(label),
          lessThanOrEqualTo(16),
          reason:
              'Option label "$label" (${locale.languageCode}) exceeds 16 display units (_optionsValueMaxWidth=160px)',
        );
      }
    }
  });

  testWidgets(
    'displays node ping and traffic percentage without overflow on mindmap canvas, narrow tree, and MyPlanNodesSheet',
    (tester) async {
      const telemetryNodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_jp',
          name: 'JP Edge',
          role: 'edge',
          countryEmoji: '🇯🇵',
          healthSummary: 'good',
          statusText: '在线',
          recentPingMs: 42.3,
          trafficPercent: 24.0,
          billingMultiplierMillis: 1500,
        ),
        MyPlanNodeSummary(
          nodeId: 'egress_ph',
          name: 'PH Egress',
          role: 'egress',
          countryEmoji: '🇵🇭',
          healthSummary: 'good',
          statusText: '在线',
          recentPingMs: 85.0,
          bandwidthUsedBytes: 500,
          bandwidthQuotaBytes: 1000,
        ),
      ];
      const tree = MyPlanRoutingTree(
        defaultOutboundId: 'ob-jp',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-jp',
            name: 'JP 主线',
            entryId: 'edge_jp',
          ),
        ],
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'egress_ph',
            name: 'PH Egress',
            role: 'egress',
          ),
        ],
      );

      // Wide desktop mindmap canvas
      tester.view.physicalSize = const Size(1080, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                MyPlanRoutingTreeSection(
                  tree: tree,
                  nodes: telemetryNodes,
                  isAdvancedMode: true,
                  onSaveTree: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('routing_mindmap_canvas')), findsOneWidget);
      expect(find.text('延迟 42 ms / 流量 24%'), findsOneWidget);
      expect(find.text('延迟 85 ms / 流量 50%'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Narrow mobile tree view
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('routing_mindmap_narrow')), findsOneWidget);
      expect(find.text('延迟 42 ms / 流量 24%'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // MyPlanNodesSheet telemetry subtitle
      await tester.pumpWidget(
        const TestApp(
          wrapInProviderScope: true,
          locale: Locale('zh'),
          child: MyPlanNodesSheet(nodes: telemetryNodes),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('延迟 42 ms / 流量 24%'), findsOneWidget);
      expect(find.text('延迟 85 ms / 流量 50%'), findsOneWidget);
      expect(find.text('1.5x'), findsOneWidget);
      expect(find.text('1x'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'applies 3-tier threshold colors and protection badges on mindmap canvas, narrow tree, and MyPlanNodesSheet',
    (tester) async {
      const tieredNodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_normal',
          name: 'Normal Edge',
          role: 'edge',
          healthSummary: 'good',
          recentPingMs: 30,
          trafficPercent: 45,
        ),
        MyPlanNodeSummary(
          nodeId: 'edge_warn',
          name: 'Warn Edge',
          role: 'edge',
          healthSummary: 'good',
          recentPingMs: 60,
          trafficPercent: 75,
        ),
        MyPlanNodeSummary(
          nodeId: 'egress_danger',
          name: 'Danger Egress',
          role: 'egress',
          healthSummary: 'good',
          recentPingMs: 90,
          trafficPercent: 95,
          quotaProtectionState: 'hard_protect',
        ),
        MyPlanNodeSummary(
          nodeId: 'egress_throttled',
          name: 'Throttled Egress',
          role: 'egress',
          healthSummary: 'good',
          recentPingMs: 80,
          trafficPercent: 50,
          quotaProtectionState: 'throttled',
        ),
      ];
      const tree = MyPlanRoutingTree(
        defaultOutboundId: 'ob-warn',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-normal',
            name: 'Normal Line',
            entryId: 'edge_normal',
          ),
          MyPlanOutboundProfile(
            id: 'ob-warn',
            name: 'Warn Line',
            entryId: 'edge_warn',
          ),
        ],
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_normal',
            name: 'Normal Edge',
            role: 'edge',
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_warn',
            name: 'Warn Edge',
            role: 'edge',
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'egress_danger',
            name: 'Danger Egress',
            role: 'egress',
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'egress_throttled',
            name: 'Throttled Egress',
            role: 'egress',
          ),
        ],
      );

      Color? findSpanColor(InlineSpan span, String target) {
        if (span is TextSpan) {
          if (span.text == target) {
            return span.style?.color;
          }
          for (final child in span.children ?? const <InlineSpan>[]) {
            final found = findSpanColor(child, target);
            if (found != null) {
              return found;
            }
          }
        }
        return null;
      }

      Color? spanColorOf(String trafficPart) {
        for (final element in find.byType(RichText).evaluate()) {
          final rich = element.widget as RichText;
          final found = findSpanColor(rich.text, trafficPart);
          if (found != null) {
            return found;
          }
        }
        return null;
      }

      // Desktop mindmap canvas
      tester.view.physicalSize = const Size(1080, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                MyPlanRoutingTreeSection(
                  tree: tree,
                  nodes: tieredNodes,
                  isAdvancedMode: true,
                  onSaveTree: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final canvasCtx = tester.element(find.byKey(const Key('routing_mindmap_canvas')));
      final cs = canvasCtx.colorScheme;
      expect(spanColorOf('流量 45%'), cs.onSurfaceVariant);
      expect(spanColorOf('流量 75%'), cs.warning);
      expect(spanColorOf('流量 95%'), cs.error);
      expect(spanColorOf('流量 50%'), cs.error);
      expect(find.text('熔断'), findsOneWidget);
      expect(find.text('限速'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Narrow mobile tree view (360px)
      tester.view.physicalSize = const Size(360, 800);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('routing_mindmap_narrow')), findsOneWidget);
      expect(spanColorOf('流量 45%'), cs.onSurfaceVariant);
      expect(spanColorOf('流量 75%'), cs.warning);
      expect(tester.takeException(), isNull);

      // MyPlanNodesSheet
      await tester.pumpWidget(
        const TestApp(
          wrapInProviderScope: true,
          locale: Locale('zh'),
          child: MyPlanNodesSheet(nodes: tieredNodes),
        ),
      );
      await tester.pumpAndSettle();
      expect(spanColorOf('流量 45%'), cs.onSurfaceVariant);
      expect(spanColorOf('流量 75%'), cs.warning);
      expect(spanColorOf('流量 95%'), cs.error);
      expect(spanColorOf('流量 50%'), cs.error);
      expect(find.text('熔断'), findsOneWidget);
      expect(find.text('限速'), findsOneWidget);
      expect(find.byType(MyPlanNodeTelemetryText), findsNWidgets(4));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'routing folders start all-collapsed, persist across rebuilds/re-mounts via SharedPreferences, and fall back to {} on corrupt payloads',
    (tester) async {
      const tree = MyPlanRoutingTree(
        defaultOutboundId: 'ob-hk',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-hk',
            name: 'HK 主线',
            entryId: 'edge_hk',
          ),
        ],
        customRuleGroups: [
          MyPlanCustomRuleGroup(
            id: 'corp',
            name: 'Corp',
            format: 'srs',
            behavior: 'domain',
            url: 'https://rules.example.com/corp.srs',
          ),
        ],
      );
      const nodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_hk',
          name: 'HK Edge',
          role: 'edge',
          healthSummary: 'good',
        ),
      ];

      tester.view.physicalSize = const Size(1080, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Fresh launch -> all 6 folders collapsed by default.
      final container1 = ProviderContainer();
      addTearDown(container1.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container1,
          child: TestApp(
            locale: const Locale('zh'),
            child: Scaffold(
              title: 'Test',
              body: ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: tree,
                    nodes: nodes,
                    isAdvancedMode: true,
                    onSaveTree: (_) async => true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final folderId in kMyPlanRoutingFolderIds) {
        expect(find.byKey(Key('canvas_folder_$folderId')), findsOneWidget);
      }
      expect(find.byKey(const Key('canvas_scene_AdBlock')), findsNothing);
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsNothing);
      expect(find.byKey(const Key('canvas_custom_rule_corp')), findsNothing);
      expect(container1.read(myPlanRoutingExpandedGroupsProvider), isEmpty);

      // 2. Toggle two groups -> updates provider + persists JSON array to SharedPreferences.
      await tapVisible(tester, find.byKey(const Key('canvas_folder_ai_overseas')));
      await tapVisible(tester, find.byKey(const Key('canvas_folder_custom_rules')));
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsOneWidget);
      expect(find.byKey(const Key('canvas_custom_rule_corp')), findsOneWidget);
      expect(
        container1.read(myPlanRoutingExpandedGroupsProvider),
        {'ai_overseas', 'custom_rules'},
      );

      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(myPlanRoutingExpandedGroupsPrefKey);
      expect(stored, isNotNull);
      expect(jsonDecode(stored!), ['ai_overseas', 'custom_rules']);

      // 3. Simulated tab switch (unmount & remount in same ProviderContainer) restores immediately.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container1,
          child: const TestApp(
            locale: Locale('zh'),
            child: SizedBox.shrink(),
          ),
        ),
      );
      await tester.pump();
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container1,
          child: TestApp(
            locale: const Locale('zh'),
            child: Scaffold(
              title: 'Test',
              body: ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: tree,
                    nodes: nodes,
                    isAdvancedMode: true,
                    onSaveTree: (_) async => true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      // Synchronous frame 0 before settle: already restored from Riverpod mirror.
      expect(
        container1.read(myPlanRoutingExpandedGroupsProvider),
        {'ai_overseas', 'custom_rules'},
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsOneWidget);
      expect(find.byKey(const Key('canvas_custom_rule_corp')), findsOneWidget);

      // 4. Cold restart (fresh ProviderContainer) restores from SharedPreferences.
      final container2 = ProviderContainer();
      addTearDown(container2.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container2,
          child: TestApp(
            locale: const Locale('zh'),
            child: Scaffold(
              title: 'Test',
              body: ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: tree,
                    nodes: nodes,
                    isAdvancedMode: true,
                    onSaveTree: (_) async => true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        container2.read(myPlanRoutingExpandedGroupsProvider),
        {'ai_overseas', 'custom_rules'},
      );
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsOneWidget);

      // 5. Corrupt / abnormal SharedPreferences payloads fall back to {} and self-heal.
      expect(parseValidMyPlanExpandedGroups('not-json'), isNull);
      expect(parseValidMyPlanExpandedGroups('{"a":1}'), isNull);
      expect(parseValidMyPlanExpandedGroups('["ai_overseas","bogus"]'), isNull);
      expect(parseValidMyPlanExpandedGroups('[123]'), isNull);
      expect(parseValidMyPlanExpandedGroups(42), isNull);
      expect(parseValidMyPlanExpandedGroups(const ['ai_overseas']), isNull);

      SharedPreferences.setMockInitialValues({
        myPlanRoutingExpandedGroupsPrefKey: '["ai_overseas","unknown_folder"]',
      });
      final containerCorrupt = ProviderContainer();
      addTearDown(containerCorrupt.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerCorrupt,
          child: TestApp(
            locale: const Locale('zh'),
            child: Scaffold(
              title: 'Test',
              body: ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: tree,
                    nodes: nodes,
                    isAdvancedMode: true,
                    onSaveTree: (_) async => true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(containerCorrupt.read(myPlanRoutingExpandedGroupsProvider), isEmpty);
      expect(find.byKey(const Key('canvas_scene_AI-OpenAI')), findsNothing);
      final healedPrefs = await SharedPreferences.getInstance();
      expect(healedPrefs.getString(myPlanRoutingExpandedGroupsPrefKey), '[]');

      // 6. Storage exception falls back cleanly to {}.
      final containerError = ProviderContainer(
        overrides: [
          myPlanRoutingPreferencesLoaderProvider.overrideWithValue(
            () async => throw StateError('disk failure'),
          ),
        ],
      );
      addTearDown(containerError.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: containerError,
          child: TestApp(
            locale: const Locale('zh'),
            child: Scaffold(
              title: 'Test',
              body: ListView(
                children: [
                  MyPlanRoutingTreeSection(
                    tree: tree,
                    nodes: nodes,
                    isAdvancedMode: true,
                    onSaveTree: (_) async => true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(containerError.read(myPlanRoutingExpandedGroupsProvider), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'canvas renders restrained column headers, honest empty-outbound routing, multi-hop focus dimming, and hover focus',
    (tester) async {
      tester.view.physicalSize = const Size(1160, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Empty outbounds -> inherit scenes connect to outbound:empty (not DIRECT), with column headers.
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              children: [
                MyPlanRoutingTreeSection(
                  tree: const MyPlanRoutingTree(),
                  nodes: const [],
                  isAdvancedMode: false,
                  onSaveTree: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('核心场景'), findsOneWidget);
      expect(find.text('节点与策略'), findsOneWidget);
      expect(find.byKey(const Key('canvas_outbound_empty')), findsOneWidget);
      expect(find.byKey(const Key('canvas_terminal_direct')), findsOneWidget);
      expect(find.byKey(const Key('canvas_terminal_reject')), findsOneWidget);

      // Focus outbound:empty via hover -> YouTube/Media/admin_managed stay opaque (1.0), AdBlock/DIRECT dim (0.35).
      final emptyBox = find.byKey(const Key('canvas_outbound_empty'));
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      await gesture.moveTo(tester.getCenter(emptyBox));
      await tester.pumpAndSettle();

      double opacityOfCard(Key key) {
        final animated = tester.widget<AnimatedOpacity>(
          find
              .ancestor(
                of: find.byKey(key),
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        );
        return animated.opacity;
      }

      expect(opacityOfCard(const Key('canvas_outbound_empty')), 1.0);
      expect(opacityOfCard(const Key('canvas_scene_YouTube')), 1.0);
      expect(opacityOfCard(const Key('canvas_scene_Media')), 1.0);
      expect(opacityOfCard(const Key('canvas_admin_managed_summary')), 1.0);
      // AdBlock points to terminal:reject, NOT outbound:empty!
      expect(opacityOfCard(const Key('canvas_scene_AdBlock')), closeTo(0.35, 0.01));
      // DIRECT has zero incoming edges when outboundProfiles is empty!
      expect(opacityOfCard(const Key('canvas_terminal_direct')), closeTo(0.35, 0.01));
      expect(opacityOfCard(const Key('canvas_terminal_reject')), closeTo(0.35, 0.01));

      await gesture.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(opacityOfCard(const Key('canvas_scene_AdBlock')), 1.0);

      // 2. Advanced mode with multiple outbounds & exits -> column headers + click-to-focus multi-hop tracing.
      const advancedTree = MyPlanRoutingTree(
        defaultOutboundId: 'ob-hk',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-hk',
            name: 'HK 主线',
            entryId: 'edge_hk',
            exitMode: 'warp',
          ),
          MyPlanOutboundProfile(
            id: 'ob-jp',
            name: 'JP 落地',
            entryId: 'edge_jp',
            exitMode: 'egress',
            exitKind: 'managed',
            exitId: 'egress_ph',
          ),
        ],
        scenes: {
          'AI-OpenAI': MyPlanSceneRoute(action: 'custom', outboundId: 'ob-jp'),
        },
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_hk',
            name: 'HK Edge',
            role: 'edge',
            supportsWarp: true,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'egress_ph',
            name: 'PH Egress',
            role: 'egress',
            canActAsEgress: true,
          ),
        ],
      );

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              children: [
                MyPlanRoutingTreeSection(
                  tree: advancedTree,
                  nodes: const [],
                  isAdvancedMode: true,
                  onSaveTree: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('场景分组'), findsOneWidget);
      expect(find.text('节点与策略'), findsOneWidget);
      expect(find.text('出口去向'), findsOneWidget);

      // Expand all groups and tap PH Egress target card to pin multi-hop focus.
      await tapVisible(tester, find.byKey(const Key('routing_expand_all')));
      await tapVisible(tester, find.byKey(const Key('canvas_target_managed_egress_ph')));

      // Multi-hop path: AI-OpenAI -> ob-jp -> PH Egress are all 1.0; ob-hk, WARP, and YouTube dim to 0.35.
      expect(opacityOfCard(const Key('canvas_target_managed_egress_ph')), 1.0);
      expect(opacityOfCard(const Key('canvas_outbound_ob-jp')), 1.0);
      expect(opacityOfCard(const Key('canvas_scene_AI-OpenAI')), 1.0);
      expect(opacityOfCard(const Key('canvas_outbound_ob-hk')), closeTo(0.35, 0.01));
      expect(opacityOfCard(const Key('canvas_target_warp')), closeTo(0.35, 0.01));
      expect(opacityOfCard(const Key('canvas_scene_YouTube')), closeTo(0.35, 0.01));

      // Tapping the same pinned exit card clears focus.
      await tapVisible(tester, find.byKey(const Key('canvas_target_managed_egress_ph')));
      expect(opacityOfCard(const Key('canvas_outbound_ob-hk')), 1.0);
      expect(opacityOfCard(const Key('canvas_target_warp')), 1.0);

      // 3. Dynamic barycenter layout moves connected downstream cards down when folders expand,
      // and window resize cleanly re-measures anchors without overflow.
      final obJpYExpanded = tester.getCenter(find.byKey(const Key('canvas_outbound_ob-jp'))).dy;
      final egressPhYExpanded = tester.getCenter(find.byKey(const Key('canvas_target_managed_egress_ph'))).dy;
      // With all folders expanded and AI-OpenAI inside ai_overseas bound to ob-jp -> egress_ph,
      // ob-jp & egress_ph align dynamically below ob-hk / WARP instead of sitting statically at y=0.
      expect(
        obJpYExpanded,
        greaterThan(tester.getCenter(find.byKey(const Key('canvas_outbound_ob-hk'))).dy),
      );
      expect(
        egressPhYExpanded,
        greaterThan(tester.getCenter(find.byKey(const Key('canvas_target_warp'))).dy),
      );

      tester.view.physicalSize = const Size(900, 760);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('routing_mindmap_canvas')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'external entry footer and terminal sections use last: true so footers never overlap adjacent controls',
    (tester) async {
      const externalNodes = [
        MyPlanExternalNode(
          id: 'ext_1',
          name: 'Tokyo Hy2',
          protocol: 'hysteria2',
          server: 'hy2.example.com',
          port: 443,
        ),
      ];
      const tree = MyPlanRoutingTree(externalNodes: externalNodes);

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: MyPlanOutboundProfileSheet(
            tree: tree,
            nodes: const [],
            externalNodes: externalNodes,
            onManageExternalNodes: () async => externalNodes,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to external entry so external entry section + "管理外部节点" button render.
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_entry_kind')));
      await tapVisible(tester, find.text('外部节点').last);

      final footerFinder = find.widgetWithText(
        ListFooter,
        '外部节点作为入口时支持直连出海或落地中继',
      );
      expect(footerFinder, findsOneWidget);
      expect(find.textContaining('WARP'), findsNothing);
      final footerWidget = tester.widget<ListFooter>(footerFinder);
      expect(footerWidget.last, isTrue);

      final footerRect = tester.getRect(footerFinder);
      final manageButtonRect = tester.getRect(
        find.byKey(const Key('outbound_sheet_manage_external')),
      );
      expect(footerRect.bottom, lessThanOrEqualTo(manageButtonRect.top));

      // Also verify MyPlanExclusivePortsSection and MyPlanAdvancedPrivacySection footers have last: true.
      final session = MyPlanSession(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        userAccessToken: 'tok',
        plan: null,
      );
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              children: [
                MyPlanExclusivePortsSection(
                  ports: const MyPlanPortSettings(),
                  onToggle: (_, _) {},
                ),
                MyPlanAdvancedPrivacySection(
                  session: session,
                  routing: const MyPlanSmartRouting(),
                  onSaveRouting: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final footers = tester.widgetList<ListFooter>(find.byType(ListFooter));
      expect(footers, hasLength(2));
      for (final footer in footers) {
        expect(footer.last, isTrue);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'mindmap hides Cloudflare WARP when no node supports WARP and shows it when a node supports WARP',
    (tester) async {
      tester.view.physicalSize = const Size(1160, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. Zero nodes -> Cloudflare WARP MUST NOT render.
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              children: [
                MyPlanRoutingTreeSection(
                  tree: const MyPlanRoutingTree(),
                  nodes: const [],
                  isAdvancedMode: true,
                  onSaveTree: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('canvas_target_direct')), findsOneWidget);
      expect(find.byKey(const Key('canvas_target_warp')), findsNothing);
      expect(find.text('Cloudflare WARP'), findsNothing);

      // 2. Only non-WARP managed nodes & external nodes -> Cloudflare WARP MUST NOT render.
      const nonWarpTree = MyPlanRoutingTree(
        defaultOutboundId: 'ob-jp',
        outboundProfiles: [
          MyPlanOutboundProfile(
            id: 'ob-jp',
            name: 'JP 直连',
            entryId: 'edge_jp',
            exitMode: 'direct',
          ),
        ],
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            supportsWarp: false,
          ),
        ],
        externalNodes: [
          MyPlanExternalNode(
            id: 'ext_sg',
            name: 'SG Custom',
            protocol: 'vless',
            server: 'sg.example.com',
            port: 443,
            canActAsEgress: true,
          ),
        ],
      );
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              children: [
                MyPlanRoutingTreeSection(
                  tree: nonWarpTree,
                  nodes: const [],
                  isAdvancedMode: true,
                  onSaveTree: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('canvas_target_direct')), findsOneWidget);
      expect(find.byKey(const Key('canvas_target_external_ext_sg')), findsOneWidget);
      expect(find.byKey(const Key('canvas_target_warp')), findsNothing);
      expect(find.text('Cloudflare WARP'), findsNothing);

      // 3. Managed node with supportsWarp: true -> Cloudflare WARP IS rendered.
      const warpTree = MyPlanRoutingTree(
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_jp',
            name: 'JP Edge',
            role: 'edge',
            supportsWarp: true,
          ),
        ],
      );
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Scaffold(
            title: 'Test',
            body: ListView(
              children: [
                MyPlanRoutingTreeSection(
                  tree: warpTree,
                  nodes: const [],
                  isAdvancedMode: true,
                  onSaveTree: (_) async => true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('canvas_target_warp')), findsOneWidget);
      expect(find.text('Cloudflare WARP'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'MyPlanOutboundProfileSheet gates CF WARP strictly by managed supportsWarp, resets exit mode on node switch, and hides WARP for external nodes',
    (tester) async {
      const nodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_no_warp',
          name: 'Plain Edge',
          role: 'edge',
          healthSummary: 'good',
          supportsWarp: false,
        ),
        MyPlanNodeSummary(
          nodeId: 'edge_with_warp',
          name: 'WARP Edge',
          role: 'edge',
          healthSummary: 'good',
          supportsWarp: false, // merged with nodeOptions supportsWarp: true
        ),
      ];
      const externalNodes = [
        MyPlanExternalNode(
          id: 'ext_custom',
          name: 'Custom VLESS',
          protocol: 'vless',
          server: 'vless.example.com',
          port: 443,
        ),
      ];
      const tree = MyPlanRoutingTree(
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_no_warp',
            name: 'Plain Edge',
            role: 'edge',
            supportsWarp: false,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_with_warp',
            name: 'WARP Edge',
            role: 'edge',
            supportsWarp: true,
          ),
        ],
        externalNodes: externalNodes,
      );

      MyPlanOutboundProfileEditResult? savedResult;

      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                savedResult = await Navigator.of(context)
                    .push<MyPlanOutboundProfileEditResult>(
                      HostPageRoute(
                        builder: (_) => const MyPlanOutboundProfileSheet(
                          tree: tree,
                          nodes: nodes,
                          externalNodes: externalNodes,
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

      // Default selected managed node is edge_no_warp (supportsWarp: false) -> CF WARP NOT offered.
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_mode')));
      expect(find.text('CF WARP'), findsNothing);
      await tapVisible(tester, find.text('直连出海').last);

      // Switch to edge_with_warp (supportsWarp: true via nodeOptions) -> CF WARP IS offered & selectable.
      await tapVisible(
        tester,
        find.byKey(const Key('outbound_sheet_managed_entry_edge_with_warp')),
      );
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_mode')));
      expect(find.text('CF WARP'), findsOneWidget);
      await tapVisible(tester, find.text('CF WARP').last);
      expect(find.text('CF WARP'), findsOneWidget);

      // Switching back to non-WARP managed node resets exit mode to direct ('直连出海') and removes CF WARP.
      await tapVisible(
        tester,
        find.byKey(const Key('outbound_sheet_managed_entry_edge_no_warp')),
      );
      expect(find.text('直连出海'), findsOneWidget);
      expect(find.text('CF WARP'), findsNothing);

      // Switch to external entry -> neither CF WARP nor any WARP hint text is shown.
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_entry_kind')));
      await tapVisible(tester, find.text('外部节点').last);
      expect(find.textContaining('WARP'), findsNothing);
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_mode')));
      expect(find.text('CF WARP'), findsNothing);
      await tapVisible(tester, find.text('直连出海').last);

      // Switch back to edge_with_warp, select CF WARP, and save cleanly.
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_entry_kind')));
      await tapVisible(tester, find.text('托管节点').last);
      await tapVisible(
        tester,
        find.byKey(const Key('outbound_sheet_managed_entry_edge_with_warp')),
      );
      await tapVisible(tester, find.byKey(const Key('outbound_sheet_exit_mode')));
      await tapVisible(tester, find.text('CF WARP').last);
      await tapVisible(tester, find.byTooltip(currentAppLocalizations.save));

      expect(savedResult, isNotNull);
      expect(savedResult!.profile.entryId, 'edge_with_warp');
      expect(savedResult!.profile.exitMode, 'warp');
      expect(tester.takeException(), isNull);
    },
  );
}
