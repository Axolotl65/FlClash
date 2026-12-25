import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cf_auto_probe.dart';
import 'cf_optimizer.dart';
import 'cf_optimizer_sheet.dart';
import 'cf_settings_page.dart';
import 'port_state.dart';
import 'state.dart';
import 'subscription_sync.dart';

// A desktop route resync increments hostEpoch even when the physical network
// did not change. updateLocalIp also publishes null while reading interfaces.
class _CfNetworkEpoch extends Notifier<int> {
  String? address;

  @override
  int build() {
    address = ref.read(localIpProvider);
    ref.listen(routeTrackerProvider.select((r) => r.hostEpoch), (_, _) {
      if (!Platform.isMacOS || address == null) state++;
    });
    if (Platform.isMacOS) {
      ref.listen(localIpProvider, (_, next) {
        if (next == null || next == address) return;
        address = next;
        state++;
      });
      // Only use an SSID already supplied by the app. Never request access.
      ref.listen(currentSSIDProvider, (before, after) {
        if (before != after) state++;
      });
    }
    return 0;
  }
}

final cfNetworkEpochProvider = NotifierProvider<_CfNetworkEpoch, int>(
  _CfNetworkEpoch.new,
);

final cfAccountProvider = Provider((ref) {
  final session = ref.watch(myPlanSessionProvider);
  return session == null ? null : (session.server, session.username);
});

final cfCandidateHistoryProvider = Provider((ref) {
  ref.watch(cfNetworkEpochProvider);
  ref.watch(cfAccountProvider);
  ref.watch(currentProfileProvider.select((p) => (p?.id, p?.url)));
  return CfCandidateHistory();
});

typedef CfSelectionRoute = ({Mode mode, String? name, int epoch});

final cfSelectionRouteProvider = Provider<CfSelectionRoute>((ref) {
  final mode = ref.watch(
    patchClashConfigProvider.select((config) => config.mode),
  );
  // Managed subscriptions route MATCH through PROXY. The group currently
  // displayed on the proxies page does not determine the traffic path.
  final group = switch (mode) {
    Mode.direct => null,
    Mode.global => GroupName.GLOBAL.name,
    Mode.rule => 'PROXY',
  };
  return (
    mode: mode,
    name: group == null
        ? null
        : ref.watch(realSelectedProxyStateProvider(group)).proxyName,
    epoch: ref.watch(cfNetworkEpochProvider),
  );
});

class CfSelectionSession {
  bool manual = false;
  bool applying = false;
  final independent = <(int, String, int)>{};
}

final cfSelectionSessionProvider = Provider((_) => CfSelectionSession());

Future<void> openCfOptimizer(
  BuildContext context, {
  required Profile profile,
  required bool advanced,
  required List<String> customCidrs,
}) async {
  final work = ProviderScope.containerOf(
    context,
    listen: false,
  ).read(cfSelectionSessionProvider);
  if (work.manual || work.applying) {
    dialogs.showBanner('正在处理地址选择，请稍后再试');
    return;
  }
  work.manual = true;
  try {
    await _showCfOptimizer(
      context,
      profile: profile,
      advanced: advanced,
      customCidrs: customCidrs,
    );
  } finally {
    work.manual = false;
  }
}

