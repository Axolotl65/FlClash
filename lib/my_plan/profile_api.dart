import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'models.dart';
import 'profile_models.dart';

abstract interface class MyPlanProfileCacheStore {
  Future<String?> readString(String key);
  Future<void> writeString(String key, String value);
  Future<void> remove(String key);
}

class SharedPreferencesProfileCacheStore implements MyPlanProfileCacheStore {
  const SharedPreferencesProfileCacheStore();

  Future<SharedPreferences?> _prefs() async {
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> readString(String key) async {
    try {
      final prefs = await _prefs();
      return prefs?.getString(key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeString(String key, String value) async {
    try {
      final prefs = await _prefs();
      await prefs?.setString(key, value);
    } catch (_) {
      // 忽略测试环境或受限存储失败，避免影响主流程
    }
  }

  @override
  Future<void> remove(String key) async {
    try {
      final prefs = await _prefs();
      await prefs?.remove(key);
    } catch (_) {
      // 忽略异常
    }
  }
}

class InMemoryProfileCacheStore implements MyPlanProfileCacheStore {
  final Map<String, String> _data = {};

  @override
  Future<String?> readString(String key) async => _data[key];

  @override
  Future<void> writeString(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    _data.remove(key);
  }
}

class MyPlanProfileListResult {
  final List<MyPlanRoutingProfile> profiles;
  final bool fromCache;
  final DateTime? cachedAt;
  final String? fallbackReason;

  const MyPlanProfileListResult({
    required this.profiles,
    this.fromCache = false,
    this.cachedAt,
    this.fallbackReason,
  });
}

abstract interface class MyPlanProfileRepository {
  Future<MyPlanProfileListResult> listProfiles(
    MyPlanSession session, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRoutingProfile> createProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRoutingProfile> updateProfile(
    MyPlanSession session,
    String slug,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  });

  Future<void> deleteProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRoutingProfile> exportProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  });

  Future<MyPlanRoutingProfile> importProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  });

  Future<List<MyPlanRoutingProfile>?> readCachedProfiles(MyPlanSession session);

  Future<void> writeCachedProfiles(
    MyPlanSession session,
    List<MyPlanRoutingProfile> profiles,
  );
}

class MyPlanProfileApi implements MyPlanProfileRepository {
  final Dio _dio;
  final Dio? _directDio;
  final MyPlanProfileCacheStore _cacheStore;

  const MyPlanProfileApi(
    this._dio, {
    Dio? directDio,
    MyPlanProfileCacheStore cacheStore =
        const SharedPreferencesProfileCacheStore(),
  }) : _directDio = directDio,
       _cacheStore = cacheStore;

  Future<Response<T>> _send<T>(
    Future<Response<T>> Function(Dio client) call,
  ) => sendMyPlanRequest(_dio, _directDio, call);

  String _cacheKey(MyPlanSession session) {
    final raw = '${session.server.authority}_${session.username}';
    final safe = raw.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return 'my_plan_routing_profiles_v1_$safe';
  }

  bool _shouldFallbackToCache(DioException error) {
    if (error.type == DioExceptionType.cancel) {
      return false;
    }
    final statusCode = error.response?.statusCode;
    if (statusCode == null) {
      return true;
    }
    return statusCode >= 500;
  }

  @override
  Future<MyPlanProfileListResult> listProfiles(
    MyPlanSession session, {
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _send(
        (client) => client.getUri<Object?>(
          session.server.resolve('/api/v1/user/routing-profiles'),
          cancelToken: cancelToken,
          options: myPlanAuthOptions(session),
        ),
      );
      final profiles = _parseProfileList(response.data);
      await writeCachedProfiles(session, profiles);
      return MyPlanProfileListResult(profiles: profiles);
    } on DioException catch (error) {
      if (_shouldFallbackToCache(error)) {
        final cached = await _readCachedPayload(session);
        if (cached != null) {
          return MyPlanProfileListResult(
            profiles: cached.profiles,
            fromCache: true,
            cachedAt: cached.cachedAt,
            fallbackReason: '面板暂时离线，已回退本地缓存配置',
          );
        }
      }
      rethrow;
    }
  }

