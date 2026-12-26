import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'l10n.dart';
import 'models.dart';
import 'port_state.dart';
import 'ports.dart';
import 'privacy_probe.dart';
import 'routing_strings.dart';
import 'state.dart';

enum MyPlanTab { routing, rules, privacy, device }

class MyPlanSummaryHeader extends StatelessWidget {
  final MyPlanSession session;
  final MyPlanDashboard dashboard;
  final bool isAdvancedMode;
  final bool isSyncing;
  final bool isAddingProfile;
  final bool hasMatchedProfile;
  final Widget? subscriptionStatus;
  final Uri? subscriptionUrl;
  final VoidCallback onOpenNodes;
  final VoidCallback? onOpenTrafficBreakdown;
  final VoidCallback? onToggleWorkspaceMode;
  final VoidCallback? onAddOrSyncProfile;
  final VoidCallback onSignOut;

  const MyPlanSummaryHeader({
    super.key,
    required this.session,
    required this.dashboard,
    required this.isAdvancedMode,
    required this.isSyncing,
    required this.isAddingProfile,
    required this.hasMatchedProfile,
    this.subscriptionStatus,
    required this.subscriptionUrl,
    required this.onOpenNodes,
    this.onOpenTrafficBreakdown,
    required this.onToggleWorkspaceMode,
    required this.onAddOrSyncProfile,
    required this.onSignOut,
  });

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final myPlanL10n = context.myPlanL10n;
    final cs = context.colorScheme;
    final usage = dashboard.usage;
    final quota =
        usage.periodQuotaBillableBytes ?? session.plan?.periodQuotaBytes;
    final resetLabel = switch (usage.resetMode) {
      'monthly_fixed_day' => myPlanL10n.resetMonthlyFixedDay,
      'user_activation_day' => myPlanL10n.resetUserActivationDay,
      'manual' => myPlanL10n.resetManual,
      final mode => mode,
    };
    final resetValue = usage.resetDay == null
        ? resetLabel
        : '$resetLabel / ${usage.resetDay}';
    final planLabel = session.plan == null
        ? myPlanL10n.planNotConfigured
        : '${session.plan!.label} / ${session.plan!.id}';
    final totalNodes = dashboard.nodes.length;
    final onlineCount = dashboard.nodes.where((n) => n.isHealthy).length;
    final nodeTone = totalNodes == 0
        ? cs.onSurfaceVariant
        : (onlineCount == totalNodes ? cs.success : cs.warning);
    final nodeBg = totalNodes == 0
        ? cs.surfaceContainerHighest
        : nodeTone.withValues(alpha: 0.16);
    final isZh =
        (Localizations.maybeLocaleOf(context)?.languageCode ?? '')
            .toLowerCase() ==
        'zh';
    final progress = (quota != null && quota > 0)
        ? (usage.periodUsedBillableBytes / quota).clamp(0.0, 1.0)
        : null;
    final statusLabel = progress != null
        ? '${(progress * 100).round()}%'
        : (isZh ? '未限额' : 'No quota');
    final barColor = progress == null
        ? SurfaceLevel.block.colorOf(cs)
        : (progress >= 0.9 ? cs.warning : cs.primary);

