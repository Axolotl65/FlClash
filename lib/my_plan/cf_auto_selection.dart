import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cf_auto_probe.dart';
import 'cf_auto_quality.dart';
import 'cf_optimizer.dart';
import 'cf_selection.dart';
import 'port_state.dart';
import 'state.dart';
import 'subscription_sync.dart';

void registerCfAutoSelection(ProviderContainer container) {
  container.listen(_cfAutoProvider, (_, _) {});
}

final cfAutoProbeProvider = Provider((_) => cfTargetProbe);

final cfRouteDelayReporterProvider = Provider<void Function(int)?>((ref) {
  final applied = ref.watch(myPlanAppliedSubscriptionProvider);
  final watcher = ref.watch(_cfAutoProvider);
  final name = watcher?.route.name;
  if (watcher == null || applied == null || name == null) return null;
  return (delay) {
    if (watcher._current(applied) && watcher._plans.containsKey(name)) {
      watcher._delay(name, delay);
    }
  };
});

final _cfAutoProvider = Provider<_CfWatcher?>((ref) {
  if (!ref.watch(appVisibleProvider) ||
      ref.watch(safeModeProvider) ||
      !ref.watch(isStartProvider) ||
      ref.watch(suspendProvider) ||
      ref.watch(localIpProvider) == '') {
    return null;
  }
  final profile = ref.watch(
    currentProfileProvider.select(
      (p) =>
          p == null ? null : (id: p.id, url: p.url, updated: p.lastUpdateDate),
    ),
  );
  if (profile == null) return null;
  ref.watch(myPlanSessionProvider);
  final route = ref.watch(cfSelectionRouteProvider);
  if (route.mode == Mode.direct) return null;
  final watcher = _CfWatcher(ref, profile.id, route);
  ref.listen(myPlanAppliedSubscriptionProvider, (_, applied) {
    if (applied != null && applied.profileId == profile.id) {
      watcher.prepare(applied);
    }
  }, fireImmediately: true);
  ref.onDispose(watcher.dispose);
  return watcher;
});

class _CfWatcher {
  _CfWatcher(this.ref, this.id, this.route);

  final CfSelectionRoute route;

  final Ref ref;
  final int id;
  Timer? _settle;
  MyPlanAppliedSubscription? _applied;
  Map<String, CfPlan> _plans = {};
  final _quality = <String, CfAutoQuality>{};
  final _seen = <String>{};
  bool _running = false;
  String? _active;
  final _pending = <String>{};
  final _delays = <String, int?>{};
  late SharedPreferences _prefs;

  void dispose() {
    _settle?.cancel();
    _applied = null;
    _plans = {};
  }

  bool get _live =>
      ref.mounted &&
      _applied != null &&
      ref.read(cfSelectionRouteProvider) == route &&
      ref.read(appVisibleProvider);

