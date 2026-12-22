import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/my_plan/api.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/routing_tree_models.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/widgets.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.response);

  final ResponseBody Function(RequestOptions options) response;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return response(options);
  }

  @override
  void close({bool force = false}) {}
}

class _ErrorAdapter implements HttpClientAdapter {
  _ErrorAdapter(this.errorBuilder);

  final DioException Function(RequestOptions options) errorBuilder;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    throw errorBuilder(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object body, {int statusCode = 200}) =>
    ResponseBody.fromString(
      jsonEncode(body),
      statusCode,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

void main() {
  final session = MyPlanSession(
    server: Uri.parse('https://proxy.example'),
    username: 'alice',
    userAccessToken: 'user-jwt',
    plan: null,
  );

  test('login keeps the assigned plan summary and user access token', () async {
    final adapter = _Adapter(
      (_) => _jsonResponse({
        'account': {'username': 'alice'},
        'user_access_jwt': 'user-jwt',
        'traffic_plan': {
          'id': 'basic-300g',
          'label': '300G 月套餐',
          'period_quota_bytes': 322122547200,
        },
      }),
    );
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
    final cancelToken = CancelToken();
    final loggedIn = await api.login(
      server: Uri.parse('https://proxy.example'),
      username: 'alice',
      password: 'secret',
      cancelToken: cancelToken,
    );

    expect(adapter.requests.single.method, 'POST');
    expect(adapter.requests.single.uri.path, '/api/v1/auth/login');
    expect(adapter.requests.single.headers['X-Client-Channel'], 'flclash');
    expect(adapter.requests.single.cancelToken, cancelToken);
    expect(loggedIn.username, 'alice');
    expect(loggedIn.userAccessToken, 'user-jwt');
    expect(loggedIn.plan?.id, 'basic-300g');
    expect(loggedIn.plan?.periodQuotaBytes, 322122547200);
  });

  test(
    'login uses browser_access_jwt for the dashboard when both tokens are returned',
    () async {
      final adapter = _Adapter(
        (_) => _jsonResponse({
          'account': {'username': 'alice'},
          'browser_access_jwt': 'browser-jwt',
          'user_access_jwt': 'user-jwt',
          'traffic_plan': null,
        }),
      );
      final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
      final loggedIn = await api.login(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        password: 'secret',
      );
      expect(
        myPlanAuthOptions(loggedIn).headers?['Authorization'],
        'Bearer browser-jwt',
      );
    },
  );

  test('browser-only login keeps the plan unset', () async {
    final adapter = _Adapter(
      (_) => _jsonResponse({
        'account': {'username': 'alice'},
          'browser_access_jwt': 'browser-jwt',
        'traffic_plan': null,
      }),
    );
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);

    final loggedIn = await api.login(
      server: Uri.parse('https://proxy.example'),
      username: 'alice',
      password: 'secret',
    );

    expect(loggedIn.plan, isNull);
    expect(loggedIn.userAccessToken, 'browser-jwt');
  });

  test('dashboard parses nodes, telemetry fields, and keeps missing quota null', () async {
    final adapter = _Adapter(
      (_) => _jsonResponse({
        'usage': {
          'period_used_billable_bytes': 1024,
          'edge_raw_bytes': 256,
          'edge_billable_bytes': 512,
          'egress_raw_bytes': 384,
          'egress_billable_bytes': 512,
          'period_start': '2026-10-01T00:00:00Z',
          'period_end': '2026-11-01T00:00:00Z',
          'reset_mode': 'monthly_fixed_day',
        },
        'subscription_urls': {'mihomo': '/sub/token/mihomo.yaml'},
        'nodes': [
          {
            'node_id': 'node_jp',
            'name': 'JP Edge',
            'role': 'edge',
            'country_emoji': '🇯🇵',
            'health_summary': 'good',
            'status_text': '在线',
            'recent_ping_ms': 42.4,
            'traffic_percent': 24.0,
            'billing_multiplier_millis': 1500,
            'node_bandwidth': {
              'used_bytes': 1073741824,
              'quota_bytes': 4294967296,
            },
          },
          {
            'node_id': 'node_ph',
            'name': 'PH Egress',
            'role': 'egress',
            'health_summary': 'good',
            'node_bandwidth': {
              'used_bytes': 500,
              'quota_bytes': 10000,
            },
          },
          {
            'node_id': 'node_empty',
            'name': 'Idle Node',
            'role': 'edge',
            'health_summary': 'good',
            'billing_multiplier_millis': 'invalid',
          },
        ],
      }),
    );
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
    final cancelToken = CancelToken();

    final dashboard = await api.dashboard(session, cancelToken: cancelToken);

    expect(adapter.requests.single.method, 'GET');
    expect(adapter.requests.single.uri.path, '/api/v1/user/dashboard');
    expect(adapter.requests.single.cancelToken, cancelToken);
    expect(adapter.requests.single.headers['Authorization'], 'Bearer user-jwt');
    expect(dashboard.usage.periodUsedBillableBytes, 1024);
    expect(dashboard.usage.edgeRawBytes, 256);
    expect(dashboard.usage.edgeBillableBytes, 512);
    expect(dashboard.usage.egressRawBytes, 384);
    expect(dashboard.usage.egressBillableBytes, 512);
    expect(dashboard.usage.periodQuotaBillableBytes, isNull);
    expect(dashboard.usage.resetDay, isNull);
    expect(
      dashboard.mihomoSubscriptionUrl,
      Uri.parse('https://proxy.example/sub/token/mihomo.yaml'),
    );

    final jp = dashboard.nodes[0];
    expect(jp.nodeId, 'node_jp');
    expect(jp.isHealthy, isTrue);
    expect(jp.recentPingMs, 42.4);
    expect(jp.bandwidthUsedBytes, 1073741824);
    expect(jp.bandwidthQuotaBytes, 4294967296);
    expect(jp.trafficPercent, 24.0);
    expect(jp.effectiveTrafficPercent, 24.0);
    expect(jp.hasTelemetry, isTrue);
    expect(jp.billingMultiplierMillis, 1500);
    expect(jp.copyWith(name: 'JP').billingMultiplierLabel, '1.5x');
    expect(
      jp.copyWith(billingMultiplierMillis: 2000).billingMultiplierLabel,
      '2x',
    );
    expect(jp.formatTelemetrySummary(isZh: true), '延迟 42 ms / 流量 24%');
    expect(jp.formatTelemetrySummary(isZh: false), 'Ping 42 ms / Traffic 24%');

    final ph = dashboard.nodes[1];
    expect(ph.billingMultiplierMillis, 1000);
    expect(ph.billingMultiplierLabel, isNull);
    expect(ph.recentPingMs, isNull);
    expect(ph.effectiveTrafficPercent, closeTo(5.0, 0.001));
    expect(ph.hasTelemetry, isTrue);
    expect(ph.formatTelemetrySummary(isZh: true), '延迟 -- / 流量 5.0%');
    expect(ph.formatTelemetrySummary(isZh: false), 'Ping -- / Traffic 5.0%');

    final empty = dashboard.nodes[2];
    expect(empty.billingMultiplierMillis, 1000);
    expect(empty.effectiveTrafficPercent, isNull);
    expect(empty.hasTelemetry, isFalse);
    expect(empty.formatTelemetrySummary(isZh: true), '延迟 -- / 流量 --');
  });

  test(
    'syncs preferences, client chain, connection methods and routing',
    () async {
      final adapter = _Adapter((options) {
        return switch (options.uri.path) {
          '/api/v1/user/preferences' => _jsonResponse({
            'mapped_user_id': 'mu_1',
            'workspace_mode': 'advanced',
            'local_router_dns_mode': 'strict',
          }),
          '/api/v1/user/preferences/workspace-mode' => _jsonResponse({
            'mapped_user_id': 'mu_1',
            'workspace_mode': 'basic',
            'local_router_dns_mode': 'default',
          }),
          '/api/v1/user/preferences/local-router-dns' => _jsonResponse({
            'mapped_user_id': 'mu_1',
            'workspace_mode': 'advanced',
            'local_router_dns_mode': 'strict',
          }),
          '/api/v1/user/client-chain' => _jsonResponse({
            'enabled': true,
            'entry_node_id': 'node_jp',
            'entry_plan_id': 'entry-xhttp',
            'exit_node_id': 'node_ph',
            'exit_plan_id': 'ss-ph',
          }),
          '/api/v1/user/connection-plans/node_jp' => _jsonResponse({}),
          '/api/v1/user/connection-methods' => _jsonResponse({
            'workspace_mode': 'advanced',
            'items': [
              {
                'node_id': 'node_jp',
                'node_name': 'JP Edge',
                'can_act_as_entry': true,
                'exit_plan_options': [
                  {'id': 'authorized-ss', 'label': 'SS2022 exit'},
                ],
                'plan_selection': {
                  'fixed_plan_id': 'entry-xhttp',
                  'state': 'default',
                  'plans': [
                    {
                      'id': 'entry-xhttp',
                      'label': 'XHTTP',
                      'user_protocol': 'xhttp',
                      'enabled_for_users': true,
                      'selected': true,
                    },
                  ],
                },
              },
            ],
          }),
          '/api/v1/user/routing/nodes/node_jp/capabilities' => _jsonResponse({
            'node_id': 'node_jp',
            'presets': [
              {'id': 'ai', 'name': 'AI 分流', 'priority': 10, 'outbound': 'ph'},
            ],
            'allowed_egresses': ['direct', 'ph'],
          }),
          '/api/v1/user/routing/nodes/node_jp/choice' => _jsonResponse({
            'node_id': 'node_jp',
            'default_egress': 'ph',
            'enabled_presets': ['ai'],
          }),
          _ => throw StateError('Unexpected path ${options.uri.path}'),
        };
      });
      final api = MyPlanApi(Dio()..httpClientAdapter = adapter);

      final pref = await api.preferences(session);
      expect(pref.isAdvanced, isTrue);
      expect(pref.isStrictDns, isTrue);

      await api.saveWorkspaceMode(session, 'basic');
      await api.saveLocalRouterDnsMode(session, 'strict');
      final chain = await api.clientChain(session);
      expect(chain.enabled, isTrue);
      expect(chain.entryNodeId, 'node_jp');
      await api.saveClientChain(session, chain);
      final methods = await api.connectionMethods(session);
      expect(methods.single.canActAsEntry, isTrue);
      expect(methods.single.exitPlanOptions.single.id, 'authorized-ss');
      expect(methods.single.fixedPlanId, 'entry-xhttp');
      expect(methods.single.availablePlans.single.id, 'entry-xhttp');
      await api.saveConnectionPlan(session, 'node_jp', 'entry-xhttp');
      expect(adapter.requests.last.method, 'PUT');
      expect(adapter.requests.last.data, {
        'state': 'selected',
        'selected_plan_ids': ['entry-xhttp'],
      });
      await api.saveConnectionPlan(session, 'node_jp', '');
      expect(adapter.requests.last.data, {
        'state': 'default',
        'selected_plan_ids': [],
      });
      final caps = await api.routeCapabilities(session, 'node_jp');
      expect(caps.allowedEgresses, ['direct', 'ph']);
      final choice = await api.saveRouteChoice(
        session,
        'node_jp',
        const MyPlanRouteChoice(
          nodeId: 'node_jp',
          defaultEgress: 'ph',
          enabledPresets: ['ai'],
        ),
      );
      expect(choice.enabledPresets, ['ai']);
    },
  );

  test('falls back to direct Dio only on transport failures', () async {
    final proxyAdapter = _ErrorAdapter(
      (options) => DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      ),
    );
    final directAdapter = _Adapter(
      (_) => _jsonResponse({
        'mapped_user_id': 'mu_1',
        'workspace_mode': 'basic',
        'local_router_dns_mode': 'default',
      }),
    );
    final api = MyPlanApi(
      Dio()..httpClientAdapter = proxyAdapter,
      directDio: Dio()..httpClientAdapter = directAdapter,
    );

    final pref = await api.preferences(session);
    expect(pref.workspaceMode, 'basic');
    expect(proxyAdapter.requests.length, 1);
    expect(directAdapter.requests.length, 1);

    final httpErrorAdapter = _ErrorAdapter(
      (options) => DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        response: Response<void>(requestOptions: options, statusCode: 401),
      ),
    );
    final directUnused = _Adapter((_) => _jsonResponse({}));
    final noFallbackApi = MyPlanApi(
      Dio()..httpClientAdapter = httpErrorAdapter,
      directDio: Dio()..httpClientAdapter = directUnused,
    );
    await expectLater(
      noFallbackApi.preferences(session),
      throwsA(isA<DioException>()),
    );
    expect(directUnused.requests, isEmpty);
  });

  test('subscription URLs must be relative to the configured server', () {
    expect(
      resolveMyPlanSubscriptionUrl(
        Uri.parse('https://proxy.example'),
        '/api/v1/profiles/token/mihomo',
      ),
      Uri.parse('https://proxy.example/api/v1/profiles/token/mihomo'),
    );
    for (final value in [
      'https://proxy.example/api/v1/profiles/token/mihomo',
      'https://evil.example/subscription',
      '//evil.example/subscription',
    ]) {
      expect(
        () => resolveMyPlanSubscriptionUrl(
          Uri.parse('https://proxy.example'),
          value,
        ),
        throwsFormatException,
      );
    }
  });

  test('server address allows HTTPS and loopback HTTP only', () {
    expect(
      parseMyPlanServer(' https://proxy.example/ '),
      Uri.parse('https://proxy.example'),
    );
    expect(
      parseMyPlanServer('http://localhost:8000'),
      Uri.parse('http://localhost:8000'),
    );
    for (final value in [
      'http://proxy.example',
      'https://alice@proxy.example',
      'https://proxy.example/base',
      'https://proxy.example/?token=x',
    ]) {
      expect(() => parseMyPlanServer(value), throwsFormatException);
    }
  });

  test('reads and updates extended Tier-1 smart routing contract', () async {
    Object? putPayload;
    final adapter = _Adapter((options) {
      if (options.uri.path == '/api/v1/user/smart-routing' &&
          options.method == 'GET') {
        return _jsonResponse({
          'bypass_managed_node_ips': true,
          'ssh_port22_direct': true,
          'direct_entries': [
            '198.51.100.20',
            '203.0.113.0/24',
            'git.example.com',
            'dev.example.com:2222',
          ],
          'proxy_entries': [
            'forced.example.com',
            '198.51.100.80/28',
          ],
          'stun_policy': 'cn_direct_else_reject',
          'cn_geoip_mode': 'no_resolve',
          'client_ipv6_enabled': true,
          'privacy_check_interval_hours': 6,
          'ai_routes': {
            'anthropic': 'node:node_jp',
            'openai': 'follow_proxy',
            'gemini': 'direct',
            'others': 'reject',
          },
          'updated_at': '2026-11-24T14:00:00Z',
        });
      }
      if (options.uri.path == '/api/v1/user/smart-routing' &&
          options.method == 'PUT') {
        putPayload = options.data;
        return _jsonResponse({
          ...(options.data as Map<String, Object?>),
          'updated_at': '2026-11-24T15:00:00Z',
        });
      }
      throw StateError(
        'Unexpected ${options.method} ${options.uri.path}',
      );
    });
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);

    final loaded = await api.smartRouting(session);
    expect(adapter.requests.first.headers['Authorization'], 'Bearer user-jwt');
    expect(loaded.bypassManagedNodeIps, isTrue);
    expect(loaded.sshPort22Direct, isTrue);
    expect(loaded.directEntries, [
      '198.51.100.20',
      '203.0.113.0/24',
      'git.example.com',
      'dev.example.com:2222',
    ]);
    expect(loaded.proxyEntries, ['forced.example.com', '198.51.100.80/28']);
    expect(loaded.stunPolicy, 'cn_direct_else_reject');
    expect(loaded.cnGeoipMode, 'no_resolve');
    expect(loaded.clientIpv6Enabled, isTrue);
    expect(loaded.privacyCheckIntervalHours, 6);
    expect(loaded.aiRouteOf('anthropic'), 'node:node_jp');
    expect(loaded.aiRouteOf('openai'), 'follow_proxy');
    expect(loaded.aiRouteOf('gemini'), 'direct');
    expect(loaded.aiRouteOf('others'), 'reject');
    expect(loaded.updatedAt, '2026-11-24T14:00:00Z');

    final updated = await api.saveSmartRouting(
      session,
      loaded.copyWith(
        sshPort22Direct: false,
        directEntries: const ['10.20.30.40', 'ssh.corp.internal:2222'],
        proxyEntries: const ['special.example:8443'],
        stunPolicy: 'cn_direct_else_proxy',
        cnGeoipMode: 'strict_geosite_only',
        clientIpv6Enabled: false,
        privacyCheckIntervalHours: 168,
      ),
    );
    expect(adapter.requests.last.method, 'PUT');
    expect(adapter.requests.last.uri.path, '/api/v1/user/smart-routing');
    expect(putPayload, {
      'bypass_managed_node_ips': true,
      'ssh_port22_direct': false,
      'direct_entries': ['10.20.30.40', 'ssh.corp.internal:2222'],
      'proxy_entries': ['special.example:8443'],
      'stun_policy': 'cn_direct_else_proxy',
      'cn_geoip_mode': 'strict_geosite_only',
      'client_ipv6_enabled': false,
      'privacy_check_interval_hours': 168,
      'ai_routes': {
        'anthropic': 'node:node_jp',
        'openai': 'follow_proxy',
        'gemini': 'direct',
        'others': 'reject',
      },
    });
    expect(updated.sshPort22Direct, isFalse);
    expect(updated.proxyEntries, ['special.example:8443']);
    expect(updated.cnGeoipMode, 'strict_geosite_only');
    expect(updated.privacyCheckIntervalHours, 168);
    expect(updated.updatedAt, '2026-11-24T15:00:00Z');
  });

  test('login parses optional 2FA metadata on direct AuthMeResponse', () async {
    final adapter = _Adapter(
      (_) => _jsonResponse({
        'account': {'username': 'alice'},
        'browser_access_jwt': 'browser-jwt',
        'user_access_jwt': 'user-jwt',
        'traffic_plan': null,
        'totp_enabled': true,
        'mfa_verified': true,
        'access_policy': {'mode': 'standard'},
      }),
    );
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);

    final loggedIn = await api.login(
      server: Uri.parse('https://proxy.example'),
      username: 'alice',
      password: 'secret',
    );

    expect(loggedIn.totpEnabled, isTrue);
    expect(loggedIn.mfaVerified, isTrue);
    expect(loggedIn.userAccessToken, 'browser-jwt');
  });

  test(
    'login throws MyPlanMfaRequiredException when mfa_required is true and guards empty token',
    () async {
      final challengeAdapter = _Adapter(
        (_) => _jsonResponse({
          'mfa_required': true,
          'mfa_challenge_token': 'challenge-secret-123',
          'mfa_methods': ['totp', 'recovery_code'],
        }),
      );
      final api = MyPlanApi(Dio()..httpClientAdapter = challengeAdapter);

      MyPlanMfaRequiredException? caught;
      try {
        await api.login(
          server: Uri.parse('https://proxy.example'),
          username: 'alice',
          password: 'secret',
        );
      } on MyPlanMfaRequiredException catch (error) {
        caught = error;
      }

      expect(caught, isNotNull);
      expect(caught!.challenge.server, Uri.parse('https://proxy.example'));
      expect(caught.challenge.username, 'alice');
      expect(caught.challenge.challengeToken, 'challenge-secret-123');
      expect(caught.challenge.methods, ['totp', 'recovery_code']);
      expect(caught.toString(), isNot(contains('challenge-secret-123')));
      expect(
        caught.challenge.toString(),
        isNot(contains('challenge-secret-123')),
      );

      for (final badBody in [
        {'mfa_required': true},
        {'mfa_required': true, 'mfa_challenge_token': ''},
        {'mfa_required': true, 'mfa_challenge_token': null},
      ]) {
        final badApi = MyPlanApi(
          Dio()..httpClientAdapter = _Adapter((_) => _jsonResponse(badBody)),
        );
        await expectLater(
          badApi.login(
            server: Uri.parse('https://proxy.example'),
            username: 'alice',
            password: 'secret',
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('verifyTwoFactorLogin sends exact payload and parses MyPlanSession', () async {
    final adapter = _Adapter(
      (_) => _jsonResponse({
        'account': {'username': 'alice'},
        'browser_access_jwt': 'browser-2fa-jwt',
        'user_access_jwt': 'user-2fa-jwt',
        'traffic_plan': {
          'id': 'pro-1t',
          'label': '1T 套餐',
          'period_quota_bytes': 1099511627776,
        },
        'totp_enabled': true,
        'mfa_verified': true,
      }),
    );
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
    final cancelToken = CancelToken();

    final loggedIn = await api.verifyTwoFactorLogin(
      server: Uri.parse('https://proxy.example'),
      challengeToken: 'mfa-tok-1',
      code: '123456',
      cancelToken: cancelToken,
    );

    expect(adapter.requests.single.method, 'POST');
    expect(adapter.requests.single.uri.path, '/api/v1/auth/login/2fa');
    expect(adapter.requests.single.cancelToken, cancelToken);
    expect(adapter.requests.single.data, {
      'mfa_challenge_token': 'mfa-tok-1',
      'code': '123456',
    });
    expect(loggedIn.username, 'alice');
    expect(loggedIn.userAccessToken, 'browser-2fa-jwt');
    expect(loggedIn.plan?.id, 'pro-1t');
    expect(loggedIn.totpEnabled, isTrue);
    expect(loggedIn.mfaVerified, isTrue);
  });

  test('verifyTwoFactorLogin classifies 401, 429, and server/network failures safely', () async {
    Future<MyPlanAuthException> captureAuthError({
      required int statusCode,
      required Object body,
    }) async {
      final adapter = _ErrorAdapter(
        (options) => DioException(
          requestOptions: options,
          type: DioExceptionType.badResponse,
          response: Response<Object?>(
            requestOptions: options,
            statusCode: statusCode,
            data: body,
          ),
        ),
      );
      final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
      try {
        await api.verifyTwoFactorLogin(
          server: Uri.parse('https://proxy.example'),
          challengeToken: 'secret-challenge-token',
          code: '999999',
        );
        fail('Expected MyPlanAuthException');
      } on MyPlanAuthException catch (error) {
        expect(error.toString(), isNot(contains('secret-challenge-token')));
        expect(error.toString(), isNot(contains('999999')));
        return error;
      }
    }

    final invalidCodeError = await captureAuthError(
      statusCode: 401,
      body: {'error': 'totp_auth_failed'},
    );
    expect(invalidCodeError.kind, MyPlanAuthFailureKind.invalidTotpCode);
    expect(invalidCodeError.errorCode, 'totp_auth_failed');
    expect(invalidCodeError.statusCode, 401);

    final malformedCodeError = await captureAuthError(
      statusCode: 400,
      body: {'error': 'invalid_totp_code'},
    );
    expect(malformedCodeError.kind, MyPlanAuthFailureKind.invalidTotpCode);
    expect(malformedCodeError.errorCode, 'invalid_totp_code');
    expect(malformedCodeError.statusCode, 400);

    final expiredChallengeError = await captureAuthError(
      statusCode: 401,
      body: {'error': 'unauthorized'},
    );
    expect(expiredChallengeError.kind, MyPlanAuthFailureKind.invalidTotpCode);
    expect(expiredChallengeError.errorCode, 'unauthorized');

    final rateLimitedError = await captureAuthError(
      statusCode: 429,
      body: {'error': 'totp_rate_limited'},
    );
    expect(rateLimitedError.kind, MyPlanAuthFailureKind.rateLimited);
    expect(rateLimitedError.errorCode, 'totp_rate_limited');
    expect(rateLimitedError.statusCode, 429);

    final serverError = await captureAuthError(
      statusCode: 503,
      body: {'error': 'service_unavailable'},
    );
    expect(serverError.kind, MyPlanAuthFailureKind.networkOrServer);
    expect(serverError.statusCode, 503);

    final networkApi = MyPlanApi(
      Dio()
        ..httpClientAdapter = _ErrorAdapter(
          (options) => DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ),
        ),
    );
    await expectLater(
      networkApi.verifyTwoFactorLogin(
        server: Uri.parse('https://proxy.example'),
        challengeToken: 'tok',
        code: '123456',
      ),
      throwsA(
        isA<MyPlanAuthException>().having(
          (e) => e.kind,
          'kind',
          MyPlanAuthFailureKind.networkOrServer,
        ),
      ),
    );
  });

  test('login preserves DioException on HTTP 401 without 2FA', () async {
    final api = MyPlanApi(
      Dio()
        ..httpClientAdapter = _ErrorAdapter(
          (options) => DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response<Object?>(
              requestOptions: options,
              statusCode: 401,
              data: {'error': 'invalid_credentials'},
            ),
          ),
        ),
    );

    await expectLater(
      api.login(
        server: Uri.parse('https://proxy.example'),
        username: 'alice',
        password: 'wrong',
      ),
      throwsA(isA<DioException>()),
    );
  });

  test('routingTree and saveRoutingTree call /api/v1/user/routing-tree with bearer token', () async {
    final adapter = _Adapter((options) {
      if (options.method == 'GET') {
        return ResponseBody.fromString(
          jsonEncode({
            'default_outbound_id': 'ob-main',
            'cf_policy': {
              'effective_mode': 'opt_in',
              'global_mode': 'opt_in',
              'node_modes': {'edge_jp': 'opt_in'},
            },
            'outbound_profiles': [
              {
                'id': 'ob-main',
                'name': 'JP 主线',
                'entry_kind': 'managed',
                'entry_id': 'edge_jp',
                'protocol': 'xhttp-cf',
                'exit_mode': 'direct',
              },
              {
                'id': 'ob-ai',
                'name': 'US WARP',
                'entry_kind': 'managed',
                'entry_id': 'edge_us',
                'protocol': 'mieru',
                'exit_mode': 'warp',
              },
              {
                'id': 'ob-work',
                'name': 'JP -> SG 落地',
                'entry_kind': 'managed',
                'entry_id': 'edge_jp',
                'protocol': 'xhttp-h3',
                'exit_mode': 'egress',
                'exit_kind': 'managed',
                'exit_id': 'egress_sg',
              },
            ],
            'scenes': {
              'AI-OpenAI': {
                'action': 'custom',
                'outbound_id': 'ob-ai',
              },
            },
            'anthropic_guard': {
              'status': 'blocked_unsafe',
              'auto_blocked': true,
              'reason': '未配置安全独占落地',
              'effective_action': 'reject',
            },
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      return ResponseBody.fromString(
        jsonEncode({
          ...(options.data as Map<String, Object?>),
          'anthropic_guard': {
            'status': 'safe',
            'auto_blocked': false,
            'effective_action': 'proxy',
          },
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
    final session = MyPlanSession(
      server: Uri.parse('https://panel.example'),
      username: 'alice',
      userAccessToken: 'tok-tree',
      plan: null,
    );

    final loaded = await api.routingTree(session);
    expect(loaded.defaultOutboundId, 'ob-main');
    expect(loaded.cfPolicy.effectiveMode, 'opt_in');
    expect(loaded.defaultOutbound?.protocol, 'xhttp-cf');
    expect(loaded.sceneOf('AI-OpenAI').action, 'custom');
    expect(loaded.sceneOf('AI-OpenAI').outboundId, 'ob-ai');
    expect(loaded.anthropicGuard.autoBlocked, isTrue);
    expect(loaded.anthropicGuard.reason, '未配置安全独占落地');
    expect(adapter.requests.first.uri.path, '/api/v1/user/routing-tree');
    expect(
      adapter.requests.first.headers['Authorization'],
      'Bearer tok-tree',
    );

    final updated = loaded.withScene(
      'GitHub',
      const MyPlanSceneRoute(
        action: 'custom',
        outboundId: 'ob-work',
      ),
    );
    final saved = await api.saveRoutingTree(session, updated);
    expect(saved.sceneOf('GitHub').action, 'custom');
    expect(saved.sceneOf('GitHub').outboundId, 'ob-work');
    expect(saved.outboundById('ob-work')?.exitMode, 'egress');
    expect(saved.outboundById('ob-work')?.exitId, 'egress_sg');
    expect(saved.orderedSceneKeys, myPlanRoutingTreeSceneKeys);
    expect(saved.orderedSceneKeys, hasLength(15));
    expect(saved.orderedSceneKeys, contains('YouTube'));
    expect(saved.orderedSceneKeys, isNot(contains('Apple')));
    expect(saved.orderedSceneKeys, isNot(contains('Microsoft')));
    expect(saved.sceneOf('AdBlock').action, 'reject');
    expect(saved.sceneOf('CN-Direct').action, 'direct');
    final putBody = adapter.requests.last.data as Map<String, Object?>;
    expect(putBody.containsKey('preset'), isFalse);
    expect(putBody.containsKey('anthropic_guard'), isFalse);
    expect(adapter.requests.last.method, 'PUT');
    expect(adapter.requests.last.uri.path, '/api/v1/user/routing-tree');
  });

  test('externalNodes CRUD endpoints support list, create, update, and delete', () async {
    final adapter = _Adapter((options) {
      if (options.method == 'GET' &&
          options.uri.path == '/api/v1/user/external-nodes') {
        return _jsonResponse({
          'items': [
            {
              'id': 'ext_1',
              'name': 'Tokyo Hy2',
              'protocol': 'hysteria2',
              'server': 'hy2.example.com',
              'port': 443,
              'can_act_as_egress': true,
              'params': {'sni': 'hy2.example.com', 'hy2_up_mbps': 100},
              'has_credentials': true,
              'credential_hint': '***abcd',
            },
          ],
        });
      }
      if (options.method == 'POST' &&
          options.uri.path == '/api/v1/user/external-nodes') {
        return ResponseBody.fromString(
          jsonEncode({
            'id': 'ext_new',
            'name': 'Home SOCKS5',
            'protocol': 'socks5',
            'server': 'home.example.com',
            'port': 1080,
            'can_act_as_egress': true,
            'params': {'tls': false},
            'has_credentials': true,
            'credential_hint': 'user***',
          }),
          201,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      if (options.method == 'PUT' &&
          options.uri.path == '/api/v1/user/external-nodes/ext_new') {
        return _jsonResponse({
          'id': 'ext_new',
          'name': 'Home SOCKS5 Updated',
          'protocol': 'socks5',
          'server': 'home.example.com',
          'port': 1081,
          'can_act_as_egress': false,
          'params': {'tls': false},
          'has_credentials': true,
          'credential_hint': 'user***',
        });
      }
      if (options.method == 'DELETE' &&
          options.uri.path == '/api/v1/user/external-nodes/ext_new') {
        return _jsonResponse({'deleted': true});
      }
      throw StateError('Unexpected ${options.method} ${options.uri.path}');
    });
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
    final session = MyPlanSession(
      server: Uri.parse('https://panel.example'),
      username: 'alice',
      userAccessToken: 'tok-ext',
      plan: null,
    );

    final listed = await api.listExternalNodes(session);
    expect(listed, hasLength(1));
    expect(listed.first.id, 'ext_1');
    expect(listed.first.params.hy2UpMbps, 100);
    expect(listed.first.hasCredentials, isTrue);

    final created = await api.createExternalNode(
      session,
      const MyPlanExternalNodeInput(
        name: 'Home SOCKS5',
        protocol: 'socks5',
        server: 'home.example.com',
        port: 1080,
        canActAsEgress: true,
        credentials: MyPlanExternalNodeCredentialsInput(
          username: 'alice',
          password: 'secret',
        ),
      ),
    );
    expect(created.id, 'ext_new');
    final postBody = adapter.requests[1].data as Map<String, Object?>;
    expect(postBody['protocol'], 'socks5');
    expect((postBody['credentials'] as Map)['username'], 'alice');

    final updated = await api.updateExternalNode(
      session,
      'ext_new',
      const MyPlanExternalNodeInput(
        name: 'Home SOCKS5 Updated',
        protocol: 'socks5',
        server: 'home.example.com',
        port: 1081,
        canActAsEgress: false,
      ),
    );
    expect(updated.port, 1081);
    expect(updated.canActAsEgress, isFalse);

    await api.deleteExternalNode(session, 'ext_new');
    expect(adapter.requests.last.method, 'DELETE');
  });

  test('runs and retrieves latest server privacy audit contract', () async {
    final adapter = _Adapter((options) {
      if (options.uri.path == '/api/v1/user/privacy-audit' &&
          options.method == 'POST') {
        return _jsonResponse({
          'id': 'pa_12345',
          'has_report': true,
          'overall_status': 'warn',
          'checked_at': '2026-12-02T10:00:00Z',
          'interval_hours': 24,
          'hosted_rules_ready': true,
          'client_ipv6_enabled': false,
          'stun_policy': 'direct_all',
          'cn_geoip_mode': 'standard',
          'node_count': 3,
          'checks': [
            {
              'id': 'stun_isolation',
              'title': 'STUN / WebRTC 隔离',
              'status': 'warn',
              'summary': '当前 STUN 策略为 direct_all',
            },
          ],
        });
      }
      if (options.uri.path == '/api/v1/user/privacy-audit/latest' &&
          options.method == 'GET') {
        return _jsonResponse({
          'id': '',
          'has_report': false,
          'overall_status': 'none',
          'interval_hours': 6,
          'hosted_rules_ready': false,
          'client_ipv6_enabled': false,
          'stun_policy': 'cn_direct_else_proxy',
          'cn_geoip_mode': 'no_resolve',
          'node_count': 0,
          'checks': const [],
        });
      }
      throw StateError('Unexpected ${options.method} ${options.uri.path}');
    });
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);

    final latest = await api.latestPrivacyAudit(session);
    expect(latest.hasReport, isFalse);
    expect(latest.overallStatus, 'none');
    expect(latest.intervalHours, 6);
    expect(latest.cnGeoipMode, 'no_resolve');

    final audit = await api.runPrivacyAudit(session);
    expect(adapter.requests.last.method, 'POST');
    expect(adapter.requests.last.uri.path, '/api/v1/user/privacy-audit');
    expect(audit.id, 'pa_12345');
    expect(audit.hasReport, isTrue);
    expect(audit.overallStatus, 'warn');
    expect(audit.hostedRulesReady, isTrue);
    expect(audit.nodeCount, 3);
    expect(audit.checks.single.id, 'stun_isolation');
    expect(audit.checks.single.status, 'warn');
  });

  test('dashboard parses quota_protection_state and evaluates 3-tier thresholds', () async {
    final adapter = _Adapter(
      (_) => _jsonResponse({
        'usage': {
          'period_used_billable_bytes': 1024,
          'period_start': '2026-12-01T00:00:00Z',
          'period_end': '2027-01-01T00:00:00Z',
          'reset_mode': 'monthly_fixed_day',
        },
        'subscription_urls': {'mihomo': '/sub/token/mihomo.yaml'},
        'nodes': [
          {
            'node_id': 'node_ok',
            'name': 'OK Node',
            'role': 'edge',
            'health_summary': 'good',
            'traffic_percent': 42.0,
          },
          {
            'node_id': 'node_warn',
            'name': 'Warn Node',
            'role': 'edge',
            'health_summary': 'good',
            'traffic_percent': 78.0,
          },
          {
            'node_id': 'node_throttled',
            'name': 'Throttled Node',
            'role': 'edge',
            'health_summary': 'good',
            'traffic_percent': 55.0,
            'quota_protection_state': 'throttled',
          },
          {
            'node_id': 'node_hard',
            'name': 'Hard Protected Node',
            'role': 'egress',
            'health_summary': 'good',
            'quota_protection_state': 'hard_protect',
          },
        ],
      }),
    );
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
    final dashboard = await api.dashboard(session);

    expect(dashboard.usage.edgeRawBytes, 0);
    expect(dashboard.usage.edgeBillableBytes, 0);
    expect(dashboard.usage.egressRawBytes, 0);
    expect(dashboard.usage.egressBillableBytes, 0);
    expect(dashboard.nodes[0].quotaProtectionState, '');
    expect(dashboard.nodes[0].isQuotaProtected, isFalse);
    expect(dashboard.nodes[1].quotaProtectionState, '');
    expect(dashboard.nodes[2].quotaProtectionState, 'throttled');
    expect(dashboard.nodes[2].isQuotaProtected, isTrue);
    expect(dashboard.nodes[2].protectionStatusLabel(isZh: true), '限速');
    expect(dashboard.nodes[3].quotaProtectionState, 'hard_protect');
    expect(dashboard.nodes[3].isQuotaProtected, isTrue);
    expect(dashboard.nodes[3].hasTelemetry, isTrue);
    expect(dashboard.nodes[3].protectionStatusLabel(isZh: true), '熔断');

    final cs = seededColorScheme(
      seedColor: const Color(0xFF2196F3),
      brightness: Brightness.light,
    );
    expect(
      MyPlanTrafficThreshold.tierOf(trafficPercent: 69.9),
      MyPlanTrafficTier.normal,
    );
    expect(
      MyPlanTrafficThreshold.colorFor(cs, trafficPercent: 69.9),
      cs.onSurfaceVariant,
    );
    expect(
      MyPlanTrafficThreshold.tierOf(trafficPercent: 70.0),
      MyPlanTrafficTier.warn,
    );
    expect(
      MyPlanTrafficThreshold.tierOf(trafficPercent: 89.9),
      MyPlanTrafficTier.warn,
    );
    expect(
      MyPlanTrafficThreshold.colorFor(cs, trafficPercent: 80.0),
      cs.warning,
    );
    expect(
      MyPlanTrafficThreshold.tierOf(trafficPercent: 90.0),
      MyPlanTrafficTier.danger,
    );
    expect(
      MyPlanTrafficThreshold.colorFor(cs, trafficPercent: 90.0),
      cs.error,
    );
    expect(
      MyPlanTrafficThreshold.colorForNode(dashboard.nodes[2], cs),
      cs.error,
    );
    expect(
      MyPlanTrafficThreshold.colorForNode(dashboard.nodes[3], cs),
      cs.error,
    );
  });

  test('fetchUserTrafficBreakdown parses payload safely and returns null on 404/501', () async {
    final adapter = _Adapter(
      (_) => _jsonResponse({
        'period_start': '2026-12-01T00:00:00Z',
        'period_end': '2027-01-01T00:00:00Z',
        'quota_bytes': 214748364800,
        'used_bytes': 73400320000,
        'remaining_bytes': 141348044800,
        'used_percent': 34.2,
        'segments': [
          {
            'key': 'node:node_jp',
            'node_id': 'node_jp',
            'label': 'JP-Tokyo-01',
            'kind': 'node',
            'bytes': 45200000000,
            'percent': 21.0,
            'uplink_bytes': 5200000000,
            'downlink_bytes': 40000000000,
            'protocols': [
              {'protocol': 'xhttp', 'bytes': 41000000000},
            ],
          },
          'ignored_malformed_entry',
        ],
      }),
    );
    final api = MyPlanApi(Dio()..httpClientAdapter = adapter);
    final cancelToken = CancelToken();
    final breakdown = await api.fetchUserTrafficBreakdown(
      session,
      cancelToken: cancelToken,
    );

    expect(adapter.requests.single.method, 'GET');
    expect(adapter.requests.single.uri.path, '/api/v1/user/traffic-breakdown');
    expect(adapter.requests.single.cancelToken, cancelToken);
    expect(breakdown, isNotNull);
    expect(breakdown!.quotaBytes, 214748364800);
    expect(breakdown.usedBytes, 73400320000);
    expect(breakdown.remainingBytes, 141348044800);
    expect(breakdown.usedPercent, 34.2);
    expect(breakdown.segments, hasLength(1));
    final jp = breakdown.segments.single;
    expect(jp.key, 'node:node_jp');
    expect(jp.nodeId, 'node_jp');
    expect(jp.label, 'JP-Tokyo-01');
    expect(jp.uplinkBytes, 5200000000);
    expect(jp.downlinkBytes, 40000000000);
    expect(jp.protocols.single.protocol, 'xhttp');
    expect(jp.protocols.single.bytes, 41000000000);

    // Older server 404 returns null gracefully via DioException or direct status.
    final notFoundErrorApi = MyPlanApi(
      Dio()
        ..httpClientAdapter = _ErrorAdapter(
          (options) => DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response(requestOptions: options, statusCode: 404),
          ),
        ),
    );
    expect(await notFoundErrorApi.fetchUserTrafficBreakdown(session), isNull);

    final notImplAdapter = _Adapter(
      (_) => _jsonResponse({'error': 'not_implemented'}, statusCode: 501),
    );
    final notImplApi = MyPlanApi(Dio()..httpClientAdapter = notImplAdapter);
    expect(await notImplApi.fetchUserTrafficBreakdown(session), isNull);
  });

  test('fetchUserTrafficBreakdown parses used_raw_bytes, is_billable_weighted, and null quota_bytes', () async {
    final weightedAdapter = _Adapter(
      (_) => _jsonResponse({
        'period_start': '2026-12-01T00:00:00Z',
        'period_end': '2027-01-01T00:00:00Z',
        'quota_bytes': null,
        'used_bytes': 64424509440,
        'used_raw_bytes': 32212254720,
        'is_billable_weighted': true,
        'remaining_bytes': null,
        'used_percent': 0,
        'segments': const [],
      }),
    );
    final weightedApi = MyPlanApi(Dio()..httpClientAdapter = weightedAdapter);
    final weighted = await weightedApi.fetchUserTrafficBreakdown(session);
    expect(weighted, isNotNull);
    expect(weighted!.quotaBytes, isNull);
    expect(weighted.hasQuota, isFalse);
    expect(weighted.usedBytes, 64424509440);
    expect(weighted.usedRawBytes, 32212254720);
    expect(weighted.isBillableWeighted, isTrue);
    expect(
      MyPlanTrafficBreakdown.fromJson(weighted.toJson()),
      weighted,
    );

    final unweighted = MyPlanTrafficBreakdown.fromJson({
      'period_start': '2026-12-01T00:00:00Z',
      'period_end': '2027-01-01T00:00:00Z',
      'used_bytes': 1024,
    });
    expect(unweighted.usedRawBytes, isNull);
    expect(unweighted.isBillableWeighted, isFalse);
  });
}
