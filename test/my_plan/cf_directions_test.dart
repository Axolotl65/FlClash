import 'dart:convert';

import 'package:fl_clash/my_plan/cf_directions.dart';
import 'package:test/test.dart';

void main() {
  Map<String, dynamic> proxy(bool up, bool down, bool split) => {
    'name': 'demo [CF]',
    'type': 'vless',
    'network': 'xhttp',
    'server': 'origin.example',
    'tls': true,
    'servername': 'up.example',
    'port': 8443,
    'dialer-proxy': 'via',
    'x-horizon-cf': {
      'version': 1,
      'plan': 'demo/main',
      'revision': 7,
      'upload': up,
      'download': down,
      'split': split,
    },
    'xhttp-opts': {
      'path': '/up',
      'host': 'up.example',
      'mode': 'stream-up',
      if (split)
        'download-settings': {
          'server': 'other.example',
          'tls': true,
          'port': 443,
          'host': 'down.example',
          'servername': 'down.example',
          'path': '/down',
          'reality-opts': <String, dynamic>{},
        },
    },
  };
  const ip1 = '192.0.2.1';
  const ip2 = '192.0.2.2';
  test(
    'only permitted dial addresses change and split selections stay atomic',
    () {
      for (final (up, down, split) in [
        (false, false, false),
        (true, false, true),
        (false, true, true),
        (true, true, false),
        (true, true, true),
      ]) {
        final item = proxy(up, down, split);
        if (!up && down) item['reality-opts'] = {'public-key': 'example'};
        final raw = <String, dynamic>{
          'proxies': [item],
        };
        final expected = jsonDecode(jsonEncode(raw));
        final wanted = expected['proxies'].first;
        if (up) wanted['server'] = ip1;
        if (down && split) {
          wanted['xhttp-opts']['download-settings']['server'] = ip2;
        }
        applyCloudflareServerOverridesToRawConfig(
          rawConfig: raw,
          profileId: 1,
          effectiveCfMode: 'opt_in',
          preferences: [
            (
              profileId: 1,
              plan: 'demo/main',
              revision: 7,
              mode: CfMode.fixed,
              upload: up || !down ? ip1 : null,
              download: down ? (split ? ip2 : ip1) : null,
            ),
          ],
        );
        expect(raw, expected);
        if (up || down) {
          final source = cfPlans([item]).values.single;
          final choice = cfChoice(
            1,
            source,
            CfMode.fixed,
            ip1,
            downloadIp: split ? ip2 : null,
          );
          expect(matchesCfChoice(wanted, source, choice), isTrue);
          expect(matchesCfChoice(item, source, choice), isFalse);
        }
        expect(item['server'], 'origin.example');
        expect(cfPlans([item]).isEmpty, !up && !down);
      }
    },
  );

  test(
    'stale and ambiguous subscriptions, inherited REALITY and partial pairs are ignored',
    () {
      final item = proxy(false, true, true);
      final plan = cfPlans([item]).values.single;
      expect(plan.download?.sni, 'down.example');
      expect(plan.download?.port, 443);
      final choice = cfChoice(1, plan, CfMode.fixed, ip2);
      for (final candidate in [
        [proxy(false, true, true)..remove('x-horizon-cf')],
        [item, item],
        [proxy(true, true, true)],
        [
          proxy(
            false,
            true,
            true,
          )..['x-horizon-cf'] = {...item['x-horizon-cf'] as Map, 'revision': 8},
        ],
        [
          proxy(false, true, true)
            ..['x-horizon-cf'] = {...item['x-horizon-cf'] as Map, 'version': 2},
        ],
        [
          proxy(false, true, true)..['xhttp-opts'] = {'mode': 'stream-one'},
        ],
      ]) {
        final raw = <String, dynamic>{'proxies': candidate};
        final original = jsonDecode(jsonEncode(raw));
        applyCloudflareServerOverridesToRawConfig(
          rawConfig: raw,
          profileId: 1,
          effectiveCfMode: 'force_global',
          preferences: [choice],
        );
        expect(raw, original);
      }
      item['reality-opts'] = {'public-key': 'example'};
      item['xhttp-opts']['download-settings'].remove('reality-opts');
      expect(cfPlans([item]), isEmpty);
    },
  );

  test(
    'preferences isolate subscriptions and never persist automatic addresses',
    () {
      final plan = cfPlans([proxy(true, true, true)]).values.single;
      final choice = cfChoice(1, plan, CfMode.fixed, ip1, downloadIp: ip2);
      expect(parseCfPreference(encodeCfPreference(choice)), choice);
      final auto = cfChoice(1, plan, CfMode.auto, ip1);
      final afterRestart = parseCfPreference(encodeCfPreference(auto));
      expect(afterRestart.mode, CfMode.auto);
      expect(afterRestart.upload, isNull);
      expect(afterRestart.download, isNull);
      final raw = <String, dynamic>{};
      for (final c in [
        choice,
        auto,
        afterRestart,
        cfChoice(1, plan, CfMode.domain, null),
      ]) {
        applyCloudflareServerOverridesToRawConfig(
          rawConfig: raw,
          profileId: 2,
          effectiveCfMode: 'opt_in',
          preferences: [c],
        );
        expect(raw, isEmpty);
      }
      applyCloudflareServerOverridesToRawConfig(
        rawConfig: raw,
        profileId: 1,
        effectiveCfMode: 'opt_in',
        preferences: [choice],
      );
      expect(raw[cfOverridesKey], [
        {'plan': 'demo/main', 'revision': 7, 'upload': ip1, 'download': ip2},
      ]);
      applyCloudflareServerOverridesToRawConfig(
        rawConfig: raw,
        profileId: 1,
        effectiveCfMode: 'off',
        preferences: [choice],
      );
      expect(raw, isEmpty);
    },
  );

  test('retry a saved fixed IP until the core confirms it', () async {
    final plan = cfPlans([proxy(false, true, true)]).values.single;
    final fixed = cfChoice(1, plan, CfMode.fixed, ip2);
    CfPreference? saved;
    CfPreference? running;
    var calls = 0;
    Future<CfApplyResult> select() => commitCfChoice(
      previous: saved,
      next: fixed,
      current: (expected) => saved == expected,
      running: (choice) async => running == choice,
      save: (choice) => saved = choice,
      apply: (choice) async {
        if (++calls == 1) return false;
        running = choice;
        return true;
      },
      verify: () async => fail('manual choice must not start auto recovery'),
    );

    expect(await select(), CfApplyResult.failed);
    expect(saved, fixed);
    expect(await select(), CfApplyResult.applied);
    expect(await select(), CfApplyResult.unchanged);
    expect(calls, 2);
  });

  test(
    'skip unchanged or stale probes and restore once only on confirmed failure',
    () async {
      final plan = cfPlans([proxy(false, true, true)]).values.single;
      final candidate = cfChoice(1, plan, CfMode.auto, ip1);
      final fixed = cfChoice(1, plan, CfMode.fixed, ip2);
      CfPreference? selected;
      var calls = 0;
      Future<CfApplyResult> run({
        CfPreference? previous,
        bool? applied = true,
        bool restored = true,
        bool switchNetwork = false,
        Future<({bool accepted, bool previousHealthy})> Function()?
        checkCandidate,
      }) {
        calls = 0;
        return commitCfChoice(
          previous: previous,
          next: candidate,
          checkCandidate: checkCandidate,
          current: (expected) => selected == expected,
          running: (_) async => true,
          save: (choice) => selected = choice,
          apply: (_) async => ++calls == 1 ? applied : restored,
          verify: () async {
            if (switchNetwork) selected = fixed;
            return false;
          },
        );
      }

      expect(
        await run(
          checkCandidate: () async => (accepted: false, previousHealthy: true),
        ),
        CfApplyResult.rejected,
      );
      expect(selected, isNull);
      expect(calls, 0);
      expect(
        await run(
          checkCandidate: () async {
            selected = fixed;
            return (accepted: true, previousHealthy: true);
          },
        ),
        CfApplyResult.stale,
      );
      expect(selected, fixed);
      expect(calls, 0);
      final previousAuto = cfChoice(1, plan, CfMode.auto, ip2);
      for (final healthy in [true, false]) {
        selected = previousAuto;
        expect(
          await run(
            previous: previousAuto,
            checkCandidate: () async =>
                (accepted: true, previousHealthy: healthy),
          ),
          CfApplyResult.restored,
        );
        expect(selected?.download, healthy ? previousAuto.download : null);
        expect(calls, 2);
      }
      selected = fixed;
      expect(await run(), CfApplyResult.stale);
      expect(calls, 0);
      selected = candidate;
      expect(await run(previous: candidate), CfApplyResult.unchanged);
      expect(calls, 0);
      selected = null;
      expect(await run(switchNetwork: true), CfApplyResult.stale);
      expect(selected, fixed);
      expect(calls, 1);
      selected = null;
      expect(await run(applied: null), CfApplyResult.unknown);
      expect(calls, 1);
      selected = null;
      expect(await run(applied: false), CfApplyResult.restored);
      expect(calls, 2);
      expect(selected?.download, isNull);
      selected = null;
      expect(await run(restored: false), CfApplyResult.restoreFailed);
      expect(calls, 2);
    },
  );
}
