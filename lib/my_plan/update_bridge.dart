import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/file.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'l10n.dart';
import 'models.dart';
import 'state.dart';

final class MyPlanUpdateException implements Exception {
  final String message;

  const MyPlanUpdateException(this.message);

  @override
  String toString() => message;
}

class _CachedUpdateAsset {
  final Uri server;
  final String tagName;
  final String downloadUrl;
  final String? sha256;
  final String filename;

  const _CachedUpdateAsset({
    required this.server,
    required this.tagName,
    required this.downloadUrl,
    required this.sha256,
    required this.filename,
  });
}

typedef MyPlanTargetPlatformResolver = ({String platform, String arch})
    Function();

class HorizonUpdateBridge implements UpdateSourceDelegate {
  HorizonUpdateBridge({
    required ProviderContainer container,
    Dio? dio,
    Dio? directDio,
    MyPlanL10n Function()? l10nReader,
    ReleaseVersion Function()? installedVersionReader,
    MyPlanTargetPlatformResolver? targetPlatformReader,
    Future<bool> Function(Uri uri)? releasePageLauncher,
  }) : _container = container,
       _dio = dio ?? request.dio,
       _directDio = directDio ?? createMyPlanDirectDio(container.read),
       _l10n = l10nReader ?? (() => MyPlanL10n.current),
       _installedVersion =
           installedVersionReader ??
           (() => installedReleaseVersion(globalState.packageInfo.version)),
       _targetPlatform = targetPlatformReader ?? defaultTargetPlatform,
       _releasePageLauncher = releasePageLauncher ?? launchUrl;

  final ProviderContainer _container;
  final Dio _dio;
  final Dio? _directDio;
  final MyPlanL10n Function() _l10n;
  final ReleaseVersion Function() _installedVersion;
  final MyPlanTargetPlatformResolver _targetPlatform;
  final Future<bool> Function(Uri uri) _releasePageLauncher;

  final Map<String, _CachedUpdateAsset> _cachedAssets = {};

  static ({String platform, String arch}) defaultTargetPlatform() {
    return switch (Abi.current()) {
      Abi.androidArm64 => (platform: 'android', arch: 'arm64'),
      Abi.androidArm => (platform: 'android', arch: 'armv7'),
      Abi.androidX64 => (platform: 'android', arch: 'amd64'),
      Abi.windowsX64 => (platform: 'windows', arch: 'amd64'),
      Abi.windowsArm64 => (platform: 'windows', arch: 'arm64'),
      Abi.macosArm64 => (platform: 'macos', arch: 'arm64'),
      Abi.macosX64 => (platform: 'macos', arch: 'amd64'),
      Abi.linuxX64 => (platform: 'linux', arch: 'amd64'),
      Abi.linuxArm64 => (platform: 'linux', arch: 'arm64'),
      final other => (
        platform: Platform.operatingSystem,
        arch: other.toString().split('_').last,
      ),
    };
  }

  MyPlanSession _requireSession() {
    final session = _container.read(myPlanSessionProvider);
    if (session == null) {
      throw MyPlanUpdateException(_l10n().updateSignInRequired);
    }
    return session;
  }