    return generateSection(
      items: [
        DecorationListItem(
          key: const ValueKey('my_plan_summary_header'),
          title: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    session.username,
                    style: AppTextStyle.headline.of(context, emphasized: true),
                  ),
                  MetaChip(label: planLabel),
                  TonalChip(
                    label: myPlanL10n.nodeStatusSummary(
                      onlineCount,
                      totalNodes,
                    ),
                    color: nodeBg,
                    foregroundColor: nodeTone,
                    onPressed: onOpenNodes,
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (subscriptionUrl != null)
                    TonalButton(
                      size: TonalButtonSize.compact,
                      glyph: hasMatchedProfile
                          ? AppGlyphs.sync
                          : AppGlyphs.addCircle,
                      label: hasMatchedProfile
                          ? (isZh ? '同步订阅' : 'Sync subscription')
                          : localizations.addProfile,
                      onPressed: isAddingProfile ? null : onAddOrSyncProfile,
                    ),
                  TonalButton(
                    key: const ValueKey('my_plan_workspace_mode_setting'),
                    size: TonalButtonSize.compact,
                    glyph: AppGlyphs.sliders,
                    label: isAdvancedMode ? '进阶模式' : '普通模式',
                    onPressed: isSyncing ? null : onToggleWorkspaceMode,
                  ),
                  TextButton(
                    style: ButtonStyle.from(
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                    ),
                    onPressed: onSignOut,
                    child: Text(myPlanL10n.signOut),
                  ),
                ],
              ),
            ],
          ),
        ),
        ?subscriptionStatus,
        DecorationListItem(
          key: const ValueKey('my_plan_traffic_breakdown_entry'),
          onPressed: onOpenTrafficBreakdown,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 4,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        usage.periodUsedBillableBytes.traffic.show,
                        style: AppTextStyle.subheadline
                            .of(context, emphasized: true)
                            .toTabular,
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Text(
                          '/',
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      Flexible(
                        child: Text(
                          quota?.traffic.show ?? myPlanL10n.planNotConfigured,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.footnote
                              .of(context)
                              .toTabular
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        statusLabel,
                        style: AppTextStyle.caption1
                            .of(context, emphasized: true)
                            .toTabular
                            .copyWith(
                              color: progress == null
                                  ? cs.onSurfaceVariant
                                  : (progress >= 0.9 ? cs.warning : cs.primary),
                            ),
                      ),
                    ],
                  ),
                  if (quota != null && quota > 0)
                    Text(
                      '${isZh ? '剩余' : 'Remaining'} ${(quota - usage.periodUsedBillableBytes).clamp(0, quota).traffic.show}',
                      style: AppTextStyle.footnote.of(context).toTabular,
                    ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Flexible(
                        child: Text(
                          '${usage.periodStart.show} – ${usage.periodEnd.show} ($resetValue)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption1
                              .of(context)
                              .toTabular
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                      if (onOpenTrafficBreakdown != null) ...[
                        const SizedBox(width: 4),
                        Text(
                          isZh ? '详情' : 'Details',
                          style: AppTextStyle.caption1
                              .of(context)
                              .copyWith(color: cs.onSurfaceVariant),
                        ),
                        GlyphIcon(
                          AppGlyphs.chevronForward,
                          size: 14,
                          color: cs.onSurfaceVariant,
                        ),
                      ],
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: Theme(
                  data: Theme.of(
                    context,
                  ).copyWith(colorScheme: cs.copyWith(primary: barColor)),
                  child: LinearProgressIndicator(
                    key: const ValueKey('my_plan_traffic_progress_bar'),
                    value: progress ?? 0.0,
                    minHeight: 6,
                    backgroundColor: SurfaceLevel.block.colorOf(cs),
                  ),
                ),
              ),
              if (usage.egressBillableBytes > 0) ...[
                const SizedBox(height: 6),
                Text(
                  '${isZh ? '入口段' : 'Entry'} ${usage.edgeBillableBytes.traffic.show}'
                  ' / ${isZh ? '落地段' : 'Egress'} ${usage.egressBillableBytes.traffic.show}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1
                      .of(context)
                      .toTabular
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class MyPlanSegmentedTabBar extends StatelessWidget {
  final MyPlanTab activeTab;
  final bool isAdvancedMode;
  final ValueChanged<MyPlanTab> onSelectTab;

  const MyPlanSegmentedTabBar({
    super.key,
    required this.activeTab,
    required this.isAdvancedMode,
    required this.onSelectTab,
  });

  @override
  Widget build(BuildContext context) {
    final segments = <(MyPlanTab, String)>[
      (MyPlanTab.routing, '概览'),
      if (isAdvancedMode) ...[
        (MyPlanTab.rules, '规则'),
        (MyPlanTab.privacy, '隐私'),
      ],
      (MyPlanTab.device, '本机'),
    ];
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isAdvancedMode ? 420 : 240),
        child: SegmentedControl<MyPlanTab>(
          key: const ValueKey('my_plan_segmented_tabs'),
          segments: segments,
          value: activeTab,
          onChanged: onSelectTab,
        ),
      ),
    );
  }
}

class MyPlanAuthStrings {
  final bool isZh;

  const MyPlanAuthStrings._({required this.isZh});

  factory MyPlanAuthStrings.of(BuildContext context) {
    final languageCode =
        Localizations.maybeLocaleOf(context)?.languageCode ?? '';
    return MyPlanAuthStrings._(isZh: languageCode.toLowerCase() == 'zh');
  }

  String get mfaSectionTitle => isZh ? '二次验证' : 'Two-Factor Authentication';

  String get mfaCodeLabel => isZh ? '验证码' : 'Verification Code';

  String get mfaCodeHint =>
      isZh ? '6 位数字或恢复码' : '6-digit code or recovery code';

  String mfaInstruction({required bool supportsRecoveryCode}) {
    if (isZh) {
      return supportsRecoveryCode
          ? '请输入验证器应用生成的 6 位动态口令，或一次性恢复码（格式 XXXX-XXXX）。'
          : '请输入验证器应用生成的 6 位动态口令。';
    }
    return supportsRecoveryCode
        ? 'Enter the 6-digit code from your authenticator app or a one-time recovery code (XXXX-XXXX).'
        : 'Enter the 6-digit code from your authenticator app.';
  }

  String get mfaVerifyAndSignIn => isZh ? '验证并登录' : 'Verify and Sign In';

  String get mfaBackToSignIn => isZh ? '返回账号密码登录' : 'Back to Password Sign In';

  String get mfaCodeRequired =>
      isZh ? '请输入验证码或恢复码' : 'Enter a verification code or recovery code';

  String get invalidTotpCode => isZh
      ? '验证码或恢复码错误，请核对后重试'
      : 'Invalid verification code or recovery code. Please try again.';

  String get mfaChallengeExpired => isZh
      ? '二次验证会话已过期，请返回账号密码重新登录'
      : 'Two-factor challenge expired or invalid. Please go back and sign in again.';

  String get rateLimited => isZh
      ? '尝试次数过多，请 5 分钟后再试'
      : 'Too many attempts. Please try again in 5 minutes.';

  String get networkOrServerError => isZh
      ? '网络异常或服务暂不可用，请稍后重试'
      : 'Network or server error. Please try again later.';

  String get trustDeviceTitle =>
      isZh ? '信任本设备，今后自动登录' : 'Trust this device (auto sign-in)';

  String get trustDeviceSubtitle => isZh
      ? '未开启时，关闭软件或下次启动将自动销毁本机配置文件'
      : 'When off, local config files are wiped on exit or next launch';
}

class MyPlanSignInSection extends StatelessWidget {
  final TextEditingController serverController;
  final TextEditingController usernameController;
  final TextEditingController passwordController;
  final String? errorMessage;
  final bool serverInvalid;
  final bool isSigningIn;
  final bool trustDevice;
  final ValueChanged<bool>? onTrustDeviceChanged;
  final VoidCallback onClearServerInvalid;
  final VoidCallback onSignIn;

  const MyPlanSignInSection({
    super.key,
    required this.serverController,
    required this.usernameController,
    required this.passwordController,
    required this.errorMessage,
    required this.serverInvalid,
    required this.isSigningIn,
    this.trustDevice = false,
    this.onTrustDeviceChanged,
    required this.onClearServerInvalid,
    required this.onSignIn,
  });

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final authStrings = MyPlanAuthStrings.of(context);
    final onTrustChanged = isSigningIn ? null : onTrustDeviceChanged;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ErrorBanner(message: errorMessage),
            generateSection(
              title: localizations.account,
              items: [
                FormRow(
                  title: localizations.server,
                  invalid: serverInvalid,
                  trailing: FormRowTextField(
                    controller: serverController,
                    hintText: 'https://',
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                    onChanged: (_) {
                      if (serverInvalid) {
                        onClearServerInvalid();
                      }
                    },
                  ),
                ),
                FormRow(
                  title: localizations.username,
                  trailing: FormRowTextField(
                    controller: usernameController,
                    textInputAction: TextInputAction.next,
                    autocorrect: false,
                  ),
                ),
                FormRow(
                  title: localizations.password,
                  trailing: FormRowSecretTextField(
                    controller: passwordController,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => onSignIn(),
                  ),
                ),
                DecorationListItem(
                  contentPadding: const EdgeInsets.only(left: 16, right: 8),
                  onPressed: onTrustChanged == null
                      ? null
                      : () => onTrustChanged(!trustDevice),
                  title: Text(authStrings.trustDeviceTitle),
                  subtitle: Text(authStrings.trustDeviceSubtitle),
                  trailing: Switch(
                    key: const Key('my_plan_trust_device_switch'),
                    value: trustDevice,
                    onChanged: onTrustChanged,
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 16),
              child: TonalButton(
                size: TonalButtonSize.bar,
                label: context.myPlanL10n.signIn,
                onPressed: isSigningIn ? null : onSignIn,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyPlanTwoFactorSection extends StatelessWidget {
  final MyPlanMfaChallenge challenge;
  final TextEditingController totpCodeController;
  final String? errorMessage;
  final bool codeInvalid;
  final bool isSigningIn;
  final VoidCallback onClearCodeInvalid;
  final VoidCallback onVerify;
  final VoidCallback onBackToCredentials;

  const MyPlanTwoFactorSection({
    super.key,
    required this.challenge,
    required this.totpCodeController,
    required this.errorMessage,
    required this.codeInvalid,
    required this.isSigningIn,
    required this.onClearCodeInvalid,
    required this.onVerify,
    required this.onBackToCredentials,
  });

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final authStrings = MyPlanAuthStrings.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ErrorBanner(message: errorMessage),
            generateSection(
              title: authStrings.mfaSectionTitle,
              footer: authStrings.mfaInstruction(
                supportsRecoveryCode: challenge.supportsRecoveryCode,
              ),
              last: true,
              items: [
                DecorationListItem(
                  title: Text(localizations.username),
                  subtitle: TooltipLabel(challenge.username),
                ),
                FormRow(
                  title: authStrings.mfaCodeLabel,
                  invalid: codeInvalid,
                  trailing: FormRowTextField(
                    key: const ValueKey('my_plan_totp_code_input'),
                    controller: totpCodeController,
                    hintText: authStrings.mfaCodeHint,
                    keyboardType: TextInputType.text,
                    textInputAction: TextInputAction.done,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    onChanged: (_) {
                      if (codeInvalid) {
                        onClearCodeInvalid();
                      }
                    },
                    onFieldSubmitted: (_) {
                      if (!isSigningIn) {
                        onVerify();
                      }
                    },
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 16),
              child: TonalButton(
                key: const ValueKey('my_plan_mfa_verify_btn'),
                size: TonalButtonSize.bar,
                label: authStrings.mfaVerifyAndSignIn,
                onPressed: isSigningIn ? null : onVerify,
              ),
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 8),
              child: OutlinedButton(
                key: const ValueKey('my_plan_mfa_back_btn'),
                style: ButtonStyle.from(
                  minimumSize: Size.fromHeight(TonalButtonSize.bar.button),
                  shape: AppShape.full,
                ),
                onPressed: onBackToCredentials,
                child: Text(authStrings.mfaBackToSignIn),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class MyPlanLoadErrorView extends StatelessWidget {
  final VoidCallback onRetry;
  final VoidCallback onSignOut;

  const MyPlanLoadErrorView({
    super.key,
    required this.onRetry,
    required this.onSignOut,
  });

  @override
  Widget build(BuildContext context) {
    final myPlanL10n = context.myPlanL10n;
    return NullStatus(
      label: myPlanL10n.planLoadFailed,
      illustration: NullStatusIllustration.error,
      action: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 8,
        children: [
          TonalButton(
            size: TonalButtonSize.bar,
            glyph: AppGlyphs.sync,
            label: context.appLocalizations.retry,
            onPressed: onRetry,
          ),
          TonalButton(
            size: TonalButtonSize.bar,
            label: myPlanL10n.signOut,
            onPressed: onSignOut,
          ),
        ],
      ),
    );
  }
}

class MyPlanExclusivePortsSection extends ConsumerStatefulWidget {
  final MyPlanPortSettings ports;
  final void Function(MyPlanPortKind kind, bool enabled) onToggle;
  final bool isAdvancedMode;

  const MyPlanExclusivePortsSection({
    super.key,
    required this.ports,
    required this.onToggle,
    this.isAdvancedMode = false,
  });

  @override
  ConsumerState<MyPlanExclusivePortsSection> createState() =>
      _MyPlanExclusivePortsSectionState();
}

class _MyPlanExclusivePortsSectionState
    extends ConsumerState<MyPlanExclusivePortsSection> {
  String? _portError;

  String _portLabel(MyPlanL10n myPlanL10n, MyPlanPortKind kind) {
    return switch (kind) {
      MyPlanPortKind.global => myPlanL10n.exclusivePortGlobal,
      MyPlanPortKind.rule => myPlanL10n.exclusivePortRule,
      MyPlanPortKind.direct => myPlanL10n.exclusivePortDirect,
    };
  }

  int _defaultPortOf(MyPlanPortKind kind) {
    return switch (kind) {
      MyPlanPortKind.global => defaultMyPlanGlobalPort,
      MyPlanPortKind.rule => defaultMyPlanRulePort,
      MyPlanPortKind.direct => defaultMyPlanDirectPort,
    };
  }

  Future<void> _editMixedPort() async {
    final localizations = context.appLocalizations;
    final routingStrings = myPlanRoutingStrings(context);
    final label = routingStrings.isZh ? '规则端口' : 'Rule Port';
    final currentMixed = ref.read(patchClashConfigProvider).mixedPort;

    String? validateInput(String? raw) {
      final trimmed = (raw ?? '').trim();
      if (trimmed.isEmpty) {
        return localizations.emptyTip(label);
      }
      final parsed = int.tryParse(trimmed);
      if (parsed == null) {
        return localizations.numberTip(label);
      }
      if (parsed < 1 || parsed > 65535) {
        return routingStrings.isZh
            ? '$label 必须在 1 到 65535 之间'
            : '$label must be between 1 and 65535';
      }
      final ports = ref.read(myPlanPortSettingsProvider);
      final clash = ref.read(patchClashConfigProvider);
      final otherCorePorts = {
        clash.port,
        clash.socksPort,
        clash.redirPort,
        clash.tproxyPort,
      }.where((p) => p > 0);
      if (parsed == ports.globalPort ||
          parsed == ports.directPort ||
          otherCorePorts.contains(parsed)) {
        return localizations.portConflictTip;
      }
      return null;
    }

    final nextText = await showFloatingDialog<String>(
      context: context,
      child: InputDialog(
        title: label,
        value: '$currentMixed',
        resetValue: '7890',
        keyboardType: TextInputType.number,
        inputFormatters: TextInputLimits.digitsOnly(TextInputLimits.port),
        selectAll: true,
        validator: validateInput,
      ),
    );
    if (!mounted || nextText == null) {
      return;
    }
    final issue = validateInput(nextText);
    if (issue != null) {
      setState(() => _portError = issue);
      return;
    }
    final parsed = int.tryParse(nextText.trim());
    if (parsed == null) {
      return;
    }
    if (_portError != null) {
      setState(() => _portError = null);
    }
    if (parsed == currentMixed) {
      return;
    }
    ref
        .read(patchClashConfigProvider.notifier)
        .update((state) => state.copyWith(mixedPort: parsed));
  }

  Future<void> _editExclusivePort(MyPlanPortKind kind) async {
    final localizations = context.appLocalizations;
    final myPlanL10n = context.myPlanL10n;
    final ports = ref.read(myPlanPortSettingsProvider);
    final labels = <MyPlanPortKind, String>{
      for (final item in MyPlanPortKind.values)
        item: _portLabel(myPlanL10n, item),
    };
    final label = labels[kind]!;
    final port = ports.portOf(kind);
    final defaultPort = _defaultPortOf(kind);

    String? validateInput(String? raw) {
      final current = ref.read(myPlanPortSettingsProvider);
      final issues = validateMyPlanPorts(
        inputs: {
          MyPlanPortKind.global: kind == MyPlanPortKind.global
              ? (raw ?? '')
              : '${current.globalPort}',
          MyPlanPortKind.rule: current.ruleEnabled
              ? '${current.rulePort}'
              : '0',
          MyPlanPortKind.direct: kind == MyPlanPortKind.direct
              ? (raw ?? '')
              : '${current.directPort}',
        },
        labels: labels,
        clashConfig: ref.read(patchClashConfigProvider),
        appLocalizations: localizations,
      );
      return issues[kind];
    }

    final nextText = await showFloatingDialog<String>(
      context: context,
      child: InputDialog(
        title: label,
        value: '$port',
        resetValue: '$defaultPort',
        keyboardType: TextInputType.number,
        inputFormatters: TextInputLimits.digitsOnly(TextInputLimits.port),
        selectAll: true,
        validator: validateInput,
      ),
    );
    if (!mounted || nextText == null) {
      return;
    }
    final issue = validateInput(nextText);
    if (issue != null) {
      setState(() => _portError = issue);
      return;
    }
    final parsed = int.tryParse(nextText.trim());
    if (parsed == null) {
      return;
    }
    if (_portError != null) {
      setState(() => _portError = null);
    }
    if (parsed == port) {
      return;
    }
    ref.read(myPlanPortSettingsProvider.notifier).update((state) {
      return switch (kind) {
        MyPlanPortKind.global => state.copyWith(globalPort: parsed),
        MyPlanPortKind.rule => state.copyWith(rulePort: parsed),
        MyPlanPortKind.direct => state.copyWith(directPort: parsed),
      };
    });
  }

  Widget _buildMixedPortRow(
    BuildContext context, {
    required MyPlanRoutingStrings routingStrings,
    required int mixedPort,
  }) {
    return ListItem(
      key: const Key('exclusive_port_row_mixed'),
      leading: const GlyphIcon(AppGlyphs.rules),
      title: Text(routingStrings.isZh ? '规则端口' : 'Rule Port'),
      subtitle: Text(
        '127.0.0.1:$mixedPort',
        style: AppTextStyle.footnote.of(context).toTabular,
      ),
      trailing: const GlyphIcon(AppGlyphs.chevronForward),
      onTap: () => unawaited(_editMixedPort()),
    );
  }

  Widget _buildPortRow(
    BuildContext context, {
    required MyPlanPortKind kind,
    required MyPlanPortSettings ports,
  }) {
    final myPlanL10n = context.myPlanL10n;
    final label = _portLabel(myPlanL10n, kind);
    final enabled = ports.isEnabled(kind);
    final port = ports.portOf(kind);
    return ListItem(
      key: Key('exclusive_port_row_${kind.name}'),
      padding: const EdgeInsets.only(left: 16, right: 8),
      leading: GlyphIcon(switch (kind) {
        MyPlanPortKind.global => AppGlyphs.proxies,
        MyPlanPortKind.rule => AppGlyphs.rules,
        MyPlanPortKind.direct => AppGlyphs.send,
      }),
      title: Text(label),
      subtitle: Text(
        enabled ? '127.0.0.1:$port' : '${myPlanL10n.exclusivePortsOff} / $port',
        style: AppTextStyle.footnote.of(context).toTabular,
      ),
      trailing: Switch(
        key: Key('exclusive_port_switch_${kind.name}'),
        value: enabled,
        onChanged: (value) {
          if (_portError != null) {
            setState(() => _portError = null);
          }
          widget.onToggle(kind, value);
        },
      ),
      onTap: () => unawaited(_editExclusivePort(kind)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final myPlanL10n = context.myPlanL10n;
    final routingStrings = myPlanRoutingStrings(context);
    final mixedPort = ref.watch(
      patchClashConfigProvider.select((s) => s.mixedPort),
    );
    final ports = widget.ports;
    final footerText = routingStrings.isZh
        ? '强制全局与强制直连无视一切配置，其中强制全局始终走默认代理配置。'
        : 'Forced Global and Forced Direct ignore all routing rules; Forced Global always uses the default proxy profile.';
    final section = generateSection(
      title: myPlanL10n.exclusivePorts,
      footer: footerText,
      last: true,
      items: [
        _buildMixedPortRow(
          context,
          routingStrings: routingStrings,
          mixedPort: mixedPort,
        ),
        _buildPortRow(context, kind: MyPlanPortKind.global, ports: ports),
        _buildPortRow(context, kind: MyPlanPortKind.direct, ports: ports),
      ],
    );
    if (_portError == null) {
      return section;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(message: _portError),
        section,
      ],
    );
  }
}

class MyPlanAdvancedPrivacySection extends ConsumerStatefulWidget {
  final MyPlanSession session;
  final MyPlanSmartRouting routing;
  final MyPlanPrivacyAuditReport? latestAudit;
  final Future<bool> Function(MyPlanSmartRouting nextRouting) onSaveRouting;

  const MyPlanAdvancedPrivacySection({
    super.key,
    required this.session,
    required this.routing,
    this.latestAudit,
    required this.onSaveRouting,
  });

  @override
  ConsumerState<MyPlanAdvancedPrivacySection> createState() =>
      _MyPlanAdvancedPrivacySectionState();
}

class _MyPlanAdvancedPrivacySectionState
    extends ConsumerState<MyPlanAdvancedPrivacySection> {
  Timer? _scheduleTimer;
  LocalPrivacyProbeReport? _report;
  bool _cacheLoaded = false;
  bool _probing = false;
  bool _savingSetting = false;
  String? _error;

  String get _cacheScope =>
      '${widget.session.server.host}_${widget.session.username}';

  @override
  void initState() {
    super.initState();
    final memoryHit = MyPlanPrivacyProbeCache.instance.getMemory(_cacheScope);
    _report = memoryHit;
    _cacheLoaded = memoryHit != null;
    unawaited(_initLoadAndSchedule());
  }

  @override
  void didUpdateWidget(covariant MyPlanAdvancedPrivacySection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      final memoryHit = MyPlanPrivacyProbeCache.instance.getMemory(_cacheScope);
      _report = memoryHit;
      _cacheLoaded = memoryHit != null;
      _scheduleTimer?.cancel();
      _scheduleTimer = null;
      unawaited(_initLoadAndSchedule());
    } else if (oldWidget.routing.privacyCheckIntervalHours !=
            widget.routing.privacyCheckIntervalHours ||
        oldWidget.routing.stunPolicy != widget.routing.stunPolicy ||
        oldWidget.routing.clientIpv6Enabled !=
            widget.routing.clientIpv6Enabled) {
      _rescheduleTimer();
    }
  }

  @override
  void dispose() {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    super.dispose();
  }

  Future<void> _initLoadAndSchedule() async {
    final activeScope = _cacheScope;
    final cached = await MyPlanPrivacyProbeCache.instance.load(activeScope);
    if (!mounted || _cacheScope != activeScope) {
      return;
    }
    setState(() {
      _cacheLoaded = true;
      if (cached != null && _report == null) {
        _report = cached;
      }
    });
    _rescheduleTimer();
  }

  void _rescheduleTimer({bool allowImmediate = true}) {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    if (!_cacheLoaded || !ref.read(myPlanPrivacyProbeAutoStartProvider)) {
      return;
    }
    final intervalHours = widget.routing.privacyCheckIntervalHours;
    final delay = PrivacyProbeScheduler.nextDelay(
      intervalHours: intervalHours,
      lastCheckedAt: _report?.checkedAt,
    );
    if (delay == null) {
      return;
    }
    if (delay == Duration.zero) {
      if (allowImmediate) {
        unawaited(_runProbeNow());
        return;
      }
      _scheduleTimer = Timer(Duration(hours: intervalHours), () {
        if (mounted) {
          unawaited(_runProbeNow());
        }
      });
      return;
    }
    _scheduleTimer = Timer(delay, () {
      if (mounted) {
        unawaited(_runProbeNow());
      }
    });
  }

  Future<void> _updateRouting(MyPlanSmartRouting nextRouting) async {
    if (_savingSetting) {
      return;
    }
    setState(() {
      _savingSetting = true;
      _error = null;
    });
    final ok = await widget.onSaveRouting(nextRouting);
    if (!mounted) {
      return;
    }
    setState(() {
      _savingSetting = false;
      if (!ok) {
        _error = context.myPlanL10n.syncChangesFailed;
      }
    });
  }

  Future<void> _runProbeNow() async {
    if (_probing) {
      return;
    }
    final activeSession = widget.session;
    final activeScope = _cacheScope;
    setState(() {
      _probing = true;
      _error = null;
    });
    try {
      final runner = ref.read(myPlanPrivacyProbeRunnerProvider);
      final repo = ref.read(myPlanRepositoryProvider);
      final result = await runner.runProbe(
        stunPolicy: widget.routing.stunPolicy,
        clientIpv6Enabled: widget.routing.clientIpv6Enabled,
        runServerAudit: () async {
          try {
            return await repo.runPrivacyAudit(activeSession);
          } catch (_) {
            return null;
          }
        },
      );
      await MyPlanPrivacyProbeCache.instance.save(activeScope, result);
      if (!mounted || _cacheScope != activeScope) {
        return;
      }
      setState(() {
        _report = result;
        _probing = false;
      });
      ref.invalidate(myPlanPrivacyAuditProvider(activeSession));
      _rescheduleTimer(allowImmediate: false);
    } catch (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _probing = false;
        _error = context.myPlanL10n.syncChangesFailed;
      });
    }
  }

  Color _statusColor(BuildContext context, String status) {
    final cs = context.colorScheme;
    return switch (status) {
      'pass' => cs.success,
      'fail' => cs.error,
      'warn' => cs.warning,
      _ => cs.onSurfaceVariant,
    };
  }

  String _formatTimestamp(DateTime dt) {
    final local = dt.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }

  String _overallSummary(
    MyPlanRoutingStrings strings,
    LocalPrivacyProbeReport report,
  ) {
    if (report.status != PrivacyProbeStatus.pass &&
        (report.summary == report.overseasStun.summary ||
            report.summary == report.overseasIpv6Stun?.summary)) {
      return strings.isZh
          ? '检测到隐私异常，请核对下方明细'
          : 'Privacy issues detected; see details below';
    }
    return report.summary;
  }

  String _dnsSubtitleText(DnsLeakCheckResult dns) {
    if (dns.ipv4Summary.isNotEmpty && dns.ipv6Summary.isNotEmpty) {
      return '${dns.ipv4Summary}\n${dns.ipv6Summary}';
    }
    return dns.summary;
  }

  @override
  Widget build(BuildContext context) {
    final strings = myPlanRoutingStrings(context);
    final cs = context.colorScheme;
    final routing = widget.routing;
    final report = _report;
    final effectiveAudit = report?.serverAudit ?? widget.latestAudit;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ErrorBanner(message: _error),
        generateSection(
          title: strings.privacyProbeSectionTitle,
          actions: [
            IconButtonData(
              glyph: AppGlyphs.sync,
              tooltip: strings.privacyProbeRunNowButton,
              isLoading: _probing,
              onPressed: _probing ? null : () => unawaited(_runProbeNow()),
            ),
          ],
          items: [
            if (report == null)
              DecorationListItem(
                key: const ValueKey('my_plan_probe_empty'),
                leading: const GlyphIcon(AppGlyphs.info),
                title: Text(strings.privacyProbeNeverRun),
              )
            else ...[
              DecorationListItem(
                key: const ValueKey('my_plan_probe_overall'),
                leading: GlyphIcon(
                  report.status == PrivacyProbeStatus.pass
                      ? AppGlyphs.checkCircle
                      : AppGlyphs.warning,
                  color: _statusColor(context, report.status.wireName),
                ),
                title: Text(
                  strings.privacyStatusLabel(report.status.wireName),
                  style: TextStyle(
                    color: _statusColor(context, report.status.wireName),
                  ),
                ),
                subtitle: Text(_overallSummary(strings, report)),
                trailing: Text(
                  _formatTimestamp(report.checkedAt),
                  style: AppTextStyle.footnote
                      .of(context)
                      .toTabular
                      .copyWith(color: cs.onSurfaceVariant),
                ),
              ),
              DecorationListItem(
                key: const ValueKey('my_plan_probe_domestic_stun'),
                title: Text(strings.privacyProbeDomesticStunTitle),
                subtitle: Text(
                  report.domesticStun.summary,
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                trailing: Text(
                  strings.privacyStatusLabel(
                    report.domesticStun.status.wireName,
                  ),
                  style: TextStyle(
                    color: _statusColor(
                      context,
                      report.domesticStun.status.wireName,
                    ),
                  ),
                ),
              ),
              DecorationListItem(
                key: const ValueKey('my_plan_probe_overseas_stun'),
                title: Text(strings.privacyProbeOverseasStunTitle),
                subtitle: Text(
                  report.overseasStun.summary,
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                trailing: Text(
                  strings.privacyStatusLabel(
                    report.overseasStun.status.wireName,
                  ),
                  style: TextStyle(
                    color: _statusColor(
                      context,
                      report.overseasStun.status.wireName,
                    ),
                  ),
                ),
              ),
              DecorationListItem(
                key: const ValueKey('my_plan_probe_overseas_ipv6_stun'),
                title: Text(strings.privacyProbeOverseasIpv6StunTitle),
                subtitle: Text(
                  report.overseasIpv6Stun?.summary ??
                      (strings.isZh
                          ? '尚未执行 IPv6 STUN 检测'
                          : 'IPv6 STUN not probed yet'),
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                trailing: Text(
                  strings.privacyStatusLabel(
                    report.overseasIpv6Stun?.status.wireName ?? 'none',
                  ),
                  style: TextStyle(
                    color: _statusColor(
                      context,
                      report.overseasIpv6Stun?.status.wireName ?? 'none',
                    ),
                  ),
                ),
              ),
              DecorationListItem(
                key: const ValueKey('my_plan_probe_dns_check'),
                title: Text(strings.privacyProbeDnsTitle),
                subtitle: Text(
                  _dnsSubtitleText(report.dnsLeakCheck),
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                trailing: Text(
                  strings.privacyStatusLabel(
                    report.dnsLeakCheck.status.wireName,
                  ),
                  style: TextStyle(
                    color: _statusColor(
                      context,
                      report.dnsLeakCheck.status.wireName,
                    ),
                  ),
                ),
              ),
            ],
            if (effectiveAudit != null && effectiveAudit.hasReport)
              DecorationListItem(
                key: const ValueKey('my_plan_probe_server_audit'),
                title: Text(strings.privacyProbeServerAuditTitle),
                subtitle: Text(
                  '${effectiveAudit.checks.length} items / node ${effectiveAudit.nodeCount}',
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                trailing: Text(
                  strings.privacyStatusLabel(effectiveAudit.overallStatus),
                  style: TextStyle(
                    color: _statusColor(context, effectiveAudit.overallStatus),
                  ),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: TonalButton(
            key: const ValueKey('my_plan_privacy_probe_btn'),
            size: TonalButtonSize.bar,
            glyph: AppGlyphs.sync,
            label: _probing
                ? strings.privacyProbeRunningLabel
                : strings.privacyProbeRunNowButton,
            onPressed: _probing ? null : () => unawaited(_runProbeNow()),
          ),
        ),
        generateSection(
          title: strings.advancedPrivacySectionTitle,
          footer: strings.privacyPolicyFooter,
          last: true,
          items: [
            ListItem<String>.options(
              key: const ValueKey('my_plan_adv_stun_policy'),
              title: Text(strings.stunPolicyTitle),
              options: myPlanStunPolicies,
              value: routing.stunPolicy,
              textBuilder: strings.stunPolicyLabel,
              onChanged: (policy) => unawaited(
                _updateRouting(routing.copyWith(stunPolicy: policy)),
              ),
            ),
            ListItem<String>.options(
              key: const ValueKey('my_plan_adv_cn_geoip_mode'),
              title: Text(strings.cnGeoipModeTitle),
              options: myPlanCnGeoipModes,
              value: routing.cnGeoipMode,
              textBuilder: strings.cnGeoipModeLabel,
              onChanged: (mode) => unawaited(
                _updateRouting(routing.copyWith(cnGeoipMode: mode)),
              ),
            ),
            ListItem.toggle(
              key: const ValueKey('my_plan_adv_client_ipv6_toggle'),
              title: Text(strings.clientIpv6EnabledTitle),
              value: ref.watch(patchClashConfigProvider.select((c) => c.ipv6)),
              onChanged: (enabled) {
                ref
                    .read(patchClashConfigProvider.notifier)
                    .update((state) => state.copyWith(ipv6: enabled));
                unawaited(
                  _updateRouting(routing.copyWith(clientIpv6Enabled: enabled)),
                );
              },
            ),
            ListItem<int>.options(
              key: const ValueKey('my_plan_adv_privacy_interval'),
              title: Text(strings.privacyCheckIntervalTitle),
              options: myPlanPrivacyCheckIntervals,
              value: routing.privacyCheckIntervalHours,
              textBuilder: strings.privacyCheckIntervalLabel,
              onChanged: (hours) => unawaited(
                _updateRouting(
                  routing.copyWith(privacyCheckIntervalHours: hours),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class MyPlanTrafficProtectionBadge extends StatelessWidget {
  final String label;

  const MyPlanTrafficProtectionBadge({super.key, required this.label});

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: cs.error.withValues(alpha: 0.14),
        shape: AppShape.sm,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.caption2
              .of(context, emphasized: true)
              .copyWith(color: cs.error),
        ),
      ),
    );
  }
}

class MyPlanNodeTelemetryText extends StatelessWidget {
  final MyPlanNodeSummary node;
  final TextStyle? style;
  final bool isZh;

  const MyPlanNodeTelemetryText({
    super.key,
    required this.node,
    this.style,
    required this.isZh,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final baseStyle = (style ?? AppTextStyle.caption1.of(context)).toTabular;
    final baseColor = style?.color ?? cs.onSurfaceVariant;
    final tier = MyPlanTrafficThreshold.tierOfNode(node);
    final trafficColor = MyPlanTrafficThreshold.colorForTier(tier, cs);
    final pingPart = node.formatPingPart(isZh: isZh);
    final trafficPart = node.formatTrafficPart(isZh: isZh);
    final protection = node.protectionStatusLabel(isZh: isZh);

    final richText = Text.rich(
      TextSpan(
        style: baseStyle.copyWith(color: baseColor),
        children: [
          TextSpan(text: '$pingPart / '),
          TextSpan(
            text: trafficPart,
            style: baseStyle.copyWith(
              color: trafficColor,
              fontWeight: tier == MyPlanTrafficTier.normal
                  ? baseStyle.fontWeight
                  : FontWeight.w600,
            ),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );

    if (protection == null) {
      return richText;
    }

    return Wrap(
      spacing: 6,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        richText,
        MyPlanTrafficProtectionBadge(label: protection),
      ],
    );
  }
}
