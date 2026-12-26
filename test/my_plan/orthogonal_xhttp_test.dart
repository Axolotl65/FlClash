import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/outbound_transport.dart';
import 'package:fl_clash/my_plan/outbound_transport_section.dart';
import 'package:fl_clash/my_plan/routing_outbound_sheets.dart';
import 'package:fl_clash/my_plan/routing_strings.dart';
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

  const fullCaps = MyPlanNodeXhttpCapabilities(
    hasReality: true,
    hasDirectTls: true,
    hasCf: true,
    canRelayIngress: false,
    directDomain: 'cdn.example.test',
    availableRelayUplinks: [
      MyPlanRelayUplinkOption(nodeId: 'relay-1', name: 'HK', l4Ready: true),
      MyPlanRelayUplinkOption(
        nodeId: 'relay-2',
        name: 'SG Relay',
        l4Ready: false,
      ),
    ],
  );

  group('Orthogonal XHTTP models', () {
    test('xhttp_capabilities and xhttp_transport JSON round-trip cleanly', () {
      final rawTree = <String, Object?>{
        'default_outbound_id': 'ob-1',
        'node_options': [
          {
            'node_id': 'edge-1',
            'name': 'US Edge',
            'role': 'edge',
            'can_act_as_entry': true,
            'can_act_as_egress': false,
            'xhttp_capabilities': {
              'has_reality': true,
              'has_direct_tls': true,
              'has_cf': true,
              'can_relay_ingress': false,
              'direct_domain': 'cdn.example.test',
              'available_relay_uplinks': [
                {'node_id': 'relay-1', 'name': 'HK Relay', 'l4_ready': true},
                {'node_id': 'relay-2', 'name': 'SG Relay', 'l4_ready': false},
              ],
            },
          },
        ],
        'outbound_profiles': [
          {
            'id': 'ob-1',
            'name': 'Split Line',
            'entry_kind': 'managed',
            'entry_id': 'edge-1',
            'xhttp_transport': {
              'preset': 'custom',
              'split': true,
              'uplink': {
                'kind': 'relay_node',
                'relay_node_id': 'relay-1',
                'alpn': 'h3', // forced to h2
              },
              'downlink': {
                'kind': 'direct_tls',
                'alpn': 'h3',
              },
            },
            'exit_mode': 'direct',
          },
        ],
      };

      final tree = MyPlanRoutingTree.fromJson(rawTree);
      final node = tree.nodeOptions.single;
      expect(node.xhttpCapabilities?.hasReality, isTrue);
      expect(node.xhttpCapabilities?.hasDirectTls, isTrue);
      expect(node.xhttpCapabilities?.hasCf, isTrue);
      expect(node.xhttpCapabilities?.canRelayIngress, isFalse);
      expect(node.xhttpCapabilities?.directDomain, 'cdn.example.test');
      expect(node.xhttpCapabilities?.availableRelayUplinks, hasLength(2));
      expect(node.xhttpCapabilities?.availableRelayUplinks.last.l4Ready, isFalse);

      final profile = tree.outboundProfiles.single;
      expect(profile.protocol, 'auto');
      expect(profile.xhttpMode, isEmpty);
      expect(profile.xhttpTransport?.preset, 'custom');
      expect(profile.xhttpTransport?.split, isTrue);
      expect(profile.xhttpTransport?.uplink?.kind, 'relay_node');
      expect(profile.xhttpTransport?.uplink?.relayNodeId, 'relay-1');
      expect(profile.xhttpTransport?.uplink?.alpn, 'h2');
      expect(profile.xhttpTransport?.uplink?.locksToH2, isTrue);
      expect(profile.xhttpTransport?.downlink?.kind, 'direct_tls');
      expect(profile.xhttpTransport?.downlink?.alpn, 'h3');
      expect(profile.xhttpTransport?.downlink?.locksToH2, isFalse);

      final json = tree.toJson();
      final reparsed = MyPlanRoutingTree.fromJson(json);
      expect(reparsed, tree);
      expect(reparsed.hashCode, tree.hashCode);

      final putJson = tree.toPutJson();
      expect(putJson.containsKey('node_options'), isFalse);
      final encodedProfile =
          (putJson['outbound_profiles'] as List).single as Map;
      expect(encodedProfile['xhttp_transport'], {
        'preset': 'custom',
        'split': true,
        'uplink': {
          'kind': 'relay_node',
          'relay_node_id': 'relay-1',
          'alpn': 'h2',
        },
        'downlink': {
          'kind': 'direct_tls',
          'alpn': 'h3',
        },
      });
    });

    test('REALITY and relay_node enforce H2 and clear inapplicable fields', () {
      const reality = MyPlanXhttpTransportEndpoint(
        kind: 'direct_reality',
        relayNodeId: 'relay-1',
        alpn: 'h3',
      );
      expect(reality.locksToH2, isTrue);
      expect(reality.alpn, 'h2');
      expect(reality.effectiveAlpn, 'h2');
      expect(reality.relayNodeId, isEmpty);
      expect(reality.toJson(), {
        'kind': 'direct_reality',
        'alpn': 'h2',
      });

      const relay = MyPlanXhttpTransportEndpoint(
        kind: 'relay_node',
        relayNodeId: 'relay-1',
        alpn: 'auto',
      );
      expect(relay.locksToH2, isTrue);
      expect(relay.alpn, 'h2');
      expect(relay.toJson(), {
        'kind': 'relay_node',
        'relay_node_id': 'relay-1',
        'alpn': 'h2',
      });

      final switchedToCf = relay.copyWith(kind: 'cf', alpn: 'h3');
      expect(switchedToCf.locksToH2, isFalse);
      expect(switchedToCf.relayNodeId, isEmpty);
      expect(switchedToCf.alpn, 'h3');

      final switchedBackToReality = switchedToCf.copyWith(
        kind: 'direct_reality',
      );
      expect(switchedBackToReality.locksToH2, isTrue);
      expect(switchedBackToReality.alpn, 'h2');
    });

    test('copyWith clears xhttpTransport when changing entry node or kind', () {
      final original = MyPlanOutboundProfile(
        id: 'ob-1',
        name: 'Line',
        entryId: 'edge-1',
        xhttpTransport: MyPlanXhttpTransport.single(
          kind: 'direct_tls',
          alpn: 'h3',
        ),
      );
      expect(
        original.copyWith(name: 'Renamed').xhttpTransport,
        original.xhttpTransport,
      );
      expect(original.copyWith(entryId: 'edge-2').xhttpTransport, isNull);
      expect(
        original
            .copyWith(entryKind: 'external', entryId: 'ext-1')
            .toJson()
            .containsKey('xhttp_transport'),
        isFalse,
      );
    });

    test('validation checks doors and relay uplink availability', () {
      expect(
        fullCaps.validateXhttpTransport(
          MyPlanXhttpTransport.preset('auto'),
          zh: true,
        ),
        isNull,
      );
      expect(
        fullCaps.validateXhttpTransport(
          MyPlanXhttpTransport.preset('direct'),
          zh: true,
        ),
        isNull,
      );
      expect(
        fullCaps.validateXhttpTransport(
          MyPlanXhttpTransport.preset('relay'),
          zh: true,
        ),
        isNull,
      );
      expect(
        fullCaps.validateXhttpTransport(
          MyPlanXhttpTransport.split(
            uplink: const MyPlanXhttpTransportEndpoint(
              kind: 'relay_node',
              relayNodeId: 'relay-missing',
            ),
            downlink: const MyPlanXhttpTransportEndpoint(
              kind: 'direct_tls',
              alpn: 'h3',
            ),
          ),
          zh: true,
        ),
        isNotNull,
      );

      const cfOnly = MyPlanNodeXhttpCapabilities(hasCf: true);
      expect(
        cfOnly.validateXhttpTransport(
          MyPlanXhttpTransport.preset('direct'),
          zh: true,
        ),
        isNotNull,
      );
      expect(
        cfOnly.validateXhttpTransport(
          MyPlanXhttpTransport.single(kind: 'direct_reality'),
          zh: true,
        ),
        isNotNull,
      );
      expect(
        cfOnly.validateXhttpTransport(
          MyPlanXhttpTransport.single(kind: 'cf', alpn: 'auto'),
          zh: true,
        ),
        isNull,
      );
    });

    test('summary formatting produces readable orthogonal labels', () {
      expect(
        formatMyPlanXhttpTransportSummary(
          MyPlanXhttpTransport.split(
            uplink: const MyPlanXhttpTransportEndpoint(
              kind: 'relay_node',
              relayNodeId: 'relay-1',
            ),
            downlink: const MyPlanXhttpTransportEndpoint(
              kind: 'direct_tls',
              alpn: 'h3',
            ),
          ),
          capabilities: fullCaps,
          isZh: true,
        ),
        'HK 上行 · 直连 TLS (H3)',
      );
      expect(
        formatMyPlanXhttpTransportSummary(
          MyPlanXhttpTransport.single(kind: 'direct_reality', alpn: 'h3'),
          capabilities: fullCaps,
          isZh: true,
        ),
        '直连 REALITY (H2)',
      );
      expect(
        formatMyPlanXhttpTransportSummary(
          MyPlanXhttpTransport.single(kind: 'cf', alpn: 'auto'),
          capabilities: fullCaps,
          isZh: true,
        ),
        'Cloudflare 优选 (自动)',
      );
      expect(
        formatMyPlanXhttpTransportSummary(
          MyPlanXhttpTransport.preset('direct'),
          capabilities: fullCaps,
          isZh: true,
        ),
        '直连',
      );
      expect(
        formatMyPlanXhttpTransportSummary(
          MyPlanXhttpTransport.split(
            uplink: const MyPlanXhttpTransportEndpoint(
              kind: 'relay_node',
              relayNodeId: 'relay-1',
            ),
            downlink: const MyPlanXhttpTransportEndpoint(
              kind: 'direct_tls',
              alpn: 'h3',
            ),
          ),
          capabilities: fullCaps,
          isZh: false,
        ),
        'HK up · Direct TLS (H3)',
      );
    });
  });

  group('OrthogonalXhttpTransportSection widget tests', () {
    Future<void> pumpSection(
      WidgetTester tester, {
      required MyPlanNodeXhttpCapabilities capabilities,
      required bool advanced,
      required MyPlanXhttpTransport? initial,
      required ValueChanged<MyPlanXhttpTransport> onChanged,
    }) async {
      var draft = initial;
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
                OrthogonalXhttpTransportSection(
                  capabilities: capabilities,
                  advanced: advanced,
                  value: draft,
                  onChanged: (next) {
                    onChanged(next);
                    setState(() => draft = next);
                  },
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('normal mode shows clean 3-choice preset selector only', (
      tester,
    ) async {
      MyPlanXhttpTransport? latest;
      await pumpSection(
        tester,
        capabilities: fullCaps,
        advanced: false,
        initial: null,
        onChanged: (v) => latest = v,
      );

      expect(find.byKey(const Key('xhttp_transport_split_toggle')), findsNothing);
      await tap(tester, find.byKey(const Key('xhttp_transport_preset')));
      expect(find.text('自动推荐'), findsWidgets);
      expect(find.text('直连'), findsOneWidget);
      expect(find.text('中转'), findsOneWidget);
      expect(find.text('自定义'), findsNothing);
      expect(find.textContaining('H2'), findsNothing);
      expect(find.textContaining('H3'), findsNothing);
      expect(find.textContaining('HK'), findsNothing);

      await tap(tester, find.text('直连'));
      expect(latest, MyPlanXhttpTransport.preset('direct'));

      await tap(tester, find.byKey(const Key('xhttp_transport_preset')));
      await tap(tester, find.text('中转'));
      expect(latest, MyPlanXhttpTransport.preset('relay'));
    });

    testWidgets('advanced single mode locks REALITY to H2 and unlocks TLS/CF', (
      tester,
    ) async {
      MyPlanXhttpTransport? latest;
      await pumpSection(
        tester,
        capabilities: fullCaps,
        advanced: true,
        initial: MyPlanXhttpTransport.single(kind: 'direct_reality'),
        onChanged: (v) => latest = v,
      );

      expect(find.byKey(const Key('xhttp_transport_split_toggle')), findsOneWidget);
      expect(find.byKey(const Key('xhttp_transport_channel')), findsOneWidget);
      expect(
        find.byKey(const Key('xhttp_transport_alpn_locked')),
        findsOneWidget,
      );
      expect(find.text('REALITY 仅支持 H2'), findsOneWidget);
      expect(find.text('HTTP/2'), findsOneWidget);

      await tap(tester, find.byKey(const Key('xhttp_transport_channel')));
      await tap(tester, find.text('直连 TLS').last);
      expect(latest?.downlink?.kind, 'direct_tls');
      expect(latest?.downlink?.alpn, 'auto');
      expect(find.byKey(const Key('xhttp_transport_alpn')), findsOneWidget);
      expect(find.text('REALITY 仅支持 H2'), findsNothing);

      await tap(tester, find.byKey(const Key('xhttp_transport_alpn')));
      expect(find.text('自动（优先 H3）'), findsWidgets);
      expect(find.text('HTTP/2'), findsOneWidget);
      expect(find.text('HTTP/3 (QUIC)'), findsOneWidget);
      await tap(tester, find.text('HTTP/3 (QUIC)'));
      expect(latest?.downlink?.alpn, 'h3');
    });

    testWidgets('advanced split mode lists relays with L4 status and locks H2', (
      tester,
    ) async {
      MyPlanXhttpTransport? latest;
      await pumpSection(
        tester,
        capabilities: fullCaps,
        advanced: true,
        initial: MyPlanXhttpTransport.single(kind: 'direct_tls', alpn: 'h3'),
        onChanged: (v) => latest = v,
      );

      await tap(tester, find.byKey(const Key('xhttp_transport_split_toggle')));
      expect(latest?.split, isTrue);
      expect(latest?.uplink?.kind, 'relay_node');
      expect(latest?.uplink?.relayNodeId, 'relay-1');
      expect(latest?.uplink?.alpn, 'h2');
      expect(latest?.downlink?.kind, 'direct_tls');
      expect(latest?.downlink?.alpn, 'h3');

      expect(
        find.byKey(const Key('xhttp_transport_uplink_alpn_locked')),
        findsOneWidget,
      );
      expect(find.text('中转入口仅支持 H2'), findsOneWidget);
      expect(
        find.byKey(const Key('xhttp_transport_downlink_alpn')),
        findsOneWidget,
      );

      await tap(tester, find.byKey(const Key('xhttp_transport_uplink')));
      expect(find.text('HK'), findsWidgets);
      expect(find.text('SG Relay (L4 未就绪)'), findsOneWidget);
      expect(find.text('直连 REALITY'), findsOneWidget);
      expect(find.text('Cloudflare 优选'), findsOneWidget);
      await tap(tester, find.text('SG Relay (L4 未就绪)'));
      expect(latest?.uplink?.relayNodeId, 'relay-2');
      expect(latest?.uplink?.alpn, 'h2');

      await tap(tester, find.byKey(const Key('xhttp_transport_downlink')));
      expect(find.text('HK'), findsNothing);
      await tap(tester, find.text('Cloudflare 优选').last);
      expect(latest?.downlink?.kind, 'cf');

      await tap(tester, find.byKey(const Key('xhttp_transport_downlink_alpn')));
      expect(find.text('自动'), findsOneWidget);
      expect(find.text('H2'), findsWidgets);
      expect(find.text('H3'), findsWidgets);
      await tap(tester, find.text('自动'));
      expect(latest?.downlink?.alpn, 'auto');
    });

    testWidgets('sheet saves orthogonal xhttp_transport and renders summary', (
      tester,
    ) async {
      final tree = MyPlanRoutingTree.fromJson({
        'node_options': [
          {
            'node_id': 'edge-1',
            'name': 'US Edge',
            'role': 'edge',
            'can_act_as_entry': true,
            'xhttp_capabilities': fullCaps.toJson(),
            'entry_plans': [
              {'id': 'legacy', 'label': 'Legacy Flat', 'protocol': 'xhttp'},
            ],
          },
        ],
        'outbound_profiles': [
          {
            'id': 'ob-1',
            'name': 'Primary',
            'entry_kind': 'managed',
            'entry_id': 'edge-1',
            'exit_mode': 'direct',
          },
        ],
      });

      MyPlanOutboundProfile? saved;
      late MyPlanRoutingStrings zhStrings;
      await tester.binding.setSurfaceSize(const Size(390, 1100));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        TestApp(
          wrapInProviderScope: true,
          locale: const Locale('zh'),
          child: Builder(
            builder: (context) {
              zhStrings = myPlanRoutingStrings(context);
              return TextButton(
                onPressed: () async {
                  final result = await Navigator.of(context)
                      .push<MyPlanOutboundProfileEditResult>(
                        HostPageRoute(
                          builder: (_) => MyPlanOutboundProfileSheet(
                            tree: tree,
                            advanced: true,
                            nodes: const [
                              MyPlanNodeSummary(
                                nodeId: 'edge-1',
                                name: 'US Edge',
                                role: 'edge',
                                healthSummary: '',
                              ),
                            ],
                            initialProfile: tree.outboundProfiles.single,
                          ),
                        ),
                      );
                  saved = result?.profile;
                },
                child: const Text('open'),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('open'));

      // Replaces legacy flat entry plan selector.
      expect(find.byKey(const Key('outbound_plan')), findsNothing);
      expect(find.text('Legacy Flat'), findsNothing);
      expect(find.byKey(const Key('xhttp_transport_preset')), findsOneWidget);

      await tap(tester, find.byKey(const Key('xhttp_transport_preset')));
      await tap(tester, find.text('自定义'));
      await tap(tester, find.byKey(const Key('xhttp_transport_split_toggle')));
      await tap(tester, find.byKey(const Key('xhttp_transport_downlink')));
      await tap(tester, find.text('直连 TLS').last);
      await tap(tester, find.byKey(const Key('xhttp_transport_downlink_alpn')));
      await tap(tester, find.text('H3').last);

      await tap(tester, find.byTooltip(currentAppLocalizations.save));
      expect(saved?.xhttpTransport, isNotNull);
      expect(saved?.xhttpTransport?.split, isTrue);
      expect(saved?.xhttpTransport?.uplink?.kind, 'relay_node');
      expect(saved?.xhttpTransport?.uplink?.relayNodeId, 'relay-1');
      expect(saved?.xhttpTransport?.downlink?.kind, 'direct_tls');
      expect(saved?.xhttpTransport?.downlink?.alpn, 'h3');

      final summary = describeMyPlanOutboundChainSummary(
        saved!,
        nodes: const [
          MyPlanNodeSummary(
            nodeId: 'edge-1',
            name: 'US Edge',
            role: 'edge',
            healthSummary: '',
          ),
        ],
        externalNodes: const [],
        strings: zhStrings,
        nodeOptions: tree.nodeOptions,
      );
      expect(summary, contains('HK 上行 · 直连 TLS (H3)'));
    });
  });
}
