import 'package:fl_clash/common/provider_reader.dart';
import 'package:fl_clash/common/window.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_api/tray.dart';

import 'cf_optimizer.dart';
import 'device_trust.dart';
import 'state.dart';
import 'subscription_sync.dart';

bool isHorizonManagedProfile({
  required int? profileId,
  required String? profileUrl,
  required String? sessionServerHost,
  required Set<int> managedProfileIds,
  required int? appliedProfileId,
  required bool hasHorizonCfHeader,
}) {
  if (profileId == null) return false;
  if (managedProfileIds.contains(profileId)) return true;
  if (appliedProfileId != null && appliedProfileId == profileId) return true;
  if (hasHorizonCfHeader) return true;
  final rawUrl = profileUrl?.trim() ?? '';
  final host = sessionServerHost?.trim().toLowerCase() ?? '';
  if (rawUrl.isNotEmpty && host.isNotEmpty) {
    final parsed = Uri.tryParse(rawUrl);
    if (parsed != null &&
        parsed.host.toLowerCase() == host &&
        parsed.path.contains('/sub/')) {
      return true;
    }
  }
  return false;
}

final myPlanManagedActiveProvider = Provider<bool>((ref) {
  if (ref.watch(safeModeProvider)) {
    return false;
  }
  final profile = ref.watch(currentProfileProvider);
  if (profile == null) {
    return false;
  }
  final session = ref.watch(myPlanSessionProvider);
  final applied = ref.watch(myPlanAppliedSubscriptionProvider);
  final trustIds = MyPlanDeviceTrustStore.instance.cachedManagedProfileIds;
  final hasCfHeader =
      MyPlanCfHeaderCache.instance.getMemoryByProfileId(profile.id) != null;
  return isHorizonManagedProfile(
    profileId: profile.id,
    profileUrl: profile.url,
    sessionServerHost: session?.server.host,
    managedProfileIds: trustIds,
    appliedProfileId: applied?.profileId,
    hasHorizonCfHeader: hasCfHeader,
  );
});

List<TrayMenuItem> buildMyPlanTrayGroupMenu({
  required ProviderReader read,
}) {
  return [
    TrayMenuAction(
      label: '进入 Horizon 配置',
      onSelected: () {
        window?.show();
        read(currentPageLabelProvider.notifier).toPage(PageLabel.myPlan);
      },
    ),
    const TrayMenuSeparator(),
  ];
}

class MyPlanManagedProxiesPlaceholder extends ConsumerWidget {
  const MyPlanManagedProxiesPlaceholder({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = context.colorScheme;
    final mode = ref.watch(
      patchClashConfigProvider.select((config) => config.mode),
    );
    final group = switch (mode) {
      Mode.global => GroupName.GLOBAL.name,
      Mode.rule => 'PROXY',
      Mode.direct => null,
    };
    final routeName = group == null
        ? null
        : ref.watch(realSelectedProxyStateProvider(group)).proxyName;
    final modeLabel = switch (mode) {
      Mode.rule => '规则模式',
      Mode.global => '全局模式',
      Mode.direct => '直连模式',
    };
    final subtitle = (routeName != null && routeName.isNotEmpty)
        ? '$modeLabel · $routeName'
        : modeLabel;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GlyphIcon(
                AppGlyphs.cloudSync,
                size: 36,
                color: cs.primary,
              ),
              const SizedBox(height: 12),
              Text(
                '正在使用 Horizon 托管代理',
                key: const Key('my_plan_managed_proxies_title'),
                textAlign: TextAlign.center,
                style: AppTextStyle.title3.of(context, emphasized: true),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                key: const Key('my_plan_managed_proxies_subtitle'),
                textAlign: TextAlign.center,
                style: AppTextStyle.footnote
                    .of(context)
                    .toTabular
                    .copyWith(color: cs.onSurfaceVariant),
              ),
              const SizedBox(height: 18),
              TonalButton(
                key: const Key('my_plan_open_horizon_from_proxies_btn'),
                size: TonalButtonSize.bar,
                glyph: AppGlyphs.sliders,
                label: '前往 Horizon 配置',
                onPressed: () {
                  ref
                      .read(currentPageLabelProvider.notifier)
                      .toPage(PageLabel.myPlan);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