Future<void> _showCfOptimizer(
  BuildContext context, {
  required Profile profile,
  required bool advanced,
  required List<String> customCidrs,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final read = container.read;
  final id = profile.id;
  final account = read(cfAccountProvider);
  final route = read(cfSelectionRouteProvider);
  final history = read(cfCandidateHistoryProvider);
  final applied = read(myPlanAppliedSubscriptionProvider);
  String? issue() {
    if (read(safeModeProvider)) return '请先退出安全模式';
    if (read(cfAccountProvider) != account) return '账号已切换，请重新打开优选';
    final latest = read(profilesProvider).getProfile(id);
    if (read(currentProfileIdProvider) != id || latest?.url != profile.url) {
      return '订阅已切换，请重新打开优选';
    }
    final now = read(cfSelectionRouteProvider);
    if (now.epoch != route.epoch) return '网络已切换，请重新打开优选';
    if (now != route) return '代理模式或线路已切换，请重新打开优选';
    if (read(cfCandidateHistoryProvider) != history) {
      return '账号或订阅已切换，请重新打开优选';
    }
    final receipt = read(myPlanAppliedSubscriptionProvider);
    if (applied != null &&
        receipt != applied &&
        (receipt != null || latest?.lastUpdateDate != profile.lastUpdateDate)) {
      return '订阅版本已变化，请重新打开优选';
    }
    if ((MyPlanCfHeaderCache.instance.getMemoryByProfileId(id)?.mode ??
            'off') ==
        'off') {
      return '当前订阅未启用优选，请重新同步';
    }
    return null;
  }

  if (issue() case final message?) {
    dialogs.showBanner(message);
    return;
  }
  final core = read(coreHandlerProvider);
  final List<CfPlan> plans;
  try {
    final raw = await core.readConfig(id);
    final proxies = raw['proxies'];
    plans = proxies is List ? cfPlans(proxies).values.toList() : [];
  } catch (_) {
    dialogs.showBanner('读取订阅失败，请重新同步');
    return;
  }
  if (!context.mounted) return;
  if (issue() case final message?) {
    dialogs.showBanner(message);
    return;
  }
  if (plans.isEmpty) {
    dialogs.showBanner('订阅没有可优选的方向，请同步后重试');
    return;
  }
  final work = read(cfSelectionSessionProvider);
  Future<void> applyPlanSelection(
    CfPlan targetPlan,
    CfPreference? prev,
    CfMode mode,
    String? ip,
    String? downloadIp,
  ) async {
    final key = (id, targetPlan.plan, targetPlan.revision);
    final next = cfChoice(id, targetPlan, mode, ip, downloadIp: downloadIp);
    final result = await applyCfSelection(
      container,
      plan: targetPlan,
      previous: prev,
      next: next,
      current: () => issue() == null,
      staleReason: () =>
          issue() ??
          (read(myPlanPortSettingsProvider).choiceFor(id, targetPlan) != prev
              ? '地址偏好已变化，请重新打开优选'
              : null),
    );
    if (result != CfApplyResult.stale && result != CfApplyResult.rejected) {
      if (mode == CfMode.auto && downloadIp != null) {
        work.independent.add(key);
      } else {
        work.independent.remove(key);
      }
    }
  }

  Future<void> openPlanSheet(CfPlan targetPlan) async {
    final previous = read(myPlanPortSettingsProvider).choiceFor(id, targetPlan);
    String? selectionIssue() =>
        issue() ??
        (read(myPlanPortSettingsProvider).choiceFor(id, targetPlan) != previous
            ? '地址偏好已变化，请重新打开优选'
            : null);
    if (selectionIssue() case final message?) {
      dialogs.showBanner(message);
      return;
    }
    final key = (id, targetPlan.plan, targetPlan.revision);
    final selection = await showSheet<MyPlanCfSelectionResult>(
      context: context,
      builder: (_) => MyPlanCfOptimizerSheet(
        plan: targetPlan,
        previous: previous,
        advanced: advanced,
        independentAuto: work.independent.contains(key),
        history: history,
        customCidrs: customCidrs,
        issue: () {
          if (selectionIssue() case final message?) return message;
          if (!read(appVisibleProvider)) return '应用已进入后台，请回到前台后重测';
          if (read(localIpProvider) == '') return '网络已断开，请联网后重测';
          if (!read(isStartProvider) || read(suspendProvider)) {
            return '代理未运行，请启动后重测';
          }
          return null;
        },
      ),
    );
    if (selection == null) return;
    await applyPlanSelection(
      targetPlan,
      previous,
      selection.mode,
      selection.ip,
      selection.downloadIp,
    );
  }

  final ipv6MasterEnabled = read(
    patchClashConfigProvider.select((config) => config.ipv6),
  );

  await showSheet<void>(
    context: context,
    builder: (_) => MyPlanCfSettingsPage(
      profileId: id,
      plans: plans,
      initialSettings: read(myPlanPortSettingsProvider).cfOptimizerSettings,
      ipv6MasterEnabled: ipv6MasterEnabled,
      choiceFor: (targetPlan) =>
          read(myPlanPortSettingsProvider).choiceFor(id, targetPlan),
      history: history,
      customCidrs: customCidrs,
      issue: () {
        if (issue() case final message?) return message;
        if (!read(appVisibleProvider)) return '应用已进入后台，请回到前台后重测';
        if (read(localIpProvider) == '') return '网络已断开，请联网后重测';
        if (!read(isStartProvider) || read(suspendProvider)) {
          return '代理未运行，请启动后重测';
        }
        return null;
      },
      onSettingsChanged: (nextSettings) => read(
        myPlanPortSettingsProvider.notifier,
      ).update((state) => state.copyWith(cfOptimizerSettings: nextSettings)),
      onApplyOptimizerSettings: (nextSettings, {bannerText}) async {
        read(myPlanPortSettingsProvider.notifier).update(
          (state) => state.copyWith(cfOptimizerSettings: nextSettings),
        );
        final setup = read(setupActionProvider.notifier);
        if (bannerText != null && bannerText.isNotEmpty) {
          dialogs.showBanner(bannerText);
        }
        try {
          await setup.applyProfile(silence: true);
        } catch (_) {
          dialogs.showBanner('配置应用失败，请重试');
        }
      },
      onApplyPlanSelection: (targetPlan, mode, ip, downloadIp) =>
          applyPlanSelection(
            targetPlan,
            read(myPlanPortSettingsProvider).choiceFor(id, targetPlan),
            mode,
            ip,
            downloadIp,
          ),
      onOpenPlanSheet: openPlanSheet,
    ),
  );
}

Future<int?> cfProxyDelay(
  ProviderContainer container,
  CfPlan plan, {
  bool verifyHttps = false,
}) async {
  final read = container.read;
  final delay = await read(coreHandlerProvider).testDelay(
    TestDelayParams(
      proxyName: plan.name,
      testUrl: read(realTestUrlProvider(null)),
      timeout: read(appSettingProvider).delayTestTimeout,
    ),
    verifyHttps: verifyHttps,
  );
  return delay.value;
}

List<CfPlan> cfSiblingPlans(CfPlan target, Iterable<CfPlan> allPlans) {
  return [
    for (final candidate in allPlans)
      if (candidate.plan != target.plan &&
          candidate.name != target.name &&
          candidate.upload == target.upload &&
          candidate.download == target.download)
        candidate,
  ];
}

Future<CfApplyResult> applyCfSelection(
  ProviderContainer container, {
  required CfPlan plan,
  required CfPreference? previous,
  required CfPreference next,
  required bool Function() current,
  String? Function()? staleReason,
}) async {
  final read = container.read;
  final core = read(coreHandlerProvider);
  final id = next.profileId;
  final setup = read(setupActionProvider.notifier);
  final work = read(cfSelectionSessionProvider);
  work.applying = true;
  try {
    Future<bool> running(CfPreference choice) async {
      if (!await setup.inputsApplied()) return false;
      final definition = await core.getProxyDefinition(plan.name);
      return matchesCfChoice(definition, plan, choice);
    }

    String? confirmationError;
    List<CfPlan> siblingPlans = const [];
    final result = await commitCfChoice(
      confirmPlan: () async {
        if (Platform.isMacOS &&
            read(localIpProvider) == null &&
            read(cfNetworkEpochProvider.notifier).address != null) {
          final ready = Completer<void>();
          final listener = container.listen(localIpProvider, (_, next) {
            if (next != null && !ready.isCompleted) ready.complete();
          });
          try {
            await ready.future.timeout(const Duration(seconds: 2));
          } on TimeoutException {
            confirmationError = '无法确认当前网络，请稍后重测';
            return false;
          } finally {
            listener.close();
          }
        }
        try {
          final raw = await core.readConfig(id);
          final proxies = raw['proxies'];
          if (proxies is List) {
            final parsed = cfPlans(proxies);
            if (parsed[plan.name] == plan) {
              siblingPlans = cfSiblingPlans(plan, parsed.values);
              return true;
            }
          }
          confirmationError = '传输方案已变化，请重新打开优选';
        } catch (_) {
          confirmationError = '无法复核传输方案，请重新同步';
        }
        return false;
      },
      checkCandidate:
          (!work.manual || Platform.isMacOS) &&
              next.mode == CfMode.auto &&
              (next.upload != null || next.download != null)
          ? () async {
              try {
                return await core.checkCfCandidate(
                  name: plan.name,
                  plan: plan.plan,
                  revision: plan.revision,
                  upload: next.upload,
                  download: next.download,
                  url: read(realTestUrlProvider(null)),
                  timeout: read(appSettingProvider).delayTestTimeout,
                );
              } catch (_) {
                return (accepted: false, previousHealthy: false);
              }
            }
          : null,
      running: running,
      previous: previous,
      next: next,
      current: (expected) =>
          current() &&
          read(myPlanPortSettingsProvider).choiceFor(id, plan) == expected,
      save: (choice) => read(myPlanPortSettingsProvider.notifier).update((
        state,
      ) {
        var updated = state.withCfChoice(choice);
        for (final sibling in siblingPlans) {
          final existing = updated.choiceFor(id, sibling);
          if (choice.mode == CfMode.auto && existing?.mode == CfMode.fixed) {
            continue;
          }
          final siblingChoice = cfChoice(
            id,
            sibling,
            choice.mode,
            choice.upload ?? choice.download,
            downloadIp: choice.upload != null &&
                    choice.download != null &&
                    choice.upload != choice.download
                ? choice.download
                : null,
          );
          updated = updated.withCfChoice(siblingChoice);
        }
        return updated;
      }),
      apply: (choice) async {
        dialogs.showBanner(choice == next ? '正在应用，连接可能短暂中断' : '正在恢复配置');
        try {
          if (!await setup.applyProfile(silence: true)) return false;
        } catch (_) {
          // The write may have completed. Reconcile before considering a retry.
          if (!current()) return null;
        }
        return await running(choice) ? true : null;
      },
      verify: () async {
        final delay = await cfProxyDelay(
          container,
          plan,
          verifyHttps: !work.manual || Platform.isMacOS,
        );
        return delay == null ? null : delay > 0;
      },
    );
    if (result == CfApplyResult.stale && !work.manual) return result;
    dialogs.showBanner(switch (result) {
      CfApplyResult.stale =>
        confirmationError ?? staleReason?.call() ?? '传输方案已变化，请重新打开优选',
      CfApplyResult.rejected => '候选线路未通过连通性或延迟对照，保留当前地址',
      CfApplyResult.unchanged => '保留当前地址',
      CfApplyResult.applied => '配置已应用，连通性待验证',
      CfApplyResult.verified => '已应用，代理连通性检查通过',
      CfApplyResult.failed => '应用失败，已保留偏好，可切回跟随域名',
      CfApplyResult.unknown => '配置状态待确认，请检查当前连接',
      CfApplyResult.restored => '优选失败，已恢复原配置',
      CfApplyResult.restoreFailed => '恢复失败，请检查当前配置',
    });
    return result;
  } catch (_) {
    dialogs.showBanner('无法确认应用结果，请检查当前配置');
    return CfApplyResult.unknown;
  } finally {
    work.applying = false;
  }
}
