import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/preview.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'cf_optimizer.dart';
import 'cf_selection.dart';
import 'deployment_trial.dart';
import 'deployment_trial_widget.dart';
import 'device_trust.dart';
import 'forms.dart';
import 'l10n.dart';
import 'models.dart';
import 'plan_sections.dart';
import 'port_state.dart';
import 'ports.dart';
import 'privacy_probe.dart';
import 'profile_api.dart';
import 'profile_integrity.dart';
import 'profile_models.dart';
import 'profile_workbench.dart';
import 'routing_cloud_rules_section.dart';
import 'routing_sheets.dart';
import 'routing_strings.dart';
import 'routing_sync.dart';
import 'routing_tree_models.dart';
import 'routing_tree_view.dart';
import 'state.dart';
import 'subscription_sync.dart';
import 'subscription_status.dart';
import 'traffic_breakdown_sheet.dart';

class MyPlanView extends ConsumerStatefulWidget {
  final bool? isDesktopOverride;
  final bool? isAndroidOverride;

  const MyPlanView({super.key, this.isDesktopOverride, this.isAndroidOverride});

  @override
  ConsumerState<MyPlanView> createState() => _MyPlanViewState();
}

class _MyPlanViewState extends ConsumerState<MyPlanView>
    with WidgetsBindingObserver {
  static const _lastServerPrefKey = 'my_plan_last_server_v1';
  static const _lastUsernamePrefKey = 'my_plan_last_username_v1';

  bool get _isAndroid => widget.isAndroidOverride ?? system.isAndroid;

  bool get _isDesktop =>
      widget.isDesktopOverride ?? (!_isAndroid && system.isDesktop);
  final _serverController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _totpCodeController = TextEditingController();
  MyPlanMfaChallenge? _pendingMfaChallenge;
  MyPlanTab _activeTab = MyPlanTab.routing;
  String? _errorMessage;
  String? _syncError;
  var _routingSync = MyPlanRoutingSync();
  var _serverInvalid = false;
  var _codeInvalid = false;
  var _isSigningIn = false;
  var _isAddingProfile = false;
  var _isSyncing = false;
  var _trustDevice = false;
  var _trustDeviceTouched = false;
  var _applyingLoginResult = false;
  var _externalNodesMutated = false;
  var _loginAttempt = 0;
  String? _hydratedProfilesSessionKey;
  Timer? _backgroundProbeTimer;
  String? _backgroundProbeSignature;
  var _backgroundProbeRunning = false;
  CancelToken? _loginCancelToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restoreRememberedCredentials());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      ref.read(myPlanProfileIntegrityTickProvider.notifier).bump();
    }
    if (state == AppLifecycleState.detached && !_trustDevice && mounted) {
      final container = ProviderScope.containerOf(context, listen: false);
      unawaited(wipeUntrustedMyPlanProfilesWithContainer(container));
    }
  }

  Future<void> _restoreRememberedCredentials() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final login = ref.read(myPlanSessionProvider.notifier);
    final trustState = await login.loadTrust();
    if (!mounted) return;
    if (trustState.wipePending && !trustState.trustedDevice) {
      await wipeUntrustedMyPlanProfilesWithContainer(container);
      if (!mounted) return;
    }
    if (!_trustDeviceTouched && _trustDevice != trustState.trustedDevice) {
      setState(() => _trustDevice = trustState.trustedDevice);
    }
    var savedServer = '';
    var savedUsername = '';
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      savedServer = prefs.getString(_lastServerPrefKey)?.trim() ?? '';
      savedUsername = prefs.getString(_lastUsernamePrefKey)?.trim() ?? '';
    } catch (_) {}
    if (savedServer.isEmpty && trustState.savedSession != null) {
      savedServer = trustState.savedSession!.server.toString();
    }
    if (savedUsername.isEmpty && trustState.savedSession != null) {
      savedUsername = trustState.savedSession!.username;
    }
    if (_serverController.text.isEmpty && savedServer.isNotEmpty) {
      _serverController.text = savedServer;
    }
    if (_usernameController.text.isEmpty && savedUsername.isNotEmpty) {
      _usernameController.text = savedUsername;
    }
    if (!_isSigningIn &&
        _pendingMfaChallenge == null &&
        ref.read(myPlanSessionProvider) == null) {
      _applyingLoginResult = true;
      try {
        login.restoreTrustedSession(trustState);
      } finally {
        _applyingLoginResult = false;
      }
    }
  }

  Future<void> _persistRememberedCredentials(
    Uri server,
    String username,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastServerPrefKey, server.toString());
      if (username.trim().isNotEmpty) {
        await prefs.setString(_lastUsernamePrefKey, username.trim());
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _backgroundProbeTimer?.cancel();
    _backgroundProbeTimer = null;
    _loginAttempt++;
    _loginCancelToken?.cancel();
    _passwordController.clear();
    _totpCodeController.clear();
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _totpCodeController.dispose();
    super.dispose();
  }

  String _formatLoginFailureMessage(MyPlanL10n myPlanL10n, Object error) {
    final detail = describeMyPlanErrorDetail(error);
    return detail == null
        ? myPlanL10n.loginFailed
        : '${myPlanL10n.loginFailed} ($detail)';
  }

  String _mapAuthExceptionMessage(
    BuildContext context,
    MyPlanAuthException error,
  ) {
    final authStrings = MyPlanAuthStrings.of(context);
    return switch (error.kind) {
      MyPlanAuthFailureKind.invalidCredentials =>
        context.myPlanL10n.loginFailed,
      MyPlanAuthFailureKind.invalidTotpCode =>
        error.errorCode == 'unauthorized'
            ? authStrings.mfaChallengeExpired
            : authStrings.invalidTotpCode,
      MyPlanAuthFailureKind.rateLimited => authStrings.rateLimited,
      MyPlanAuthFailureKind.networkOrServer => authStrings.networkOrServerError,
    };
  }

  void _applyAuthenticatedSession(int attempt, MyPlanSession session) {
    if (!mounted ||
        attempt != _loginAttempt ||
        ref.read(myPlanSessionProvider) != null) {
      return;
    }
    _totpCodeController.clear();
    _pendingMfaChallenge = null;
    _codeInvalid = false;
    unawaited(_persistRememberedCredentials(session.server, session.username));
    if (_trustDevice) {
      unawaited(MyPlanDeviceTrustStore.instance.saveTrustedSession(session));
    } else {
      unawaited(MyPlanDeviceTrustStore.instance.markUntrustedSession());
    }
    _applyingLoginResult = true;
    try {
      ref.read(myPlanSessionProvider.notifier).signIn(session);
    } finally {
      _applyingLoginResult = false;
    }
  }

  Future<void> _signIn() async {
    if (_isSigningIn) return;
    final myPlanL10n = context.myPlanL10n;
    late final Uri server;
    try {
      server = parseMyPlanServer(_serverController.text);
    } on FormatException {
      setState(() {
        _errorMessage = myPlanL10n.invalidServerAddress;
        _serverInvalid = true;
      });
      _passwordController.clear();
      return;
    }
    ref.read(myPlanSessionProvider.notifier).cancelRestore();
    setState(() {
      _isSigningIn = true;
      _errorMessage = null;
      _syncError = null;
      _serverInvalid = false;
      _codeInvalid = false;
    });
    final attempt = ++_loginAttempt;
    final cancelToken = CancelToken();
    _loginCancelToken = cancelToken;
    final password = _passwordController.text;
    _passwordController.clear();
    try {
      final session = await ref
          .read(myPlanRepositoryProvider)
          .login(
            server: server,
            username: _usernameController.text.trim(),
            password: password,
            cancelToken: cancelToken,
          );
      _applyAuthenticatedSession(attempt, session);
    } on MyPlanMfaRequiredException catch (error) {
      if (!mounted ||
          attempt != _loginAttempt ||
          ref.read(myPlanSessionProvider) != null) {
        return;
      }
      _totpCodeController.clear();
      setState(() {
        _pendingMfaChallenge = error.challenge;
        _errorMessage = null;
        _codeInvalid = false;
      });
    } on MyPlanAuthException catch (error) {
      if (!mounted || attempt != _loginAttempt) return;
      commonPrint.log(
        'my_plan sign-in failed (${server.host}): '
        '${describeMyPlanErrorDetail(error) ?? compactError(error)}',
        logLevel: LogLevel.warning,
      );
      setState(() => _errorMessage = _mapAuthExceptionMessage(context, error));
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel ||
          !mounted ||
          attempt != _loginAttempt) {
        return;
      }
      commonPrint.log(
        'my_plan sign-in failed (${server.host}): '
        '${describeMyPlanErrorDetail(error) ?? compactError(error)}',
        logLevel: LogLevel.warning,
      );
      final message = error.response == null
          ? _formatLoginFailureMessage(myPlanL10n, error)
          : switch (classifyMyPlanAuthException(error)) {
              final authError
                  when authError.kind == MyPlanAuthFailureKind.rateLimited =>
                MyPlanAuthStrings.of(context).rateLimited,
              _ => _formatLoginFailureMessage(myPlanL10n, error),
            };
      setState(() => _errorMessage = message);
    } on FormatException catch (error) {
      if (!mounted || attempt != _loginAttempt) return;
      commonPrint.log(
        'my_plan sign-in parse failed (${server.host}): '
        '${describeMyPlanErrorDetail(error) ?? compactError(error)}',
        logLevel: LogLevel.warning,
      );
      setState(
        () => _errorMessage = _formatLoginFailureMessage(myPlanL10n, error),
      );
    } finally {
      final isActiveAttempt = identical(_loginCancelToken, cancelToken);
      if (isActiveAttempt) {
        _loginCancelToken = null;
      }
      if (mounted) {
        _passwordController.clear();
        if (isActiveAttempt) {
          setState(() => _isSigningIn = false);
        }
      }
    }
  }

  Future<void> _verifyTwoFactor() async {
    if (_isSigningIn) return;
    final challenge = _pendingMfaChallenge;
    if (challenge == null) return;
    final authStrings = MyPlanAuthStrings.of(context);
    final code = _totpCodeController.text.trim();
    if (code.isEmpty) {
      setState(() {
        _errorMessage = authStrings.mfaCodeRequired;
        _codeInvalid = true;
      });
      return;
    }
    setState(() {
      _isSigningIn = true;
      _errorMessage = null;
      _syncError = null;
      _codeInvalid = false;
    });
    final attempt = ++_loginAttempt;
    final cancelToken = CancelToken();
    _loginCancelToken = cancelToken;
    _totpCodeController.clear();
    try {
      final session = await ref
          .read(myPlanRepositoryProvider)
          .verifyTwoFactorLogin(
            server: challenge.server,
            challengeToken: challenge.challengeToken,
            code: code,
            cancelToken: cancelToken,
          );
      _applyAuthenticatedSession(attempt, session);
    } on MyPlanAuthException catch (error) {
      if (!mounted || attempt != _loginAttempt) return;
      setState(() {
        _errorMessage = _mapAuthExceptionMessage(context, error);
        _codeInvalid = error.kind == MyPlanAuthFailureKind.invalidTotpCode;
      });
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel ||
          !mounted ||
          attempt != _loginAttempt) {
        return;
      }
      final mapped = classifyMyPlanAuthException(error, isTwoFactor: true);
      setState(() {
        _errorMessage = _mapAuthExceptionMessage(context, mapped);
        _codeInvalid = mapped.kind == MyPlanAuthFailureKind.invalidTotpCode;
      });
    } on FormatException {
      if (!mounted || attempt != _loginAttempt) return;
      setState(() {
        _errorMessage = authStrings.networkOrServerError;
      });
    } finally {
      final isActiveAttempt = identical(_loginCancelToken, cancelToken);
      if (isActiveAttempt) {
        _loginCancelToken = null;
      }
      if (mounted) {
        _totpCodeController.clear();
        if (isActiveAttempt) {
          setState(() => _isSigningIn = false);
        }
      }
    }
  }

  void _cancelTwoFactorChallenge() {
    _loginAttempt++;
    _loginCancelToken?.cancel();
    _loginCancelToken = null;
    _totpCodeController.clear();
    setState(() {
      _pendingMfaChallenge = null;
      _errorMessage = null;
      _syncError = null;
      _codeInvalid = false;
      _isSigningIn = false;
    });
  }

  void _clearBackgroundProbeSchedule() {
    _backgroundProbeTimer?.cancel();
    _backgroundProbeTimer = null;
    _backgroundProbeSignature = null;
  }

  Future<void> _exitPreviousTrial(ProviderContainer container) async {
    try {
      final active = await container.read(activeTrialProvider.future);
      final session = container.read(myPlanSessionProvider);
      if (active == null ||
          (session != null && active.accountKey == myPlanAccountKey(session))) {
        return;
      }
      await container.read(activeTrialProvider.notifier).exit();
    } catch (_) {
      // Preserve the trial and its exit action when restoration fails.
      commonPrint.log('Trial restoration failed', logLevel: LogLevel.warning);
    }
  }

  Future<void> _cleanupSessionOnSignOut(
    ProviderContainer container, {
    required bool wipeUntrusted,
  }) async {
    await MyPlanDeviceTrustStore.instance.clearSavedSession();
    if (wipeUntrusted) {
      await wipeUntrustedMyPlanProfilesWithContainer(container, force: true);
    } else {
      await _exitPreviousTrial(container);
    }
  }

  void _signOut() {
    final hadSession = ref.read(myPlanSessionProvider) != null;
    final shouldWipeUntrusted = !_trustDevice && hadSession;
    final container = ProviderScope.containerOf(context, listen: false);
    _clearBackgroundProbeSchedule();
    _loginAttempt++;
    _loginCancelToken?.cancel();
    _loginCancelToken = null;
    _passwordController.clear();
    _totpCodeController.clear();
    ref.read(myPlanLocalWorkspaceModeProvider.notifier).clear();
    ref.read(myPlanSessionProvider.notifier).signOut();
    unawaited(
      _cleanupSessionOnSignOut(container, wipeUntrusted: shouldWipeUntrusted),
    );
    setState(() {
      _pendingMfaChallenge = null;
      _activeTab = MyPlanTab.routing;
      _hydratedProfilesSessionKey = null;
      _errorMessage = null;
      _syncError = null;
      _serverInvalid = false;
      _codeInvalid = false;
      _isSigningIn = false;
    });
  }

  void _invalidateRemoteState(MyPlanSession session) {
    ref.invalidate(myPlanDashboardProvider(session));
    ref.invalidate(myPlanPreferencesProvider(session));
    ref.invalidate(myPlanClientChainProvider(session));
    ref.invalidate(myPlanConnectionMethodsProvider(session));
    ref.invalidate(myPlanSmartRoutingProvider(session));
    ref.invalidate(myPlanRoutingTreeProvider(session));
    ref.invalidate(myPlanExternalNodesProvider(session));
    ref.invalidate(myPlanRoutingProfilesProvider(session));
    ref.invalidate(myPlanPrivacyAuditProvider(session));
  }

  Future<String?> _resolveRemoteUpdatedAt(
    MyPlanSession? session, {
    String? fallback,
  }) async {
    final cleanFallback = fallback?.trim();
    if (cleanFallback != null && cleanFallback.isNotEmpty) {
      return cleanFallback;
    }
    if (session == null) {
      return null;
    }
    final cached = ref
        .read(myPlanRoutingTreeProvider(session))
        .value
        ?.updatedAt
        ?.trim();
    if (cached != null && cached.isNotEmpty) {
      return cached;
    }
    try {
      final tree = await ref.read(myPlanRoutingTreeProvider(session).future);
      final updated = tree.updatedAt?.trim();
      return (updated == null || updated.isEmpty) ? null : updated;
    } catch (_) {
      return null;
    }
  }

  Future<void> _recordProfileBaseline(
    Profile profile,
    String? remoteUpdatedAt,
  ) async {
    final session = ref.read(myPlanSessionProvider);
    final latest = ref.read(profilesProvider).getProfile(profile.id);
    if (session == null || latest == null || latest.url != profile.url) return;
    final store = ref.read(myPlanProfileIntegrityStoreProvider);
    unawaited(
      MyPlanDeviceTrustStore.instance.recordManagedProfileId(latest.id),
    );
    final readBytes = ref.read(myPlanProfileBytesReaderProvider);
    final yamlSha256 = await computeProfileYamlSha256(
      latest,
      readBytes: readBytes,
    );
    final metaDigest = computeProfileMetaDigest(latest);
    final previous = await store.load(profile.id);
    if (!_activeSession(session) ||
        ref.read(profilesProvider).getProfile(profile.id) != latest) {
      return;
    }
    final account = myPlanAccountKey(session);
    if (previous != null &&
        previous.downloadedVersion.isNotEmpty &&
        (previous.accountKey != account ||
            previous.yamlSha256 != yamlSha256 ||
            previous.metaDigest != metaDigest)) {
      return;
    }
    final baseline = MyPlanProfileBaseline(
      accountKey: account,
      downloadedVersion: previous?.downloadedVersion ?? '',
      appliedVersion: previous?.accountKey == account
          ? previous!.appliedVersion
          : '',
      profileId: latest.id,
      url: latest.url,
      label: latest.label,
      yamlSha256: yamlSha256,
      metaDigest: metaDigest,
      remoteTreeUpdatedAt: remoteUpdatedAt?.trim() ?? '',
      syncedAtIso: DateTime.now().toUtc().toIso8601String(),
    );
    await store.save(baseline);
    if (_activeSession(session)) {
      if (_routingSync.result == MyPlanRoutingResult.modified ||
          _routingSync.result == MyPlanRoutingResult.localFailed ||
          _routingSync.result == MyPlanRoutingResult.importNeeded) {
        _routingSync.result = MyPlanRoutingResult.updated;
      }
      ref.read(myPlanProfileIntegrityTickProvider.notifier).bump();
    }
  }

  bool _activeSession(MyPlanSession session) =>
      mounted && ref.read(myPlanSessionProvider) == session;

  Future<void> _syncAll(MyPlanSession session, Uri? subscriptionUrl) async {
    if (_isSyncing || _isAddingProfile) return;
    ref.invalidate(deploymentTrialsProvider(session));
    if (ref.read(activeTrialProvider).value != null) return;
    if (_routingSync.result == MyPlanRoutingResult.modified ||
        _routingSync.result == MyPlanRoutingResult.unknown ||
        _routingSync.result == MyPlanRoutingResult.localFailed) {
      await _saveRoutingTree(session, null);
      return;
    }
    setState(() {
      _isSyncing = true;
      _syncError = null;
    });
    final previousUpdatedAt = ref
        .read(myPlanRoutingTreeProvider(session))
        .value
        ?.updatedAt;
    _invalidateRemoteState(session);
    try {
      String? freshUpdatedAt;
      try {
        final tree = await ref.read(myPlanRoutingTreeProvider(session).future);
        freshUpdatedAt = tree.updatedAt;
      } catch (_) {
        freshUpdatedAt = previousUpdatedAt;
      }
      if (!_activeSession(session)) return;
      final matched = _findMatchedProfileFrom(
        ref.read(profilesProvider),
        subscriptionUrl,
      );
      if (matched != null) {
        unawaited(
          MyPlanDeviceTrustStore.instance.recordManagedProfileId(matched.id),
        );
        await _syncMatchedProfile(
          session,
          matched,
          remoteUpdatedAt: freshUpdatedAt ?? previousUpdatedAt,
        );
      }
    } catch (_) {
      if (_activeSession(session)) {
        setState(() => _syncError = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (_activeSession(session)) {
        setState(() => _isSyncing = false);
      }
    }
  }

  Future<MyPlanRoutingResult> _syncMatchedProfile(
    MyPlanSession session,
    Profile? matchedProfile, {
    String? remoteUpdatedAt,
  }) async {
    if (matchedProfile == null) return MyPlanRoutingResult.importNeeded;
    if (!_activeSession(session)) return MyPlanRoutingResult.localFailed;
    final report = await ref.refresh(
      myPlanProfileIntegrityProvider((
        profile: matchedProfile,
        remoteUpdatedAt: remoteUpdatedAt,
        isZh: myPlanRoutingStrings(context).isZh,
      )).future,
    );
    if (!_activeSession(session) ||
        ref.read(profilesProvider).getProfile(matchedProfile.id) !=
            matchedProfile) {
      return MyPlanRoutingResult.localFailed;
    }
    if (report.isModified) return MyPlanRoutingResult.modified;
    var target = matchedProfile;
    unawaited(
      MyPlanDeviceTrustStore.instance.recordManagedProfileId(target.id),
    );
    if (isLegacyDefaultMyPlanProfileLabel(target.label)) {
      target = target.copyWith(label: myPlanDefaultProfileLabel);
      ref
          .read(profilesProvider.notifier)
          .updateProfile(
            target.id,
            (state) => state.copyWith(label: myPlanDefaultProfileLabel),
          );
    }
    await ref
        .read(profilesActionProvider.notifier)
        .updateProfile(target, showLoading: true);
    if (!_activeSession(session)) return MyPlanRoutingResult.localFailed;
    var latest = ref.read(profilesProvider).getProfile(target.id);
    if (latest == null || latest.url != target.url) {
      return MyPlanRoutingResult.importNeeded;
    }
    if (isLegacyDefaultMyPlanProfileLabel(latest.label)) {
      ref
          .read(profilesProvider.notifier)
          .updateProfile(
            latest.id,
            (state) => state.copyWith(label: myPlanDefaultProfileLabel),
          );
      latest =
          ref.read(profilesProvider).getProfile(target.id) ??
          latest.copyWith(label: myPlanDefaultProfileLabel);
    }
    final resolvedRemote = await _resolveRemoteUpdatedAt(
      ref.read(myPlanSessionProvider),
      fallback: remoteUpdatedAt,
    );
    if (!_activeSession(session)) return MyPlanRoutingResult.localFailed;
    await _recordProfileBaseline(latest, resolvedRemote);
    return MyPlanRoutingResult.updated;
  }

  Future<void> _restoreHorizonProfile(
    Profile matched,
    MyPlanSession session,
    String? remoteUpdatedAt,
  ) async {
    if (_isSyncing || _isAddingProfile) return;
    unawaited(
      MyPlanDeviceTrustStore.instance.recordManagedProfileId(matched.id),
    );
    setState(() {
      _isSyncing = true;
      _syncError = null;
    });
    try {
      final resetProfile = matched.copyWith(
        label: myPlanDefaultProfileLabel,
        exitTargets: const {},
        scriptId: null,
        overrides: const ProfileOverrides(),
      );
      await ref
          .read(profilesActionProvider.notifier)
          .updateProfile(resetProfile, showLoading: true, restore: true);
      if (!_activeSession(session)) return;
      ref
          .read(profilesProvider.notifier)
          .updateProfile(
            matched.id,
            (state) => state.copyWith(
              label: myPlanDefaultProfileLabel,
              exitTargets: const {},
              scriptId: null,
              overrides: const ProfileOverrides(),
            ),
          );
      final resolvedRemote = await _resolveRemoteUpdatedAt(
        session,
        fallback: remoteUpdatedAt,
      );
      if (!_activeSession(session)) return;
      final latest =
          ref.read(profilesProvider).getProfile(matched.id) ?? resetProfile;
      await _recordProfileBaseline(latest, resolvedRemote);
    } catch (_) {
      if (_activeSession(session)) {
        setState(() => _syncError = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (_activeSession(session)) {
        setState(() => _isSyncing = false);
      }
    }
  }

  Future<void> _changeWorkspaceMode(
    MyPlanSession session,
    String mode,
    Profile? matchedProfile,
  ) async {
    if (_isSyncing) return;
    ref.read(myPlanLocalWorkspaceModeProvider.notifier).setMode(mode);
    if (mode != 'advanced') {
      _clearBackgroundProbeSchedule();
    }
    setState(() {
      if (mode != 'advanced' &&
          (_activeTab == MyPlanTab.rules || _activeTab == MyPlanTab.privacy)) {
        _activeTab = MyPlanTab.routing;
      }
      _isSyncing = true;
      _syncError = null;
    });
    try {
      await ref.read(myPlanRepositoryProvider).saveWorkspaceMode(session, mode);
      ref.invalidate(myPlanPreferencesProvider(session));
      await _syncMatchedProfile(session, matchedProfile);
    } on DioException catch (error) {
      // 网络或面板暂不可达时保留本地工作台切换，仅对明确服务端错误提示同步失败
      if (error.response != null && _activeSession(session)) {
        setState(() => _syncError = context.myPlanL10n.syncChangesFailed);
      }
    } catch (_) {
      if (_activeSession(session)) {
        setState(() => _syncError = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (_activeSession(session)) setState(() => _isSyncing = false);
    }
  }

  Future<void> _handleWorkspaceModeSettingTap({
    required MyPlanSession session,
    required bool isAdvancedMode,
    required Profile? matchedProfile,
  }) async {
    if (!isAdvancedMode) {
      final confirmed = await dialogs.showCommonDialog<bool>(
        context: context,
        child: Builder(
          builder: (dialogContext) => AlertDialog(
            title: '开启进阶模式',
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('确认开启'),
              ),
            ],
            child: Text(
              _isAndroid
                  ? '开启后将显示多 Profile 工作台、应用直连/全局分流与链式多跳详情。'
                  : '开启后将显示多 Profile 工作台、桌面进程规则与链式多跳详情。',
            ),
          ),
        ),
      );
      if (confirmed == true && mounted) {
        await _changeWorkspaceMode(session, 'advanced', matchedProfile);
      }
      return;
    }

    final confirmed = await dialogs.showCommonDialog<bool>(
      context: context,
      child: Builder(
        builder: (dialogContext) => AlertDialog(
          title: '关闭进阶模式',
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('确认'),
            ),
          ],
          child: const Text('关闭后将隐藏高级工作台，已保存的分流配置仍会保留。'),
        ),
      ),
    );
    if (confirmed == true && mounted) {
      await _changeWorkspaceMode(session, 'basic', matchedProfile);
    }
  }

  Future<void> _toggleStrictDns(
    MyPlanSession session,
    bool enableStrict,
    Profile? matchedProfile,
  ) async {
    if (_isSyncing) return;
    setState(() {
      _isSyncing = true;
      _syncError = null;
    });
    final repo = ref.read(myPlanRepositoryProvider);
    try {
      await repo.saveLocalRouterDnsMode(
        session,
        enableStrict ? 'strict' : 'default',
      );
      ref.invalidate(myPlanPreferencesProvider(session));
      await _syncMatchedProfile(session, matchedProfile);
    } catch (_) {
      if (mounted) {
        setState(() => _syncError = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (mounted) setState(() => _isSyncing = false);
    }
  }

  Future<void> _saveConnectionPlan(
    MyPlanSession session,
    String nodeId,
    String id,
    Profile? matchedProfile,
  ) async {
    if (_isSyncing || _isAddingProfile) return;
    final sync = _routingSync;
    setState(() {
      _isSyncing = true;
      _syncError = null;
    });
    try {
      await ref
          .read(myPlanRepositoryProvider)
          .saveConnectionPlan(session, nodeId, id);
      if (!mounted || sync != _routingSync) return;
      ref.invalidate(myPlanConnectionMethodsProvider(session));
      ref.invalidate(myPlanRoutingTreeProvider(session));
      await _syncMatchedProfile(session, matchedProfile);
    } on DioException {
      if (mounted && sync == _routingSync) {
        setState(() => _syncError = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (mounted && sync == _routingSync) {
        setState(() => _isSyncing = false);
      }
    }
  }

  Future<void> _openClientChainSheet(
    MyPlanSession session,
    MyPlanClientChain? chain,
    List<MyPlanNodePlans> nodePlans,
    bool isAdvancedMode,
    Profile? matchedProfile,
  ) async {
    final saved = await showFormSheet<bool>(
      context: context,
      builder: (_) => MyPlanClientChainFormSheet(
        session: session,
        initialChain: chain ?? const MyPlanClientChain(enabled: false),
        nodePlans: nodePlans,
        isAdvancedMode: isAdvancedMode,
      ),
    );
    if (saved == true && mounted) {
      ref.invalidate(myPlanClientChainProvider(session));
      await _syncMatchedProfile(session, matchedProfile);
    }
  }

  Future<void> _openServerRouterSheet(
    MyPlanSession session,
    List<MyPlanNodeSummary> edgeNodes,
    Profile? matchedProfile,
  ) async {
    final saved = await showFormSheet<bool>(
      context: context,
      builder: (_) =>
          MyPlanServerRouterFormSheet(session: session, edgeNodes: edgeNodes),
    );
    if (saved == true && mounted) {
      await _syncMatchedProfile(session, matchedProfile);
    }
  }

  Future<void> _openGlobalSmartRoutingSheet(
    MyPlanSession session,
    MyPlanSmartRouting? initialRouting,
    List<MyPlanNodeSummary> nodes,
    Profile? matchedProfile,
  ) async {
    final saved = await showFormSheet<bool>(
      context: context,
      builder: (_) => MyPlanGlobalSmartRoutingSheet(
        session: session,
        initialRouting: initialRouting,
        nodes: nodes,
      ),
    );
    if (saved == true && mounted) {
      ref.invalidate(myPlanSmartRoutingProvider(session));
      await _syncMatchedProfile(session, matchedProfile);
    }
  }

  Future<bool> _saveSmartRoutingInline(
    MyPlanSession session,
    MyPlanSmartRouting nextRouting,
    Profile? matchedProfile,
  ) async {
    try {
      await ref
          .read(myPlanRepositoryProvider)
          .saveSmartRouting(session, nextRouting);
      if (!mounted) {
        return false;
      }
      ref.invalidate(myPlanSmartRoutingProvider(session));
      ref.invalidate(myPlanPrivacyAuditProvider(session));
      await _syncMatchedProfile(session, matchedProfile);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _saveRoutingTree(
    MyPlanSession session,
    MyPlanRoutingTree? nextTree,
  ) async {
    if (_isSyncing || _isAddingProfile) return false;
    final sync = _routingSync;
    final repo = ref.read(myPlanRepositoryProvider);
    final provider = myPlanRoutingTreeProvider(session);
    bool active() => mounted && sync == _routingSync;
    Future<MyPlanRoutingTree> read() => repo.routingTree(session);
    void accept(MyPlanRoutingTree tree) {
      if (active()) ref.read(provider.notifier).accept(tree);
    }

    Future<MyPlanRoutingResult> updateLocal() async {
      if (!active()) return MyPlanRoutingResult.localFailed;
      final tree = ref.read(provider).requireValue;
      final url = ref
          .read(myPlanDashboardProvider(session))
          .value
          ?.mihomoSubscriptionUrl;
      return _syncMatchedProfile(
        session,
        _findMatchedProfileFrom(ref.read(profilesProvider), url),
        remoteUpdatedAt: tree.updatedAt,
      );
    }

    setState(() {
      _isSyncing = true;
      _syncError = null;
    });
    try {
      if (nextTree == null) {
        await sync.retry(read: read, accept: accept, updateLocal: updateLocal);
      } else {
        await sync.save(
          nextTree,
          write: () => repo.saveRoutingTree(session, nextTree),
          read: read,
          accept: accept,
          updateLocal: updateLocal,
        );
      }
      return sync.result != MyPlanRoutingResult.rejected;
    } finally {
      if (active()) setState(() => _isSyncing = false);
    }
  }

  void _toggleSshProcessDirect(bool enabled) {
    ref
        .read(myPlanPortSettingsProvider.notifier)
        .update(
          (state) => state.copyWith(
            localRouting: state.localRouting.copyWith(
              sshProcessDirect: enabled,
            ),
          ),
        );
  }

  void _toggleExclusivePort(MyPlanPortKind kind, bool enabled) {
    final localizations = context.appLocalizations;
    final myPlanL10n = context.myPlanL10n;
    final current = ref.read(myPlanPortSettingsProvider);
    if (enabled) {
      final issues = validateMyPlanPorts(
        inputs: {
          MyPlanPortKind.global: '${current.globalPort}',
          MyPlanPortKind.rule:
              (kind == MyPlanPortKind.rule || current.ruleEnabled)
              ? '${current.rulePort}'
              : '0',
          MyPlanPortKind.direct: '${current.directPort}',
        },
        labels: {
          MyPlanPortKind.global: myPlanL10n.exclusivePortGlobal,
          MyPlanPortKind.rule: myPlanL10n.exclusivePortRule,
          MyPlanPortKind.direct: myPlanL10n.exclusivePortDirect,
        },
        clashConfig: ref.read(patchClashConfigProvider),
        appLocalizations: localizations,
      );
      if (issues[kind] case final message?) {
        setState(() => _syncError = message);
        return;
      }
    }
    setState(() => _syncError = null);
    ref
        .read(myPlanPortSettingsProvider.notifier)
        .update((state) => state.withEnabled(kind, enabled));
  }

  @override
  Widget build(BuildContext context) {
    final localizations = context.appLocalizations;
    final myPlanL10n = context.myPlanL10n;
    ref.listen(myPlanSessionProvider, (previous, next) {
      if (previous != next) {
        _routingSync = MyPlanRoutingSync();
        _isSyncing = false;
        _isAddingProfile = false;
        _syncError = null;
      }
      if (_isSigningIn && !_applyingLoginResult && previous != next) {
        _loginAttempt++;
        _loginCancelToken?.cancel();
        _loginCancelToken = null;
        if (mounted) {
          setState(() => _isSigningIn = false);
        }
      }
      if (next == null && previous != null) {
        _clearBackgroundProbeSchedule();
        _hydratedProfilesSessionKey = null;
      }
      if (next != null && next != previous) {
        unawaited(
          _exitPreviousTrial(ProviderScope.containerOf(context, listen: false)),
        );
      }
      if (next != null && _pendingMfaChallenge != null) {
        _totpCodeController.clear();
        _pendingMfaChallenge = null;
        _codeInvalid = false;
      }
    });
    final session = ref.watch(myPlanSessionProvider);
    final dashboard = session == null
        ? null
        : ref.watch(myPlanDashboardProvider(session));
    if (session != null) {
      ref.listen(myPlanDashboardProvider(session), (previous, next) {
        final error = next.error;
        if (error != null && error != previous?.error) {
          commonPrint.log(
            'my_plan dashboard failed: '
            '${describeMyPlanErrorDetail(error) ?? compactError(error)}',
            logLevel: LogLevel.warning,
          );
        }
        if (error is DioException &&
            error.response?.statusCode == 401 &&
            ref.read(myPlanSessionProvider) == session) {
          final container = ProviderScope.containerOf(context, listen: false);
          ref.read(myPlanSessionProvider.notifier).signOut(session);
          unawaited(
            _cleanupSessionOnSignOut(container, wipeUntrusted: !_trustDevice),
          );
          if (mounted) {
            setState(() => _errorMessage = myPlanL10n.sessionExpired);
          }
        }
      });
    }
    final isLoading =
        _isSigningIn || _isSyncing || (dashboard?.isLoading ?? false);
    final subscriptionUrl = dashboard?.value?.mihomoSubscriptionUrl;
    return Scaffold(
      backgroundColor: SurfaceLevel.page.colorOf(context.colorScheme),
      isLoading: isLoading,
      title: myPlanL10n.myPlan,
      iconActions: session == null
          ? const []
          : [
              IconButtonData(
                glyph: AppGlyphs.sync,
                tooltip: localizations.update,
                onPressed: isLoading
                    ? null
                    : () => unawaited(_syncAll(session, subscriptionUrl)),
              ),
            ],
      body: Builder(
        builder: (bodyContext) {
          if (session == null) {
            return ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                bodyContext.contentTopPadding,
                16,
                32 + bodyContext.bottomInset,
              ),
              children: [_buildSignIn(localizations)],
            );
          }
          if (dashboard == null) {
            return const SizedBox.shrink();
          }
          return dashboard.when(
            data: (value) => ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                bodyContext.contentTopPadding,
                16,
                32 + bodyContext.bottomInset,
              ),
              children: [_buildPlan(session, value)],
            ),
            error: (_, _) => _buildLoadError(session, localizations),
            loading: () => const SizedBox.shrink(),
          );
        },
      ),
    );
  }

  Widget _buildSignIn(AppLocalizations localizations) {
    if (_pendingMfaChallenge case final challenge?) {
      return MyPlanTwoFactorSection(
        challenge: challenge,
        totpCodeController: _totpCodeController,
        errorMessage: _errorMessage,
        codeInvalid: _codeInvalid,
        isSigningIn: _isSigningIn,
        onClearCodeInvalid: () => setState(() => _codeInvalid = false),
        onVerify: () => unawaited(_verifyTwoFactor()),
        onBackToCredentials: _cancelTwoFactorChallenge,
      );
    }
    return MyPlanSignInSection(
      serverController: _serverController,
      usernameController: _usernameController,
      passwordController: _passwordController,
      errorMessage: _errorMessage,
      serverInvalid: _serverInvalid,
      isSigningIn: _isSigningIn,
      trustDevice: _trustDevice,
      onTrustDeviceChanged: (value) {
        setState(() {
          _trustDevice = value;
          _trustDeviceTouched = true;
        });
      },
      onClearServerInvalid: () => setState(() => _serverInvalid = false),
      onSignIn: () => unawaited(_signIn()),
    );
  }

  Profile? _findMatchedProfileFrom(
    List<Profile> profiles,
    Uri? subscriptionUrl,
  ) {
    if (subscriptionUrl == null) return null;
    final targetUrl = subscriptionUrl.toString();
    for (final item in profiles) {
      if (item.type == ProfileType.url && item.url == targetUrl) {
        return item;
      }
    }
    return null;
  }

  Profile? _findMatchedProfile(Uri? subscriptionUrl) {
    return _findMatchedProfileFrom(
      ref.watch(profilesProvider),
      subscriptionUrl,
    );
  }

  String _chainSubtitle(
    MyPlanL10n myPlanL10n,
    MyPlanClientChain? chain,
    List<MyPlanNodePlans> nodes,
  ) {
    if (chain == null || !chain.enabled) {
      return myPlanL10n.clientChainDisabled;
    }
    String nameOf(String id) {
      for (final node in nodes) {
        if (node.nodeId == id) return node.nodeName;
      }
      return id;
    }

    return '${nameOf(chain.entryNodeId)} → ${nameOf(chain.exitNodeId)}';
  }

  void _hydrateAdvancedProfilesIfNeeded(
    MyPlanProfileListResult result,
    List<MyPlanNodeSummary> nodes,
  ) {
    final profiles = result.profiles;
    if (profiles.isEmpty) {
      return;
    }
    final activeSlug = ref
        .read(myPlanPortSettingsProvider)
        .localRouting
        .activeProfileSlug;
    MyPlanRoutingProfile? resolvedActive;
    if (activeSlug != null) {
      for (final profile in profiles) {
        if (profile.slug == activeSlug) {
          resolvedActive = profile;
          break;
        }
      }
    }
    if (resolvedActive == null) {
      for (final profile in profiles) {
        if (profile.isDefault) {
          resolvedActive = profile;
          break;
        }
      }
    }
    resolvedActive ??= profiles.first;
    final names = <String, String>{
      for (final node in nodes)
        node.nodeId: node.countryEmoji.isEmpty
            ? node.name
            : '${node.countryEmoji} ${node.name}',
    };
    ref.read(myPlanPortSettingsProvider.notifier).update((state) {
      return state.copyWith(
        localRouting: state.localRouting.withActiveProfile(
          resolvedActive!,
          nodeDisplayNames: names,
        ),
      );
    });
  }

  void _scheduleBackgroundProbeIfNeeded(
    MyPlanSession session,
    MyPlanSmartRouting routing,
  ) {
    if (!ref.read(myPlanPrivacyProbeAutoStartProvider)) {
      return;
    }
    final scope = '${session.server.host}_${session.username}';
    final sig =
        '$scope|${routing.privacyCheckIntervalHours}|${routing.stunPolicy}|${routing.clientIpv6Enabled}';
    if (_backgroundProbeSignature == sig) {
      return;
    }
    _backgroundProbeSignature = sig;
    _backgroundProbeTimer?.cancel();
    _backgroundProbeTimer = null;

    unawaited(() async {
      final cached = await MyPlanPrivacyProbeCache.instance.load(scope);
      if (!mounted ||
          _backgroundProbeSignature != sig ||
          ref.read(myPlanSessionProvider) != session) {
        return;
      }
      final delay = PrivacyProbeScheduler.nextDelay(
        intervalHours: routing.privacyCheckIntervalHours,
        lastCheckedAt: cached?.checkedAt,
      );
      if (delay == null) {
        return;
      }
      if (delay == Duration.zero) {
        await _runBackgroundPrivacyProbe(session, routing, sig);
        return;
      }
      _backgroundProbeTimer = Timer(delay, () {
        if (mounted && _backgroundProbeSignature == sig) {
          unawaited(_runBackgroundPrivacyProbe(session, routing, sig));
        }
      });
    }());
  }

  Future<void> _runBackgroundPrivacyProbe(
    MyPlanSession session,
    MyPlanSmartRouting routing,
    String expectedSig,
  ) async {
    if (_backgroundProbeRunning || !mounted) {
      return;
    }
    _backgroundProbeRunning = true;
    final scope = '${session.server.host}_${session.username}';
    try {
      final runner = ref.read(myPlanPrivacyProbeRunnerProvider);
      final repo = ref.read(myPlanRepositoryProvider);
      final result = await runner.runProbe(
        stunPolicy: routing.stunPolicy,
        clientIpv6Enabled: routing.clientIpv6Enabled,
        runServerAudit: () async {
          try {
            return await repo.runPrivacyAudit(session);
          } catch (_) {
            return null;
          }
        },
      );
      if (!mounted || ref.read(myPlanSessionProvider) != session) {
        return;
      }
      await MyPlanPrivacyProbeCache.instance.save(scope, result);
      if (!mounted || _backgroundProbeSignature != expectedSig) {
        return;
      }
      ref.invalidate(myPlanPrivacyAuditProvider(session));
      final delay = PrivacyProbeScheduler.nextDelay(
        intervalHours: routing.privacyCheckIntervalHours,
        lastCheckedAt: result.checkedAt,
      );
      if (delay != null && delay > Duration.zero) {
        _backgroundProbeTimer?.cancel();
        _backgroundProbeTimer = Timer(delay, () {
          if (mounted && _backgroundProbeSignature == expectedSig) {
            unawaited(
              _runBackgroundPrivacyProbe(session, routing, expectedSig),
            );
          }
        });
      }
    } catch (_) {
      // 后台自动巡检失败静默跳过，手动检测可展示具体结果
    } finally {
      _backgroundProbeRunning = false;
    }
  }

  Widget _buildPlan(MyPlanSession session, MyPlanDashboard dashboard) {
    final myPlanL10n = context.myPlanL10n;
    final trialActive = ref.watch(activeTrialProvider).value != null;
    final subscriptionUrl = trialActive
        ? null
        : dashboard.mihomoSubscriptionUrl;
    final matchedProfile = _findMatchedProfile(subscriptionUrl);
    final preference = ref.watch(myPlanPreferencesProvider(session)).value;
    final localWorkspaceMode = ref.watch(myPlanLocalWorkspaceModeProvider);
    final effectiveWorkspaceMode =
        localWorkspaceMode ?? preference?.workspaceMode ?? 'basic';
    final isAdvancedMode = effectiveWorkspaceMode == 'advanced';
    final smartRouting = ref.watch(myPlanSmartRoutingProvider(session)).value;
    if (isAdvancedMode) {
      final profilesAsync = ref.watch(myPlanRoutingProfilesProvider(session));
      final sessionKey = '${session.server}|${session.username}';
      if (profilesAsync case AsyncData(:final value)) {
        if (_hydratedProfilesSessionKey != sessionKey) {
          _hydratedProfilesSessionKey = sessionKey;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            _hydrateAdvancedProfilesIfNeeded(value, dashboard.nodes);
          });
        }
      }
      if (smartRouting != null) {
        _scheduleBackgroundProbeIfNeeded(session, smartRouting);
      }
    }
    final effectiveTab =
        (!isAdvancedMode &&
            (_activeTab == MyPlanTab.rules || _activeTab == MyPlanTab.privacy))
        ? MyPlanTab.routing
        : _activeTab;
    final chain = ref.watch(myPlanClientChainProvider(session)).value;
    final nodePlans =
        ref.watch(myPlanConnectionMethodsProvider(session)).value ?? const [];
    final routingTreeAsync = ref.watch(myPlanRoutingTreeProvider(session));
    final routingTree = routingTreeAsync.value;
    final externalNodesAsync = ref.watch(myPlanExternalNodesProvider(session));
    final latestAudit = ref.watch(myPlanPrivacyAuditProvider(session)).value;
    final routingStrings = myPlanRoutingStrings(context);
    final routingResult = _routingSync.result;
    final needsCheck = routingResult == MyPlanRoutingResult.unknown;
    final retryLocal = routingResult == MyPlanRoutingResult.localFailed;
    final needsImport = routingResult == MyPlanRoutingResult.importNeeded;
    final hasRecovery =
        needsCheck ||
        retryLocal ||
        needsImport ||
        routingResult == MyPlanRoutingResult.modified;
    final busy = _isSyncing || _isAddingProfile;
    final integrityReport = matchedProfile == null
        ? null
        : ref
              .watch(
                myPlanProfileIntegrityProvider((
                  profile: matchedProfile,
                  remoteUpdatedAt: routingTree?.updatedAt,
                  isZh: routingStrings.isZh,
                )),
              )
              .value;
    final cfMeta = matchedProfile == null
        ? null
        : (MyPlanCfHeaderCache.instance.getMemoryByProfileId(
                matchedProfile.id,
              ) ??
              ref
                  .watch(
                    myPlanCfHeaderMetaProvider((
                      profileId: matchedProfile.id,
                      url: matchedProfile.url,
                    )),
                  )
                  .value);
    final effectiveCfMode = cfMeta?.mode ?? 'off';
    final ports = ref.watch(myPlanPortSettingsProvider);
    final localRouting = ports.localRouting;
    final accessControlEnabled =
        _isAndroid &&
        ref.watch(
          vpnSettingProvider.select((state) => state.accessControlProps.enable),
        );
    final customGlobalAiCount = smartRouting == null
        ? 0
        : myPlanAiSlotKeys
              .where((key) => smartRouting.aiRouteOf(key) != 'follow_proxy')
              .length;
    final appDirectCount = localRouting.appRoutingModes.values
        .where((mode) => mode == 'direct')
        .length;
    final appGlobalCount = localRouting.appRoutingModes.values
        .where((mode) => mode == 'global')
        .length;
    final edgeNodes = [
      for (final node in dashboard.nodes)
        if (node.role == 'edge' && node.canActAsEntry) node,
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ErrorBanner(message: _syncError),
            MyPlanVpnAccessConflictBanner(visible: accessControlEnabled),
            MyPlanSummaryHeader(
              session: session,
              dashboard: dashboard,
              isAdvancedMode: isAdvancedMode,
              isSyncing: _isSyncing,
              isAddingProfile: _isAddingProfile,
              hasMatchedProfile: matchedProfile != null,
              subscriptionStatus:
                  subscriptionUrl == null ||
                      needsImport ||
                      integrityReport?.isModified == true
                  ? null
                  : MyPlanSubscriptionStatus(
                      session: session,
                      profile: matchedProfile,
                      report: integrityReport,
                      tree: routingTree,
                      advanced: isAdvancedMode,
                    ),
              subscriptionUrl: hasRecovery || integrityReport?.hasIssue == true
                  ? null
                  : subscriptionUrl,
              onOpenNodes: () => showFormSheet<void>(
                context: context,
                builder: (_) => MyPlanNodesSheet(nodes: dashboard.nodes),
              ),
              onOpenTrafficBreakdown: () => showFormSheet<void>(
                context: context,
                builder: (_) => MyPlanTrafficBreakdownSheet(
                  session: session,
                  usage: dashboard.usage,
                  plan: session.plan,
                  nodes: dashboard.nodes,
                ),
              ),
              onToggleWorkspaceMode: trialActive
                  ? null
                  : () => unawaited(
                      _handleWorkspaceModeSettingTap(
                        session: session,
                        isAdvancedMode: isAdvancedMode,
                        matchedProfile: matchedProfile,
                      ),
                    ),
              onAddOrSyncProfile: subscriptionUrl == null || busy
                  ? null
                  : () => unawaited(
                      _addSubscriptionProfile(
                        subscriptionUrl,
                        remoteUpdatedAt: routingTree?.updatedAt,
                      ),
                    ),
              onSignOut: _signOut,
            ),
            DeploymentTrialWidget(
              key: ObjectKey(session),
              session: session,
              advanced: isAdvancedMode,
              busy: busy,
            ),
            if (!trialActive &&
                routingResult != null &&
                routingResult != MyPlanRoutingResult.rejected &&
                (needsImport || needsCheck || retryLocal)) ...[
              const SizedBox(height: 10),
              generateSection(
                items: [
                  DecorationListItem(
                    key: const ValueKey('routing_sync_status'),
                    title: Text(routingStrings.syncStatus(routingResult)),
                    trailing: needsImport && subscriptionUrl != null
                        ? TonalButton(
                            size: TonalButtonSize.compact,
                            glyph: AppGlyphs.addCircle,
                            label: routingStrings.importSubscription,
                            onPressed: busy
                                ? null
                                : () => unawaited(
                                    _addSubscriptionProfile(
                                      subscriptionUrl,
                                      remoteUpdatedAt: routingTree?.updatedAt,
                                    ),
                                  ),
                          )
                        : TonalButton(
                            size: TonalButtonSize.compact,
                            glyph: AppGlyphs.sync,
                            label: needsCheck
                                ? routingStrings.recheck
                                : routingStrings.retryLocal,
                            onPressed: busy
                                ? null
                                : () => unawaited(
                                    _saveRoutingTree(session, null),
                                  ),
                          ),
                  ),
                ],
              ),
            ],
            if (matchedProfile != null &&
                integrityReport != null &&
                integrityReport.hasIssue &&
                !needsCheck &&
                (integrityReport.isModified || !retryLocal)) ...[
              const SizedBox(height: 10),
              _buildIntegrityBanner(
                context: context,
                session: session,
                matchedProfile: matchedProfile,
                subscriptionUrl: subscriptionUrl,
                report: integrityReport,
                remoteUpdatedAt: routingTree?.updatedAt,
                isZh: routingStrings.isZh,
              ),
            ],
            if (!trialActive) ...[
              const SizedBox(height: 10),
              MyPlanSegmentedTabBar(
                activeTab: effectiveTab,
                isAdvancedMode: isAdvancedMode,
                onSelectTab: (tab) => setState(() => _activeTab = tab),
              ),
              const SizedBox(height: 10),
              switch (effectiveTab) {
                MyPlanTab.routing when needsCheck => const SizedBox.shrink(),
                MyPlanTab.routing => _buildRoutingTab(
                  session: session,
                  dashboard: dashboard,
                  routingTreeAsync: routingTreeAsync,
                  externalNodesAsync: externalNodesAsync,
                  isAdvancedMode: isAdvancedMode,
                  matchedProfile: matchedProfile,
                ),
                MyPlanTab.rules => _buildRulesTab(
                  session: session,
                  dashboard: dashboard,
                  routingTreeAsync: routingTreeAsync,
                  matchedProfile: matchedProfile,
                ),
                MyPlanTab.privacy => _buildPrivacyTab(
                  session: session,
                  smartRouting: smartRouting,
                  latestAudit: latestAudit,
                  matchedProfile: matchedProfile,
                ),
                MyPlanTab.device => _buildDeviceTab(
                  session: session,
                  dashboard: dashboard,
                  myPlanL10n: myPlanL10n,
                  routingStrings: routingStrings,
                  chain: chain,
                  nodePlans: nodePlans,
                  preference: preference,
                  edgeNodes: edgeNodes,
                  matchedProfile: matchedProfile,
                  integrityReport: integrityReport,
                  smartRouting: smartRouting,
                  customGlobalAiCount: customGlobalAiCount,
                  effectiveCfMode: effectiveCfMode,
                  customCfCidrs:
                      routingTree?.cfPolicy.customCfCidrs ?? const [],
                  ports: ports,
                  localRouting: localRouting,
                  appDirectCount: appDirectCount,
                  appGlobalCount: appGlobalCount,
                  isAdvancedMode: isAdvancedMode,
                ),
              },
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRoutingTab({
    required MyPlanSession session,
    required MyPlanDashboard dashboard,
    required AsyncValue<MyPlanRoutingTree> routingTreeAsync,
    required AsyncValue<List<MyPlanExternalNode>> externalNodesAsync,
    required bool isAdvancedMode,
    required Profile? matchedProfile,
  }) {
    final tree = routingTreeAsync.value;
    if (tree != null) {
      final fetchedExt = externalNodesAsync.value;
      final resolvedExternalNodes =
          (fetchedExt != null &&
              (_externalNodesMutated || fetchedExt.isNotEmpty))
          ? fetchedExt
          : tree.externalNodes;
      return MyPlanRoutingTreeSection(
        key: ValueKey(_routingSync.result == MyPlanRoutingResult.different),
        tree: tree,
        nodes: dashboard.nodes,
        externalNodes: resolvedExternalNodes,
        isAdvancedMode: isAdvancedMode,
        onSaveTree: (nextTree) => _saveRoutingTree(session, nextTree),
        onCreateExternalNode: (input) => ref
            .read(myPlanRepositoryProvider)
            .createExternalNode(session, input),
        onUpdateExternalNode: (id, input) => ref
            .read(myPlanRepositoryProvider)
            .updateExternalNode(session, id, input),
        onDeleteExternalNode: (id) =>
            ref.read(myPlanRepositoryProvider).deleteExternalNode(session, id),
        onExternalNodesMutated: () {
          _externalNodesMutated = true;
          ref.invalidate(myPlanExternalNodesProvider(session));
          ref.invalidate(myPlanRoutingTreeProvider(session));
          unawaited(_syncMatchedProfile(session, matchedProfile));
        },
      );
    }
    return _centeredSingleColumn(
      generateSection(
        items: [
          if (routingTreeAsync.isLoading)
            const DecorationListItem(
              title: Text('正在同步分流策略...'),
              subtitle: Padding(
                padding: EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(),
              ),
            )
          else
            DecorationListItem(
              leading: const GlyphIcon(AppGlyphs.info),
              title: const Text('分流策略暂不可用'),
              trailing: TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.sync,
                label: context.appLocalizations.retry,
                onPressed: () =>
                    ref.invalidate(myPlanRoutingTreeProvider(session)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _centeredSingleColumn(Widget child) {
    return child;
  }

  Widget _buildRulesTab({
    required MyPlanSession session,
    required MyPlanDashboard dashboard,
    required AsyncValue<MyPlanRoutingTree> routingTreeAsync,
    required Profile? matchedProfile,
  }) {
    final tree = routingTreeAsync.value;
    return _centeredSingleColumn(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (tree != null &&
              _routingSync.result != MyPlanRoutingResult.unknown) ...[
            MyPlanCloudRuleSetsSection(
              tree: tree,
              nodes: dashboard.nodes,
              onSaveTree: (nextTree) => _saveRoutingTree(session, nextTree),
            ),
            const SizedBox(height: 16),
          ],
          MyPlanProfileWorkbench(
            session: session,
            nodes: dashboard.nodes,
            matchedProfile: matchedProfile,
            isAndroidOverride: _isAndroid,
            isDesktopOverride: _isDesktop,
            onSyncMatchedProfile: () =>
                _syncMatchedProfile(session, matchedProfile),
          ),
        ],
      ),
    );
  }

  Widget _buildPrivacyTab({
    required MyPlanSession session,
    required MyPlanSmartRouting? smartRouting,
    required MyPlanPrivacyAuditReport? latestAudit,
    required Profile? matchedProfile,
  }) {
    return _centeredSingleColumn(
      MyPlanAdvancedPrivacySection(
        session: session,
        routing: smartRouting ?? const MyPlanSmartRouting(),
        latestAudit: latestAudit,
        onSaveRouting: (nextRouting) =>
            _saveSmartRoutingInline(session, nextRouting, matchedProfile),
      ),
    );
  }

  Widget _buildIntegrityBanner({
    required BuildContext context,
    required MyPlanSession session,
    required Profile matchedProfile,
    required Uri? subscriptionUrl,
    required MyPlanProfileIntegrityReport report,
    required String? remoteUpdatedAt,
    required bool isZh,
  }) {
    final cs = context.colorScheme;
    final reasonText = report.reasons.join(isZh ? '；' : '; ');
    if (report.isModified) {
      return generateSection(
        items: [
          DecorationListItem(
            key: const ValueKey('my_plan_profile_modified_banner'),
            leading: GlyphIcon(AppGlyphs.warning, color: cs.warning),
            title: const Text('本地 Horizon 配置已被修改'),
            subtitle: reasonText.isEmpty ? null : Text(reasonText),
            trailing: TonalButton(
              size: TonalButtonSize.compact,
              glyph: AppGlyphs.sync,
              label: '重新同步恢复',
              onPressed: (_isSyncing || _isAddingProfile)
                  ? null
                  : () => unawaited(
                      _restoreHorizonProfile(
                        matchedProfile,
                        session,
                        remoteUpdatedAt,
                      ),
                    ),
            ),
          ),
        ],
      );
    }
    return generateSection(
      items: [
        DecorationListItem(
          key: const ValueKey('my_plan_profile_outdated_banner'),
          leading: GlyphIcon(AppGlyphs.cloudSync, color: cs.primary),
          title: const Text('云端配置已有更新'),
          subtitle: reasonText.isEmpty ? null : Text(reasonText),
          trailing: TonalButton(
            size: TonalButtonSize.compact,
            glyph: AppGlyphs.sync,
            label: '同步最新',
            onPressed: (_isSyncing || _isAddingProfile)
                ? null
                : () => unawaited(_syncAll(session, subscriptionUrl)),
          ),
        ),
      ],
    );
  }

  Widget _buildDeviceTab({
    required MyPlanSession session,
    required MyPlanDashboard dashboard,
    required MyPlanL10n myPlanL10n,
    required MyPlanRoutingStrings routingStrings,
    required MyPlanClientChain? chain,
    required List<MyPlanNodePlans> nodePlans,
    required MyPlanWorkspacePreference? preference,
    required List<MyPlanNodeSummary> edgeNodes,
    required Profile? matchedProfile,
    required MyPlanProfileIntegrityReport? integrityReport,
    required MyPlanSmartRouting? smartRouting,
    required int customGlobalAiCount,
    required String effectiveCfMode,
    List<String> customCfCidrs = const [],
    required MyPlanPortSettings ports,
    required MyPlanLocalRouting localRouting,
    required int appDirectCount,
    required int appGlobalCount,
    required bool isAdvancedMode,
  }) {
    final connectionSection = generateSection(
      title: routingStrings.isZh ? '连接策略' : myPlanL10n.clientChain,
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.swap),
          title: Text(myPlanL10n.clientChain),
          subtitle: Text(_chainSubtitle(myPlanL10n, chain, nodePlans)),
          trailing: const GlyphIcon(AppGlyphs.chevronForward),
          onTap: () => unawaited(
            _openClientChainSheet(
              session,
              chain,
              nodePlans,
              isAdvancedMode,
              matchedProfile,
            ),
          ),
        ),
        ListItem.toggle(
          leading: const GlyphIcon(AppGlyphs.dns),
          title: Text(myPlanL10n.strictDns),
          value: preference?.isStrictDns ?? false,
          onChanged: (enabled) =>
              unawaited(_toggleStrictDns(session, enabled, matchedProfile)),
        ),
        if (edgeNodes.isNotEmpty)
          ListItem(
            leading: const GlyphIcon(AppGlyphs.split),
            title: Text(myPlanL10n.serverRouter),
            trailing: const GlyphIcon(AppGlyphs.chevronForward),
            onTap: () => unawaited(
              _openServerRouterSheet(session, edgeNodes, matchedProfile),
            ),
          ),
        if (isAdvancedMode && effectiveCfMode != 'off' && matchedProfile != null)
          ListItem(
            key: const Key('my_plan_cf_optimizer_entry'),
            leading: const GlyphIcon(AppGlyphs.bolt),
            title: const Text('Cloudflare IP 优选'),
            trailing: const GlyphIcon(AppGlyphs.chevronForward),
            onTap: () => unawaited(
              openCfOptimizer(
                context,
                profile: matchedProfile,
                advanced: isAdvancedMode,
                customCidrs: customCfCidrs,
              ),
            ),
          ),
      ],
    );

    final listsAndLocalSection = generateSection(
      title: routingStrings.localSectionTitle,
      footer: routingStrings.localScopeFooter,
      items: [
        ListItem(
          leading: const GlyphIcon(AppGlyphs.cloudSync),
          title: Text(routingStrings.globalEntryTitle),
          subtitle: Text(
            routingStrings.globalSummary(
              sshPort22Direct: smartRouting?.sshPort22Direct ?? true,
              directCount: smartRouting?.directEntries.length ?? 0,
              proxyCount: smartRouting?.proxyEntries.length ?? 0,
              customAiCount: customGlobalAiCount,
            ),
            style: AppTextStyle.footnote.of(context).toTabular,
          ),
          trailing: const GlyphIcon(AppGlyphs.chevronForward),
          onTap: () => unawaited(
            _openGlobalSmartRoutingSheet(
              session,
              smartRouting,
              dashboard.nodes,
              matchedProfile,
            ),
          ),
        ),
        if (_isDesktop)
          ListItem.toggle(
            leading: const GlyphIcon(AppGlyphs.logs),
            title: Text(routingStrings.sshProcessDirectTitle),
            value: localRouting.sshProcessDirect,
            onChanged: _toggleSshProcessDirect,
          ),
      ],
    );

    final portsSection = !_isAndroid
        ? MyPlanExclusivePortsSection(
            ports: ports,
            isAdvancedMode: isAdvancedMode,
            onToggle: _toggleExclusivePort,
          )
        : null;

    final androidAppsSection = _isAndroid
        ? generateSection(
            title: routingStrings.isZh ? '专属分流应用' : 'Exclusive App Routing',
            footer: routingStrings.isZh
                ? '强制全局应用与强制直连应用无视一切配置，其中强制全局始终走默认代理配置。'
                : 'Forced Global Apps and Forced Direct Apps ignore all routing rules; Forced Global always uses the default proxy profile.',
            last: true,
            items: [
              ListItem(
                key: const Key('android_forced_global_apps_entry'),
                leading: const GlyphIcon(AppGlyphs.proxies),
                title: Text(
                  routingStrings.isZh ? '强制全局应用' : 'Forced Global Apps',
                ),
                subtitle: Text(
                  routingStrings.isZh
                      ? '$appGlobalCount 个应用'
                      : '$appGlobalCount apps',
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                trailing: const GlyphIcon(AppGlyphs.chevronForward),
                onTap: () => showSheet<void>(
                  context: context,
                  builder: (_) =>
                      const MyPlanAppRoutingSheet(targetMode: 'global'),
                ),
              ),
              ListItem(
                key: const Key('android_forced_direct_apps_entry'),
                leading: const GlyphIcon(AppGlyphs.send),
                title: Text(
                  routingStrings.isZh ? '强制直连应用' : 'Forced Direct Apps',
                ),
                subtitle: Text(
                  routingStrings.isZh
                      ? '$appDirectCount 个应用'
                      : '$appDirectCount apps',
                  style: AppTextStyle.footnote.of(context).toTabular,
                ),
                trailing: const GlyphIcon(AppGlyphs.chevronForward),
                onTap: () => showSheet<void>(
                  context: context,
                  builder: (_) =>
                      const MyPlanAppRoutingSheet(targetMode: 'direct'),
                ),
              ),
            ],
          )
        : null;

    final appLocalizations = context.appLocalizations;
    final matchedProfileSubtitle = switch (integrityReport?.status) {
      MyPlanProfileIntegrityStatus.synced =>
        routingStrings.isZh ? '与下载内容一致' : 'Matches download',
      MyPlanProfileIntegrityStatus.locallyModified => '本地已被修改',
      MyPlanProfileIntegrityStatus.remoteOutdated => '云端有新版本',
      MyPlanProfileIntegrityStatus.noBaseline ||
      null => appLocalizations.runtimeConfig,
    };

    final matchedProfileSection = matchedProfile != null
        ? generateSection(
            title: appLocalizations.profiles,
            items: [
              ListItem.open(
                leading: const GlyphIcon(AppGlyphs.profiles),
                title: Text(matchedProfile.realLabel),
                subtitle: Text(matchedProfileSubtitle),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    LastUpdateTimeText(
                      lastUpdateDate: matchedProfile.lastUpdateDate,
                      style: AppTextStyle.footnote.of(context).toLighter,
                      compact: true,
                    ),
                    const GlyphIcon(AppGlyphs.chevronForward),
                  ],
                ),
                widget: PreviewProfileView(profile: matchedProfile),
              ),
            ],
          )
        : null;

    return _centeredSingleColumn(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          connectionSection,
          if (isAdvancedMode && nodePlans.any((node) => node.canActAsEntry && node.plans.isNotEmpty))
            generateSection(
              title: routingStrings.isZh ? '节点方案' : 'Connection plans',
              items: [
                for (final node in nodePlans)
                  if (node.canActAsEntry && node.plans.isNotEmpty)
                    MyPlanConnectionPlanRow(
                      node: node,
                      onChanged: (id) => _saveConnectionPlan(
                        session,
                        node.nodeId,
                        id,
                        matchedProfile,
                      ),
                    ),
              ],
            ),
          if (isAdvancedMode && edgeNodes.isNotEmpty)
            Builder(
              builder: (context) {
                final ipv6Master = ref.watch(
                  patchClashConfigProvider.select((c) => c.ipv6),
                );
                final overrides = ports.nodeIpVersionOverrides;
                return generateSection(
                  title: routingStrings.isZh
                      ? '按节点 IP 协议分流（IPv4 / IPv6）'
                      : 'Per-node IP stack (IPv4 / IPv6)',
                  footer: ipv6Master
                      ? (routingStrings.isZh
                          ? '总开关已开启；可按主机节点单独指定 IPv4/IPv6 策略，CF 优选会自动匹配对应协议槽位。'
                          : 'Master IPv6 switch is ON. Override IP stack per host.')
                      : (routingStrings.isZh
                          ? 'IPv6 总开关已关闭，所有节点已强制锁定仅 IPv4（优先听从总开关）。'
                          : 'Master IPv6 switch is OFF; all nodes are locked to IPv4-only.'),
                  items: [
                    ListItem.toggle(
                      key: const Key('my_plan_ipv6_master_toggle'),
                      title: Text(
                        routingStrings.isZh ? 'IPv6 总开关' : 'IPv6 Master Switch',
                      ),
                      subtitle: Text(
                        ipv6Master
                            ? (routingStrings.isZh ? '已开启（允许下方按节点分流）' : 'Enabled')
                            : (routingStrings.isZh ? '已关闭（全局强制 IPv4）' : 'Disabled (IPv4 only)'),
                      ),
                      value: ipv6Master,
                      onChanged: (enabled) {
                        ref
                            .read(patchClashConfigProvider.notifier)
                            .update((state) => state.copyWith(ipv6: enabled));
                        unawaited(
                          ref
                              .read(setupActionProvider.notifier)
                              .applyProfile(silence: true),
                        );
                      },
                    ),
                    if (ipv6Master)
                      for (final node in edgeNodes)
                        ListItem<String>.options(
                          key: Key('my_plan_node_ip_version_${node.nodeId}'),
                          title: Text(node.name),
                          value: overrides[node.nodeId] ?? '',
                          options: const ['', ...allowedNodeIpVersions],
                          textBuilder: (v) =>
                              formatNodeIpVersionLabel(v.isEmpty ? null : v),
                          onChanged: (next) {
                            ref
                                .read(myPlanPortSettingsProvider.notifier)
                                .update(
                                  (state) => state.withNodeIpVersionOverride(
                                    node.nodeId,
                                    next.isEmpty ? null : next,
                                  ),
                                );
                            unawaited(
                              ref
                                  .read(setupActionProvider.notifier)
                                  .applyProfile(silence: true),
                            );
                          },
                        ),
                  ],
                );
              },
            ),
          listsAndLocalSection,
          ?portsSection,
          ?androidAppsSection,
          ?matchedProfileSection,
        ],
      ),
    );
  }

  Future<void> _addSubscriptionProfile(
    Uri subscriptionUrl, {
    String? remoteUpdatedAt,
  }) async {
    final session = ref.read(myPlanSessionProvider);
    if (_isAddingProfile || session == null) return;
    setState(() => _isAddingProfile = true);
    try {
      final urlString = subscriptionUrl.toString();
      final existing = _findMatchedProfileFrom(
        ref.read(profilesProvider),
        subscriptionUrl,
      );
      if (existing != null) {
        await _syncMatchedProfile(
          session,
          existing,
          remoteUpdatedAt: remoteUpdatedAt,
        );
        return;
      }
      await ref
          .read(profilesActionProvider.notifier)
          .addProfileFromLink(urlString, label: myPlanDefaultProfileLabel);
      if (!_activeSession(session)) return;
      var matched = _findMatchedProfileFrom(
        ref.read(profilesProvider),
        subscriptionUrl,
      );
      if (matched != null) {
        unawaited(
          MyPlanDeviceTrustStore.instance.recordManagedProfileId(matched.id),
        );
        if (isLegacyDefaultMyPlanProfileLabel(matched.label)) {
          ref
              .read(profilesProvider.notifier)
              .updateProfile(
                matched.id,
                (state) => state.copyWith(label: myPlanDefaultProfileLabel),
              );
          matched =
              ref.read(profilesProvider).getProfile(matched.id) ??
              matched.copyWith(label: myPlanDefaultProfileLabel);
        }
        final resolvedRemote = await _resolveRemoteUpdatedAt(
          ref.read(myPlanSessionProvider),
          fallback: remoteUpdatedAt,
        );
        if (!_activeSession(session)) return;
        await _recordProfileBaseline(matched, resolvedRemote);
      }
    } catch (_) {
      if (_activeSession(session)) {
        setState(() => _syncError = context.myPlanL10n.syncChangesFailed);
      }
    } finally {
      if (_activeSession(session)) setState(() => _isAddingProfile = false);
    }
  }

  Widget _buildLoadError(
    MyPlanSession session,
    AppLocalizations localizations,
  ) {
    return MyPlanLoadErrorView(
      onRetry: () => ref.invalidate(myPlanDashboardProvider(session)),
      onSignOut: _signOut,
    );
  }
}
