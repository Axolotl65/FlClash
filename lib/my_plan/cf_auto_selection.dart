import 'dart:async';
import 'dart:convert';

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
import 'cf_settings.dart';
import 'port_state.dart';
import 'subscription_sync.dart';

void registerCfAutoSelection(ProviderContainer container) {
  container.listen(_cfAutoProvider, (_, _) {});
}

final cfAutoProbeProvider = Provider((_) => cfTargetProbe);

final cfAutoSweepProvider = Provider<
  Future<String?> Function({
    required bool ipv6,
    required CfTarget target,
    required String? currentIp,
    required CfOptimizerSettings settings,
  })?
>(
  (ref) => ({
    required ipv6,
    required target,
    required currentIp,
    required settings,
  }) async {
    final ipv6MasterEnabled = ref.read(
      patchClashConfigProvider.select((c) => c.ipv6),
    );
    final effectiveIpv6 = ipv6 && ipv6MasterEnabled;
    final activeProfile = settings.activeProfile;
    final raw = await ref.read(coreHandlerProvider).cfSweep(
      ipv6: effectiveIpv6,
      concurrency: 64,
      maxSubnets: 256,
      sni: target.sni,
      host: target.host,
      port: target.port,
      preferredCnames: activeProfile.enableCnameHybrid
          ? activeProfile.preferredCnames
          : const [],
      customCidrs: const [],
      preferredRegions: activeProfile.preferredRegions,
      excludeIps: [?currentIp],
      enableDownload: true,
      enableH3Probe: true,
      downloadHost: settings.downloadTestHost,
      downloadPath: settings.downloadTestPath,
      downloadMaxBytes: cloudflareAutoBandwidthCapBytes,
      minMbps: 0,
      targetPerRegion: 1,
      earlyExitOnCname: true,
    );
    final results = (raw['results'] as List?) ?? const [];
    for (final item in results) {
      if (item is Map) {
        final ip = (item['ip'] as String?)?.trim() ?? '';
        final loss = (item['lossRate'] as num?)?.toDouble() ?? 1.0;
        final dlStatus = (item['downloadStatus'] as String?)?.trim() ?? '';
        if (ip.isNotEmpty && loss == 0.0 && dlStatus != 'zero') {
          return ip;
        }
      }
    }
    return null;
  },
);

final cfAutoBandwidthProbeProvider = Provider<
  MyPlanCfBandwidthProbeFn Function(CfOptimizerSettings settings)?
>(
  (_) =>
      (settings) =>
          (ip, host, timeout, maxBytes) => defaultCloudflareBandwidthProbe(
            ip,
            host,
            timeout,
            maxBytes,
            downloadPath: settings.downloadTestPath,
          ),
);

final cfCnameLookupProvider = Provider<
  Future<List<CloudflareProbeCandidate>> Function(
    List<String> domains, {
    required bool ipv6,
  })
