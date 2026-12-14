import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../../tool/src/package/manifest.dart';
import '../../tool/src/release/stage.dart';

Matcher manifestReason(String reason) {
  return isA<ReleaseManifestException>().having(
    (error) => error.reason,
    'reason',
    reason,
  );
}

class _PathRecorder implements HttpClientAdapter {
  _PathRecorder(this.paths);

  final List<String> paths;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    paths.add(options.uri.path);
    return ResponseBody.fromString('', 404);
  }

  @override
  void close({bool force = false}) {}
}

class _StalledHttpClient extends Fake implements HttpClient {
  @override
  Duration? connectionTimeout;

  @override
  String Function(Uri url)? findProxy;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      Completer<HttpClientRequest>().future;
}

/// Answers [path] with [bytes], as a route of the loopback update server.
Future<bool> _serveBytes(HttpRequest request, List<int> bytes) async {
  request.response.statusCode = HttpStatus.ok;
  request.response.add(bytes);
  await request.response.close();
  return true;
}

Future<bool> _redirect(HttpRequest request, String path) async {
  request.response.statusCode = HttpStatus.found;
  request.response.headers.set(
    HttpHeaders.locationHeader,
    'https://elsewhere.invalid/$path',
  );
  await request.response.close();
  return true;
}

/// The route a loopback update server consults before its publish tree;
/// true means the route answered the request.
typedef _Route = Future<bool> Function(HttpRequest request, String path);

class _Staged {
  _Staged(this.server, this.publicKey, this.tag, this.artifact);

  final HttpServer server;
  final String publicKey;
  final String tag;
  final String artifact;

  String get base => 'http://127.0.0.1:${server.port}/';
}

/// Stages a signed release tree for [tag] and serves it from a loopback
/// socket, the way `tool/release.dart stage` leaves it for the update host.
Future<_Staged> _stagedRelease(
  Directory temp, {
  String tag = 'v1.0.1',
  _Route? route,
}) async {
  final keys = await writeSigningKeyPair(p.join(temp.path, 'keys'));
  final pub = (await File(keys.pubPath).readAsString()).trim();
  final version = releaseVersionOfTag(tag);
  final artifact = releaseAssetName(
    version: version,
    os: ReleaseOs.macos,
    arch: ReleaseArch.arm64,
    extension: 'dmg',
  );
  final dist = p.join(temp.path, 'dist');
  final artifactFile = File(p.join(dist, artifact));
  await artifactFile.create(recursive: true);
  await artifactFile.writeAsBytes(List.filled(4096, 7));
  writeManifest(
    dist,
    [
      ManifestEntry(
        name: artifact,
        sha256: (await sha256.bind(artifactFile.openRead()).first).toString(),
        size: await artifactFile.length(),
        line: ReleaseLine.dev,
        version: version,
        channel: 'stable',
        os: ReleaseOs.macos,
        arch: ReleaseArch.arm64,
        form: null,
        commit: 'c' * 40,
      ),
    ],
    buildMode: productionBuildMode,
    updatePublicKeyBase64: pub,
  );
  await stageRelease(
    tag: tag,
    channel: 'stable',
    keyFile: keys.keyPath,
    out: p.join(temp.path, 'publish'),
    manifestPaths: [p.join(dist, manifestName)],
  );
  final server = await _serve(p.join(temp.path, 'publish'), route: route);
  final publicKey = await File(keys.pubPath).readAsString();
  return _Staged(server, publicKey, tag, artifact);
}

Future<HttpServer> _serve(String publish, {_Route? route}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(server.close);
  server.listen((request) async {
    final path = request.uri.path.startsWith('/')
        ? request.uri.path.substring(1)
        : request.uri.path;
    if (route != null && await route(request, path)) return;
    final file = File(p.join(publish, path));
    if (!p.isWithin(publish, file.path) || !file.existsSync()) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    await request.response.addStream(file.openRead());
    await request.response.close();
  });
  return server;
}

Future<Directory> _tempDir(String prefix) async {
  final directory = await Directory.systemTemp.createTemp(prefix);
  addTearDown(() => directory.delete(recursive: true));
  return directory;
}

/// The flutter_test binding answers every HttpClient with 400 unless it lets
/// go of the overrides; the loopback tests here are the real network stack.
void _useRealSockets() {
  final bindingOverrides = HttpOverrides.current;
  HttpOverrides.global = null;
  addTearDown(() => HttpOverrides.global = bindingOverrides);
}

