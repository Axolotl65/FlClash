import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/my_plan/outbound_transport.dart';
import 'package:fl_clash/my_plan/outbound_transport_section.dart';
import 'package:fl_clash/my_plan/routing_outbound_sheets.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> openSheet(
    WidgetTester tester,
    MyPlanRoutingTree tree,
    ValueChanged<MyPlanOutboundProfile?> onSave,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        locale: const Locale('zh'),
        child: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              final result = await Navigator.of(context)
                  .push<MyPlanOutboundProfileEditResult>(
                    HostPageRoute(
                      builder: (_) => MyPlanOutboundProfileSheet(
                        tree: tree,
                        advanced: true,
                        nodes: const [],
                        initialProfile: tree.outboundProfiles.firstOrNull,
                      ),
                    ),
                  );
              onSave(result?.profile);
            },
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.text('open'));
  }

  testWidgets('changing entry recomputes primary and backup choices', (tester) async {
    final tree = MyPlanRoutingTree.fromJson({
      'node_options': [
        for (final id in ['a', 'b', 'c'])
          {
            'node_id': id,
            'can_act_as_egress': true,
            'entry_plans': [
              {'id': 'plan', 'label': 'Method $id', 'protocol': 'xhttp'},
            ],
            'default_plan_id': 'plan',
          },
      ],
      'outbound_profiles': [
        {
          'id': 'one',
          'entry_id': 'a',
          'exit_mode': 'egress',
          'exit_kind': 'managed',
          'exit_id': 'b',
          'egress_fallback_enabled': true,
          'fallback_exits': [{'kind': 'managed', 'id': 'c'}],
        },
      ],
    });
    MyPlanOutboundProfile? saved;
    await openSheet(tester, tree, (profile) => saved = profile);
    expect(find.text('入站连接方式'), findsOneWidget);
    expect(find.textContaining('Method a'), findsOneWidget);
    expect(find.byKey(const Key('outbound_sheet_exit_managed_a')), findsNothing);
    expect(find.byKey(const Key('outbound_sheet_exit_managed_c')), findsNothing);
    expect(find.byKey(const Key('outbound_sheet_backup_add_managed_b')), findsNothing);
    await tap(tester, find.byKey(const Key('outbound_sheet_managed_entry_c')));
    expect(find.textContaining('Method c'), findsOneWidget);
    expect(find.byKey(const Key('outbound_sheet_exit_managed_a')), findsOneWidget);
    expect(find.byKey(const Key('outbound_sheet_backup_item_managed_c')), findsNothing);
    await tap(tester, find.byTooltip(currentAppLocalizations.save));
    expect(saved?.entryId, 'c');
    expect(saved?.exitId, 'b');
    expect(saved?.egressFallbackEnabled, isFalse);
  });

  testWidgets('a revoked backup stays visible until explicitly removed', (tester) async {
    const tree = MyPlanRoutingTree(
      nodeOptions: [
        MyPlanRoutingTreeNodeOption(nodeId: 'entry', name: 'Entry'),
        MyPlanRoutingTreeNodeOption(nodeId: 'exit', name: 'Exit', role: 'egress'),
      ],
      outboundProfiles: [
        MyPlanOutboundProfile(
          id: 'one', name: 'One', entryId: 'entry', exitMode: 'egress',
          exitKind: 'managed', exitId: 'exit', egressFallbackEnabled: true,
          fallbackExits: [MyPlanFallbackExitRef(kind: 'managed', id: 'old')],
        ),
      ],
    );
    MyPlanOutboundProfile? saved;
    await openSheet(tester, tree, (profile) => saved = profile);
    expect(find.text('备用出口已不可用，请移除'), findsOneWidget);
    await tap(tester, find.byTooltip(currentAppLocalizations.save));
    expect(saved, isNull);
    await tap(
      tester,
      find.byKey(const Key('outbound_sheet_backup_remove_managed_old')),
    );
    expect(find.byKey(const Key('outbound_sheet_fallback_toggle')), findsNothing);
    await tap(tester, find.byTooltip(currentAppLocalizations.save));
    expect(saved?.egressFallbackEnabled, isFalse);
    expect(saved?.fallbackExits, isEmpty);
  });

  testWidgets('a revoked exit needs an explicit replacement', (tester) async {
    const tree = MyPlanRoutingTree(
      nodeOptions: [
        MyPlanRoutingTreeNodeOption(nodeId: 'entry', name: 'Entry'),
        MyPlanRoutingTreeNodeOption(
          nodeId: 'new',
          name: 'Exit',
          role: 'egress',
        ),
      ],
      outboundProfiles: [
        MyPlanOutboundProfile(
          id: 'a',
          name: 'A',
          entryId: 'entry',
          exitMode: 'egress',
          exitKind: 'managed',
          exitId: 'old',
        ),
      ],
    );
    MyPlanOutboundProfile? saved;
    await openSheet(tester, tree, (profile) => saved = profile);
    await tap(tester, find.byTooltip(currentAppLocalizations.save));
    expect(saved, isNull);
    expect(find.text('原出口节点已不可用，请重新选择'), findsWidgets);
    await tap(tester, find.byKey(const Key('outbound_sheet_exit_managed_new')));
    await tap(tester, find.byTooltip(currentAppLocalizations.save));
    expect(saved?.exitId, 'new');
  });

  testWidgets('custom directions share an inbound and keep separate sources', (
    tester,
  ) async {
    const plans = [
      (
        id: 'local',
        label: 'Local',
        inboundId: 'one',
        protocol: 'xhttp',
        allowCustomSources: true,
        allowExternalRelay: true,
        uploadSource: 'direct',
        downloadSource: 'direct',
      ),
      (
        id: 'second',
        label: 'Second',
        inboundId: 'two',
        protocol: 'xhttp',
        allowCustomSources: true,
        allowExternalRelay: false,
        uploadSource: 'direct',
        downloadSource: 'direct',
      ),
    ];
    MyPlanOutboundTransport draft = followEntryPlan;
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        locale: const Locale('zh'),
        child: StatefulBuilder(
          builder: (_, setState) => FormPage(
            title: 'Test',
            onSave: () {},
            children: [
              OutboundTransportSection(
                plans: plans,
                defaultId: 'local',
                fixedId: '',
                advanced: true,
                value: draft,
                onChanged: (value) => setState(() => draft = value),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('outbound_plan')));
    await tap(tester, find.text('XHTTP').last);
    await tap(tester, find.byKey(const Key('outbound_xhttp_split_toggle')));
    await tap(tester, find.byKey(const Key('outbound_download_source')));
    expect(find.text('Second / 本机'), findsNothing);
    await tap(tester, find.text('自有中转').last);
    expect(plans.validateTransport(draft, zh: true), isNotNull);
    await tester.enterText(
      find.byKey(const Key('outbound_download_address')),
      'relay.example',
    );
    await tester.pump();
    await tester.enterText(
      find.byKey(const Key('outbound_download_port')),
      '8443',
    );
    await tester.pumpAndSettle();
    expect(plans.validateTransport(draft, zh: true), isNull);
    expect(draft.directions?.upload.planId, 'local');
    expect(draft.directions?.download, (
      planId: '',
      address: 'relay.example',
      port: 8443,
    ));
    await tap(tester, find.byKey(const Key('outbound_inbound')));
    await tap(tester, find.text('Second').last);
    expect(draft.directions?.download.planId, 'second');
    await tap(tester, find.byKey(const Key('outbound_download_source')));
    expect(find.text('自有中转'), findsNothing);
  });

  for (final fixed in [false, true]) {
    testWidgets(
      'route editor saves managed choices and preserves fixed preferences ($fixed)',
      (tester) async {
        final tree = MyPlanRoutingTree.fromJson({
          'node_options': [
            {
              'node_id': 'entry',
              if (fixed) 'fixed_plan_id': 'local',
              'default_plan_id': 'local',
              'entry_plans': [
                {
                  'id': 'local',
                  'label': 'Local',
                  'inbound_id': 'one',
                  'protocol': 'xhttp',
                  'allow_custom_sources': true,
                  'allow_external_relay': true,
                  'upload_source': 'direct',
                  'download_source': 'direct',
                },
              ],
            },
          ],
          'outbound_profiles': [
            {
              'id': 'a',
              'name': 'One',
              'entry_kind': 'managed',
              'entry_id': 'entry',
              'entry_plan_id': fixed ? 'prior' : 'local',
              'protocol': 'xhttp',
              'xhttp_mode': 'cf_cdn',
            },
            {
              'id': 'b',
              'name': 'Two',
              'entry_kind': 'managed',
              'entry_id': 'entry',
              'entry_plan_id': 'local',
            },
          ],
        });
        MyPlanOutboundProfile? saved;
        await openSheet(tester, tree, (profile) => saved = profile);
        if (fixed) {
          expect(find.text('管理员指定 · Local'), findsOneWidget);
          expect(find.byKey(const Key('outbound_plan')), findsNothing);
        } else {
          await tap(tester, find.byKey(const Key('outbound_xhttp_split_toggle')));
          expect(find.byKey(const Key('outbound_inbound')), findsNothing);
          await tap(tester, find.byKey(const Key('outbound_upload_source')));
          await tap(tester, find.text('自有中转').last);
          await tester.enterText(
            find.byKey(const Key('outbound_upload_address')),
            'relay.example',
          );
          await tester.pump();
          await tester.enterText(
            find.byKey(const Key('outbound_upload_port')),
            '443',
          );
          await tester.pumpAndSettle();
        }
        await tap(tester, find.byTooltip(currentAppLocalizations.save));
        final body = tree.withOutboundProfile(saved!).toPutJson();
        expect(body.containsKey('node_options'), isFalse);
        final first = (body['outbound_profiles'] as List).first as Map;
        expect(first['protocol'], 'auto');
        expect(first.containsKey('xhttp_mode'), isFalse);
        if (fixed) {
          expect(first['entry_plan_id'], 'prior');
        } else {
          expect(first.containsKey('entry_plan_id'), isFalse);
          expect(first['xhttp_directions'], {
            'inbound_id': 'one',
            'upload': {'address': 'relay.example', 'port': 443},
            'download': {'plan_id': 'local'},
          });
        }
        final read = MyPlanRoutingTree.fromJson(body);
        expect(read.outboundProfiles.first, saved);
        expect(read.outboundProfiles.last.transport.planId, 'local');
        final external = saved!
            .copyWith(entryKind: 'external', entryId: 'other')
            .toJson();
        expect(external.containsKey('xhttp_directions'), isFalse);
        expect(external.containsKey('entry_plan_id'), isFalse);
      },
    );
  }

  testWidgets('normal mode hides H2/H3/relay specifics behind simple auto/direct/relay options', (
    tester,
  ) async {
    const plans = [
      (
        id: 'direct-h3',
        label: '直连 HTTP/3',
        inboundId: 'in1',
        protocol: 'xhttp',
        allowCustomSources: true,
        allowExternalRelay: false,
        uploadSource: 'direct',
        downloadSource: 'direct',
      ),
      (
        id: 'hk-relay',
        label: '香港 XHTTP 上行',
        inboundId: 'in2',
        protocol: 'xhttp',
        allowCustomSources: true,
        allowExternalRelay: false,
        uploadSource: 'remote_host',
        downloadSource: 'cloudflare',
      ),
      (
        id: 'cf-h2',
        label: 'CF H2',
        inboundId: 'in2',
        protocol: 'xhttp',
        allowCustomSources: true,
        allowExternalRelay: false,
        uploadSource: 'cloudflare',
        downloadSource: 'cloudflare',
      ),
    ];
    MyPlanOutboundTransport draft = followEntryPlan;
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      TestApp(
        wrapInProviderScope: true,
        locale: const Locale('zh'),
        child: StatefulBuilder(
          builder: (_, setState) => FormPage(
            title: 'Test',
            onSave: () {},
            children: [
              OutboundTransportSection(
                plans: plans,
                defaultId: 'direct-h3',
                fixedId: '',
                advanced: false,
                value: draft,
                onChanged: (value) => setState(() => draft = value),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const Key('outbound_plan')));
    expect(find.text('自动推荐'), findsWidgets);
    expect(find.text('直连'), findsOneWidget);
    expect(find.text('中转'), findsOneWidget);
    expect(find.textContaining('HTTP/3'), findsNothing);
    expect(find.textContaining('香港 XHTTP 上行'), findsNothing);
    expect(find.textContaining('自定义上下行'), findsNothing);
    await tap(tester, find.text('中转'));
    expect(draft.planId, entryPlanIntentRelay);
    expect(plans.validateTransport(draft, zh: true), isNull);
  });
}