  Future<({Map<String, Object?> payload, String? tagName, String? body})>
  _fetchUpdateMetadata(MyPlanSession session, UpdateChannel channel) async {
    final target = _targetPlatform();
    final uri = session.server
        .resolve('/api/v1/user/client-apps/flclash-myplan/update')
        .replace(
          queryParameters: {
            'platform': target.platform,
            'arch': target.arch,
            'channel': channel.name,
          },
        );
    final Response<Object?> response;
    try {
      response = await sendMyPlanRequest(
        _dio,
        _directDio,
        (client) =>
            client.getUri<Object?>(uri, options: myPlanAuthOptions(session)),
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (status == HttpStatus.notFound) {
        throw MyPlanUpdateException(_l10n().updateServerUnsupported);
      }
      if (status == HttpStatus.unauthorized) {
        throw MyPlanUpdateException(_l10n().sessionExpired);
      }
      rethrow;
    }

    final payload = _decodeMap(response.data);
    if (payload == null) {
      throw MyPlanUpdateException(_l10n().updateServerUnsupported);
    }
    final tagName =
        _nonEmptyString(payload['tag_name']) ??
        _nonEmptyString(payload['version']);
    final body =
        _nonEmptyString(payload['body']) ??
        _nonEmptyString(payload['changelog']) ??
        _nonEmptyString(payload['notes']);

    final rawAsset = payload['asset'];
    final assetMap = rawAsset is Map
        ? Map<String, Object?>.from(rawAsset)
        : payload;
    final downloadUrl = _nonEmptyString(assetMap['download_url']);
    final sha256 = _normalizeSha256(_nonEmptyString(assetMap['sha256']));
    final filename =
        _nonEmptyString(assetMap['filename']) ??
        _nonEmptyString(assetMap['name']) ??
        '';
    if (tagName != null && downloadUrl != null) {
      _cachedAssets[tagName] = _CachedUpdateAsset(
        server: session.server,
        tagName: tagName,
        downloadUrl: downloadUrl,
        sha256: sha256,
        filename: filename,
      );
    }
    return (payload: payload, tagName: tagName, body: body);
  }

  @override
  Future<Map<String, dynamic>?> checkForUpdate(UpdateChannel channel) async {
    final session = _requireSession();
    final result = await _fetchUpdateMetadata(session, channel);
    if (result.payload['has_update'] == false) {
      return null;
    }
    final tagName = result.tagName;
    if (tagName == null) {
      return null;
    }
    final remote = ReleaseVersion.tryParse(tagName);
    final installed = _installedVersion();
    if (remote == null || !(remote > installed)) {
      return null;
    }
    return <String, dynamic>{
      'tag_name': tagName,
      if (result.body != null) 'body': result.body,
    };
  }

  @override
  Future<Map<String, dynamic>> newestRelease(UpdateChannel channel) async {
    final session = _requireSession();
    final result = await _fetchUpdateMetadata(session, channel);
    final tagName = result.tagName;
    if (tagName == null) {
      throw MyPlanUpdateException(_l10n().updateServerUnsupported);
    }
    return <String, dynamic>{
      'tag_name': tagName,
      if (result.body != null) 'body': result.body,
    };
  }

  @override
  Future<String> downloadVerifiedRelease({
    required String tag,
    required String name,
    required String directory,
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    final session = _requireSession();
    final cached = _cachedAssets[tag];
    if (cached == null ||
        cached.server != session.server ||
        cached.downloadUrl.isEmpty) {
      throw ReleaseFileMissingException(name);
    }
    final uri = _resolveSameOriginUri(session.server, cached.downloadUrl);
    if (uri == null) {
      throw ReleaseFileMissingException(name);
    }

    final rawFileName = cached.filename.isNotEmpty
        ? p.basename(cached.filename)
        : p.basename(name);
    final safeFileName =
        (rawFileName.isEmpty || rawFileName == '.' || rawFileName == '..')
        ? p.basename(name)
        : rawFileName;
    await Directory(directory).create(recursive: true);
    final filePath = p.join(directory, safeFileName);

    final Response<dynamic> response;
    try {
      response = await sendMyPlanRequest(
        _dio,
        _directDio,
        (client) => client.downloadUri(
          uri,
          filePath,
          onReceiveProgress: onReceiveProgress,
          cancelToken: cancelToken,
          options: Options(
            headers: {'Authorization': 'Bearer ${session.userAccessToken}'},
          ),
        ),
      );
    } on DioException catch (error) {
      await safeDeletePath(filePath);
      if (CancelToken.isCancel(error)) {
        rethrow;
      }
      final status = error.response?.statusCode;
      if (status == HttpStatus.notFound) {
        throw ReleaseFileMissingException(name);
      }
      if (status == HttpStatus.unauthorized) {
        throw MyPlanUpdateException(_l10n().sessionExpired);
      }
      rethrow;
    } catch (_) {
      await safeDeletePath(filePath);
      rethrow;
    }

    final headerSha = _normalizeSha256(
      response.headers.value('x-client-app-sha256'),
    );
    final metaSha = cached.sha256;
    if (metaSha != null && headerSha != null && metaSha != headerSha) {
      await safeDeletePath(filePath);
      throw ReleaseNotVerifiedException(name);
    }
    final expectedSha = metaSha ?? headerSha;
    if (expectedSha == null) {
      await safeDeletePath(filePath);
      throw ReleaseNotVerifiedException(name);
    }
    final actualSha = (await fileSha256(filePath)).toLowerCase();
    if (actualSha != expectedSha) {
      await safeDeletePath(filePath);
      throw ReleaseNotVerifiedException(name);
    }
    return filePath;
  }

  Future<bool> openReleasePage(String tag) {
    final session = _container.read(myPlanSessionProvider);
    if (session == null) {
      return Future<bool>.value(false);
    }
    final serverUri = Uri(
      scheme: session.server.scheme,
      host: session.server.host,
      port: session.server.hasPort ? session.server.port : null,
      path: session.server.path.isEmpty ? '/' : session.server.path,
    );
    return _releasePageLauncher(serverUri);
  }
}

Uri? _resolveSameOriginUri(Uri server, String rawUrl) {
  final trimmed = rawUrl.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  final parsed = Uri.tryParse(trimmed);
  if (parsed == null) {
    return null;
  }
  if (parsed.hasScheme) {
    final sameScheme =
        parsed.scheme.toLowerCase() == server.scheme.toLowerCase() ||
        parsed.scheme.toLowerCase() == 'https';
    final sameHost = parsed.host.toLowerCase() == server.host.toLowerCase();
    final samePort = parsed.port == server.port;
    if (!sameScheme || !sameHost || !samePort) {
      return null;
    }
    return parsed;
  }
  return server.resolveUri(parsed);
}

Map<String, Object?>? _decodeMap(Object? data) {
  if (data is Map) {
    return Map<String, Object?>.from(data);
  }
  if (data is String && data.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(data);
      if (decoded is Map) {
        return Map<String, Object?>.from(decoded);
      }
    } catch (_) {
      return null;
    }
  }
  return null;
}

String? _nonEmptyString(Object? value) {
  if (value is! String) {
    return null;
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

final _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

String? _normalizeSha256(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || !_sha256Pattern.hasMatch(trimmed)) {
    return null;
  }
  return trimmed.toLowerCase();
}
