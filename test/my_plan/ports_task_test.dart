import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/bootstrap.dart';
import 'package:fl_clash/my_plan/cf_directions.dart';
import 'package:fl_clash/my_plan/l10n.dart';
import 'package:fl_clash/my_plan/port_state.dart';
import 'package:fl_clash/my_plan/ports.dart';
import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:fl_clash/my_plan/profile_overlay.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import '../helpers/test_profiles.dart';

class _RecordingSetupAction extends SetupAction {
  int applyDebounceCalls = 0;
  bool? lastApplySilence;
  int updateConfigDebounceCalls = 0;

  @override
  void applyProfileDebounce({bool silence = false, bool force = false}) {
    applyDebounceCalls++;
    lastApplySilence = silence;
  }

  @override
  Future<void> updateConfigDebounce() async {
    updateConfigDebounceCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppLocalizations localizations;

  setUpAll(() async {
    localizations = loadAppLocalizations(const Locale('en'));
  });

    MakeRealProfileState buildState({
      Mode mode = Mode.rule,
      MyPlanPortSettings myPlanPorts = const MyPlanPortSettings(),
      bool safeMode = false,
      List<String> rules = const ['GEOSITE,cn,DIRECT', 'MATCH,PROXY'],
      Map<String, dynamic>? ruleProviders,
      List<Map<String, dynamic>>? proxies,
      List<String> baseAntiLoopRules = const [],
      List<ProfileProxyMeta> baseProxyMeta = const [],
      String cfPolicyMode = 'off',
    }) {
      return MakeRealProfileState(
        profilesPath: '/profiles',
        profileId: 9,
        rawConfig: {
          'proxies': ?proxies,
          'rules': rules,
          'rule-providers': ?ruleProviders,
        },
        realPatchConfig: PatchClashConfig(mode: mode),
        appendSystemDns: false,
        proxyGroups: const [],
        rules: const [],
        addedRules: const [],
        defaultUA: 'FlClash-Test',
        safeMode: safeMode,
        myPlanOverlay: MyPlanProfileOverlay(
          ports: myPlanPorts,
          antiLoopRules: baseAntiLoopRules,
          proxyMeta: baseProxyMeta,
          cfPolicyMode: cfPolicyMode,
          profileId: 9,
        ),
      );
    }

  test(
    'defaults disable all exclusive ports and preserve base config',
    () async {
      const defaults = MyPlanPortSettings();
      expect(defaults.hasAnyEnabled, isFalse);
      expect(defaults.globalPort, 17891);
      expect(defaults.rulePort, 17892);
      expect(defaults.directPort, 17893);

      final result = await makeRealProfileTask(buildState(mode: Mode.global));
      final doc = loadYaml(result.yaml) as YamlMap;
      expect(doc['mode'], 'global');
      expect(doc['listeners'], isNull);
      expect(doc['rules'], ['GEOSITE,cn,DIRECT', 'MATCH,PROXY']);
    },
  );

  test('injects enabled exclusive listeners on loopback with sub-rules', () async {
    final result = await makeRealProfileTask(
      buildState(
        mode: Mode.rule,
        baseAntiLoopRules: const ['IP-CIDR,203.0.113.10/32,DIRECT,no-resolve'],
        myPlanPorts: const MyPlanPortSettings(
          globalEnabled: true,
          ruleEnabled: true,
          directEnabled: true,
          globalPortDirectExceptions: ['example.com', '10.0.0.0/8', 'geosite:cn'],
          directPortProxyExceptions: ['api.openai.com', '1.1.1.1/32'],
        ),
      ),
    );
    final doc = loadYaml(result.yaml) as YamlMap;
    expect(doc['mode'], 'rule');
    final listeners = doc['listeners'] as YamlList;
    expect(listeners, hasLength(3));
    expect(Map<String, dynamic>.from(listeners[0] as YamlMap), {
      'name': 'my-plan-global',
      'type': 'mixed',
      'port': 17891,
      'listen': '127.0.0.1',
      'rule': myPlanGlobalPortSubRuleName,
      'udp': true,
    });
    expect(Map<String, dynamic>.from(listeners[1] as YamlMap), {
      'name': 'my-plan-rule',
      'type': 'mixed',
      'port': 17892,
      'listen': '127.0.0.1',
      'udp': true,
    });
    expect(Map<String, dynamic>.from(listeners[2] as YamlMap), {
      'name': 'my-plan-direct',
      'type': 'mixed',
      'port': 17893,
      'listen': '127.0.0.1',
      'rule': myPlanDirectPortSubRuleName,
      'udp': true,
    });
    final subRules = doc['sub-rules'] as YamlMap;
    expect(
      (subRules[myPlanGlobalPortSubRuleName] as YamlList).cast<String>().toList(),
      [
        'IP-CIDR,203.0.113.10/32,DIRECT,no-resolve',
        'GEOSITE,private,DIRECT',
        'GEOIP,private,DIRECT,no-resolve',
        'DOMAIN-SUFFIX,example.com,DIRECT',
        'IP-CIDR,10.0.0.0/8,DIRECT,no-resolve',
        'GEOSITE,cn,DIRECT',
        'MATCH,PROXY',
      ],
    );
    expect(
      (subRules[myPlanDirectPortSubRuleName] as YamlList).cast<String>().toList(),
      [
        'DOMAIN-SUFFIX,api.openai.com,PROXY',
        'IP-CIDR,1.1.1.1/32,PROXY,no-resolve',
        'MATCH,DIRECT',
      ],
    );
  });

  test(
    'keeps core mode in rule and guards non-rule traffic when rule port enabled',
    () async {
      for (final (mode, expectedRule) in [
        (Mode.global, 'NOT,((IN-NAME,my-plan-rule)),GLOBAL'),
        (Mode.direct, 'NOT,((IN-NAME,my-plan-rule)),DIRECT'),
      ]) {
        final result = await makeRealProfileTask(
          buildState(
            mode: mode,
            myPlanPorts: const MyPlanPortSettings(ruleEnabled: true),
          ),
        );
        final doc = loadYaml(result.yaml) as YamlMap;
        expect(doc['mode'], 'rule');
        expect((doc['rules'] as YamlList).first, expectedRule);
      }

      final safe = await makeRealProfileTask(
        buildState(
          mode: Mode.global,
          safeMode: true,
          myPlanPorts: const MyPlanPortSettings(
            globalEnabled: true,
            ruleEnabled: true,
            directEnabled: true,
          ),
        ),
      );
      final safeDoc = loadYaml(safe.yaml) as YamlMap;
      expect(safeDoc['listeners'], isEmpty);
      expect(safeDoc['mode'], 'global');
    },
  );

  test('validates exclusive port range and conflicts', () {
    final myPlanL10n = MyPlanL10n.forLocale(const Locale('en'));
    final labels = {
      MyPlanPortKind.global: myPlanL10n.exclusivePortGlobal,
      MyPlanPortKind.rule: myPlanL10n.exclusivePortRule,
      MyPlanPortKind.direct: myPlanL10n.exclusivePortDirect,
    };
    final valid = validateMyPlanPorts(
      inputs: {
        MyPlanPortKind.global: '17891',
        MyPlanPortKind.rule: '17892',
        MyPlanPortKind.direct: '17893',
      },
      labels: labels,
      clashConfig: const PatchClashConfig(mixedPort: 7890),
      appLocalizations: localizations,
    );
    expect(valid, isEmpty);

    final conflict = validateMyPlanPorts(
      inputs: {
        MyPlanPortKind.global: '7890',
        MyPlanPortKind.rule: '17892',
        MyPlanPortKind.direct: '17892',
      },
      labels: labels,
      clashConfig: const PatchClashConfig(mixedPort: 7890),
      appLocalizations: localizations,
    );
    expect(conflict.keys, {
      MyPlanPortKind.global,
      MyPlanPortKind.rule,
      MyPlanPortKind.direct,
    });
  });

  test('listeners trigger overlay rebuild and mode coercion only while rule port is enabled', () {
    final setupAction = _RecordingSetupAction();
    final container = ProviderContainer(
      overrides: [
        setupActionProvider.overrideWith(() => setupAction),
        profilesProvider.overrideWith(TestProfiles.new),
      ],
    );
    addTearDown(container.dispose);
    registerMyPlanListeners(container);

    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.global));
    expect(setupAction.applyDebounceCalls, 0);
    expect(setupAction.updateConfigDebounceCalls, 0);

    container
        .read(myPlanPortSettingsProvider.notifier)
        .update((state) => state.copyWith(ruleEnabled: true));
    expect(setupAction.applyDebounceCalls, 1);
    expect(setupAction.lastApplySilence, isTrue);
    expect(setupAction.updateConfigDebounceCalls, 1);

    container
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mode: Mode.direct));
    expect(setupAction.applyDebounceCalls, 2);

    final modeProbe = Provider<Mode>((ref) {
      ref.watch(myPlanPortSettingsProvider);
      return applyMyPlanModeCoercion(ref, Mode.global);
    });
    expect(container.read(modeProbe), Mode.rule);

    container
        .read(myPlanPortSettingsProvider.notifier)
        .update((state) => state.copyWith(ruleEnabled: false));
    expect(setupAction.applyDebounceCalls, 3);
    expect(setupAction.updateConfigDebounceCalls, 2);
    expect(container.read(modeProbe), Mode.global);
  });

  test(
    'MyPlanPortSettings preserves backward-compatible JSON and round-trips localRouting',
    () {
      final legacy = MyPlanPortSettings.fromJson(const {'globalEnabled': true});
      expect(legacy.globalEnabled, isTrue);
      expect(legacy.localRouting, const MyPlanLocalRouting());
      expect(legacy.localRouting.hasAnyActiveRule, isFalse);

      final configured = MyPlanPortSettings(
        ruleEnabled: true,
        localRouting: const MyPlanLocalRouting(
          anthropicMode: 'proxy',
          sshProcessDirect: true,
          localDirectEntries: ['dev.example.com:2222'],
        ).withAppRoutingMode('com.termux', 'direct'),
      );
      final restored = MyPlanPortSettings.fromJson(configured.toJson());
      expect(restored, configured);
      expect(restored.hashCode, configured.hashCode);
      expect(
        restored.localRouting.withAppRoutingMode('com.termux', 'rule').appRoutingModes,
        isEmpty,
      );
    },
  );

  test(
    'injects Tier-2 app routing, SSH processes, host:port/CIDR/domain entries, and AI overrides with auto rule-providers',
    () async {
      final existingCustomProvider = {
        'type': 'http',
        'behavior': 'domain',
        'format': 'mrs',
        'url': 'https://custom.example/anthropic.mrs',
        'interval': 3600,
      };
      const localRouting = MyPlanLocalRouting(
        anthropicMode: 'proxy',
        openaiMode: 'inherit',
        geminiMode: 'direct',
        othersMode: 'reject',
        sshProcessDirect: true,
        localDirectEntries: [
          '198.51.100.20',
          '203.0.113.0/24',
          'git.example.com',
          'dev.example.com:2222',
          '[2001:db8::1]:2222',
        ],
        localProxyEntries: [
          'internal.corp:8443',
        ],
        appRoutingModes: {
          'com.termux': 'direct',
          'org.telegram.messenger': 'global',
        },
      );

      final result = await makeRealProfileTask(
        buildState(
          mode: Mode.global,
          ruleProviders: {'anthropic': existingCustomProvider},
          myPlanPorts: const MyPlanPortSettings(
            ruleEnabled: true,
            localRouting: localRouting,
          ),
        ),
      );
      final doc = loadYaml(result.yaml) as YamlMap;
      final rules = (doc['rules'] as YamlList).cast<String>().toList();

      expect(rules, [
        'GEOSITE,private,DIRECT',
        'GEOIP,private,DIRECT,no-resolve',
        'NOT,((IN-NAME,my-plan-rule)),GLOBAL',
        'PROCESS-NAME,com.termux,DIRECT',
        'PROCESS-NAME,org.telegram.messenger,PROXY',
        'PROCESS-NAME,ssh,DIRECT',
        'PROCESS-NAME,scp,DIRECT',
        'PROCESS-NAME,sftp,DIRECT',
        'PROCESS-NAME,ssh.exe,DIRECT',
        'PROCESS-NAME,scp.exe,DIRECT',
        'PROCESS-NAME,sftp.exe,DIRECT',
        'IP-CIDR,198.51.100.20/32,DIRECT,no-resolve',
        'IP-CIDR,203.0.113.0/24,DIRECT,no-resolve',
        'DOMAIN-SUFFIX,git.example.com,DIRECT',
        'AND,((DOMAIN-SUFFIX,dev.example.com),(DST-PORT,2222)),DIRECT',
        'AND,((IP-CIDR6,2001:db8::1/128),(DST-PORT,2222)),DIRECT',
        'AND,((DOMAIN-SUFFIX,internal.corp),(DST-PORT,8443)),PROXY',
        'RULE-SET,anthropic,PROXY',
        'RULE-SET,google-gemini,DIRECT',
        'RULE-SET,ai,REJECT',
        'GEOSITE,cn,DIRECT',
        'MATCH,PROXY',
      ]);
      expect(rules.any((r) => r.contains('RULE-SET,openai')), isFalse);

      final providers = doc['rule-providers'] as YamlMap;
      expect(
        (providers['anthropic'] as YamlMap)['url'],
        'https://custom.example/anthropic.mrs',
      );
      expect(providers.containsKey('openai'), isFalse);
      expect(
        (providers['google-gemini'] as YamlMap)['url'],
        'https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/c8c1a27018377ec8a7f60c320efb3023681909eb/geo/geosite/google-gemini.mrs',
      );
      expect(
        (providers['ai'] as YamlMap)['url'],
        'https://raw.githubusercontent.com/MetaCubeX/meta-rules-dat/c8c1a27018377ec8a7f60c320efb3023681909eb/geo/geosite/category-ai-chat-!cn.mrs',
      );
      expect((providers['ai'] as YamlMap)['format'], 'mrs');
      expect((providers['ai'] as YamlMap)['behavior'], 'domain');
    },
  );

  test(
    'Android global_with_exceptions and direct_with_exceptions force rule mode and honor anti-loop precedence',
    () async {
      final globalResult = await makeRealProfileTask(
        buildState(
          mode: Mode.global,
          baseAntiLoopRules: const [
            'IP-CIDR,198.51.100.8/32,DIRECT,no-resolve',
          ],
          myPlanPorts: const MyPlanPortSettings(
            globalPortDirectExceptions: ['synced.example.com'],
            localRouting: MyPlanLocalRouting(
              androidGlobalOverride: 'global_with_exceptions',
              androidGlobalDirectExceptions: ['bank.example.com', '10.20.0.0/16', 'geosite:cn'],
              syncExceptionsWithPortsAndLocal: true,
              localDirectEntries: ['local-only.example.com'],
              appRoutingModes: {'com.termux': 'direct'},
            ),
          ),
        ),
      );
      final globalDoc = loadYaml(globalResult.yaml) as YamlMap;
      expect(globalDoc['mode'], 'rule');
      expect(
        (globalDoc['rules'] as YamlList).cast<String>().toList(),
        [
          'IP-CIDR,198.51.100.8/32,DIRECT,no-resolve',
          'GEOSITE,private,DIRECT',
          'GEOIP,private,DIRECT,no-resolve',
          'DOMAIN-SUFFIX,bank.example.com,DIRECT',
          'IP-CIDR,10.20.0.0/16,DIRECT,no-resolve',
          'GEOSITE,cn,DIRECT',
          'DOMAIN-SUFFIX,synced.example.com,DIRECT',
          'DOMAIN-SUFFIX,local-only.example.com,DIRECT',
          'PROCESS-NAME,com.termux,DIRECT',
          'MATCH,PROXY',
          'GEOSITE,cn,DIRECT',
          'MATCH,PROXY',
        ],
      );

      final directResult = await makeRealProfileTask(
        buildState(
          mode: Mode.direct,
          baseAntiLoopRules: const [
            'IP-CIDR,198.51.100.8/32,DIRECT,no-resolve',
          ],
          myPlanPorts: const MyPlanPortSettings(
            directPortProxyExceptions: ['api.anthropic.com'],
            localRouting: MyPlanLocalRouting(
              androidGlobalOverride: 'direct_with_exceptions',
              androidDirectProxyExceptions: ['github.com', '1.1.1.1/32'],
              syncExceptionsWithPortsAndLocal: true,
              localProxyEntries: ['claude.ai'],
              appRoutingModes: {'org.telegram.messenger': 'global'},
            ),
          ),
        ),
      );
      final directDoc = loadYaml(directResult.yaml) as YamlMap;
      expect(directDoc['mode'], 'rule');
      expect(
        (directDoc['rules'] as YamlList).cast<String>().toList(),
        [
          'IP-CIDR,198.51.100.8/32,DIRECT,no-resolve',
          'GEOSITE,private,DIRECT',
          'GEOIP,private,DIRECT,no-resolve',
          'DOMAIN-SUFFIX,github.com,PROXY',
          'IP-CIDR,1.1.1.1/32,PROXY,no-resolve',
          'DOMAIN-SUFFIX,api.anthropic.com,PROXY',
          'DOMAIN-SUFFIX,claude.ai,PROXY',
          'PROCESS-NAME,org.telegram.messenger,PROXY',
          'MATCH,DIRECT',
          'GEOSITE,cn,DIRECT',
          'MATCH,PROXY',
        ],
      );
    },
  );

  test(
    'listeners and mode coercion force rule mode when Android global override is active',
    () {
      final setupAction = _RecordingSetupAction();
      final container = ProviderContainer(
        overrides: [
          setupActionProvider.overrideWith(() => setupAction),
          profilesProvider.overrideWith(TestProfiles.new),
        ],
      );
      addTearDown(container.dispose);
      registerMyPlanListeners(container);

      container
          .read(patchClashConfigProvider.notifier)
          .update((state) => state.copyWith(mode: Mode.global));
      container.read(myPlanPortSettingsProvider.notifier).update(
        (state) => state.copyWith(
          localRouting: state.localRouting.copyWith(
            androidGlobalOverride: 'global_with_exceptions',
          ),
        ),
      );
      expect(setupAction.applyDebounceCalls, 1);
      expect(setupAction.updateConfigDebounceCalls, 1);
      final modeProbe = Provider<Mode>((ref) {
        ref.watch(myPlanPortSettingsProvider);
        return applyMyPlanModeCoercion(ref, Mode.global);
      });
      expect(container.read(modeProbe), Mode.rule);
    },
  );

  test(
    'resolves node:<id> from baseProxyMeta and applies CF server overrides only when CF policy is enabled',
    () async {
      const choices = [(profileId:9,plan:'demo/main',revision:7,mode:CfMode.fixed,upload:'192.0.2.1',download:'192.0.2.1')];
      const proxyMeta = [
        ProfileProxyMeta(
          name: 'Tokyo [CF]',
          type: 'vless',
          network: 'xhttp',
          id: 'node_tokyo',
          nodeId: 'node_tokyo',
          servername: 'cf.tokyo.example',
        ),
      ];
      const localRouting = MyPlanLocalRouting(
        activeProfileSlug: 'main',
        activeProfileRules: [
          MyPlanRoutingProfileRule(
            id: 'r1',
            type: 'DOMAIN-SUFFIX',
            value: 'openai.com',
            action: 'node:node_tokyo',
          ),
        ],
      );

      final offResult = await makeRealProfileTask(
        buildState(
          rules: const [
            'IP-CIDR,198.51.100.12/32,DIRECT,no-resolve',
            'GEOSITE,cn,DIRECT',
            'MATCH,PROXY',
          ],
          baseAntiLoopRules: const [
            'IP-CIDR,198.51.100.12/32,DIRECT,no-resolve',
          ],
          baseProxyMeta: proxyMeta,
          cfPolicyMode: 'off',
          myPlanPorts: const MyPlanPortSettings(
            cfPreferences: choices,
            localRouting: localRouting,
          ),
        ),
      );
      final offDoc = loadYaml(offResult.yaml) as YamlMap;
      expect(offDoc['cf-proxy-server-overrides'], isNull);
      expect(
        (offDoc['rules'] as YamlList).cast<String>().toList(),
        [
          'IP-CIDR,198.51.100.12/32,DIRECT,no-resolve',
          'GEOSITE,private,DIRECT',
          'GEOIP,private,DIRECT,no-resolve',
          'DOMAIN-SUFFIX,openai.com,Tokyo [CF]',
          'GEOSITE,cn,DIRECT',
          'MATCH,PROXY',
        ],
      );

      final optInBaseResult = await makeRealProfileTask(
        buildState(
          baseProxyMeta: proxyMeta,
          cfPolicyMode: 'opt_in',
          myPlanPorts: const MyPlanPortSettings(
            cfPreferences: choices,
            localRouting: localRouting,
          ),
        ),
      );
      final optInBaseDoc = loadYaml(optInBaseResult.yaml) as YamlMap;
      expect(
        optInBaseDoc['cf-proxy-server-overrides'],
        [{'plan':'demo/main','revision':7,'upload':'192.0.2.1','download':'192.0.2.1'}],
      );

      final rawOverrideResult = await makeRealProfileTask(
        buildState(
          cfPolicyMode: 'force_global',
          proxies: [
            {
              'name': 'Edge-Alpha',
              'type': 'vless',
              'server': 'edge-alpha.example',
              'network':'xhttp','port':443,'tls':true,
              'x-horizon-cf':{'version':1,'plan':'demo/main','revision':7,'upload':true,'download':true,'split':false},
              'servername': 'edge-alpha.example',
              'skip-cert-verify': false,
              'xhttp-opts': {'host': 'edge-alpha.example', 'path': '/x'},
            },
            {
              'name': 'Direct-Fallback',
              'type': 'vless',
              'server': 'direct.example',
            },
          ],
          myPlanPorts: const MyPlanPortSettings(
            cfPreferences: choices,
          ),
        ),
      );
      final rawOverrideDoc = loadYaml(rawOverrideResult.yaml) as YamlMap;
      final outProxies = rawOverrideDoc['proxies'] as YamlList;
      final alpha = Map<String, dynamic>.from(outProxies[0] as YamlMap);
      final beta = Map<String, dynamic>.from(outProxies[1] as YamlMap);
      expect(alpha['server'], '192.0.2.1');
      expect(alpha['servername'], 'edge-alpha.example');
      expect(alpha['skip-cert-verify'], isFalse);
      expect(
        (alpha['xhttp-opts'] as YamlMap)['host'],
        'edge-alpha.example',
      );
      expect(beta['server'], 'direct.example');
    },
  );
}
