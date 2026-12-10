import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/update_manifest.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../tool/src/package/manifest.dart';
import '../../tool/src/package/steps.dart';
import '../../tool/src/release/stage.dart';

ManifestEntry _entry(
  Directory dist,
  String name,
  String version, {
  ReleaseOs os = ReleaseOs.macos,
  ReleaseArch arch = ReleaseArch.arm64,
}) {
  final file = File(p.join(dist.path, name));
  file.writeAsBytesSync(List.filled(32, 9));
  return ManifestEntry(
    name: name,
    sha256: sha256.convert(file.readAsBytesSync()).toString(),
    size: file.lengthSync(),
    line: ReleaseLine.dev,
    version: version,
    channel: 'stable',
    os: os,
    arch: arch,
    form: null,
    commit: 'c' * 40,
  );
}

Future<Directory> _dist(
  String name,
  String artifact,
  String version, {
  ReleaseOs os = ReleaseOs.macos,
  ReleaseArch arch = ReleaseArch.arm64,
}) async {
  final dist = await Directory.systemTemp.createTemp(name);
  addTearDown(() => dist.delete(recursive: true));
  writeManifest(dist.path, [
    _entry(dist, artifact, version, os: os, arch: arch),
  ], buildMode: productionBuildMode);
  return dist;
}