void _useUpdateSource(String base, String publicKey) {
  final previousBase = resolveUpdateBaseUrl;
  final previousPub = resolveUpdatePublicKeyBase64;
  resolveUpdateBaseUrl = () => base;
  resolveUpdatePublicKeyBase64 = () => publicKey;
  addTearDown(() {
    resolveUpdateBaseUrl = previousBase;
    resolveUpdatePublicKeyBase64 = previousPub;
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: appName,
      packageName: packageName,
      version: '1.0.0',
      buildNumber: '1',
    );
  });

  test('getTextResponseForUrl propagates the typed DioException', () async {
    // flutter_test's mocked HttpClient answers every request with HTTP 400,
    // which Dio surfaces as a badResponse DioException.
    await expectLater(
      request.getTextResponseForUrl('http://127.0.0.1/anything'),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.badResponse,
        ),
      ),
    );
  });

  test('getFileResponseForUrl propagates the typed DioException', () async {
    await expectLater(
      request.getFileResponseForUrl('http://127.0.0.1/anything'),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.badResponse,
        ),
      ),
    );
  });

  group('update source guards', () {
    test('refuses to check an unconfigured source', () async {
      _useUpdateSource('', 'a key');

      await expectLater(
        Request().checkForUpdate(UpdateChannel.stable),
        throwsA(manifestReason('update source not configured')),
      );
    });

    test('refuses to check without a key', () async {
      _useUpdateSource('https://download.xgent.ai/http-proxy', '');

      await expectLater(
        Request().checkForUpdate(UpdateChannel.stable),
        throwsA(manifestReason('update source not configured')),
      );
    });

    test('refuses a base url that is neither https nor loopback http', () {
      _useUpdateSource('http://download.xgent.ai/http-proxy', 'a key');

      expect(
        Request().checkForUpdate(UpdateChannel.stable),
        throwsA(manifestReason('insecure base url')),
      );
    });

    test('normalizes the trailing slash before naming the manifest', () async {
      final paths = <String>[];
      final client = Request()
        ..releaseDio.httpClientAdapter = _PathRecorder(paths);
      _useUpdateSource('https://download.xgent.ai/http-proxy/', 'a key');

      expect(await client.checkForUpdate(UpdateChannel.stable), isNull);
      expect(paths, ['/http-proxy/stable/latest.json']);
    });
  });

  group('over a loopback update source', () {
    test('answers null when the channel is not published', () async {
      _useRealSockets();
      final temp = await _tempDir('request_unpublished');
      final server = await _serve(p.join(temp.path, 'empty'));
      _useUpdateSource('http://127.0.0.1:${server.port}/', 'a key');

      expect(await Request().checkForUpdate(UpdateChannel.stable), isNull);
    });

    test('refuses a signature that does not verify', () async {
      _useRealSockets();
      final temp = await _tempDir('request_signature');
      final staged = await _stagedRelease(
        temp,
        route: (rq, path) async {
          if (path == 'stable/latest.json.sig') {
            return _serveBytes(
              rq,
              utf8.encode(base64.encode(List.filled(64, 0))),
            );
          }
          return false;
        },
      );
      _useUpdateSource(staged.base, staged.publicKey);

      await expectLater(
        Request().checkForUpdate(UpdateChannel.stable),
        throwsA(manifestReason('signature')),
      );
    });

    test('refuses a manifest redirect instead of following it', () async {
      _useRealSockets();
      final temp = await _tempDir('request_redirect');
      final server = await _serve(p.join(temp.path, 'empty'), route: _redirect);
      _useUpdateSource('http://127.0.0.1:${server.port}/', 'a key');

      await expectLater(
        Request().checkForUpdate(UpdateChannel.stable),
        throwsA(manifestReason('redirect')),
      );
    });

    test('refuses a signature redirect instead of following it', () async {
      _useRealSockets();
      final temp = await _tempDir('request_redirect');
      final staged = await _stagedRelease(
        temp,
        route: (rq, path) async {
          if (path == 'stable/latest.json.sig') return _redirect(rq, path);
          return false;
        },
      );
      _useUpdateSource(staged.base, staged.publicKey);

      await expectLater(
        Request().newestRelease(UpdateChannel.stable),
        throwsA(manifestReason('redirect')),
      );
    });

    test('refuses a download redirect instead of following it', () async {
      _useRealSockets();
      const tag = 'v1.0.1';
      final artifact = releaseAssetName(
        version: releaseVersionOfTag(tag),
        os: ReleaseOs.macos,
        arch: ReleaseArch.arm64,
        extension: 'dmg',
      );
      final temp = await _tempDir('request_redirect');
      final staged = await _stagedRelease(
        temp,
        route: (rq, path) async {
          if (path == '$tag/$artifact') return _redirect(rq, path);
          return false;
        },
      );
      _useUpdateSource(staged.base, staged.publicKey);
      final update = p.join(temp.path, 'update');
      await Directory(update).create(recursive: true);

      await expectLater(
        Request().downloadVerifiedRelease(
          channel: UpdateChannel.stable,
          tag: staged.tag,
          name: staged.artifact,
          directory: update,
        ),
        throwsA(manifestReason('redirect')),
      );
    });

    test('reports a missing manifest as a missing latest.json', () async {
      _useRealSockets();
      final temp = await _tempDir('request_missing');
      final server = await _serve(p.join(temp.path, 'empty'));
      _useUpdateSource('http://127.0.0.1:${server.port}/', 'a key');
      final update = p.join(temp.path, 'update');
      await Directory(update).create(recursive: true);

      await expectLater(
        Request().downloadVerifiedRelease(
          channel: UpdateChannel.stable,
          tag: 'v1.0.1',
          name: 'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
          directory: update,
        ),
        throwsA(
          isA<ReleaseFileMissingException>().having(
            (error) => error.name,
            'name',
            'latest.json',
          ),
        ),
      );
    });

    test('serves a newer staged release and verifies its download', () async {
      _useRealSockets();
      final temp = await _tempDir('request_staged');
      final staged = await _stagedRelease(temp);
      _useUpdateSource(staged.base, staged.publicKey);
      final client = Request();

      final release = await client.checkForUpdate(UpdateChannel.stable);

      expect(release?['tag_name'], 'v1.0.1');
      expect(release?['channel'], 'stable');
      final asset = (release?['assets'] as List).single as Map;
      expect(asset['name'], staged.artifact);
      expect(asset['url'], '${staged.base}v1.0.1/${staged.artifact}');

      final update = p.join(temp.path, 'update');
      await Directory(update).create(recursive: true);
      final path = await client.downloadVerifiedRelease(
        channel: UpdateChannel.stable,
        tag: staged.tag,
        name: staged.artifact,
        directory: update,
      );

      expect(path, p.join(update, staged.artifact));
      expect(
        (await sha256.bind(File(path).openRead()).first).toString(),
        asset['sha256'],
      );
    });

    test('answers null when the staged release is not newer', () async {
      _useRealSockets();
      final temp = await _tempDir('request_current');
      final staged = await _stagedRelease(temp, tag: 'v1.0.0');
      _useUpdateSource(staged.base, staged.publicKey);

      expect(await Request().checkForUpdate(UpdateChannel.stable), isNull);
    });

    test('reports a tag the manifest no longer names as missing', () async {
      _useRealSockets();
      final temp = await _tempDir('request_superseded');
      final staged = await _stagedRelease(temp);
      _useUpdateSource(staged.base, staged.publicKey);
      final update = p.join(temp.path, 'update');
      await Directory(update).create(recursive: true);

      await expectLater(
        Request().downloadVerifiedRelease(
          channel: UpdateChannel.stable,
          tag: 'v1.0.2',
          name: staged.artifact,
          directory: update,
        ),
        throwsA(
          isA<ReleaseFileMissingException>().having(
            (error) => error.name,
            'name',
            staged.artifact,
          ),
        ),
      );
      expect(Directory(update).listSync(), isEmpty);
    });

    test('reports an asset the manifest does not name as missing', () async {
      _useRealSockets();
      final temp = await _tempDir('request_unnamed');
      final staged = await _stagedRelease(temp);
      _useUpdateSource(staged.base, staged.publicKey);
      final update = p.join(temp.path, 'update');
      await Directory(update).create(recursive: true);

      await expectLater(
        Request().downloadVerifiedRelease(
          channel: UpdateChannel.stable,
          tag: staged.tag,
          name: 'other.dmg',
          directory: update,
        ),
        throwsA(
          isA<ReleaseFileMissingException>().having(
            (error) => error.name,
            'name',
            'other.dmg',
          ),
        ),
      );
      expect(Directory(update).listSync(), isEmpty);
    });

    test('refuses a download whose bytes do not match its manifest', () async {
      _useRealSockets();
      const tag = 'v1.0.1';
      final artifact = releaseAssetName(
        version: releaseVersionOfTag(tag),
        os: ReleaseOs.macos,
        arch: ReleaseArch.arm64,
        extension: 'dmg',
      );
      final temp = await _tempDir('request_tampered');
      final staged = await _stagedRelease(
        temp,
        route: (rq, path) async {
          if (path == '$tag/$artifact') {
            return _serveBytes(rq, List.filled(4096, 8));
          }
          return false;
        },
      );
      _useUpdateSource(staged.base, staged.publicKey);
      final update = p.join(temp.path, 'update');
      await Directory(update).create(recursive: true);

      await expectLater(
        Request().downloadVerifiedRelease(
          channel: UpdateChannel.stable,
          tag: staged.tag,
          name: staged.artifact,
          directory: update,
        ),
        throwsA(isA<ReleaseNotVerifiedException>()),
      );
    });

    test('a cancel during the manifest fetch stops the whole update', () async {
      _useRealSockets();
      final temp = await _tempDir('request_cancel_manifest');
      final staged = await _stagedRelease(
        temp,
        route: (rq, path) async {
          if (path == 'stable/latest.json') {
            await Future<void>.delayed(const Duration(seconds: 5));
            return _serveBytes(rq, utf8.encode('{}'));
          }
          return false;
        },
      );
      _useUpdateSource(staged.base, staged.publicKey);
      final update = p.join(temp.path, 'update');
      await Directory(update).create(recursive: true);
      final cancelToken = CancelToken();

      final download = Request().downloadVerifiedRelease(
        channel: UpdateChannel.stable,
        tag: staged.tag,
        name: staged.artifact,
        directory: update,
        cancelToken: cancelToken,
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
      cancelToken.cancel();

      await expectLater(
        download,
        throwsA(
          isA<DioException>().having(
            (error) => error.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
    });
  });

  group('downloadTarget', () {
    test('sends a URL without credentials unchanged', () {
      final target = downloadTarget('https://example.com/a.yaml?x=1');

      expect(target.uri.toString(), 'https://example.com/a.yaml?x=1');
      expect(target.headers, isEmpty);
    });

    test('moves decoded credentials into the Authorization header', () {
      for (final url in [
        'https://me@mail.com:p:w@dav.example.com/dav/a.yaml',
        'https://me%40mail.com:p%3Aw@dav.example.com/dav/a.yaml',
      ]) {
        final target = downloadTarget(url);

        expect(target.uri.toString(), 'https://dav.example.com/dav/a.yaml');
        expect(
          target.headers[HttpHeaders.authorizationHeader],
          'Basic ${base64.encode(utf8.encode('me@mail.com:p:w'))}',
        );
      }
    });
  });

  group('decompressUnlabeled', () {
    final yaml = utf8.encode('proxies: []\n');

    test('inflates a gzip or zlib body that arrived unlabeled', () {
      for (final codec in [gzip, zlib]) {
        final body = Uint8List.fromList(codec.encode(yaml));

        expect(decompressUnlabeled(body), yaml);
      }
    });

    test('leaves a plain body untouched', () {
      final body = Uint8List.fromList(yaml);

      expect(decompressUnlabeled(body), same(body));
    });

    test('keeps a body that only starts like gzip', () {
      final body = Uint8List.fromList([0x1f, 0x8b, 1, 2, 3]);

      expect(decompressUnlabeled(body), same(body));
    });
  });

  testWidgets('a stalled download fails at the shared download deadline', (
    tester,
  ) async {
    late final Future<Response<String>> pending;
    HttpOverrides.runZoned(() {
      pending = Request().getTextResponseForUrl('http://127.0.0.1/stalled');
    }, createHttpClient: (_) => _StalledHttpClient());
    var settled = false;
    final outcome = expectLater(
      pending.whenComplete(() => settled = true),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.receiveTimeout,
        ),
      ),
    );

    await tester.pump(downloadTimeoutDuration - const Duration(seconds: 1));
    expect(settled, isFalse);
    await tester.pump(const Duration(seconds: 1));
    await outcome;
  });
}