>(
  (_) =>
      (domains, {required bool ipv6}) =>
          resolveCloudflareCnameCandidates(domains, ipv6: ipv6),
);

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
      ref.watch(localIpProvider.select((ip) => ip == ''))) {
    return null;
  }
  final profile = ref.watch(
    currentProfileProvider.select(
      (p) => p == null ? null : (id: p.id, url: p.url),
    ),
  );
  if (profile == null) return null;
  ref.watch(cfAccountProvider);
  ref.watch(realTestUrlProvider(null));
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
  Timer? _readTimer;
  bool _reading = false;
  bool _running = false;
  String? _active;
  final _pending = <String>{};
  final _delays = <String, int?>{};
  late SharedPreferences _prefs;

  void dispose() {
    _settle?.cancel();
    _readTimer?.cancel();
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
    _track(null);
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
        _track(route.name);
        await _readQuality();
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
    ref.listen(myPlanPortSettingsProvider, (before, after) {
      for (final plan in _plans.values) {
        if (before?.choiceFor(id, plan) != after.choiceFor(id, plan)) {
          _quality.remove(plan.name);
        }
      }
    });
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
        _readTimer ??= Timer(const Duration(seconds: 2), () {
          _readTimer = null;
          unawaited(_readQuality());
        });
        break;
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
          if (url == ref.read(realTestUrlProvider(null)) &&
              key == delayTestKey(url, name)) {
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
        if (entry.key != ref.read(realTestUrlProvider(null))) continue;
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
      unawaited(_readQuality(delayAlarm: name));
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

  String _scope(MyPlanAppliedSubscription applied) {
    final settings = ref.read(myPlanPortSettingsProvider);
    return jsonEncode([
      id,
      applied.version,
      route.epoch,
      route.mode.name,
      route.name,
      for (final plan in _plans.values)
        [
          plan.name,
          plan.plan,
          plan.revision,
          if (settings.choiceFor(id, plan) case final choice?)
            [choice.mode.name, choice.upload, choice.download],
        ],
    ]);
  }

  Future<void> _readQuality({String? delayAlarm}) async {
    final applied = _applied;
    if (_reading ||
        _running ||
        applied == null ||
        !_current(applied) ||
        _plans.isEmpty) {
      return;
    }
    final scope = _scope(applied);
    _reading = true;
    try {
      final degraded = await ref
          .read(coreHandlerProvider)
          .cfQuality(scope, _plans.keys.toList());
      if (!_current(applied) ||
          _scope(applied) != scope ||
          degraded['DIRECT'] == true) {
        return;
      }
      for (final plan in _plans.values) {
        if (route.mode == Mode.global && plan.name != route.name) continue;
        if (degraded[plan.name] == true || plan.name == delayAlarm) {
          _consider(plan, isDelayAlarm: plan.name == delayAlarm);
        }
        if (_running) break;
      }
    } catch (e) {
      commonPrint.log(
        'Cannot read TCP quality: $e',
        logLevel: LogLevel.warning,
      );
    } finally {
      _reading = false;
    }
  }

  void _consider(CfPlan plan, {bool isDelayAlarm = false}) {
    final applied = _applied!;
    final work = ref.read(cfSelectionSessionProvider);
    if (work.manual || work.applying) return;
    final settings = ref.read(myPlanPortSettingsProvider);
    final previous = settings.choiceFor(id, plan);
    if (previous != null && previous.mode != CfMode.auto) return;
    final optimizerSettings = settings.cfOptimizerSettings;
    final budget = CfAutoBudget(
      _prefs,
      id,
      plan,
      cooldown: optimizerSettings.autoCooldown,
    );
    final cooldownDue = budget.due(DateTime.now(), degraded: true);
    final canFallback =
        isDelayAlarm &&
        optimizerSettings.autoFallbackEnabled &&
        previous != null &&
        previous.mode == CfMode.auto &&
        (previous.upload != null || previous.download != null);
    if (!cooldownDue && !canFallback) return;
    _running = true;
    unawaited(
      _run(
        plan,
        previous,
        applied,
        budget,
        work,
        optimizerSettings,
        cooldownDue: cooldownDue,
      ).whenComplete(() {
        _running = false;
      }),
    );
  }

  Future<void> _run(
    CfPlan plan,
    CfPreference? previous,
    MyPlanAppliedSubscription applied,
    CfAutoBudget budget,
    CfSelectionSession work,
    CfOptimizerSettings optimizerSettings, {
    required bool cooldownDue,
  }) async {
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

      Future<void> fallbackToDomain(String banner) async {
        if (!optimizerSettings.autoFallbackEnabled ||
            previous == null ||
            previous.mode != CfMode.auto ||
            (previous.upload == null && previous.download == null)) {
          dialogs.showBanner(banner);
          return;
        }
        if (!await matchesRunning()) return;
        await applyCfSelection(
          ref.container,
          plan: plan,
          previous: previous,
          next: cfChoice(id, plan, CfMode.auto, null),
          current: () =>
              _live &&
              !work.manual &&
              _applied == applied &&
              (ref.read(myPlanAppliedSubscriptionProvider) ?? applied) ==
                  applied,
        );
        dialogs.showBanner('当前优选 IP 不可达，已自动回退到订阅域名');
      }

      if (!await matchesRunning()) return;
      if (cooldownDue) {
        await budget.start(DateTime.now());
        if (!current()) return;
      }
      final delay = await cfProxyDelay(ref.container, plan, verifyHttps: true);
      if (!current() || delay == null || delay == 0) return;
      final completelyDead = delay < 0;
      if (!completelyDead) {
        // A recovered route must not cause an edge scan.
        final history = _quality[plan.name]?.baseline;
        if (history == null || delay < history * 2 || delay < history + 150) {
          return;
        }
      }
      if (!cooldownDue) {
        if (completelyDead) {
          final latest = await core.cfQuality(
            _scope(applied),
            _plans.keys.toList(),
          );
          if (!current() ||
              latest['DIRECT'] == true ||
              latest[plan.name] != true) {
            return;
          }
          await fallbackToDomain('当前优选 IP 不可达，请稍后重试');
        }
        return;
      }
      // The test URL alone cannot establish a route failure. Re-read after
      // HTTPS to catch recovery or concurrent direct-path deterioration.
      final latest = await core.cfQuality(
        _scope(applied),
        _plans.keys.toList(),
      );
      if (!current() || latest['DIRECT'] == true || latest[plan.name] != true) {
        return;
      }
      final probe = ref.read(cfAutoProbeProvider);
      final goSweep = ref.read(cfAutoSweepProvider);
      final bandwidthFactory = ref.read(cfAutoBandwidthProbeProvider);
      final bandwidthProbe = bandwidthFactory?.call(optimizerSettings);
      final history = ref.read(cfCandidateHistoryProvider);
      final pair = await chooseAutomaticCfPair(
        plan: plan,
        previous: previous,
        independent: work.independent.contains((id, plan.plan, plan.revision)),
        pick: (targets, ip, direction) async {
          final ipv6 = ip?.contains(':') ?? false;
          if (goSweep != null) {
            try {
              final swept = await goSweep(
                ipv6: ipv6,
                target: targets.first,
                currentIp: ip,
                settings: optimizerSettings,
              );
              if (!current()) return null;
              if (swept != null) return swept;
            } catch (_) {
              // Fall back to Dart probe runner if core sweep is unavailable.
            }
          }
          final cnameLookup = ref.read(cfCnameLookupProvider);
          final cnameCandidates = optimizerSettings.enableCnameHybrid
              ? await cnameLookup(
                  optimizerSettings.preferredCnames,
                  ipv6: ipv6,
                )
              : const <CloudflareProbeCandidate>[];
          if (!current()) return null;
          final outcome = await runQualityDrivenCfSelection(
            plan: plan,
            direction: direction,
            ipv6: ipv6,
            sniHost: targets.first.sni,
            history: history,
            probeFn: probe(targets, current),
            currentIp: ip,
            cnameCandidates: cnameCandidates,
            preferredRegions: optimizerSettings.preferredRegions,
            minAcceptableMbps: optimizerSettings.minAcceptableMbps,
            cidrSampleCount: 24,
            concurrency: 3,
            downloadHost: optimizerSettings.downloadTestHost,
            bandwidthProbeFn: bandwidthProbe,
            isCurrent: current,
          );
          if (!current()) return null;
          return outcome.selectedIp;
        },
      );
      if (!current()) return;
      if (pair == null) {
        if (completelyDead) {
          await fallbackToDomain('没有通过测速的地址，保留原配置');
        } else {
          dialogs.showBanner('没有通过测速的地址，保留原配置');
        }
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