void main() {
  late Directory temp;
  late ({String keyPath, String pubPath}) keys;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('release_test');
    addTearDown(() => temp.delete(recursive: true));
    keys = await writeSigningKeyPair(p.join(temp.path, 'keys'));
  });

  group('keygen', () {
    test('writes the seed 0600 and the public key', () {
      final key = File(keys.keyPath);
      final pub = File(keys.pubPath);

      expect(p.basename(keys.keyPath), 'update-signing.key');
      expect(key.statSync().modeString(), 'rw-------');
      expect(base64.decode(key.readAsStringSync().trim()), hasLength(32));
      expect(p.basename(keys.pubPath), 'update-signing.pub');
      expect(base64.decode(pub.readAsStringSync().trim()), hasLength(32));
    });

    test('grows a key pair stage can sign with', () async {
      final pub = base64.decode(File(keys.pubPath).readAsStringSync().trim());
      final bytes = utf8.encode('manifest');
      final signature = base64.decode(
        await signManifestBytes(
          bytes,
          await signingKeyPairOf(File(keys.keyPath).readAsStringSync().trim()),
        ),
      );

      expect(await verifyManifestSignature(bytes, signature, pub), isTrue);
      expect(
        await verifyManifestSignature([...bytes, 0x20], signature, pub),
        isFalse,
      );
    });
  });

  group('stage', () {
    test('writes a signed manifest and copies the artifacts', () async {
      final dist = await _dist(
        'stage_roundtrip',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
      );
      final publish = p.join(temp.path, 'publish');

      final latest = await stageRelease(
        tag: 'v1.0.1',
        channel: 'stable',
        keyFile: keys.keyPath,
        out: publish,
        manifestPaths: [p.join(dist.path, manifestName)],
      );

      final bytes = await File(latest).readAsBytes();
      final manifest = UpdateManifest.parse(bytes, channel: 'stable');
      expect(manifest.tag, 'v1.0.1');
      expect(manifest.notesUrl, isNull);
      final signature = base64.decode(
        await File('$latest.sig').readAsString().then((text) => text.trim()),
      );
      final pub = base64.decode(File(keys.pubPath).readAsStringSync().trim());
      expect(await verifyManifestSignature(bytes, signature, pub), isTrue);
      expect(
        File(
          p.join(publish, 'v1.0.1', 'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg'),
        ).existsSync(),
        isTrue,
      );

      await verifyPublishDirectory(
        directory: publish,
        pubKeyFile: keys.pubPath,
      );
    });

    test('merges the manifests of several machines under one tag', () async {
      final macos = await _dist(
        'stage_macos',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
      );
      final android = await _dist(
        'stage_android',
        'XGENT-HTTP-Proxy-1.0.1-android-arm64.apk',
        '1.0.1',
        os: ReleaseOs.android,
      );
      final publish = p.join(temp.path, 'publish');

      await stageRelease(
        tag: 'v1.0.1',
        channel: 'pre',
        keyFile: keys.keyPath,
        out: publish,
        manifestPaths: [
          p.join(macos.path, manifestName),
          p.join(android.path, manifestName),
        ],
      );

      final manifest = UpdateManifest.parse(
        await File(p.join(publish, 'pre', 'latest.json')).readAsBytes(),
        channel: 'pre',
      );
      expect(manifest.artifacts.map((artifact) => artifact.name), [
        'XGENT-HTTP-Proxy-1.0.1-android-arm64.apk',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
      ]);
    });

    test('refuses a manifest whose version is not the --tag', () async {
      final dist = await _dist(
        'stage_mismatch',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
      );

      expect(
        stageRelease(
          tag: 'v1.0.2',
          channel: 'stable',
          keyFile: keys.keyPath,
          out: p.join(temp.path, 'publish'),
          manifestPaths: [p.join(dist.path, manifestName)],
        ),
        throwsA(isA<PackageError>()),
      );
    });

    test('refuses a development manifest', () async {
      final dist = await Directory.systemTemp.createTemp('stage_dev');
      addTearDown(() => dist.delete(recursive: true));
      writeManifest(dist.path, [
        _entry(dist, 'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg', '1.0.1'),
      ], buildMode: developmentBuildMode);

      expect(
        stageRelease(
          tag: 'v1.0.1',
          channel: 'stable',
          keyFile: keys.keyPath,
          out: p.join(temp.path, 'publish'),
          manifestPaths: [p.join(dist.path, manifestName)],
        ),
        throwsA(isA<PackageError>()),
      );
    });

    test('refuses an artifact the manifest misstates', () async {
      final dist = await _dist(
        'stage_tampered',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
      );
      File(
        p.join(dist.path, 'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg'),
      ).writeAsBytesSync(List.filled(32, 8));

      expect(
        stageRelease(
          tag: 'v1.0.1',
          channel: 'stable',
          keyFile: keys.keyPath,
          out: p.join(temp.path, 'publish'),
          manifestPaths: [p.join(dist.path, manifestName)],
        ),
        throwsA(isA<PackageError>()),
      );
    });
  });

  group('verify', () {
    test('fails after the published manifest is tampered with', () async {
      final dist = await _dist(
        'verify_tamper',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
      );
      final publish = p.join(temp.path, 'publish');
      await stageRelease(
        tag: 'v1.0.1',
        channel: 'stable',
        keyFile: keys.keyPath,
        out: publish,
        manifestPaths: [p.join(dist.path, manifestName)],
      );
      final latest = File(p.join(publish, 'stable', 'latest.json'));
      final bytes = await latest.readAsBytes();
      bytes[0] = bytes[0] ^ 0x01;
      await latest.writeAsBytes(bytes);

      expect(
        verifyPublishDirectory(directory: publish, pubKeyFile: keys.pubPath),
        throwsA(isA<PackageError>()),
      );
    });

    test('fails when an artifact does not match its entry', () async {
      final dist = await _dist(
        'verify_artifact',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
      );
      final publish = p.join(temp.path, 'publish');
      await stageRelease(
        tag: 'v1.0.1',
        channel: 'stable',
        keyFile: keys.keyPath,
        out: publish,
        manifestPaths: [p.join(dist.path, manifestName)],
      );
      File(
        p.join(publish, 'v1.0.1', 'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg'),
      ).writeAsBytesSync(List.filled(32, 8));

      expect(
        verifyPublishDirectory(directory: publish, pubKeyFile: keys.pubPath),
        throwsA(isA<PackageError>()),
      );
    });

    test('refuses a directory without any published channel', () {
      expect(
        verifyPublishDirectory(directory: temp.path, pubKeyFile: keys.pubPath),
        throwsA(isA<PackageError>()),
      );
    });
  });
}