  @override
  Future<MyPlanRoutingProfile> createProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.postUri<Object?>(
        session.server.resolve('/api/v1/user/routing-profiles'),
        data: profile.toJson(),
        cancelToken: cancelToken,
        options: myPlanAuthOptions(session),
      ),
    );
    final created = _parseSingleProfile(response.data);
    await _upsertCacheItem(session, created);
    return created;
  }

  @override
  Future<MyPlanRoutingProfile> updateProfile(
    MyPlanSession session,
    String slug,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async {
    final encodedSlug = Uri.encodeComponent(slug);
    final response = await _send(
      (client) => client.putUri<Object?>(
        session.server.resolve('/api/v1/user/routing-profiles/$encodedSlug'),
        data: profile.toJson(),
        cancelToken: cancelToken,
        options: myPlanAuthOptions(session),
      ),
    );
    final updated = _parseSingleProfile(response.data);
    await _upsertCacheItem(session, updated, oldSlug: slug);
    return updated;
  }

  @override
  Future<void> deleteProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  }) async {
    final encodedSlug = Uri.encodeComponent(slug);
    await _send(
      (client) => client.deleteUri<Object?>(
        session.server.resolve('/api/v1/user/routing-profiles/$encodedSlug'),
        cancelToken: cancelToken,
        options: myPlanAuthOptions(session),
      ),
    );
    final cached = await readCachedProfiles(session);
    if (cached != null) {
      await writeCachedProfiles(
        session,
        cached.where((item) => item.slug != slug).toList(),
      );
    }
  }

  @override
  Future<MyPlanRoutingProfile> exportProfile(
    MyPlanSession session,
    String slug, {
    CancelToken? cancelToken,
  }) async {
    final encodedSlug = Uri.encodeComponent(slug);
    try {
      final response = await _send(
        (client) => client.getUri<Object?>(
          session.server.resolve(
            '/api/v1/user/routing-profiles/$encodedSlug/export',
          ),
          cancelToken: cancelToken,
          options: myPlanAuthOptions(session),
        ),
      );
      return _parseSingleProfile(response.data);
    } on DioException catch (error) {
      if (_shouldFallbackToCache(error)) {
        final cached = await readCachedProfiles(session);
        if (cached != null) {
          for (final item in cached) {
            if (item.slug == slug) {
              return item;
            }
          }
        }
      }
      rethrow;
    }
  }

  @override
  Future<MyPlanRoutingProfile> importProfile(
    MyPlanSession session,
    MyPlanRoutingProfile profile, {
    CancelToken? cancelToken,
  }) async {
    final response = await _send(
      (client) => client.postUri<Object?>(
        session.server.resolve('/api/v1/user/routing-profiles/import'),
        data: profile.toJson(),
        cancelToken: cancelToken,
        options: myPlanAuthOptions(session),
      ),
    );
    final imported = _parseSingleProfile(response.data);
    await _upsertCacheItem(session, imported);
    return imported;
  }

  @override
  Future<List<MyPlanRoutingProfile>?> readCachedProfiles(
    MyPlanSession session,
  ) async {
    final payload = await _readCachedPayload(session);
    return payload?.profiles;
  }

  @override
  Future<void> writeCachedProfiles(
    MyPlanSession session,
    List<MyPlanRoutingProfile> profiles,
  ) async {
    final payload = {
      'cached_at': DateTime.now().toUtc().toIso8601String(),
      'profiles': [for (final item in profiles) item.toJson()],
    };
    await _cacheStore.writeString(_cacheKey(session), jsonEncode(payload));
  }

  Future<({List<MyPlanRoutingProfile> profiles, DateTime? cachedAt})?>
  _readCachedPayload(MyPlanSession session) async {
    final raw = await _cacheStore.readString(_cacheKey(session));
    if (raw == null || raw.trim().isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      final map = Map<String, Object?>.from(decoded);
      final profilesRaw = map['profiles'];
      if (profilesRaw is! List) {
        return null;
      }
      final profiles = <MyPlanRoutingProfile>[
        for (final item in profilesRaw)
          if (item is Map)
            MyPlanRoutingProfile.fromJson(Map<String, Object?>.from(item)),
      ];
      final cachedAtRaw = map['cached_at'];
      final cachedAt = cachedAtRaw is String
          ? DateTime.tryParse(cachedAtRaw)
          : null;
      return (
        profiles: List<MyPlanRoutingProfile>.unmodifiable(profiles),
        cachedAt: cachedAt,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _upsertCacheItem(
    MyPlanSession session,
    MyPlanRoutingProfile next, {
    String? oldSlug,
  }) async {
    final existing = await readCachedProfiles(session) ?? const [];
    final updatedList = <MyPlanRoutingProfile>[];
    var replaced = false;
    for (final item in existing) {
      final target = next.isDefault
          ? item.copyWith(isDefault: false)
          : item;
      if (item.slug == next.slug || (oldSlug != null && item.slug == oldSlug)) {
        if (!replaced) {
          updatedList.add(next);
          replaced = true;
        }
      } else {
        updatedList.add(target);
      }
    }
    if (!replaced) {
      updatedList.add(next);
    }
    await writeCachedProfiles(session, updatedList);
  }

  List<MyPlanRoutingProfile> _parseProfileList(Object? data) {
    final List<Object?> rawItems;
    if (data is List) {
      rawItems = List<Object?>.from(data);
    } else if (data is Map) {
      final map = Map<String, Object?>.from(data);
      final candidate = map['items'] ?? map['profiles'] ?? map['data'];
      if (candidate is! List) {
        throw const FormatException('服务器返回的 Profile 列表格式无效');
      }
      rawItems = List<Object?>.from(candidate);
    } else {
      throw const FormatException('服务器返回的 Profile 列表响应无效');
    }
    return List<MyPlanRoutingProfile>.unmodifiable([
      for (final item in rawItems) _parseSingleProfile(item),
    ]);
  }

  MyPlanRoutingProfile _parseSingleProfile(Object? data) {
    if (data is String) {
      return MyPlanRoutingProfile.fromImportJsonString(data);
    }
    if (data is! Map) {
      throw const FormatException('服务器返回的 Profile 数据格式无效');
    }
    final map = Map<String, Object?>.from(data);
    final nested = map['profile'];
    final target = nested is Map ? Map<String, Object?>.from(nested) : map;
    return MyPlanRoutingProfile.fromJson(target);
  }
}
