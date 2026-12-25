import 'package:fl_clash/my_plan/cf_directions.dart';
import 'package:fl_clash/my_plan/ports.dart';
import 'package:fl_clash/my_plan/profile_overlay.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _cfProxy({
  required String name,
  required String plan,
  required String server,
  String? ipVersion,
  bool split = false,
  bool upload = true,
  bool download = true,
}) {
  return {
    'name': name,
    'type': 'vless',
    'network': 'xhttp',
    'server': server,
    'port': 443,
    'tls': true,
    'servername': 'edge.example.test',
    'ip-version': ?ipVersion,
    'x-horizon-cf': {
      'version': 1,
      'plan': plan,
      'revision': 2,
      'upload': upload,
      'download': download,
      'split': split,
    },
    'xhttp-opts': {
      'mode': 'packet-up',
      'host': 'edge.example.test',
      if (split)
        'download-settings': {
          'server': server,
          'port': 443,
          'tls': true,
          'servername': 'edge.example.test',
          'host': 'edge.example.test',
        },
    },
  };
}

void main() {
  test('CF Profile applies single pinned edge IP across all hosts, with per-host override and v4/v6 slot safety', () {
    final settings = const CfOptimizerSettings()
        .upsertProfile(
          const CfProfile(
            id: defaultCfProfileId,
            name: '默认优选',
            pinnedIpv4: '104.21.10.10',
            pinnedIpv6: '2606:4700::10',
          ),
        )
        .upsertProfile(
          const CfProfile(
            id: 'us_dl',
            name: '美西下载',
            pinnedIpv4: '172.67.20.20',
            pinnedIpv6: '2606:4700::20',
          ),
        )
        .withNodeOverride(
          'node_us',
          const CfNodeOverride(
            mode: CfNodeOverrideMode.profile,
            profileId: 'us_dl',
          ),
        )
        .withNodeOverride(
          'node_skip',
          const CfNodeOverride(mode: CfNodeOverrideMode.domain),
        );

    final rawConfig = <String, dynamic>{
      'ipv6': true,
      'dns': {'enable': true, 'ipv6': true},
      'proxies': [
        _cfProxy(
          name: 'Node JP · CF 优选',
          plan: 'node_jp/cf',
          server: 'jp.example.test',
          ipVersion: 'ipv4-only',
        ),
        _cfProxy(
          name: 'Node US · CF 优选',
          plan: 'node_us/cf',
          server: 'us.example.test',
          ipVersion: 'ipv6-prefer',
        ),
        _cfProxy(
          name: 'Node US · Relay + CF 下行',
          plan: 'node_us/relay-cf',
          server: '198.51.100.1',
          ipVersion: 'ipv6-prefer',
          split: true,
          upload: false,
          download: true,
        ),
        _cfProxy(
          name: 'Node Skip · CF 优选',
          plan: 'node_skip/cf',
          server: 'skip.example.test',
        ),
      ],
    };

    final ports = MyPlanPortSettings(
      cfOptimizerSettings: settings,
      nodeIpVersionOverrides: const {'node_jp': 'ipv4-only'},
    );
    applyMyPlanOverlayToRawConfig(
      overlay: MyPlanProfileOverlay(
        ports: ports,
        cfPolicyMode: 'opt_in',
        profileId: 1,
        ipv6MasterEnabled: true,
      ),
      safeMode: false,
      rawConfig: rawConfig,
      rules: const [],
      realMode: Mode.rule,
      defaultExitTarget: null,
      resolveRuleProviderPath: (_, _) => '',
    );

    final proxies = (rawConfig['proxies'] as List).cast<Map>();
    // JP inherits default profile IPv4 slot because it is ipv4-only.
    expect(proxies[0]['server'], '104.21.10.10');
    expect(proxies[0]['ip-version'], 'ipv4-only');
    // US uses its per-host override profile 'us_dl' and picks IPv6 slot under ipv6-prefer.
    expect(proxies[1]['server'], '2606:4700::20');
    // US split download-only plan updates only download-settings.server, keeping relay upload intact.
    expect(proxies[2]['server'], '198.51.100.1');
    expect(
      ((proxies[2]['xhttp-opts'] as Map)['download-settings'] as Map)['server'],
      '2606:4700::20',
    );
    // Node Skip keeps its native domain.
    expect(proxies[3]['server'], 'skip.example.test');
  });

  test('Master IPv6 switch OFF overrides per-node IPv6 settings and forces IPv4 everywhere', () {
    final settings = const CfOptimizerSettings().upsertProfile(
      const CfProfile(
        id: defaultCfProfileId,
        name: '默认优选',
        pinnedIpv4: '104.21.10.10',
        pinnedIpv6: '2606:4700::10',
      ),
    );
    final rawConfig = <String, dynamic>{
      'ipv6': true,
      'dns': {'enable': true, 'ipv6': true},
      'proxies': [
        _cfProxy(
          name: 'Node US · CF 优选',
          plan: 'node_us/cf',
          server: 'us.example.test',
          ipVersion: 'ipv6-prefer',
        ),
      ],
    };

    final ports = MyPlanPortSettings(
      cfOptimizerSettings: settings,
      nodeIpVersionOverrides: const {'node_us': 'ipv6-only'},
    );
    applyMyPlanOverlayToRawConfig(
      overlay: MyPlanProfileOverlay(
        ports: ports,
        cfPolicyMode: 'opt_in',
        profileId: 1,
        ipv6MasterEnabled: false,
      ),
      safeMode: false,
      rawConfig: rawConfig,
      rules: const [],
      realMode: Mode.rule,
      defaultExitTarget: null,
      resolveRuleProviderPath: (_, _) => '',
    );

    expect(rawConfig['ipv6'], isFalse);
    expect((rawConfig['dns'] as Map)['ipv6'], isFalse);
    final proxy = (rawConfig['proxies'] as List).single as Map;
    expect(proxy['ip-version'], 'ipv4-only');
    // Must fall back to IPv4 slot, never injecting an IPv6 server when master IPv6 is OFF.
    expect(proxy['server'], '104.21.10.10');
  });

  test('cfHostGroupsFromPlans collapses multiple sub-plans under the same host node', () {
    final plans = cfPlans([
      _cfProxy(name: 'US West · CF 优选', plan: 'node_us/cf', server: 'us.example.test'),
      _cfProxy(name: 'US West · CF 优选 HTTP/3', plan: 'node_us/cf-h3', server: 'us.example.test'),
      _cfProxy(name: 'US West · HK 上行 · CF 下行', plan: 'node_us/hk-cf', server: '198.51.100.2', split: true, upload: false, download: true),
      _cfProxy(name: 'JP Tokyo · CF 优选', plan: 'node_jp/cf', server: 'jp.example.test'),
    ]).values;

    final groups = cfHostGroupsFromPlans(plans);
    expect(groups, hasLength(2));
    expect(groups[0].nodeId, 'node_us');
    expect(groups[0].displayName, 'US West');
    expect(groups[0].plans, hasLength(3));
    expect(groups[1].nodeId, 'node_jp');
    expect(groups[1].displayName, 'JP Tokyo');
  });
}