  void prepare(MyPlanAppliedSubscription applied) {
    if (_applied == applied) return;
    if (_applied == null) _listen();
    _plans = {};
    _applied = applied;
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 1), () async {
      if (!_current(applied)) return;
      try {
        final raw = await ref.read(coreHandlerProvider).readConfig(id);
        final proxies = raw['proxies'];
        if (!_current(applied) || proxies is! List) return;
        final plans = cfPlans(proxies);
        if (plans.isEmpty) return;
        final prefs = await SharedPreferences.getInstance();
        if (!_current(applied)) return;
        _prefs = prefs;
        _plans = plans;
        _quality.clear();
        _seen.clear();
        _activate(route.name);
      } catch (_) {
        if (_current(applied)) dialogs.showBanner('无法读取优选设置，请检查订阅');
      }
    });
  }

  bool _current(MyPlanAppliedSubscription applied) =>
      _live &&
      _applied == applied &&
      ref.read(myPlanAppliedSubscriptionProvider) == applied &&
      (MyPlanCfHeaderCache.instance.getMemoryByProfileId(id)?.mode ?? 'off') !=
          'off';

  void _listen() {
    ref.listen(requestsProvider, (before, log) {
      if (before == null || before.lineage != log.lineage) return;
      for (final change
          in log.changesSince(before.revision) ?? const <ConnectionChange>[]) {
        if (change.kind != ConnectionChangeKind.opened) continue;
        final request = log[change.id];
        final name = request?.chains.firstOrNull;
        final plan = _plans[name];
        if (request == null || plan == null) continue;
        if (route.mode == Mode.global && name != route.name) continue;
        _track(name);
        final degraded = (_quality[name!] ??= CfAutoQuality()).dial(
          request.failure?.kind,
        );
        _consider(plan, degraded);
      }
    });
    // Both source maps are live views, so a previous map no longer contains
    // the old phase or value. Keep just the active proxy's samples.
    ref.listen(pendingDelayTestsProvider, (_, phases) {
      final name = _active;
      if (name == null || !_plans.containsKey(name)) return;
      final delays = ref.read(delayDataSourceProvider);
      for (final key in _pending.where((key) => !phases.containsKey(key))) {
        for (final url in delays.keys) {
          if (key == delayTestKey(url, name)) {
            _delay(name, delays[url]?[name]);
            break;
          }
        }
      }
      _pending
        ..clear()
        ..addAll(
          phases.keys.where((key) => key.endsWith(delayTestKey('', name))),
        );
    });
    ref.listen(delayDataSourceProvider, (_, delays) {
      final name = _active;
      if (name == null || !_plans.containsKey(name)) return;
      for (final entry in delays.entries) {
        final key = delayTestKey(entry.key, name);
        final value = entry.value[name];
        if (_delays[key] == value) continue;
        _delays[key] = value;
        if (!_pending.contains(key)) _delay(name, value);
      }
    });
  }

  void _delay(String name, int? value) {
    if (_running || value == null) return;
    if ((_quality[name] ??= CfAutoQuality()).delay(value)) {
      _consider(_plans[name]!, true);
    }
  }

  void _track(String? name) {
    if (_active == name) return;
    _active = name;
    _pending.clear();
    _delays.clear();
    if (name == null) return;
    for (final entry in ref.read(delayDataSourceProvider).entries) {
      _delays[delayTestKey(entry.key, name)] = entry.value[name];
    }
  }

  void _activate(String? name) {
    _track(name);
    final plan = _plans[name];
    if (plan != null) _consider(plan, false);
  }

  void _consider(CfPlan plan, bool degraded) {
    final applied = _applied!;
    if (_running ||
        !_current(applied) ||
        (!degraded && _seen.contains(plan.name))) {
      return;
    }
    final work = ref.read(cfSelectionSessionProvider);
    if (work.manual || work.applying) return;
    final previous = ref.read(myPlanPortSettingsProvider).choiceFor(id, plan);
    if (previous != null && previous.mode != CfMode.auto) return;
    final budget = CfAutoBudget(_prefs, id, plan);
    if (!budget.due(DateTime.now(), degraded: degraded)) {
      _seen.add(plan.name);
      return;
    }
    _running = true;
    unawaited(
      _run(plan, previous, applied, budget, work, degraded).whenComplete(() {
        _running = false;
        if (ref.mounted && _active != plan.name) _activate(_active);
      }),
    );
  }

  Future<void> _run(
    CfPlan plan,
    CfPreference? previous,
    MyPlanAppliedSubscription applied,
    CfAutoBudget budget,
    CfSelectionSession work,
    bool degraded,
  ) async {
    bool current() =>
        _current(applied) &&
        !work.manual &&
        !work.applying &&
        ref.read(myPlanPortSettingsProvider).choiceFor(id, plan) == previous;
    try {
      // Mode can be changed by a hot update without a full profile push.
      // Compare the running definition with the receipt and local choice.
      final core = ref.read(coreHandlerProvider);
      Future<bool> matchesRunning() async {
        final definition = await core.getProxyDefinition(plan.name);
        return current() &&
            matchesCfChoice(
              definition,
              plan,
              previous ?? cfChoice(id, plan, CfMode.auto, null),
            );
      }

      if (!await matchesRunning()) return;
      await budget.start(DateTime.now());
      if (!current()) return;
      _seen.add(plan.name);
      _quality.remove(plan.name);
      if (degraded) {
        // A reachable edge does not confirm the proxy path through the origin.
        final delay = await cfProxyDelay(ref.container, plan);
        if (!current() ||
            delay == null ||
            !CfAutoQuality.degradedDelay(delay)) {
          return;
        }
      }
      final probe = ref.read(cfAutoProbeProvider);
      final pair = await chooseAutomaticCfPair(
        plan: plan,
        previous: previous,
        independent: work.independent.contains((id, plan.plan, plan.revision)),
        pick: (targets, ip) => probeAutomaticCfIp(
          targets: targets,
          current: ip,
          skipCurrent: degraded,
          probe: probe(targets, current),
          candidates: sampleCloudflareIpsFromCidrs(
            ipv6: ip?.contains(':') ?? false,
            count: 8,
          ),
        ),
      );
      if (!current()) return;
      if (pair == null) {
        dialogs.showBanner('没有通过测速的地址，保留原配置');
        return;
      }
      if (!await matchesRunning()) return;
      await applyCfSelection(
        ref.container,
        plan: plan,
        previous: previous,
        next: cfChoice(
          id,
          plan,
          CfMode.auto,
          pair.ip,
          downloadIp: pair.downloadIp,
        ),
        // A failed setup clears its receipt. A recovery is still allowed for
        // the same inputs, but never after a different version was applied.
        current: () =>
            _live &&
            !work.manual &&
            _applied == applied &&
            (ref.read(myPlanAppliedSubscriptionProvider) ?? applied) == applied,
      );
    } catch (_) {
      if (current()) dialogs.showBanner('自动测速未完成，请检查网络或手动测速');
    }
  }
}
