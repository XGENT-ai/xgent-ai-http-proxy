import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/app_update.dart';
import 'package:fl_clash/common/constant.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/request.dart';
import 'package:fl_clash/common/update_manifest.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import '../../tool/src/package/manifest.dart';
import '../../tool/src/release/stage.dart';

Uint8List _manifestBytes({
  int schema = 1,
  String channel = 'stable',
  String tag = 'v1.0.0',
  Object? publishedAt = '2026-01-01T00:00:00Z',
  String? notes,
  String? notesUrl,
  List<Map<String, Object?>>? artifacts,
}) {
  return utf8.encode(
    jsonEncode({
      'schema': schema,
      'channel': channel,
      'tag': tag,
      'publishedAt': ?publishedAt,
      'notes': ?notes,
      'notesUrl': ?notesUrl,
      'artifacts': ?artifacts,
    }),
  );
}

Map<String, Object?> _artifact(
  ReleaseOs os,
  ReleaseArch arch, {
  ReleaseForm? form,
  String extension = 'dmg',
  String tag = 'v1.0.0',
}) {
  final name = releaseAssetName(
    version: releaseVersionOfTag(tag),
    os: os,
    arch: arch,
    form: form,
    extension: extension,
  );
  return {
    'name': name,
    'size': 7,
    'sha256': 'aa' * 32,
    'os': os.name,
    'arch': arch.name,
    'form': form?.name,
  };
}

