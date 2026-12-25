import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/http.dart';
import 'package:fl_clash/common/provider_reader.dart';

import 'models.dart';
import 'routing_tree_models.dart';

Dio createMyPlanDirectDio(ProviderReader read) {
  final dio = Dio(BaseOptions(headers: {'User-Agent': browserUa}));
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () {
      final client = HttpClient();
      client.findProxy = (_) => 'DIRECT';
      client.badCertificateCallback = (certificate, host, port) =>
          FlClashHttpOverrides.allowBadCertificateForReader(
            read,
            certificate,
            host,
            port,
          );
      return client;
    },
  );
  return dio;
}

abstract interface class MyPlanRepository {
  Future<MyPlanSession> login({
    required Uri server,
    required String username,
    required String password,
    CancelToken? cancelToken,
  });

  Future<MyPlanSession> verifyTwoFactorLogin({
    required Uri server,
    required String challengeToken,
    required String code,
    CancelToken? cancelToken,
  });

  Future<MyPlanDashboard> dashboard(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanTrafficBreakdown?> fetchUserTrafficBreakdown(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanWorkspacePreference> preferences(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanWorkspacePreference> saveWorkspaceMode(
    MyPlanSession session,
    String workspaceMode, {
    CancelToken? cancelToken,
  });

  Future<MyPlanWorkspacePreference> saveLocalRouterDnsMode(
    MyPlanSession session,
    String dnsMode, {
    CancelToken? cancelToken,
  });

  Future<MyPlanClientChain> clientChain(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<void> saveConnectionPlan(
    MyPlanSession session,
    String nodeId,
    String planId,
  );

  Future<List<MyPlanNodePlans>> connectionMethods(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanClientChain> saveClientChain(
    MyPlanSession session,
    MyPlanClientChain chain, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRouteCapabilities> routeCapabilities(
    MyPlanSession session,
    String nodeId, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRouteChoice> routeChoice(
    MyPlanSession session,
    String nodeId, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRouteChoice> saveRouteChoice(
    MyPlanSession session,
    String nodeId,
    MyPlanRouteChoice choice, {
    CancelToken? cancelToken,
  });

  Future<MyPlanSmartRouting> smartRouting(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanSmartRouting> saveSmartRouting(
    MyPlanSession session,
    MyPlanSmartRouting routing, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRoutingTree> routingTree(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRoutingTree> saveRoutingTree(
    MyPlanSession session,
    MyPlanRoutingTree tree, {
    CancelToken? cancelToken,
  });

  Future<List<MyPlanExternalNode>> listExternalNodes(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanExternalNode> createExternalNode(
    MyPlanSession session,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  });

  Future<MyPlanExternalNode> updateExternalNode(
    MyPlanSession session,
    String id,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  });

  Future<void> deleteExternalNode(
    MyPlanSession session,
    String id, {
    CancelToken? cancelToken,
  });

  Future<MyPlanPrivacyAuditReport> runPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanPrivacyAuditReport> latestPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });
}

Future<Response<T>> sendMyPlanRequest<T>(
  Dio primary,
  Dio? directFallback,
  Future<Response<T>> Function(Dio client) call,
) async {
  try {
    return await call(primary);
  } on DioException catch (error) {
    if (directFallback == null ||
        error.response != null ||
        error.type == DioExceptionType.cancel) {
      rethrow;
    }
    return call(directFallback);
  }
}

Options myPlanAuthOptions(MyPlanSession session) => Options(
  headers: {'Authorization': 'Bearer ${session.userAccessToken}'},
  responseType: ResponseType.json,
);

class MyPlanApi implements MyPlanRepository {
  final Dio _dio;
  final Dio? _directDio;

  const MyPlanApi(this._dio, {Dio? directDio}) : _directDio = directDio;

  Future<Response<T>> _send<T>(
    Future<Response<T>> Function(Dio client) call,
  ) => sendMyPlanRequest(_dio, _directDio, call);

  Options _authOptions(MyPlanSession session) => myPlanAuthOptions(session);

  @override
  Future<MyPlanSession> login({
    required Uri server,
    required String username,
    required String password,
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.postUri<Object?>(
        server.resolve('/api/v1/auth/login'),
        data: {'username': username, 'password': password},
        cancelToken: cancelToken,
        options: Options(
          headers: {'X-Client-Channel': 'flclash'},
          responseType: ResponseType.json,
        ),
      ),
    );
    final body = _map(response.data);
    if (body['mfa_required'] == true) {
      final challengeToken = _optionalString(body['mfa_challenge_token']);
      if (challengeToken == null || challengeToken.isEmpty) {
        throw const FormatException('Missing mfa_challenge_token');
      }
      final rawMethods = body['mfa_methods'];
      final methods = rawMethods is List
          ? [
              for (final item in rawMethods)
                if (item is String && item.isNotEmpty) item,
            ]
          : const <String>[];
      throw MyPlanMfaRequiredException(
        MyPlanMfaChallenge(
          server: server,
          username: username,
          challengeToken: challengeToken,
          methods: List.unmodifiable(methods),
        ),
      );
    }
    return _parseSessionResponse(server, body);
  }

  @override
  Future<MyPlanSession> verifyTwoFactorLogin({
    required Uri server,
    required String challengeToken,
    required String code,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _send(
        (client) => client.postUri<Object?>(
          server.resolve('/api/v1/auth/login/2fa'),
          data: {'mfa_challenge_token': challengeToken, 'code': code},
          cancelToken: cancelToken,
          options: Options(responseType: ResponseType.json),
        ),
      );
      return _parseSessionResponse(server, response.data);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        rethrow;
      }
      throw classifyMyPlanAuthException(error, isTwoFactor: true);
    }
  }

  MyPlanSession _parseSessionResponse(Uri server, Object? data) {
    final body = _map(data, 'session');
    final account = _map(body['account'], 'account');
    if (!body.containsKey('traffic_plan')) {
      throw const FormatException('Missing traffic_plan');
    }
    final rawPlan = body['traffic_plan'];
    final plan = rawPlan == null ? null : _plan(_map(rawPlan, 'traffic_plan'));
    // Horizon checks browser scope on the user dashboard, even for user-only logins.
    final browserAccessJwt = body['browser_access_jwt'];
    final accessToken = browserAccessJwt == null
        ? _string(body['user_access_jwt'], 'user_access_jwt')
        : _string(browserAccessJwt, 'browser_access_jwt');
    return MyPlanSession(
      server: server,
      username: _string(account['username'], 'account.username'),
      userAccessToken: accessToken,
      plan: plan,
      totpEnabled: body['totp_enabled'] == true,
      mfaVerified: body['mfa_verified'] == true,
    );
  }

  @override
  Future<MyPlanDashboard> dashboard(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/dashboard'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    final body = _map(response.data);
    final usage = _map(body['usage']);
    final urls = _map(body['subscription_urls']);
    final mihomoUrl = urls['mihomo'];
    final subscriptionUrl = mihomoUrl is String && mihomoUrl.isNotEmpty
        ? resolveMyPlanSubscriptionUrl(session.server, mihomoUrl)
        : null;
    final rawNodes = body['nodes'];
    final nodes = rawNodes is List
        ? [for (final item in rawNodes) _nodeSummary(_map(item))]
        : const <MyPlanNodeSummary>[];
    return MyPlanDashboard(
      usage: MyPlanUsage(
        periodUsedBillableBytes: _integer(usage['period_used_billable_bytes']),
        periodQuotaBillableBytes: _optionalInteger(
          usage['period_quota_billable_bytes'],
        ),
        periodStart: DateTime.parse(_string(usage['period_start'])),
        periodEnd: DateTime.parse(_string(usage['period_end'])),
        resetMode: _string(usage['reset_mode']),
        resetDay: _optionalInteger(usage['reset_day']),
        edgeRawBytes: _nonNegativeIntegerOrZero(usage['edge_raw_bytes']),
        edgeBillableBytes: _nonNegativeIntegerOrZero(
          usage['edge_billable_bytes'],
        ),
        egressRawBytes: _nonNegativeIntegerOrZero(usage['egress_raw_bytes']),
        egressBillableBytes: _nonNegativeIntegerOrZero(
          usage['egress_billable_bytes'],
        ),
      ),
      mihomoSubscriptionUrl: subscriptionUrl,
      nodes: nodes,
    );
  }

  @override
  Future<MyPlanTrafficBreakdown?> fetchUserTrafficBreakdown(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _send(
        (client) => client.getUri<Object?>(
          session.server.resolve('/api/v1/user/traffic-breakdown'),
          cancelToken: cancelToken,
          options: _authOptions(session),
        ),
      );
      final status = response.statusCode;
      if (status == 404 || status == 405 || status == 501) {
        return null;
      }
      var data = response.data;
      if (data == null) {
        return null;
      }
      if (data is String) {
        final trimmed = data.trimLeft();
        if (trimmed.isEmpty) {
          return null;
        }
        data = jsonDecode(trimmed);
      }
      return MyPlanTrafficBreakdown.fromJson(_map(data));
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        rethrow;
      }
      final status = error.response?.statusCode;
      if (status == 404 || status == 405 || status == 501) {
        return null;
      }
      rethrow;
    }
  }

  @override
  Future<MyPlanWorkspacePreference> preferences(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/preferences'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _workspacePreference(_map(response.data));
  }

  @override
  Future<MyPlanWorkspacePreference> saveWorkspaceMode(
    MyPlanSession session,
    String workspaceMode, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve('/api/v1/user/preferences/workspace-mode'),
        data: {'workspace_mode': workspaceMode},
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _workspacePreference(_map(response.data));
  }

  @override
  Future<MyPlanWorkspacePreference> saveLocalRouterDnsMode(
    MyPlanSession session,
    String dnsMode, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve('/api/v1/user/preferences/local-router-dns'),
        data: {'dns_mode': dnsMode},
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _workspacePreference(_map(response.data));
  }

  @override
  Future<MyPlanClientChain> clientChain(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/client-chain'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _clientChain(_map(response.data));
  }

  @override
  Future<MyPlanClientChain> saveClientChain(
    MyPlanSession session,
    MyPlanClientChain chain, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve('/api/v1/user/client-chain'),
        data: {
          'enabled': chain.enabled,
          'entry_node_id': chain.entryNodeId,
          'entry_plan_id': chain.entryPlanId,
          'exit_node_id': chain.exitNodeId,
          'exit_plan_id': chain.exitPlanId,
        },
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _clientChain(_map(response.data));
  }

  @override
  Future<void> saveConnectionPlan(
    MyPlanSession session,
    String nodeId,
    String planId,
  ) async {
    await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve(
          '/api/v1/user/connection-plans/${Uri.encodeComponent(nodeId)}',
        ),
        data: {
          'state': planId.isEmpty ? 'default' : 'selected',
          'selected_plan_ids': [if (planId.isNotEmpty) planId],
        },
        options: _authOptions(session),
      ),
    );
  }

  @override
  Future<List<MyPlanNodePlans>> connectionMethods(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/connection-methods'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    final body = _map(response.data);
    final items = body['items'];
    if (items is! List) {
      return const [];
    }
    return [for (final item in items) _nodePlans(_map(item))];
  }

  @override
  Future<MyPlanRouteCapabilities> routeCapabilities(
    MyPlanSession session,
    String nodeId, {
    CancelToken? cancelToken,
  }) async {
    final encodedNode = Uri.encodeComponent(nodeId);
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve(
          '/api/v1/user/routing/nodes/$encodedNode/capabilities',
        ),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    final body = _map(response.data);
    final presetsRaw = body['presets'];
    final egressRaw = body['allowed_egresses'];
    return MyPlanRouteCapabilities(
      nodeId: _optionalString(body['node_id']) ?? nodeId,
      presets: presetsRaw is List
          ? [for (final item in presetsRaw) _routePreset(_map(item))]
          : const [],
      allowedEgresses: egressRaw is List
          ? [for (final item in egressRaw) _string(item)]
          : const [],
    );
  }

  @override
  Future<MyPlanRouteChoice> routeChoice(
    MyPlanSession session,
    String nodeId, {
    CancelToken? cancelToken,
  }) async {
    final encodedNode = Uri.encodeComponent(nodeId);
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve(
          '/api/v1/user/routing/nodes/$encodedNode/choice',
        ),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _routeChoice(_map(response.data), nodeId);
  }

  @override
  Future<MyPlanRouteChoice> saveRouteChoice(
    MyPlanSession session,
    String nodeId,
    MyPlanRouteChoice choice, {
    CancelToken? cancelToken,
  }) async {
    final encodedNode = Uri.encodeComponent(nodeId);
    final response = await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve(
          '/api/v1/user/routing/nodes/$encodedNode/choice',
        ),
        data: {
          'default_egress': choice.defaultEgress,
          'enabled_presets': choice.enabledPresets,
        },
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _routeChoice(_map(response.data), nodeId);
  }

  @override
  Future<MyPlanSmartRouting> smartRouting(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/smart-routing'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _smartRouting(_map(response.data));
  }

  @override
  Future<MyPlanSmartRouting> saveSmartRouting(
    MyPlanSession session,
    MyPlanSmartRouting routing, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve('/api/v1/user/smart-routing'),
        data: routing.toPutJson(),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return _smartRouting(_map(response.data));
  }

  @override
  Future<MyPlanRoutingTree> routingTree(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/routing-tree'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return MyPlanRoutingTree.fromJson(_map(response.data));
  }

  @override
  Future<MyPlanRoutingTree> saveRoutingTree(
    MyPlanSession session,
    MyPlanRoutingTree tree, {
    CancelToken? cancelToken,
  }) async {
    // 连接中断时云端可能已保存，交给调用方重读核对，避免换通道重复写入。
    final response = await _dio.putUri<Object?>(
      session.server.resolve('/api/v1/user/routing-tree'),
      data: tree.toPutJson(),
      cancelToken: cancelToken,
      options: _authOptions(session),
    );
    return MyPlanRoutingTree.fromJson(_map(response.data));
  }

  @override
  Future<List<MyPlanExternalNode>> listExternalNodes(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/external-nodes'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    final body = _map(response.data);
    final items = body['items'];
    if (items is! List) {
      return const [];
    }
    return List.unmodifiable([
      for (final item in items) MyPlanExternalNode.fromJson(_map(item)),
    ]);
  }

  @override
  Future<MyPlanExternalNode> createExternalNode(
    MyPlanSession session,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.postUri<Object?>(
        session.server.resolve('/api/v1/user/external-nodes'),
        data: input.toJson(),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return MyPlanExternalNode.fromJson(_map(response.data));
  }

  @override
  Future<MyPlanExternalNode> updateExternalNode(
    MyPlanSession session,
    String id,
    MyPlanExternalNodeInput input, {
    CancelToken? cancelToken,
  }) async {
    final encodedId = Uri.encodeComponent(id.trim());
    final response = await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve('/api/v1/user/external-nodes/$encodedId'),
        data: input.toJson(),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return MyPlanExternalNode.fromJson(_map(response.data));
  }

  @override
  Future<void> deleteExternalNode(
    MyPlanSession session,
    String id, {
    CancelToken? cancelToken,
  }) async {
    final encodedId = Uri.encodeComponent(id.trim());
    await _send(
      (client) => client.deleteUri<Object?>(
        session.server.resolve('/api/v1/user/external-nodes/$encodedId'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
  }

  @override
  Future<MyPlanPrivacyAuditReport> runPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.postUri<Object?>(
        session.server.resolve('/api/v1/user/privacy-audit'),
        data: const <String, Object?>{},
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return MyPlanPrivacyAuditReport.fromJson(_map(response.data));
  }

  @override
  Future<MyPlanPrivacyAuditReport> latestPrivacyAudit(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.getUri<Object?>(
        session.server.resolve('/api/v1/user/privacy-audit/latest'),
        cancelToken: cancelToken,
        options: _authOptions(session),
      ),
    );
    return MyPlanPrivacyAuditReport.fromJson(_map(response.data));
  }
}

MyPlanAuthException classifyMyPlanAuthException(
  DioException error, {
  bool isTwoFactor = false,
}) {
  final statusCode = error.response?.statusCode;
  final errorCode = _extractAuthErrorCode(error.response?.data);
  if (statusCode == 429 || errorCode == 'totp_rate_limited') {
    return MyPlanAuthException(
      kind: MyPlanAuthFailureKind.rateLimited,
      errorCode: errorCode,
      statusCode: statusCode,
    );
  }
  if (errorCode == 'invalid_totp_code' || (isTwoFactor && statusCode == 400)) {
    return MyPlanAuthException(
      kind: MyPlanAuthFailureKind.invalidTotpCode,
      errorCode: errorCode,
      statusCode: statusCode,
    );
  }
  if (statusCode == 401 ||
      errorCode == 'totp_auth_failed' ||
      errorCode == 'unauthorized') {
    return MyPlanAuthException(
      kind: isTwoFactor || errorCode == 'totp_auth_failed'
          ? MyPlanAuthFailureKind.invalidTotpCode
          : MyPlanAuthFailureKind.invalidCredentials,
      errorCode: errorCode,
      statusCode: statusCode,
    );
  }
  return MyPlanAuthException(
    kind: MyPlanAuthFailureKind.networkOrServer,
    errorCode: errorCode,
    statusCode: statusCode,
  );
}

String? _extractAuthErrorCode(Object? data) => _extractJsonField(data, 'error');

String? _extractAuthErrorMessage(Object? data) =>
    _extractJsonField(data, 'message', maxLength: 120);

String? _extractJsonField(Object? data, String key, {int? maxLength}) {
  Object? payload = data;
  if (payload is String) {
    final trimmed = payload.trimLeft();
    if (trimmed.startsWith('{')) {
      try {
        payload = jsonDecode(trimmed);
      } catch (_) {
        return null;
      }
    }
  }
  if (payload is Map) {
    final raw = payload[key];
    if (raw is String) {
      final normalized = _normalizeSingleLine(raw);
      if (normalized.isNotEmpty) {
        if (maxLength != null && normalized.length > maxLength) {
          return '${normalized.substring(0, maxLength)}...';
        }
        return normalized;
      }
    }
  }
  return null;
}

String _normalizeSingleLine(String value) =>
    value.replaceAll(RegExp(r'\s+'), ' ').trim();

String? _sanitizeDioInnerError(DioException error) {
  final raw = error.error ?? error.message;
  if (raw == null) return null;
  var text = _normalizeSingleLine(raw.toString());
  if (text.isEmpty) return null;
  text = text.replaceAll(RegExp(r'https?://\S+'), '[url]');
  const maxLength = 140;
  if (text.length > maxLength) {
    return '${text.substring(0, maxLength)}...';
  }
  return text;
}

String? describeMyPlanErrorDetail(Object error) {
  if (error is DioException) {
    final response = error.response;
    if (response != null) {
      final statusCode = response.statusCode;
      final errorCode = _extractAuthErrorCode(response.data);
      final serverMessage = _extractAuthErrorMessage(response.data);
      final prefix = statusCode != null
          ? (errorCode != null ? 'HTTP $statusCode ($errorCode)' : 'HTTP $statusCode')
          : (errorCode ?? error.type.name);
      if (serverMessage != null && serverMessage != errorCode) {
        return '$prefix: $serverMessage';
      }
      return prefix;
    }
    final inner = _sanitizeDioInnerError(error);
    if (error.type == DioExceptionType.unknown && inner == null) {
      return null;
    }
    return inner != null ? '${error.type.name}: $inner' : error.type.name;
  }
  if (error is FormatException) {
    final msg = _normalizeSingleLine(error.message);
    return msg.isNotEmpty ? '响应解析失败: $msg' : '响应解析失败';
  }
  if (error is MyPlanAuthException) {
    final statusCode = error.statusCode;
    final errorCode = error.errorCode;
    if (statusCode != null && errorCode != null && errorCode.isNotEmpty) {
      return 'HTTP $statusCode ($errorCode)';
    }
    if (statusCode != null) {
      return 'HTTP $statusCode';
    }
    if (errorCode != null && errorCode.isNotEmpty) {
      return errorCode;
    }
    return null;
  }
  return null;
}

Uri resolveMyPlanSubscriptionUrl(Uri server, String value) {
  final relative = Uri.tryParse(value);
  if (relative == null ||
      relative.hasScheme ||
      relative.hasAuthority ||
      relative.path.isEmpty) {
    throw const FormatException('Invalid subscription URL');
  }
  final resolved = server.resolveUri(relative);
  if (resolved.scheme != server.scheme ||
      resolved.host != server.host ||
      resolved.port != server.port ||
      resolved.userInfo.isNotEmpty) {
    throw const FormatException('Subscription URL must be same-origin');
  }
  return resolved;
}

Uri parseMyPlanServer(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.query.isNotEmpty ||
      uri.fragment.isNotEmpty ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw const FormatException('Invalid server address');
  }
  if (uri.scheme == 'https') {
    return uri.replace(path: '');
  }
  if (uri.scheme == 'http' &&
      const {'localhost', '127.0.0.1', '::1'}.contains(uri.host)) {
    return uri.replace(path: '');
  }
  throw const FormatException('Server address must use HTTPS');
}

MyPlanSummary _plan(Map<String, Object?> value) {
  final quota = _integer(
    value['period_quota_bytes'],
    'traffic_plan.period_quota_bytes',
  );
  if (quota <= 0) {
    throw const FormatException('Invalid traffic_plan quota');
  }
  return MyPlanSummary(
    id: _string(value['id'], 'traffic_plan.id'),
    label: _string(value['label'], 'traffic_plan.label'),
    periodQuotaBytes: quota,
  );
}

MyPlanNodeSummary _nodeSummary(Map<String, Object?> value) {
  final rawBandwidth = value['node_bandwidth'];
  final bandwidth = rawBandwidth is Map
      ? Map<String, Object?>.from(rawBandwidth)
      : null;
  final multiplier = value['billing_multiplier_millis'];
  return MyPlanNodeSummary(
    nodeId: _string(value['node_id']),
    name: _string(value['name']),
    role: _optionalString(value['role']) ?? '',
    countryEmoji: _optionalString(value['country_emoji']) ?? '',
    healthSummary: _optionalString(value['health_summary']) ?? '',
    statusText: _optionalString(value['status_text']) ?? '',
    canActAsEntry: value['can_act_as_entry'] != false,
    canActAsEgress: value['can_act_as_egress'] as bool?,
    hasSocks5Egress: value['has_socks5_egress'] == true,
    supportsWarp: value['supports_warp'] == true,
    recentPingMs: _optionalDouble(value['recent_ping_ms']),
    bandwidthUsedBytes:
        bandwidth == null ? null : _optionalInteger(bandwidth['used_bytes']),
    bandwidthQuotaBytes:
        bandwidth == null ? null : _optionalInteger(bandwidth['quota_bytes']),
    trafficPercent: _optionalDouble(value['traffic_percent']),
    quotaProtectionState:
        _optionalString(value['quota_protection_state']) ?? '',
    billingMultiplierMillis: multiplier is int && multiplier > 0
        ? multiplier
        : MyPlanNodeSummary.defaultBillingMultiplierMillis,
  );
}

MyPlanWorkspacePreference _workspacePreference(Map<String, Object?> value) {
  return MyPlanWorkspacePreference(
    mappedUserId: _optionalString(value['mapped_user_id']) ?? '',
    workspaceMode: _optionalString(value['workspace_mode']) ?? 'basic',
    localRouterDnsMode:
        _optionalString(value['local_router_dns_mode']) ?? 'default',
  );
}

MyPlanClientChain _clientChain(Map<String, Object?> value) {
  return MyPlanClientChain(
    enabled: value['enabled'] == true,
    entryNodeId: _optionalString(value['entry_node_id']) ?? '',
    entryPlanId: _optionalString(value['entry_plan_id']) ?? '',
    exitNodeId: _optionalString(value['exit_node_id']) ?? '',
    exitPlanId: _optionalString(value['exit_plan_id']) ?? '',
  );
}

MyPlanNodePlans _nodePlans(Map<String, Object?> value) {
  final selection = value['plan_selection'];
  final exits = value['exit_plan_options'];
  final planList = selection is Map ? selection['plans'] : null;
  final plans = planList is List
      ? [for (final item in planList) _nodePlanOption(_map(item))]
      : const <MyPlanNodePlanOption>[];
  return MyPlanNodePlans(
    nodeId: _string(value['node_id']),
    nodeName: _optionalString(value['node_name']) ?? _string(value['node_id']),
    role: _optionalString(value['role']) ?? '',
    canActAsEntry: value['can_act_as_entry'] != false,
    canActAsEgress: value['can_act_as_egress'] == true,
    hasSocks5Egress: value['has_socks5_egress'] == true,
    fixedPlanId: selection is Map
        ? _optionalString(selection['fixed_plan_id'])
        : null,
    defaultPlanId: selection is Map
        ? _optionalString(selection['default_plan_id'])
        : null,
    followsDefault: selection is Map && selection['state'] == 'default',
    hasMissingPlans:
        selection is Map &&
        selection['missing_plan_ids'] is List &&
        (selection['missing_plan_ids'] as List).isNotEmpty,
    exitPlanOptions: [
      if (exits is List)
        for (final item in exits)
          _nodePlanOption({..._map(item), 'enabled_for_users': true}),
    ],
    plans: plans,
  );
}

MyPlanNodePlanOption _nodePlanOption(Map<String, Object?> value) {
  return MyPlanNodePlanOption(
    id: _string(value['id']),
    label: _optionalString(value['label']) ?? _string(value['id']),
    userProtocol: _optionalString(value['user_protocol']),
    enabledForUsers: value['enabled_for_users'] == true,
    selected: value['selected'] == true,
  );
}

MyPlanRoutePreset _routePreset(Map<String, Object?> value) {
  return MyPlanRoutePreset(
    id: _string(value['id']),
    name: _optionalString(value['name']) ?? _string(value['id']),
    priority: value['priority'] is int ? value['priority'] as int : 0,
    outbound: _optionalString(value['outbound']) ?? '',
  );
}

MyPlanRouteChoice _routeChoice(
  Map<String, Object?> value,
  String fallbackNode,
) {
  final presets = value['enabled_presets'];
  return MyPlanRouteChoice(
    nodeId: _optionalString(value['node_id']) ?? fallbackNode,
    defaultEgress: _optionalString(value['default_egress']) ?? 'direct',
    enabledPresets: presets is List
        ? [for (final item in presets) _string(item)]
        : const [],
  );
}

MyPlanSmartRouting _smartRouting(Map<String, Object?> value) {
  return MyPlanSmartRouting.fromJson(value);
}

Map<String, Object?> _map(Object? value, [String? field]) {
  if (value is! Map) {
    throw FormatException(
      field == null ? 'Invalid server response' : 'Invalid $field map',
    );
  }
  return Map<String, Object?>.from(value);
}

String _string(Object? value, [String? field]) {
  if (value is! String || value.isEmpty) {
    throw FormatException(
      field == null ? 'Invalid server response' : 'Missing or invalid $field',
    );
  }
  return value;
}

String? _optionalString(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is! String) {
    throw const FormatException('Invalid server response');
  }
  return value;
}

int _integer(Object? value, [String? field]) {
  if (value is! int) {
    throw FormatException(
      field == null ? 'Invalid server response' : 'Invalid $field integer',
    );
  }
  return value;
}

int? _optionalInteger(Object? value) {
  return value == null ? null : _integer(value);
}

int _nonNegativeIntegerOrZero(Object? value) =>
    value is int && value >= 0 ? value : 0;

double? _optionalDouble(Object? value) {
  if (value == null) {
    return null;
  }
  if (value is num) {
    return value.toDouble();
  }
  throw const FormatException('Invalid server response');
}
