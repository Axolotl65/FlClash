import 'dart:async';

import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'cf_optimizer.dart';
import 'cf_selection.dart';
import 'deployment_trial.dart';
import 'models.dart';
import 'profile_integrity.dart';
import 'routing_strings.dart';
import 'subscription_status.dart';
import 'subscription_sync.dart';

class DeploymentTrialWidget extends ConsumerStatefulWidget {
  const DeploymentTrialWidget({
    super.key,
    required this.session,
    required this.advanced,
    required this.busy,
  });

  final MyPlanSession session;
  final bool advanced;
  final bool busy;

  @override
  ConsumerState<DeploymentTrialWidget> createState() =>
      _DeploymentTrialWidgetState();
}

class _DeploymentTrialWidgetState extends ConsumerState<DeploymentTrialWidget> {
  Timer? _expiry;
  bool _working = false;
  bool _failed = false;

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }

  Future<void> _run(DeploymentTrial? trial) async {
    if (_working || widget.busy || (trial?.expired ?? false)) return;
    setState(() {
      _working = true;
      _failed = false;
    });
    try {
      final controller = ref.read(activeTrialProvider.notifier);
      if (trial == null) {
        await controller.exit();
      } else {
        await controller.enter(widget.session, trial);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final zh = myPlanRoutingStrings(context).isZh;
    final state = ref.watch(activeTrialProvider);
    final active = state.value;
    final session = widget.session;
    final trials = ref.watch(deploymentTrialsProvider(session));
    final available = trials.value ?? const <DeploymentTrial>[];
    final mine = active?.accountKey == myPlanAccountKey(session);
    final match = active == null
        ? null
        : available.where(active.trial.matches).firstOrNull;
    final unavailable = active != null && match == null;
    final rows = active == null
        ? available
        : mine
        ? [match ?? active.trial]
        : const <DeploymentTrial>[];
    _expiry?.cancel();
    if (active == null && trials.hasError && rows.isEmpty) {
      return DecorationListItem(
        title: Text(zh ? '测试线路读取失败' : 'Could not load trial routes'),
        trailing: TonalButton(
          size: TonalButtonSize.compact,
          label: zh ? '重试' : 'Retry',
          onPressed: () => ref.invalidate(deploymentTrialsProvider(session)),
        ),
      );
    }
    if (active == null && rows.isEmpty) return const SizedBox.shrink();
    final busy = widget.busy || _working || state.isLoading;
    final refreshing = trials.isLoading || trials.hasError;
    final profile = mine && active != null
        ? ref.watch(profilesProvider).getProfile(active.profileId)
        : null;
    final mode = profile == null
        ? null
        : MyPlanCfHeaderCache.instance.getMemoryByProfileId(profile.id)?.mode;
    final report = profile == null
        ? null
        : ref
              .watch(
                myPlanProfileIntegrityProvider((
                  profile: profile,
                  remoteUpdatedAt: null,
                  isZh: zh,
                )),
              )
              .value;
    final now = DateTime.now();
    final ends =
        rows.map((t) => t.expiresAt).where((d) => d.isAfter(now)).toList()
          ..sort();
    if (ends.isNotEmpty) {
      _expiry = Timer(ends.first.difference(now), () => setState(() {}));
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: generateSection(
        title: zh ? '测试线路' : 'Trial routes',
        items: [
          for (final trial in rows)
            DecorationListItem(
              title: Text(trial.name),
              subtitle: Text(
                trial.expired
                    ? (zh ? '已过期' : 'Expired')
                    : unavailable && !refreshing
                    ? (zh ? '试用已结束' : 'Trial ended')
                    : !trial.managedAvailable || refreshing
                    ? (zh ? '等待开放' : 'Pending')
                    : (zh ? '临时配置' : 'Temporary profile'),
              ),
              trailing:
                  trial.expired ||
                      !trial.managedAvailable ||
                      unavailable ||
                      refreshing
                  ? TonalButton(
                      size: TonalButtonSize.compact,
                      label: zh ? '刷新' : 'Refresh',
                      onPressed: busy || trials.isLoading
                          ? null
                          : () => ref.invalidate(
                              deploymentTrialsProvider(session),
                            ),
                    )
                  : TonalButton(
                      size: TonalButtonSize.compact,
                      label: active == null
                          ? (zh ? '试用' : 'Try')
                          : (zh ? '手动同步' : 'Sync'),
                      onPressed: busy ? null : () => _run(trial),
                    ),
            ),
          if (profile != null &&
              match != null &&
              !match.expired &&
              match.managedAvailable) ...[
            MyPlanSubscriptionStatus(
              session: session,
              profile: profile,
              report: report,
              tree: null,
              advanced: widget.advanced,
            ),
            if (mode != null && mode != 'off')
              DecorationListItem(
                title: Text(
                  zh ? 'Cloudflare IP 优选' : 'Cloudflare IP selection',
                ),
                onPressed: busy
                    ? null
                    : () => openCfOptimizer(
                        context,
                        profile: profile,
                        advanced: widget.advanced,
                        customCidrs: active!.customCidrs,
                      ),
              ),
          ],
          if (_failed || (mine && trials.hasError))
            DecorationListItem(
              invalid: true,
              title: Text(zh ? '测试配置操作失败，请重试' : 'Trial action failed. Retry.'),
            ),
          if (active != null)
            DecorationListItem(
              title: Text(
                mine
                    ? (zh ? '退出试用' : 'Exit trial')
                    : (zh ? '退出其他账号的试用' : 'Exit previous account’s trial'),
              ),
              onPressed: busy ? null : () => _run(null),
            ),
        ],
      ),
    );
  }
}