Matcher manifestReason(String reason) {
  return isA<ReleaseManifestException>().having(
    (error) => error.reason,
    'reason',
    reason,
  );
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

  group('UpdateManifest.parse', () {
    test('accepts a manifest whose artifacts match the release names', () {
      final manifest = UpdateManifest.parse(
        _manifestBytes(
          notes: 'notes body',
          notesUrl: 'https://download.xgent.ai/notes',
          artifacts: [
            _artifact(ReleaseOs.macos, ReleaseArch.arm64),
            _artifact(ReleaseOs.android, ReleaseArch.arm64, extension: 'apk'),
          ],
        ),
        channel: 'stable',
      );

      expect(manifest.tag, 'v1.0.0');
      expect(manifest.version.toString(), 'v1.0.0');
      expect(manifest.notes, 'notes body');
      expect(manifest.notesUrl, 'https://download.xgent.ai/notes');
      expect(manifest.artifacts, hasLength(2));
    });

    test('refuses a schema other than 1', () {
      expect(
        () =>
            UpdateManifest.parse(_manifestBytes(schema: 2), channel: 'stable'),
        throwsA(manifestReason('schema')),
      );
    });

    test('refuses a manifest of another channel', () {
      expect(
        () => UpdateManifest.parse(_manifestBytes(), channel: 'pre'),
        throwsA(manifestReason('channel')),
      );
    });

    test('refuses a tag no release file can be named after', () {
      expect(
        () => UpdateManifest.parse(
          _manifestBytes(tag: 'nightly', artifacts: []),
          channel: 'stable',
        ),
        throwsA(manifestReason('tag')),
      );
    });

    test('refuses an artifact list that is empty or missing', () {
      for (final artifacts in [<Map<String, Object?>>[], null]) {
        expect(
          () => UpdateManifest.parse(
            _manifestBytes(artifacts: artifacts),
            channel: 'stable',
          ),
          throwsA(manifestReason('artifacts')),
          reason: '$artifacts',
        );
      }
    });

    test('refuses a prerelease tag on the stable channel', () {
      expect(
        () => UpdateManifest.parse(
          _manifestBytes(
            tag: 'v1.0.1-pre.1',
            artifacts: [
              _artifact(
                ReleaseOs.macos,
                ReleaseArch.arm64,
                tag: 'v1.0.1-pre.1',
              ),
            ],
          ),
          channel: 'stable',
        ),
        throwsA(manifestReason('prerelease')),
      );
    });

    test('refuses a publishedAt that is not an RFC 3339 date-time', () {
      final publishedAts = [
        null,
        'not a date',
        7,
        // DateTime.tryParse accepts these; the contract does not.
        '2026-12-14',
        '2026-02-31T25:61:00Z',
        '2026-02-29T00:00:00Z',
        '2026-02-30T00:00:00Z',
        '2026-02-00T00:00:00Z',
        '2026-00-01T00:00:00Z',
        '2026-13-01T00:00:00Z',
      ];
      for (final publishedAt in publishedAts) {
        expect(
          () => UpdateManifest.parse(
            _manifestBytes(publishedAt: publishedAt),
            channel: 'stable',
          ),
          throwsA(manifestReason('publishedAt')),
          reason: '$publishedAt',
        );
      }
      expect(
        UpdateManifest.parse(
          _manifestBytes(
            publishedAt: '2028-02-29T00:00:00+05:30',
            artifacts: [_artifact(ReleaseOs.macos, ReleaseArch.arm64)],
          ),
          channel: 'stable',
        ).tag,
        'v1.0.0',
      );
      // RFC 3339 allows the lowercase t and z forms.
      expect(
        UpdateManifest.parse(
          _manifestBytes(
            publishedAt: '2026-12-14t12:34:56z',
            artifacts: [_artifact(ReleaseOs.macos, ReleaseArch.arm64)],
          ),
          channel: 'stable',
        ).tag,
        'v1.0.0',
      );
    });

    test('refuses notes over the 64 KiB the manifest carries', () {
      expect(
        () => UpdateManifest.parse(
          _manifestBytes(notes: 'x' * (64 * 1024 + 1)),
          channel: 'stable',
        ),
        throwsA(manifestReason('notes')),
      );
    });

    test('refuses a notes url that is not https', () {
      expect(
        () => UpdateManifest.parse(
          _manifestBytes(notesUrl: 'http://download.xgent.ai/notes'),
          channel: 'stable',
        ),
        throwsA(manifestReason('notesUrl')),
      );
    });

    test('refuses an artifact whose name lies about its platform', () {
      final wrong = _artifact(ReleaseOs.macos, ReleaseArch.arm64);
      wrong['os'] = ReleaseOs.windows.name;

      expect(
        () => UpdateManifest.parse(
          _manifestBytes(artifacts: [wrong]),
          channel: 'stable',
        ),
        throwsA(manifestReason('artifacts')),
      );
    });

    test('answers the artifact a name asks for and null otherwise', () {
      final manifest = UpdateManifest.parse(
        _manifestBytes(
          artifacts: [_artifact(ReleaseOs.macos, ReleaseArch.arm64)],
        ),
        channel: 'stable',
      );
      final name = releaseAssetName(
        version: '1.0.0',
        os: ReleaseOs.macos,
        arch: ReleaseArch.arm64,
        extension: 'dmg',
      );

      expect(manifest.artifactNamed(name)?.size, 7);
      expect(manifest.artifactNamed('other.dmg'), isNull);
    });

    test('builds the release map the update actions consume', () {
      const base = 'https://download.xgent.ai/http-proxy';
      final manifest = UpdateManifest.parse(
        _manifestBytes(
          artifacts: [_artifact(ReleaseOs.macos, ReleaseArch.arm64)],
        ),
        channel: 'stable',
      );
      final name = releaseAssetName(
        version: '1.0.0',
        os: ReleaseOs.macos,
        arch: ReleaseArch.arm64,
        extension: 'dmg',
      );

      expect(manifest.toReleaseMap(base), {
        'tag_name': 'v1.0.0',
        'channel': 'stable',
        'body': '',
        'assets': [
          {
            'name': name,
            'size': 7,
            'sha256': 'aa' * 32,
            'url': '$base/v1.0.0/$name',
          },
        ],
      });
    });

    test(
      'carries an empty body and no notesUrl when the manifest omits them',
      () {
        final manifest = UpdateManifest.parse(
          _manifestBytes(
            artifacts: [_artifact(ReleaseOs.macos, ReleaseArch.arm64)],
          ),
          channel: 'stable',
        );

        expect(manifest.notes, '');
        expect(manifest.notesUrl, isNull);
      },
    );
  });

  test('normalizeUpdateBaseUrl strips the slash and judges the scheme', () {
    expect(
      normalizeUpdateBaseUrl('https://download.xgent.ai/http-proxy/'),
      'https://download.xgent.ai/http-proxy',
    );
    for (final host in ['127.0.0.1:8765', 'localhost:8765', '[::1]:8765']) {
      expect(
        normalizeUpdateBaseUrl('http://$host/'),
        'http://$host',
        reason: host,
      );
    }
    for (final url in [
      'http://download.xgent.ai/http-proxy/',
      'ftp://download.xgent.ai/',
      'https:/download.xgent.ai/http-proxy/',
      'https:///http-proxy/',
      'https://download.xgent.ai/http-proxy/?from=app',
      'https://download.xgent.ai/http-proxy/#frag',
      'not a url',
    ]) {
      expect(
        () => normalizeUpdateBaseUrl(url),
        throwsA(manifestReason('insecure base url')),
        reason: url,
      );
    }
  });

  test('refuses to fetch when the source or the key is not configured', () {
    for (final (baseUrl, publicKey) in [
      ('', 'a key'),
      ('https://download.xgent.ai/http-proxy', ''),
    ]) {
      expect(
        fetchUpdateManifest(
          baseUrl: baseUrl,
          publicKeyBase64: publicKey,
          channel: 'stable',
        ),
        throwsA(manifestReason('update source not configured')),
        reason: '$baseUrl / $publicKey',
      );
    }
  });

  test('staged release over http', () async {
    // The test binding answers every HttpClient with 400 unless it lets go
    // of the overrides; the loopback server here is the real network stack.
    final bindingOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = bindingOverrides);
    final temp = await Directory.systemTemp.createTemp('update_manifest');
    addTearDown(() => temp.delete(recursive: true));
    final dist = p.join(temp.path, 'dist');
    final publish = p.join(temp.path, 'publish');
    final updateDirectory = p.join(temp.path, 'update');

    final keys = await writeSigningKeyPair(p.join(temp.path, 'keys'));
    final pub = (await File(keys.pubPath).readAsString()).trim();
    final artifactName = releaseAssetName(
      version: '1.0.1',
      os: ReleaseOs.macos,
      arch: ReleaseArch.arm64,
      extension: 'dmg',
    );
    final artifactFile = File(p.join(dist, artifactName));
    await artifactFile.create(recursive: true);
    await artifactFile.writeAsBytes(List.filled(4096, 7));
    writeManifest(
      dist,
      [
        ManifestEntry(
          name: artifactName,
          sha256: (await sha256.bind(artifactFile.openRead()).first).toString(),
          size: await artifactFile.length(),
          line: ReleaseLine.dev,
          version: '1.0.1',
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
      tag: 'v1.0.1',
      channel: 'stable',
      keyFile: keys.keyPath,
      out: publish,
      manifestPaths: [p.join(dist, manifestName)],
      notes: 'staged for the loopback test',
    );

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    server.listen((request) async {
      final relative = request.uri.path.startsWith('/')
          ? request.uri.path.substring(1)
          : request.uri.path;
      final file = File(p.join(publish, relative));
      if (!p.isWithin(publish, file.path) || !file.existsSync()) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      await request.response.addStream(file.openRead());
      await request.response.close();
    });

    final base = 'http://127.0.0.1:${server.port}/';
    final previousBase = resolveUpdateBaseUrl;
    final previousPub = resolveUpdatePublicKeyBase64;
    resolveUpdateBaseUrl = () => base;
    resolveUpdatePublicKeyBase64 = () => pub;
    addTearDown(() {
      resolveUpdateBaseUrl = previousBase;
      resolveUpdatePublicKeyBase64 = previousPub;
    });

    final client = Request();
    final release = await client.checkForUpdate(UpdateChannel.stable);

    expect(release?['tag_name'], 'v1.0.1');
    expect(release?['channel'], 'stable');
    expect(release?['body'], 'staged for the loopback test');
    expect(release?['assets'], [
      {
        'name': artifactName,
        'size': 4096,
        'sha256': isA<String>(),
        'url': '${base}v1.0.1/$artifactName',
      },
    ]);

    await Directory(updateDirectory).create(recursive: true);
    final path = await client.downloadVerifiedRelease(
      channel: UpdateChannel.stable,
      tag: 'v1.0.1',
      name: artifactName,
      directory: updateDirectory,
    );

    expect(path, p.join(updateDirectory, artifactName));
    expect(
      (await sha256.bind(File(path).openRead()).first).toString(),
      (release!['assets'].single as Map)['sha256'],
    );

    final latest = File(p.join(publish, 'stable', 'latest.json'));
    final bytes = await latest.readAsBytes();
    bytes[0] = bytes[0] ^ 0x01;
    await latest.writeAsBytes(bytes);

    await expectLater(
      client.checkForUpdate(UpdateChannel.stable),
      throwsA(manifestReason('signature')),
    );
  });
}
