import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/ports.dart';
import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:fl_clash/my_plan/profile_overlay.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('MyPlanLocalRouting overlay & anti-loop ordering invariant', () {
    test('strictly places Tier-2 rules AFTER leading anti-loop managed-node IP / private DIRECT rules and BEFORE regular Tier-1 rules', () {
      const baseRules = <String>[
        'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
        'IP-CIDR6,2001:db8::1/128,DIRECT,no-resolve',
        'GEOSITE,private,DIRECT',
        'GEOIP,private,DIRECT,no-resolve',
        'DST-PORT,22,DIRECT',
        'IP-CIDR,203.0.113.0/24,DIRECT,no-resolve',
        'GEOSITE,cn,DIRECT',
        'MATCH,ProxyGroup',
      ];

      expect(countMyPlanAntiLoopPrefixRules(baseRules), 4);

      const localRouting = MyPlanLocalRouting(
        activeProfileSlug: 'dev-profile',
        activeProfileRules: [
          MyPlanRoutingProfileRule(
            id: 'r1',
            type: 'DOMAIN-SUFFIX',
            value: 'claude.ai',
            action: 'node:node_jp',
          ),
          MyPlanRoutingProfileRule(
            id: 'r2',
            type: 'IP-CIDR',
            value: '203.0.113.5',
            action: 'PROXY',
          ),
          MyPlanRoutingProfileRule(
            id: 'r3',
            type: 'PROCESS-NAME',
            value: 'curl',
            action: 'node:missing_node',
          ),
          MyPlanRoutingProfileRule(
            id: 'r4',
            type: 'ANDROID-PACKAGE',
            value: 'com.termux',
            action: 'DIRECT',
          ),
          MyPlanRoutingProfileRule(
            id: 'r5',
            type: 'DOMAIN',
            value: 'disabled.example.com',
            action: 'REJECT',
            enabled: false,
          ),
        ],
        sshProcessDirect: true,
        localDirectEntries: ['internal.corp:2222'],
        localProxyEntries: ['198.51.100.8'],
        anthropicMode: 'reject',
        appRoutingModes: {'com.termux': 'direct'},
        nodeDisplayNames: {'node_jp': 'JP Edge'},
      );

      final rawConfig = <String, dynamic>{
        'proxies': [
          {'name': '🇯🇵 JP Edge', 'type': 'ss'},
        ],
      };

      final compiled = applyMyPlanLocalRoutingOverlay(
        localRouting: localRouting,
        baseRules: baseRules,
        globalTarget: 'ProxyGroup',
        rawConfig: rawConfig,
        resolveRuleProviderPath: (name, _) => '/providers/$name.mrs',
      );

      expect(compiled, [
        // 1) 一层防回环保护区必须牢牢在最前面
        'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
        'IP-CIDR6,2001:db8::1/128,DIRECT,no-resolve',
        'GEOSITE,private,DIRECT',
        'GEOIP,private,DIRECT,no-resolve',
        // 2) 二层规则严格插在防回环之后、一层普通规则之前
        'DOMAIN-SUFFIX,claude.ai,🇯🇵 JP Edge',
        'IP-CIDR,203.0.113.5/32,ProxyGroup,no-resolve',
        'PROCESS-NAME,curl,ProxyGroup',
        'PROCESS-NAME,com.termux,DIRECT',
        'PROCESS-NAME,ssh,DIRECT',
        'PROCESS-NAME,scp,DIRECT',
        'PROCESS-NAME,sftp,DIRECT',
        'PROCESS-NAME,ssh.exe,DIRECT',
        'PROCESS-NAME,scp.exe,DIRECT',
        'PROCESS-NAME,sftp.exe,DIRECT',
        'AND,((DOMAIN-SUFFIX,internal.corp),(DST-PORT,2222)),DIRECT',
        'IP-CIDR,198.51.100.8/32,ProxyGroup,no-resolve',
        'RULE-SET,anthropic,REJECT',
        // 3) 一层其余普通规则
        'DST-PORT,22,DIRECT',
        'IP-CIDR,203.0.113.0/24,DIRECT,no-resolve',
        'GEOSITE,cn,DIRECT',
        'MATCH,ProxyGroup',
      ]);
    });

    test('withActiveProfile syncs ANDROID-PACKAGE rules with appRoutingModes cleanly and removes stale profile packages', () {
      const profileA = MyPlanRoutingProfile(
        id: 'pa',
        slug: 'profile-a',
        name: 'Profile A',
        rules: [
          MyPlanRoutingProfileRule(
            id: 'a1',
            type: 'ANDROID-PACKAGE',
            value: 'com.termux',
            action: 'DIRECT',
          ),
          MyPlanRoutingProfileRule(
            id: 'a2',
            type: 'ANDROID-PACKAGE',
            value: 'org.telegram.messenger',
            action: 'PROXY',
          ),
        ],
      );
      const profileB = MyPlanRoutingProfile(
        id: 'pb',
        slug: 'profile-b',
        name: 'Profile B',
        rules: [
          MyPlanRoutingProfileRule(
            id: 'b1',
            type: 'ANDROID-PACKAGE',
            value: 'com.Slack',
            action: 'node:node_jp',
          ),
        ],
      );

      final manualBase = const MyPlanLocalRouting().withAppRoutingMode(
        'com.manual.app',
        'direct',
      );
      final withA = manualBase.withActiveProfile(profileA);
      expect(withA.activeProfileSlug, 'profile-a');
      expect(withA.appRoutingModes, {
        'com.manual.app': 'direct',
        'com.termux': 'direct',
        'org.telegram.messenger': 'global',
      });
      expect(withA.hasActiveAndroidPackageRules, isTrue);

      final withB = withA.withActiveProfile(profileB);
      expect(withB.activeProfileSlug, 'profile-b');
      expect(withB.appRoutingModes, {
        'com.manual.app': 'direct',
        'com.Slack': 'global',
      });

      final restored = MyPlanLocalRouting.fromJson(withB.toJson());
      expect(restored, withB);

      // 旧版本无 activeProfileSlug/activeProfileRules 的 JSON 零破坏迁移
      final legacy = MyPlanLocalRouting.fromJson(const {
        'sshProcessDirect': true,
        'localDirectEntries': ['git.example.com'],
      });
      expect(legacy.sshProcessDirect, isTrue);
      expect(legacy.activeProfileSlug, isNull);
      expect(legacy.activeProfileRules, isEmpty);
    });

    test('makeRealProfileTask preserves anti-loop order and resolves node:<id> from proxies', () async {
      const local = MyPlanLocalRouting(
        activeProfileSlug: 'corp',
        activeProfileRules: [
          MyPlanRoutingProfileRule(
            id: 'c1',
            type: 'DOMAIN-SUFFIX',
            value: 'dev.corp.internal',
            action: 'node:node_jp',
          ),
        ],
        nodeDisplayNames: {'node_jp': 'JP Edge'},
      );
      final result = await makeRealProfileTask(
        const MakeRealProfileState(
          profilesPath: '/profiles',
          profileId: 1,
          rawConfig: {
            'proxies': [
              {'name': '🇯🇵 JP Edge', 'type': 'ss'},
            ],
            'rules': [
              'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
              'GEOIP,private,DIRECT,no-resolve',
              'GEOSITE,cn,DIRECT',
              'MATCH,PROXY',
            ],
          },
          realPatchConfig: PatchClashConfig(mode: Mode.rule),
          appendSystemDns: false,
          proxyGroups: [],
          rules: [],
          addedRules: [],
          defaultUA: 'FlClash-Test',
          safeMode: false,
          myPlanOverlay: MyPlanProfileOverlay(
            ports: MyPlanPortSettings(localRouting: local),
          ),
        ),
      );
      final doc = loadYaml(result.yaml) as YamlMap;
      final rules = (doc['rules'] as YamlList).cast<String>().toList();
      expect(rules, [
        'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
        'GEOIP,private,DIRECT,no-resolve',
        'GEOSITE,private,DIRECT',
        'DOMAIN-SUFFIX,dev.corp.internal,🇯🇵 JP Edge',
        'GEOSITE,cn,DIRECT',
        'MATCH,PROXY',
      ]);
    });

    test('injects missing GEOSITE/GEOIP private guards ahead of local proxy, port, AI, and Tier-2 rules', () {
      const baseWithManagedIpOnly = <String>[
        'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
        'GEOSITE,cn,DIRECT',
        'MATCH,ProxyGroup',
      ];
      const rawConfig = <String, dynamic>{
        'proxies': [
          {'id': 'node_jp', 'name': '🇯🇵 JP Edge'},
        ],
      };

      // 1) localProxyEntries including host:port (AND port rule)
      final withLocalProxy = applyMyPlanLocalRoutingOverlay(
        localRouting: const MyPlanLocalRouting(
          localProxyEntries: ['internal.corp:8443', '198.51.100.8'],
        ),
        baseRules: baseWithManagedIpOnly,
        baseAntiLoopRules: const [
          'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
          'GEOSITE,private,DIRECT',
          'GEOIP,private,DIRECT,no-resolve',
        ],
        globalTarget: 'ProxyGroup',
        rawConfig: rawConfig,
        resolveRuleProviderPath: (name, _) => '/providers/$name.mrs',
      );
      expect(withLocalProxy, [
        'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
        'GEOSITE,private,DIRECT',
        'GEOIP,private,DIRECT,no-resolve',
        'AND,((DOMAIN-SUFFIX,internal.corp),(DST-PORT,8443)),ProxyGroup',
        'IP-CIDR,198.51.100.8/32,ProxyGroup,no-resolve',
        'GEOSITE,cn,DIRECT',
        'MATCH,ProxyGroup',
      ]);

      // 2) AI override rule (RULE-SET)
      final withAiOverride = applyMyPlanLocalRoutingOverlay(
        localRouting: const MyPlanLocalRouting(openaiMode: 'proxy'),
        baseRules: const ['GEOSITE,cn,DIRECT', 'MATCH,ProxyGroup'],
        globalTarget: 'ProxyGroup',
        rawConfig: Map<String, dynamic>.from(rawConfig),
        resolveRuleProviderPath: (name, _) => '/providers/$name.mrs',
      );
      expect(withAiOverride, [
        'GEOSITE,private,DIRECT',
        'GEOIP,private,DIRECT,no-resolve',
        'RULE-SET,openai,ProxyGroup',
        'GEOSITE,cn,DIRECT',
        'MATCH,ProxyGroup',
      ]);

      // 3) Tier-2 DST-PORT proxy rule
      final withTier2PortRule = applyMyPlanLocalRoutingOverlay(
        localRouting: const MyPlanLocalRouting(
          activeProfileSlug: 'ports',
          activeProfileRules: [
            MyPlanRoutingProfileRule(
              id: 'p1',
              type: 'DST-PORT',
              value: '443',
              action: 'PROXY',
            ),
          ],
        ),
        baseRules: baseWithManagedIpOnly,
        globalTarget: 'ProxyGroup',
        rawConfig: rawConfig,
        resolveRuleProviderPath: (name, _) => '/providers/$name.mrs',
      );
      expect(withTier2PortRule, [
        'IP-CIDR,192.0.2.67/32,DIRECT,no-resolve',
        'GEOSITE,private,DIRECT',
        'GEOIP,private,DIRECT,no-resolve',
        'DST-PORT,443,ProxyGroup',
        'GEOSITE,cn,DIRECT',
        'MATCH,ProxyGroup',
      ]);

      // 4) Pure DIRECT-only rules do not needlessly inject extra private guards
      final directOnly = applyMyPlanLocalRoutingOverlay(
        localRouting: const MyPlanLocalRouting(
          sshProcessDirect: true,
          localDirectEntries: ['git.example.com'],
        ),
        baseRules: const ['GEOSITE,cn,DIRECT', 'MATCH,ProxyGroup'],
        globalTarget: 'ProxyGroup',
        rawConfig: rawConfig,
        resolveRuleProviderPath: (name, _) => '/providers/$name.mrs',
      );
      expect(directOnly.take(2).toList(), [
        'PROCESS-NAME,ssh,DIRECT',
        'PROCESS-NAME,scp,DIRECT',
      ]);
      expect(directOnly.contains('GEOSITE,private,DIRECT'), isFalse);
    });
  });
}
