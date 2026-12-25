import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/my_plan/api.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/routing_outbound_sheets.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _RoutingTreeAdapter implements HttpClientAdapter {
  _RoutingTreeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object data, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(data),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  test('explicit route grants override dashboard roles and capabilities', () {
    const dashboard = [
      MyPlanNodeSummary(
        nodeId: 'old',
        name: 'Old',
        role: 'egress',
        supportsWarp: true,
        healthSummary: '',
      ),
    ];
    const legacy = MyPlanRoutingTree();
    expect(resolveEffectiveMyPlanNodes(dashboard, legacy).single.isEgressCapable, isTrue);
    final empty = MyPlanRoutingTree.fromJson({'node_options': []}).copyWith();
    expect(empty, isNot(legacy));
    expect(empty.toJson()['node_options'], isEmpty);
    expect(resolveEffectiveMyPlanNodes(dashboard, empty), isEmpty);
    final tree = MyPlanRoutingTree.fromJson({
      'node_options': [
        {'node_id': 'old', 'role': 'egress', 'can_act_as_egress': false},
        {'node_id': 'new', 'role': 'egress'},
      ],
    });
    final nodes = resolveEffectiveMyPlanNodes(dashboard, tree);
    expect(nodes.first.isEgressCapable, isFalse);
    expect(nodes.first.supportsWarp, isFalse);
    expect(nodes.last.isEgressCapable, isTrue);
  });

  test(
    'RoutingTree JSON round-trip preserves outbound_profiles, external_nodes, anthropic_guard, custom_rule_groups, and omits read-only fields on PUT',
    () {
      final raw = <String, Object?>{
        'default_outbound_id': 'ob-main',
        'cf_policy': {
          'effective_mode': 'opt_in',
          'global_mode': 'opt_in',
          'node_modes': {'edge_jp': 'opt_in', 'edge_us': 'off'},
        },
        'outbound_profiles': [
          {
            'id': 'ob-main',
            'name': 'JP 主线直连',
            'entry_kind': 'managed',
            'entry_id': 'edge_jp',
            'protocol': 'xhttp',
            'exit_mode': 'direct',
          },
          {
            'id': 'ob-jp-chain',
            'name': 'JP -> US 落地',
            'entry_kind': 'managed',
            'entry_id': 'edge_jp',
            'protocol': 'mieru',
            'exit_mode': 'egress',
            'exit_kind': 'managed',
            'exit_id': 'edge_us',
            'egress_fallback_enabled': true,
            'fallback_exits': [
              {'kind': 'managed', 'id': 'edge_us'}, // primary excluded
              {'kind': 'managed', 'id': 'edge_jp'}, // entry excluded
              {'kind': 'managed', 'id': 'egress_ph'},
              {'kind': 'external', 'id': 'ext_tokyo'},
              {'kind': 'managed', 'id': 'egress_ph'}, // duplicate deduped
            ],
          },
          {
            'id': 'ob-ext-chain',
            'name': '外部入口 -> PH 落地',
            'entry_kind': 'external',
            'entry_id': 'ext_tokyo',
            'protocol': 'xhttp', // cleared for external entry
            'exit_mode': 'warp', // coerced to direct for external entry
          },
        ],
        'scenes': {
          'Apple': {'action': 'direct'},
          'Microsoft': {'action': 'direct'},
          'AI-Anthropic': {
            'action': 'custom',
            'outbound_id': 'ob-jp-chain',
          },
          'AI-OpenAI': {
            'action': 'custom',
            'outbound_id': 'ob-main',
          },
          'GitHub': {'action': 'direct'},
        },
        'custom_rule_groups': [
          {
            'id': 'hosted-claude-srs',
            'name': 'Hosted Claude SRS',
            'parent_group': 'ai',
            'format': 'srs',
            'behavior': 'domain',
            'url': 'https://plane.example.com/hosted-artifacts/rules/anthropic.srs',
            'source_preset': 'hosted',
            'action': 'custom',
            'outbound_id': 'ob-jp-chain',
          },
          {
            'id': 'quixotic-ai-mrs',
            'name': 'Quixotic AI MRS',
            'parent_group': 'overseas',
            'format': 'mrs',
            'behavior': 'domain',
            'url': 'https://example.com/rules/ai.mrs',
            'action': 'inherit',
          },
        ],
        'node_options': [
          {
            'node_id': 'edge_jp',
            'name': 'JP Edge',
            'role': 'edge',
            'can_act_as_egress': false,
            'has_socks5_egress': false,
            'supports_warp': true,
          },
          {
            'node_id': 'edge_us',
            'name': 'US Edge',
            'role': 'edge',
            'can_act_as_egress': true,
            'has_socks5_egress': true,
          },
          {
            'node_id': 'egress_ph',
            'name': 'PH Egress',
            'role': 'egress',
            'can_act_as_egress': true,
            'has_socks5_egress': false,
          },
        ],
        'external_nodes': [
          {
            'id': 'ext_tokyo',
            'name': 'Tokyo Hy2',
            'protocol': 'hysteria2',
            'server': 'hy2.example.com',
            'port': 443,
            'can_act_as_egress': true,
            'params': {'sni': 'hy2.example.com', 'hy2_up_mbps': 100},
            'has_credentials': true,
            'credential_hint': '***1234',
          },
        ],
        'anthropic_guard': {
          'status': 'blocked_unsafe',
          'auto_blocked': true,
          'reason': 'AI-Anthropic 链路未关闭故障转移',
          'effective_action': 'reject',
        },
        'routing_source': 'partial',
        'effective_default_protocol': 'xhttp',
        'updated_at': '2026-12-03T10:00:00Z',
      };

      final tree = MyPlanRoutingTree.fromJson(raw);

      expect(tree.defaultOutboundId, 'ob-main');
      expect(tree.scenes.containsKey('Apple'), isFalse);
      expect(tree.scenes.containsKey('Microsoft'), isFalse);
      expect(tree.orderedSceneKeys, hasLength(15));

      expect(tree.outboundProfiles, hasLength(3));
      expect(tree.outboundProfiles[1].fallbackExits, const [
        MyPlanFallbackExitRef(kind: 'managed', id: 'egress_ph'),
        MyPlanFallbackExitRef(kind: 'external', id: 'ext_tokyo'),
      ]);
      // External entry clears managed protocol and WARP exit mode.
      expect(tree.outboundProfiles[2].protocol, '');
      expect(tree.outboundProfiles[2].exitMode, 'direct');

      expect(tree.sceneOf('AI-Anthropic').action, 'custom');
      expect(tree.sceneOf('AI-Anthropic').outboundId, 'ob-jp-chain');
      expect(tree.anthropicGuard.autoBlocked, isTrue);
      expect(tree.anthropicGuard.effectiveAction, 'reject');
      expect(tree.anthropicGuard.reason, 'AI-Anthropic 链路未关闭故障转移');

      expect(tree.externalNodes, hasLength(1));
      expect(tree.externalNodes.single.protocol, 'hysteria2');
      expect(tree.externalNodes.single.hasCredentials, isTrue);

      // NodeOptions flags.
      expect(tree.nodeOptions, hasLength(3));
      expect(tree.nodeOptions[0].supportsWarp, isTrue);
      expect(tree.nodeOptions[1].supportsWarp, isFalse);
      expect(tree.nodeOptions[1].isEgressCapable, isTrue);
      expect(tree.nodeOptions[1].isEdgeActingAsEgress, isTrue);
      expect(tree.nodeOptions[2].isEdgeActingAsEgress, isFalse);
      expect(tree.nodeSupportsWarp('edge_jp'), isTrue);
      expect(tree.nodeSupportsWarp('edge_us'), isFalse);
      expect(tree.hasAnyWarpCapableNode, isTrue);

      // Full JSON round-trip.
      final fullRoundTrip = MyPlanRoutingTree.fromJson(tree.toJson());
      expect(fullRoundTrip, tree);
      expect(fullRoundTrip.hashCode, tree.hashCode);

      // PUT JSON keeps writable fields and omits read-only metadata.
      expect(tree.routingSource, 'partial');
      expect(tree.effectiveDefaultProtocol, 'xhttp');
      final putJson = tree.toPutJson();
      expect(putJson.containsKey('routing_source'), isFalse);
      expect(putJson.containsKey('effective_default_protocol'), isFalse);
      expect(putJson.containsKey('node_options'), isFalse);
      expect(putJson.containsKey('external_nodes'), isFalse);
      expect(putJson.containsKey('admin_baseline'), isFalse);
      expect(putJson.containsKey('anthropic_guard'), isFalse);
      expect(putJson.containsKey('updated_at'), isFalse);
      expect(putJson['default_outbound_id'], 'ob-main');
      expect(putJson['outbound_profiles'], hasLength(3));
      expect(putJson['custom_rule_groups'], hasLength(2));

      // Helpers keep customRuleGroups and clean up references on delete.
      final edited = tree.withScene(
        'Media',
        const MyPlanSceneRoute(action: 'direct'),
      );
      expect(edited.customRuleGroups, tree.customRuleGroups);

      final removedOb = tree.withoutOutboundProfile('ob-jp-chain');
      expect(removedOb.outboundById('ob-jp-chain'), isNull);
      expect(removedOb.sceneOf('AI-Anthropic').action, 'inherit');
      expect(removedOb.sceneOf('AI-Anthropic').outboundId, '');
      expect(removedOb.customRuleGroups.first.action, 'inherit');
    },
  );

  test(
    'Constraint and validator helpers enforce HTTP exit rules, redaction, and safe names/URLs',
    () {
      expect(
        isMyPlanHttpEntryForbiddenExit(
          entryKind: 'external',
          entryExternalProtocol: 'http',
          exitKind: 'managed',
        ),
        isTrue,
      );
      for (final proto in const [
        'hysteria2',
        'tuic',
        'wireguard',
        'ss',
        'socks5',
      ]) {
        expect(
          isMyPlanHttpEntryForbiddenExit(
            entryKind: 'external',
            entryExternalProtocol: 'http',
            exitKind: 'external',
            exitExternalProtocol: proto,
          ),
          isTrue,
          reason: 'http -> $proto must be forbidden',
        );
      }
      for (final proto in const ['vless', 'vmess', 'trojan', 'http']) {
        expect(
          isMyPlanHttpEntryForbiddenExit(
            entryKind: 'external',
            entryExternalProtocol: 'http',
            exitKind: 'external',
            exitExternalProtocol: proto,
          ),
          isFalse,
          reason: 'http -> $proto should be allowed',
        );
      }

      const creds = MyPlanExternalNodeCredentialsInput(
        uuid: 'secret-uuid',
        password: 'secret-password',
      );
      expect(creds.toString(), 'MyPlanExternalNodeCredentialsInput(redacted)');
      expect(creds.toString(), isNot(contains('secret-uuid')));

      expect(inferMyPlanCustomRuleFormat('https://x.com/a.mrs?v=1'), 'mrs');
      expect(inferMyPlanCustomRuleFormat('https://x.com/a.list'), 'list');
      expect(inferMyPlanCustomRuleFormat('https://x.com/a.srs'), 'srs');
      expect(isValidMyPlanResourceId('ob-main_1'), isTrue);
      expect(isValidMyPlanResourceId('-bad'), isFalse);
      expect(isReservedMyPlanCustomRuleGroupName('AI-Anthropic'), isTrue);
      expect(isReservedMyPlanCustomRuleGroupName('Custom Dev'), isFalse);
      expect(
        isValidMyPlanCustomRuleGroupUrl('https://rules.example.com/dev.mrs'),
        isTrue,
      );
      expect(
        isValidMyPlanCustomRuleGroupUrl('http://rules.example.com/dev.mrs'),
        isFalse,
      );
    },
  );

  test(
    'MyPlanApi preserves outbound_profiles, custom_rule_groups, and handles external-nodes CRUD including 409 conflict',
    () async {
      Object? lastPutBody;
      final adapter = _RoutingTreeAdapter((options) {
        if (options.uri.path == '/api/v1/user/dashboard') {
          return _jsonBody({
            'usage': {
              'period_used_billable_bytes': 1024,
              'period_start': '2026-12-01T00:00:00Z',
              'period_end': '2027-01-01T00:00:00Z',
              'reset_mode': 'monthly_fixed_day',
            },
            'subscription_urls': {'mihomo': '/sub/tok/mihomo.yaml'},
            'nodes': [
              {
                'node_id': 'edge_us',
                'name': 'US Edge',
                'role': 'edge',
                'health_summary': 'good',
                'can_act_as_egress': true,
                'has_socks5_egress': true,
              },
            ],
          });
        }
        if (options.uri.path == '/api/v1/user/routing-tree' &&
            options.method == 'GET') {
          return _jsonBody({
            'default_outbound_id': 'ob-main',
            'cf_policy': {
              'effective_mode': 'off',
              'global_mode': 'off',
              'node_modes': {},
            },
            'node_options': [
              {
                'node_id': 'edge_jp',
                'default_plan_id': 'local',
                'entry_plans': [
                  {
                    'id': 'local',
                    'label': 'Local',
                    'inbound_id': 'primary',
                    'protocol': 'xhttp',
                    'allow_custom_sources': true,
                    'allow_external_relay': true,
                  },
                ],
              },
            ],
            'outbound_profiles': [
              {
                'id': 'ob-main',
                'name': 'JP 主线',
                'entry_kind': 'managed',
                'entry_id': 'edge_jp',
                'protocol': 'auto',
                'entry_plan_id': 'local',
                'exit_mode': 'direct',
              },
              {
                'id': 'ob-claude',
                'name': 'JP -> US 安全',
                'entry_kind': 'managed',
                'entry_id': 'edge_jp',
                'protocol': 'auto',
                'xhttp_directions': {
                  'inbound_id': 'primary',
                  'upload': {'plan_id': 'local'},
                  'download': {'address': 'relay.example', 'port': 8443},
                },
                'exit_mode': 'egress',
                'exit_kind': 'managed',
                'exit_id': 'edge_us',
                'egress_fallback_enabled': false,
              },
            ],
            'scenes': {
              'AI-Anthropic': {
                'action': 'custom',
                'outbound_id': 'ob-claude',
              },
            },
            'custom_rule_groups': [
              {
                'id': 'custom-ai-srs',
                'name': 'Custom AI SRS',
                'parent_group': 'ai',
                'format': 'srs',
                'behavior': 'domain',
                'url': 'https://example.com/rules/ai.srs',
                'action': 'inherit',
              },
            ],
            'anthropic_guard': {
              'status': 'safe',
              'auto_blocked': false,
              'effective_action': 'proxy',
            },
          });
        }
        if (options.uri.path == '/api/v1/user/routing-tree' &&
            options.method == 'PUT') {
          lastPutBody = options.data;
          return _jsonBody(options.data!);
        }
        if (options.uri.path == '/api/v1/user/external-nodes/ext_busy' &&
            options.method == 'DELETE') {
          return _jsonBody(
            {'error': 'external_node_in_use', 'message': '节点仍被出站配置引用'},
            statusCode: 409,
          );
        }
        throw StateError('Unexpected ${options.method} ${options.uri.path}');
      });

      final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
      final session = MyPlanSession(
        server: Uri.parse('https://panel.example'),
        username: 'alice',
        userAccessToken: 'tok-123',
        plan: null,
      );

      final dash = await api.dashboard(session);
      expect(dash.nodes.single.canActAsEgress, isTrue);
      expect(dash.nodes.single.hasSocks5Egress, isTrue);

      final loaded = await api.routingTree(session);
      expect(loaded.nodeOptions.single.entryPlans!.single.allowExternalRelay, isTrue);
      expect(loaded.sceneOf('AI-Anthropic').outboundId, 'ob-claude');
      expect(loaded.outboundById('ob-claude')?.egressFallbackEnabled, isFalse);
      expect(loaded.customRuleGroups.single.id, 'custom-ai-srs');

      final updated = loaded.withScene(
        'AI-OpenAI',
        const MyPlanSceneRoute(action: 'custom', outboundId: 'ob-main'),
      );
      final saved = await api.saveRoutingTree(session, updated);
      expect(saved.sceneOf('AI-OpenAI').outboundId, 'ob-main');
      final sent = lastPutBody! as Map<String, Object?>;
      expect(sent['custom_rule_groups'], hasLength(1));
      expect(sent['outbound_profiles'], hasLength(2));
      expect(sent.containsKey('node_options'), isFalse);
      expect(saved.defaultOutbound?.transport.planId, 'local');
      final chain = saved.outboundById('ob-claude')!;
      expect(chain.transport.directions?.download.address, 'relay.example');
      expect(chain.exitId, 'edge_us');

      expect(
        () => api.deleteExternalNode(session, 'ext_busy'),
        throwsA(isA<DioException>()),
      );
    },
  );

  test(
    'MyPlanOutboundProfile preserves xhttp_mode h3 and normalizes legacy xhttp-h3/xhttp-cf for editing',
    () {
      expect(kMyPlanOutboundXhttpModes, contains('h3'));
      final h3Profile = MyPlanOutboundProfile.fromJson({
        'id': 'ob-h3',
        'name': 'JP H3',
        'entry_kind': 'managed',
        'entry_id': 'edge_jp',
        'protocol': 'xhttp',
        'xhttp_mode': 'h3',
        'exit_mode': 'direct',
      });
      expect(h3Profile.protocol, 'xhttp');
      expect(h3Profile.xhttpMode, 'h3');
      expect(h3Profile.toJson()['xhttp_mode'], 'h3');
      expect(MyPlanOutboundProfile.fromJson(h3Profile.toJson()), h3Profile);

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
    },
  );

  test(
    'supportsWarp parses cleanly, defaults to false, preserves copyWith/equality, and merges in resolveEffectiveMyPlanNodes',
    () async {
      const defaultOpt = MyPlanRoutingTreeNodeOption(
        nodeId: 'edge_a',
        name: 'Edge A',
      );
      expect(defaultOpt.supportsWarp, isFalse);
      expect(defaultOpt.toJson()['supports_warp'], isFalse);

      final copiedOpt = defaultOpt.copyWith(supportsWarp: true);
      expect(copiedOpt.supportsWarp, isTrue);
      expect(copiedOpt == defaultOpt, isFalse);
      expect(
        MyPlanRoutingTreeNodeOption.fromJson(copiedOpt.toJson()),
        copiedOpt,
      );
      expect(
        MyPlanRoutingTreeNodeOption.fromJson(copiedOpt.toJson()).hashCode,
        copiedOpt.hashCode,
      );

      const noWarpTree = MyPlanRoutingTree(
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(nodeId: 'edge_a', name: 'Edge A'),
        ],
      );
      expect(noWarpTree.hasAnyWarpCapableNode, isFalse);
      expect(noWarpTree.nodeSupportsWarp('edge_a'), isFalse);
      expect(noWarpTree.nodeSupportsWarp(' '), isFalse);

      const warpTree = MyPlanRoutingTree(
        nodeOptions: [
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_a',
            name: 'Edge A',
            supportsWarp: false,
          ),
          MyPlanRoutingTreeNodeOption(
            nodeId: 'edge_b',
            name: 'Edge B',
            supportsWarp: true,
          ),
        ],
      );
      expect(warpTree.hasAnyWarpCapableNode, isTrue);
      expect(warpTree.nodeSupportsWarp('edge_a'), isFalse);
      expect(warpTree.nodeSupportsWarp('edge_b'), isTrue);

      const dashNodes = [
        MyPlanNodeSummary(
          nodeId: 'edge_a',
          name: 'Edge A',
          role: 'edge',
          healthSummary: 'good',
          recentPingMs: 32,
          supportsWarp: false,
        ),
        MyPlanNodeSummary(
          nodeId: 'edge_b',
          name: 'Edge B',
          role: 'edge',
          healthSummary: 'good',
          recentPingMs: 45,
          supportsWarp: false,
        ),
      ];
      final merged = resolveEffectiveMyPlanNodes(dashNodes, warpTree);
      expect(merged, hasLength(2));
      expect(merged[0].supportsWarp, isFalse);
      expect(merged[1].supportsWarp, isTrue);
      expect(merged[1].recentPingMs, 45);

      final adapter = _RoutingTreeAdapter((options) {
        if (options.uri.path == '/api/v1/user/dashboard') {
          return _jsonBody({
            'usage': {
              'period_used_billable_bytes': 0,
              'period_start': '2026-12-01T00:00:00Z',
              'period_end': '2027-01-01T00:00:00Z',
              'reset_mode': 'monthly_fixed_day',
            },
            'subscription_urls': {'mihomo': '/sub/tok/mihomo.yaml'},
            'nodes': [
              {
                'node_id': 'edge_warp',
                'name': 'WARP Edge',
                'role': 'edge',
                'health_summary': 'good',
                'supports_warp': true,
              },
              {
                'node_id': 'edge_plain',
                'name': 'Plain Edge',
                'role': 'edge',
                'health_summary': 'good',
              },
            ],
          });
        }
        throw StateError('Unexpected ${options.method} ${options.uri.path}');
      });
      final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
      final dash = await api.dashboard(
        MyPlanSession(
          server: Uri.parse('https://panel.example'),
          username: 'alice',
          userAccessToken: 'tok-123',
          plan: null,
        ),
      );
      expect(dash.nodes[0].supportsWarp, isTrue);
      expect(dash.nodes[1].supportsWarp, isFalse);
    },
  );
}
