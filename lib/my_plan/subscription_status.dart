import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cf_auto_selection.dart';
import 'models.dart';
import 'port_state.dart';
import 'profile_integrity.dart';
import 'routing_strings.dart';
import 'routing_tree_models.dart';
import 'subscription_sync.dart';

class MyPlanSubscriptionStatus extends ConsumerWidget {
  const MyPlanSubscriptionStatus({
    super.key,
    required this.session,
    required this.profile,
    required this.report,
    required this.tree,
    required this.advanced,
  });

  final MyPlanSession session;
  final Profile? profile;
  final MyPlanProfileIntegrityReport? report;
  final MyPlanRoutingTree? tree;
  final bool advanced;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final zh = myPlanRoutingStrings(context).isZh;
    final baseline = report?.baseline;
    final version =
        baseline != null &&
            baseline.accountKey == myPlanAccountKey(session) &&
            baseline.yamlSha256 == report?.currentYamlSha256 &&
            baseline.downloadedVersion.length == 64
        ? baseline.downloadedVersion
        : '';
    final selected =
        profile != null && ref.watch(currentProfileIdProvider) == profile!.id;
    final applied = ref.watch(myPlanAppliedSubscriptionProvider);
    final active =
        selected &&
        version.isNotEmpty &&
        applied?.version == version &&
        report?.isModified == false;
    final outcome = ref.watch(myPlanSubscriptionSyncProvider);
    final failed =
        outcome?.success == false &&
        outcome!.input.profileId == profile?.id &&
        outcome.input.downloadedVersion == version;
    final running =
        active && ref.watch(isStartProvider) && !ref.watch(suspendProvider);
    final group = !active
        ? null
        : switch (ref.watch(patchClashConfigProvider).mode) {
            Mode.global => 'GLOBAL',
            Mode.rule => 'PROXY',
            Mode.direct => null,
          };
    final route = group == null
        ? null
        : ref.watch(realSelectedProxyStateProvider(group)).proxyName;
    final label = switch (profile) {
      null => zh ? '尚未导入订阅' : 'Subscription not imported',
      _ when report?.isModified == true =>
        zh ? '已保留本机修改' : 'Local edits preserved',
      _ when version.isEmpty => zh ? '订阅版本待确认' : 'Subscription version unknown',
      _ when !selected =>
        zh ? '本机已下载，请在配置页启用' : 'Downloaded. Select in Profiles.',
      _ when failed => zh ? '应用失败，请重新同步' : 'Apply failed. Sync again.',
      _ when !active => zh ? '已下载，应用待确认' : 'Downloaded. Apply unconfirmed.',
      _ when !running => zh ? '当前配置已应用，代理未运行' : 'Applied. Proxy stopped.',
      _ when group == null => zh ? '当前配置已应用，直连模式' : 'Applied. Direct mode.',
      _ => zh ? '当前配置已应用' : 'Profile applied',
    };
    final source = switch (tree?.routingSource) {
      'baseline' => zh ? '跟随通用方案' : 'Following default plan',
      'partial' => zh ? '个人方案（部分受管）' : 'Partly managed personal plan',
      'personal' => zh ? '个人方案' : 'Personal plan',
      _ => null,
    };
    final protocol = tree?.effectiveDefaultProtocol;
    final detail = [
      if (route != null && route.isNotEmpty)
        zh ? '当前线路 $route' : 'Route $route',
      if (advanced && source != null)
        [
          source,
          if (protocol != null && protocol.isNotEmpty)
            '${zh ? '云端默认' : 'Cloud default'} ${formatMyPlanProtocolLabel(protocol)}',
        ].join(' / '),
      if (advanced && version.isNotEmpty)
        '${zh ? '订阅生成并下载' : 'Generated and downloaded'} ${version.substring(0, 10)}',
      if (advanced &&
          version.isNotEmpty &&
          !active &&
          baseline!.appliedVersion.length == 64)
        '${zh ? '上次应用' : 'Last applied'} ${baseline.appliedVersion.substring(0, 10)}',
    ];
    return DecorationListItem(
      key: const ValueKey('my_plan_subscription_status'),
      title: Text(label),
      subtitle: detail.isEmpty
          ? null
          : Text(
              detail.join('\n'),
              style: AppTextStyle.footnote.of(context).toTabular,
            ),
      trailing: running && group != null && route != null
          ? _RouteCheck(
              key: ValueKey((
                applied,
                group,
                route,
                ref.watch(routeTrackerProvider.select((s) => s.hostEpoch)),
                ref.watch(myPlanPortSettingsProvider),
              )),
              group: group,
              zh: zh,
            )
          : null,
    );
  }
}

class _RouteCheck extends ConsumerStatefulWidget {
  const _RouteCheck({super.key, required this.group, required this.zh});
  final String group;
  final bool zh;

  @override
  ConsumerState<_RouteCheck> createState() => _RouteCheckState();
}

class _RouteCheckState extends ConsumerState<_RouteCheck> {
  bool checking = false;
  int? delay;

  Future<void> _check() async {
    final report = ref.read(cfRouteDelayReporterProvider);
    setState(() => checking = true);
    int? result;
    try {
      result =
          (await ref
                  .read(coreHandlerProvider)
                  .testDelay(
                    TestDelayParams(
                      proxyName: widget.group,
                      testUrl: ref.read(realTestUrlProvider(null)),
                      timeout: ref.read(appSettingProvider).delayTestTimeout,
                    ),
                  ))
              .value;
    } catch (_) {
      // Core errors are not round-trip measurements.
      result = null;
    }
    if (!mounted) return;
    if (result != null) report?.call(result);
    setState(() {
      delay = result ?? -1;
      checking = false;
    });
  }

  @override
  Widget build(BuildContext context) => TonalButton(
    size: TonalButtonSize.compact,
    onPressed: checking ? null : _check,
    label: switch (delay) {
      _ when checking => widget.zh ? '检测中' : 'Testing',
      null => widget.zh ? '验证连通性' : 'Test route',
      <= 0 => widget.zh ? '失败，重试' : 'Retry test',
      _ => widget.zh ? '可达 $delay ms' : 'OK $delay ms',
    },
  );
}
