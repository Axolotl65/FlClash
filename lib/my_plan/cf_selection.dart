import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cf_optimizer.dart';
import 'cf_optimizer_sheet.dart';
import 'port_state.dart';
import 'state.dart';

const _staleMessage = '网络、订阅或偏好已变化，请重新检测';

typedef CfSelectionRoute = ({Mode mode, String? name, int epoch, int picks});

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
  final route = ref.watch(
    routeTrackerProvider.select((r) => (r.hostEpoch, r.picks)),
  );
  return (
    mode: mode,
    name: group == null
        ? null
        : ref.watch(realSelectedProxyStateProvider(group)).proxyName,
    epoch: route.$1,
    picks: route.$2,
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
  final session = read(myPlanSessionProvider);
  final route = read(cfSelectionRouteProvider);
  bool current() {
    final latest = read(profilesProvider).getProfile(id);
    return read(myPlanSessionProvider) == session &&
        !read(safeModeProvider) &&
        read(currentProfileIdProvider) == id &&
        read(cfSelectionRouteProvider) == route &&
        latest?.url == profile.url &&
        latest?.lastUpdateDate == profile.lastUpdateDate &&
        (MyPlanCfHeaderCache.instance.getMemoryByProfileId(id)?.mode ??
                'off') !=
            'off';
  }

  if (!current()) {
    dialogs.showBanner('请先启用当前订阅并退出安全模式');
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
  if (!current()) {
    dialogs.showBanner(_staleMessage);
    return;
  }
  if (plans.isEmpty) {
    dialogs.showBanner('订阅没有可优选的方向，请同步后重试');
    return;
  }
  final ports = read(myPlanPortSettingsProvider);
  final plan = plans.length == 1
      ? plans.single
      : await showSheet<CfPlan>(
          context: context,
          builder: (sheetContext) => Scaffold(
            title: '选择传输方案',
            body: Builder(
              builder: (bodyContext) => ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  bodyContext.contentTopPadding,
                  16,
                  24 + bodyContext.bottomInset,
                ),
                children: [
                  generateSection(
                    items: [
                      for (final candidate in plans)
                        ListItem(
                          title: Text(candidate.name),
                          subtitle: Text(
                            '${cfDirectionLabel(candidate)}  ${cfModeLabel(ports.choiceFor(id, candidate)?.mode ?? CfMode.auto)}',
                          ),
                          onTap: () =>
                              Navigator.of(sheetContext).pop(candidate),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
  if (plan == null || !context.mounted) return;
  final previous = ports.choiceFor(id, plan);
  if (!current() ||
      read(myPlanPortSettingsProvider).choiceFor(id, plan) != previous) {
    dialogs.showBanner(_staleMessage);
    return;
  }
  final work = read(cfSelectionSessionProvider);
  final key = (id, plan.plan, plan.revision);
  final selection = await showSheet<MyPlanCfSelectionResult>(
    context: context,
    builder: (_) => MyPlanCfOptimizerSheet(
      plan: plan,
      previous: previous,
      advanced: advanced,
      independentAuto: work.independent.contains(key),
      canProbe: () =>
          read(appVisibleProvider) &&
          read(localIpProvider) != '' &&
          read(isStartProvider) &&
          !read(suspendProvider),
      customCidrs: customCidrs,
      isCurrent: () =>
          current() &&
          read(myPlanPortSettingsProvider).choiceFor(id, plan) == previous,
    ),
  );
  if (selection == null) return;
  final next = cfChoice(
    id,
    plan,
    selection.mode,
    selection.ip,
    downloadIp: selection.downloadIp,
  );
  final result = await applyCfSelection(
    container,
    plan: plan,
    previous: previous,
    next: next,
    current: current,
  );
  if (result != CfApplyResult.stale && result != CfApplyResult.rejected) {
    if (selection.mode == CfMode.auto && selection.downloadIp != null) {
      work.independent.add(key);
    } else {
      work.independent.remove(key);
    }
  }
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

Future<CfApplyResult> applyCfSelection(
  ProviderContainer container, {
  required CfPlan plan,
  required CfPreference? previous,
  required CfPreference next,
  required bool Function() current,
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

    final result = await commitCfChoice(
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
      save: (choice) => read(
        myPlanPortSettingsProvider.notifier,
      ).update((state) => state.withCfChoice(choice)),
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
      CfApplyResult.stale => _staleMessage,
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
