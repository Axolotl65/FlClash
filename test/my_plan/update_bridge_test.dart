import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/my_plan/bootstrap.dart';
import 'package:fl_clash/my_plan/cf_optimizer.dart';
import 'package:fl_clash/my_plan/l10n.dart';
import 'package:fl_clash/my_plan/models.dart';
import 'package:fl_clash/my_plan/state.dart';
import 'package:fl_clash/my_plan/update_bridge.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_profiles.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;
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

ResponseBody _jsonResponse(Object body, [int status = 200]) {
  return ResponseBody.fromString(
    jsonEncode(body),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final session = MyPlanSession(
    server: Uri.parse('https://horizon.example:8443'),
    username: 'alice',
    userAccessToken: 'tok-secret-123',
    plan: null,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues(const {});
    MyPlanCfHeaderCache.instance.clearMemory();
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: '0.9.5-horizon.2',
      buildNumber: '1',
    );
  });

  tearDown(() {
    request.updateSource = null;
    openReleasePageOverride = null;
  });

  HorizonUpdateBridge createBridge(
    ProviderContainer container, {
    required _RecordingAdapter adapter,
    Locale locale = const Locale('zh'),
    ReleaseVersion? installedVersion,
    ({String platform, String arch})? targetPlatform,
    Future<bool> Function(Uri uri)? releasePageLauncher,
  }) {
    final dio = Dio()..httpClientAdapter = adapter;
    final directDio = Dio()..httpClientAdapter = adapter;
    return HorizonUpdateBridge(
      container: container,
      dio: dio,
      directDio: directDio,
      l10nReader: () => MyPlanL10n.forLocale(locale),
      installedVersionReader: installedVersion == null
          ? null
          : () => installedVersion,
      targetPlatformReader: targetPlatform == null
          ? null
          : () => targetPlatform,
      releasePageLauncher: releasePageLauncher,
    );
  }

  test(
    'unauthenticated check blocks upstream GitHub and throws friendly login-required error',
    () async {
      final adapter = _RecordingAdapter(
        (_) async => throw StateError('must not send HTTP requests'),
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final bridge = createBridge(container, adapter: adapter);
      request.updateSource = bridge;

      await expectLater(
        request.checkForUpdate(UpdateChannel.stable),
        throwsA(
          isA<MyPlanUpdateException>().having(
            (e) => e.toString(),
            'message',
            allOf(
              contains('登录'),
              isNot(contains('api.github.com')),
              isNot(contains('chen08209')),
              isNot(contains('github.com')),
            ),
          ),
        ),
      );
      expect(adapter.requests, isEmpty);

      // Auto-check at startup swallows the unauthenticated exception quietly.
      final autoFound = await container
          .read(commonActionProvider.notifier)
          .autoCheckUpdate();
      expect(autoFound, isFalse);
      expect(adapter.requests, isEmpty);
    },
  );

  test(
    'authenticated check calls Horizon update endpoint, compares semver, returns release map when newer, and null when up-to-date',
    () async {
      var remoteTag = 'v0.9.5-horizon.3';
      final adapter = _RecordingAdapter((options) async {
        return _jsonResponse({
          'tag_name': remoteTag,
          'body': '## Fixes\n- Faster node sync',
          'asset': {
            'filename': 'FlClash-$remoteTag-macos-arm64.dmg',
            'download_url':
                '/api/v1/user/client-apps/flclash-myplan/macos/download',
            'sha256': 'a' * 64,
          },
        });
      });
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(myPlanSessionProvider.notifier).signIn(session);

      request.updateSource = createBridge(
        container,
        adapter: adapter,
        installedVersion: ReleaseVersion.tryParse('v0.9.5-horizon.2'),
        targetPlatform: (platform: 'macos', arch: 'arm64'),
      );

      final newer = await request.checkForUpdate(UpdateChannel.pre);
      expect(newer, {
        'tag_name': 'v0.9.5-horizon.3',
        'body': '## Fixes\n- Faster node sync',
      });
      expect(adapter.requests, hasLength(1));
      final req = adapter.requests.single;
      expect(req.uri.host, 'horizon.example');
      expect(req.uri.port, 8443);
      expect(req.uri.path, '/api/v1/user/client-apps/flclash-myplan/update');
      expect(req.uri.queryParameters, {
        'platform': 'macos',
        'arch': 'arm64',
        'channel': 'pre',
      });
      expect(
        req.headers['Authorization'],
        'Bearer ${session.userAccessToken}',
      );

      // Same or older version yields null.
      remoteTag = 'v0.9.5-horizon.2';
      expect(await request.checkForUpdate(UpdateChannel.stable), isNull);
    },
  );

  test(
    '404 from old Horizon server yields friendly unsupported error without exposing GitHub',
    () async {
      final adapter = _RecordingAdapter(
        (_) async => ResponseBody.fromString('not found', 404),
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(myPlanSessionProvider.notifier).signIn(session);

      request.updateSource = createBridge(
        container,
        adapter: adapter,
        locale: const Locale('zh'),
      );

      await expectLater(
        request.checkForUpdate(UpdateChannel.stable),
        throwsA(
          isA<MyPlanUpdateException>().having(
            (e) => e.toString(),
            'message',
            allOf(
              contains('暂不支持应用内检查更新'),
              isNot(contains('api.github.com')),
              isNot(contains('github.com')),
            ),
          ),
        ),
      );

      final autoFound = await container
          .read(commonActionProvider.notifier)
          .autoCheckUpdate();
      expect(autoFound, isFalse);
    },
  );

  group('downloadVerifiedRelease', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('horizon_update_test');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test(
      'sends Bearer token to Horizon download_url, verifies SHA-256, and rejects mismatched digest',
      () async {
        final payload = utf8.encode('horizon-installer-binary');
        final validSha = sha256.convert(payload).toString();
        var serveBytes = payload;

        final adapter = _RecordingAdapter((options) async {
          if (options.uri.path ==
              '/api/v1/user/client-apps/flclash-myplan/update') {
            return _jsonResponse({
              'tag_name': 'v0.9.5-horizon.4',
              'body': 'notes',
              'asset': {
                'filename': 'FlClash-0.9.5-horizon.4-macos-arm64.dmg',
                'download_url':
                    '/api/v1/user/client-apps/flclash-myplan/macos/download',
                'sha256': validSha,
              },
            });
          }
          if (options.uri.path ==
              '/api/v1/user/client-apps/flclash-myplan/macos/download') {
            return ResponseBody.fromBytes(
              serveBytes,
              200,
              headers: {
                'x-client-app-sha256': [validSha],
              },
            );
          }
          return ResponseBody.fromString('', 404);
        });

        final container = ProviderContainer();
        addTearDown(container.dispose);
        container.read(myPlanSessionProvider.notifier).signIn(session);

        request.updateSource = createBridge(
          container,
          adapter: adapter,
          installedVersion: ReleaseVersion.tryParse('v0.9.5-horizon.2'),
          targetPlatform: (platform: 'macos', arch: 'arm64'),
        );

        final update = await request.checkForUpdate(UpdateChannel.stable);
        expect(update?['tag_name'], 'v0.9.5-horizon.4');

        final savedPath = await request.downloadVerifiedRelease(
          tag: 'v0.9.5-horizon.4',
          name: 'FlClash-0.9.5-horizon.4-macos-arm64.dmg',
          directory: tempDir.path,
        );
        expect(await File(savedPath).readAsBytes(), payload);

        final dlRequest = adapter.requests.last;
        expect(dlRequest.uri.host, 'horizon.example');
        expect(
          dlRequest.uri.path,
          '/api/v1/user/client-apps/flclash-myplan/macos/download',
        );
        expect(
          dlRequest.headers['Authorization'],
          'Bearer ${session.userAccessToken}',
        );

        // Corrupt bytes -> must fail closed and delete unverified file.
        serveBytes = utf8.encode('corrupted-bytes');
        await expectLater(
          request.downloadVerifiedRelease(
            tag: 'v0.9.5-horizon.4',
            name: 'FlClash-0.9.5-horizon.4-macos-arm64.dmg',
            directory: tempDir.path,
          ),
          throwsA(isA<ReleaseNotVerifiedException>()),
        );
        expect(File(savedPath).existsSync(), isFalse);
      },
    );

    test(
      'falls back to X-Client-App-SHA256 header when metadata omits sha256 and fails closed if neither exists',
      () async {
        final payload = utf8.encode('apk-bytes');
        final validSha = sha256.convert(payload).toString();
        String? headerSha = validSha;

        final adapter = _RecordingAdapter((options) async {
          if (options.uri.path.endsWith('/update')) {
            return _jsonResponse({
              'tag_name': 'v0.9.5-horizon.5',
              'asset': {
                'filename': 'FlClash-0.9.5-horizon.5-android-arm64.apk',
                'download_url':
                    '/api/v1/user/client-apps/flclash-myplan/android/download',
              },
            });
          }
          return ResponseBody.fromBytes(
            payload,
            200,
            headers: {
              if (headerSha != null) 'x-client-app-sha256': [headerSha],
            },
          );
        });

        final container = ProviderContainer();
        addTearDown(container.dispose);
        container.read(myPlanSessionProvider.notifier).signIn(session);

        request.updateSource = createBridge(
          container,
          adapter: adapter,
          installedVersion: ReleaseVersion.tryParse('v0.9.5-horizon.2'),
          targetPlatform: (platform: 'android', arch: 'arm64'),
        );
        await request.checkForUpdate(UpdateChannel.stable);

        final path = await request.downloadVerifiedRelease(
          tag: 'v0.9.5-horizon.5',
          name: 'FlClash-0.9.5-horizon.5-android-arm64.apk',
          directory: tempDir.path,
        );
        expect(await File(path).readAsBytes(), payload);

        headerSha = null;
        await expectLater(
          request.downloadVerifiedRelease(
            tag: 'v0.9.5-horizon.5',
            name: 'FlClash-0.9.5-horizon.5-android-arm64.apk',
            directory: tempDir.path,
          ),
          throwsA(isA<ReleaseNotVerifiedException>()),
        );
        expect(File(path).existsSync(), isFalse);
      },
    );
  });

  test(
    'openReleasePageOverride opens Horizon serverUrl and never GitHub',
    () async {
      final opened = <Uri>[];
      final adapter = _RecordingAdapter((_) async => _jsonResponse({}));
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final bridge = createBridge(
        container,
        adapter: adapter,
        releasePageLauncher: (uri) async {
          opened.add(uri);
          return true;
        },
      );
      openReleasePageOverride = bridge.openReleasePage;

      // Without a session, never falls back to github.com.
      expect(await openReleasePage('v0.9.5-horizon.3'), isFalse);
      expect(opened, isEmpty);

      // With a session, opens the logged-in Horizon serverUrl.
      container.read(myPlanSessionProvider.notifier).signIn(session);
      expect(await openReleasePage('v0.9.5-horizon.3'), isTrue);
      expect(opened, [Uri.parse('https://horizon.example:8443/')]);
      expect(opened.single.host, isNot(contains('github.com')));
      expect(repository, 'chen08209/FlClash');
    },
  );

  test(
    'registerMyPlanListeners triggers silent update check once on session login when autoCheckUpdate is true',
    () async {
      final container = ProviderContainer(
        overrides: [profilesProvider.overrideWith(TestProfiles.new)],
      );
      addTearDown(container.dispose);

      var autoCheckCalls = 0;
      registerMyPlanListeners(
        container,
        onSessionAutoCheck: () => autoCheckCalls++,
      );

      container.read(myPlanSessionProvider.notifier).signIn(session);
      expect(autoCheckCalls, 1);

      // Updating plan metadata for same user does not re-trigger.
      container.read(myPlanSessionProvider.notifier).signIn(
        MyPlanSession(
          server: session.server,
          username: session.username,
          userAccessToken: session.userAccessToken,
          plan: const MyPlanSummary(
            id: 'p1',
            label: 'Pro',
            periodQuotaBytes: 1024,
          ),
        ),
      );
      expect(autoCheckCalls, 1);

      // When autoCheckUpdate is false, signing in does not trigger.
      container.read(myPlanSessionProvider.notifier).signOut();
      container
          .read(appSettingProvider.notifier)
          .update((state) => state.copyWith(autoCheckUpdate: false));
      container.read(myPlanSessionProvider.notifier).signIn(session);
      expect(autoCheckCalls, 1);
    },
  );

  test(
    'onProfileResponseHeaders hook and profilesProvider removal listener manage CF header cache',
    () async {
      const profile = Profile(
        id: 4242,
        type: ProfileType.url,
        label: 'Horizon',
        url: 'https://horizon.example/sub',
        autoUpdateDuration: defaultUpdateDuration,
      );
      final container = ProviderContainer(
        overrides: [
          profilesProvider.overrideWith(() => TestProfiles([profile])),
        ],
      );
      addTearDown(container.dispose);
      await myPlanBootstrap(container);

      expect(onProfileResponseHeaders, isNotNull);
      await onProfileResponseHeaders!(4242, 'https://horizon.example/sub', {
        'x-horizon-cf-mode': ['opt_in'],
        'x-horizon-cf-proxies': ['Edge-CF'],
      });

      expect(
        (await container.read(
          myPlanCfHeaderMetaProvider((
            profileId: 4242,
            url: 'https://horizon.example/sub',
          )).future,
        ))?.mode,
        'opt_in',
      );

      await container.read(profilesProvider.notifier).del(4242);
      await Future<void>.delayed(Duration.zero);
      expect(MyPlanCfHeaderCache.instance.getMemoryByProfileId(4242), isNull);
    },
  );
}
