import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/profile_api.dart';
import 'package:fl_clash/my_plan/profile_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _ThrowingAdapter implements HttpClientAdapter {
  _ThrowingAdapter(this.builder);

  final DioException Function(RequestOptions options) builder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    throw builder(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonResponse(Object body) => ResponseBody.fromString(
  jsonEncode(body),
  200,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  final session = MyPlanSession(
    server: Uri.parse('https://panel.example'),
    username: 'alice',
    userAccessToken: 'jwt-token',
    plan: null,
  );

  const sampleProfile = MyPlanRoutingProfile(
    id: 'prof_1',
    slug: 'default',
    name: '默认分流',
    schemaVersion: 1,
    isDefault: true,
    rules: [
      MyPlanRoutingProfileRule(
        id: 'r1',
        type: 'DOMAIN-SUFFIX',
        value: 'openai.com',
        action: 'AI-OpenAI',
      ),
    ],
  );

  test('calls all 6 routing-profiles endpoints with expected paths, methods, and auth headers', () async {
    final adapter = _MockAdapter((options) {
      return switch ((options.method, options.uri.path)) {
        ('GET', '/api/v1/user/routing-profiles') => _jsonResponse({
          'items': [sampleProfile.toJson()],
        }),
        ('POST', '/api/v1/user/routing-profiles') => _jsonResponse({
          'profile': sampleProfile.copyWith(slug: 'dev', name: 'Dev').toJson(),
        }),
        ('PUT', '/api/v1/user/routing-profiles/dev') => _jsonResponse(
          sampleProfile.copyWith(slug: 'dev', name: 'Dev Updated').toJson(),
        ),
        ('GET', '/api/v1/user/routing-profiles/dev/export') => _jsonResponse(
          sampleProfile.copyWith(slug: 'dev', name: 'Dev Updated').toJson(),
        ),
        ('POST', '/api/v1/user/routing-profiles/import') => _jsonResponse(
          sampleProfile.copyWith(slug: 'imported', name: 'Imported').toJson(),
        ),
        ('DELETE', '/api/v1/user/routing-profiles/dev') => _jsonResponse({
          'ok': true,
        }),
        _ => throw StateError(
          'Unexpected ${options.method} ${options.uri.path}',
        ),
      };
    });
    final cache = InMemoryProfileCacheStore();
    final api = MyPlanProfileApi(
      Dio()..httpClientAdapter = adapter,
      cacheStore: cache,
    );

    final listed = await api.listProfiles(session);
    expect(listed.fromCache, isFalse);
    expect(listed.profiles.single.slug, 'default');
    expect(adapter.requests.last.headers['Authorization'], 'Bearer jwt-token');

    final created = await api.createProfile(
      session,
      sampleProfile.copyWith(slug: 'dev', name: 'Dev'),
    );
    expect(created.slug, 'dev');

    final updated = await api.updateProfile(
      session,
      'dev',
      created.copyWith(name: 'Dev Updated'),
    );
    expect(updated.name, 'Dev Updated');

    final exported = await api.exportProfile(session, 'dev');
    expect(exported.name, 'Dev Updated');

    final imported = await api.importProfile(
      session,
      sampleProfile.copyWith(slug: 'imported', name: 'Imported'),
    );
    expect(imported.slug, 'imported');

    await api.deleteProfile(session, 'dev');
    final cachedAfterDelete = await api.readCachedProfiles(session);
    expect(cachedAfterDelete?.any((p) => p.slug == 'dev'), isFalse);
    expect(cachedAfterDelete?.any((p) => p.slug == 'imported'), isTrue);
  });

  test('falls back seamlessly to persistent cache when panel is offline, but never swallows 401', () async {
    final cache = InMemoryProfileCacheStore();
    final onlineApi = MyPlanProfileApi(
      Dio()
        ..httpClientAdapter = _MockAdapter(
          (_) => _jsonResponse({
            'items': [sampleProfile.toJson()],
          }),
        ),
      cacheStore: cache,
    );
    await onlineApi.listProfiles(session);

    final offlineApi = MyPlanProfileApi(
      Dio()
        ..httpClientAdapter = _ThrowingAdapter(
          (options) => DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          ),
        ),
      cacheStore: cache,
    );
    final cachedResult = await offlineApi.listProfiles(session);
    expect(cachedResult.fromCache, isTrue);
    expect(cachedResult.profiles.single.slug, 'default');

    final exportedOffline = await offlineApi.exportProfile(session, 'default');
    expect(exportedOffline.slug, 'default');

    final unauthorizedApi = MyPlanProfileApi(
      Dio()
        ..httpClientAdapter = _ThrowingAdapter(
          (options) => DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response<void>(requestOptions: options, statusCode: 401),
          ),
        ),
      cacheStore: cache,
    );
    await expectLater(
      unauthorizedApi.listProfiles(session),
      throwsA(isA<DioException>()),
    );
  });
}
