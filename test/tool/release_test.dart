import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/exception.dart';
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
  String updatePublicKeyBase64 = '',
}) async {
  final dist = await Directory.systemTemp.createTemp(name);
  addTearDown(() => dist.delete(recursive: true));
  writeManifest(
    dist.path,
    [_entry(dist, artifact, version, os: os, arch: arch)],
    buildMode: productionBuildMode,
    updatePublicKeyBase64: updatePublicKeyBase64,
  );
  return dist;
}

void main() {
  late Directory temp;
  late ({String keyPath, String pubPath}) keys;
  late String pubKey;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('release_test');
    addTearDown(() => temp.delete(recursive: true));
    keys = await writeSigningKeyPair(p.join(temp.path, 'keys'));
    pubKey = File(keys.pubPath).readAsStringSync().trim();
  });

  group('keygen', () {
    test('writes the marked seed 0600 and the public key', () {
      final key = File(keys.keyPath);
      final pub = File(keys.pubPath);
      final seed = signingSeedOfFileContent(key.readAsStringSync());

      expect(p.basename(keys.keyPath), 'update-signing.key');
      expect(key.statSync().modeString(), 'rw-------');
      expect(
        const LineSplitter().convert(key.readAsStringSync().trim()).first,
        signingPrivateKeyMarker,
      );
      expect(base64.decode(seed), hasLength(32));
      expect(p.basename(keys.pubPath), 'update-signing.pub');
      expect(base64.decode(pub.readAsStringSync().trim()), hasLength(32));
    });

    test('refuses to overwrite an existing identity', () async {
      final key = File(keys.keyPath).readAsStringSync();
      final pub = File(keys.pubPath).readAsStringSync();

      expect(
        () => writeSigningKeyPair(p.join(temp.path, 'keys')),
        throwsA(isA<PackageError>()),
      );
      final single = Directory(p.join(temp.path, 'single'))..createSync();
      File(p.join(single.path, updateSigningPubName)).writeAsStringSync('x');

      expect(
        () => writeSigningKeyPair(single.path),
        throwsA(isA<PackageError>()),
      );
      expect(File(keys.keyPath).readAsStringSync(), key);
      expect(File(keys.pubPath).readAsStringSync(), pub);
      expect(
        File(p.join(single.path, updateSigningKeyName)).existsSync(),
        isFalse,
      );
      expect(
        File(p.join(single.path, updateSigningPubName)).readAsStringSync(),
        'x',
      );
    });

    test('grows a key pair stage can sign with', () async {
      final pub = base64.decode(File(keys.pubPath).readAsStringSync().trim());
      final bytes = utf8.encode('manifest');
      final signature = base64.decode(
        await signManifestBytes(
          bytes,
          await signingKeyPairOf(
            signingSeedOfFileContent(File(keys.keyPath).readAsStringSync()),
          ),
        ),
      );

      expect(await verifyManifestSignature(bytes, signature, pub), isTrue);
      expect(
        await verifyManifestSignature([...bytes, 0x20], signature, pub),
        isFalse,
      );
    });

    test('keeps signing with a bare seed from before the marker', () async {
      final legacy = File(p.join(temp.path, 'legacy', updateSigningKeyName))
        ..createSync(recursive: true)
        ..writeAsStringSync(
          signingSeedOfFileContent(File(keys.keyPath).readAsStringSync()),
        );
      final dist = await _dist(
        'stage_legacy_seed',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
        updatePublicKeyBase64: pubKey,
      );

      await stageRelease(
        tag: 'v1.0.1',
        channel: 'stable',
        keyFile: legacy.path,
        out: p.join(temp.path, 'publish-legacy'),
        manifestPaths: [p.join(dist.path, manifestName)],
      );

      await verifyPublishDirectory(
        directory: p.join(temp.path, 'publish-legacy'),
        pubKeyFile: keys.pubPath,
      );
    });
  });

  group('public key inputs', () {
    test('refuses a signing key file by its name, its marker and its case', () {
      expect(
        () => decodeUpdatePublicKeyFile(keys.keyPath),
        throwsA(
          isA<ReleaseManifestException>().having(
            (error) => error.reason,
            'reason',
            'is a signing key file, not a public key',
          ),
        ),
      );
      final marked = File(p.join(temp.path, 'update-signing.pub'))
        ..writeAsStringSync(File(keys.keyPath).readAsStringSync());
      expect(
        () => decodeUpdatePublicKeyFile(marked.path),
        throwsA(
          isA<ReleaseManifestException>().having(
            (error) => error.reason,
            'reason',
            'holds a signing private key, not a public key',
          ),
        ),
      );
      // Same file, different case, on a case-insensitive filesystem.
      final uppercase = File(p.join(temp.path, 'update-signing.KEY'))
        ..writeAsStringSync(
          signingSeedOfFileContent(File(keys.keyPath).readAsStringSync()),
        );
      expect(
        () => decodeUpdatePublicKeyFile(uppercase.path),
        throwsA(
          isA<ReleaseManifestException>().having(
            (error) => error.reason,
            'reason',
            'is a signing key file, not a public key',
          ),
        ),
      );
    });

    test('accepts the public key file', () {
      expect(
        decodeUpdatePublicKeyFile(keys.pubPath),
        File(keys.pubPath).readAsStringSync().trim(),
      );
    });

    test('answers an empty file with a controlled key length error', () {
      final empty = File(p.join(temp.path, 'empty.pub'))..writeAsStringSync('');
      expect(
        () => decodeUpdatePublicKeyFile(empty.path),
        throwsA(
          isA<ReleaseManifestException>().having(
            (error) => error.reason,
            'reason',
            'holds a 0-byte public key, expected 32',
          ),
        ),
      );
    });
  });

  group('stage', () {
    test('writes a signed manifest and copies the artifacts', () async {
      final dist = await _dist(
        'stage_roundtrip',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
        updatePublicKeyBase64: pubKey,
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
      final document = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      expect(DateTime.tryParse(document['publishedAt'] as String), isNotNull);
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
        updatePublicKeyBase64: pubKey,
      );
      final android = await _dist(
        'stage_android',
        'XGENT-HTTP-Proxy-1.0.1-android-arm64.apk',
        '1.0.1',
        os: ReleaseOs.android,
        updatePublicKeyBase64: pubKey,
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
        updatePublicKeyBase64: pubKey,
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
        updatePublicKeyBase64: pubKey,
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

    test('refuses a prerelease tag on the stable channel', () async {
      final dist = await _dist(
        'stage_pre',
        'XGENT-HTTP-Proxy-1.0.1-pre.1-macos-arm64.dmg',
        '1.0.1-pre.1',
        updatePublicKeyBase64: pubKey,
      );

      await stageRelease(
        tag: 'v1.0.1-pre.1',
        channel: 'pre',
        keyFile: keys.keyPath,
        out: p.join(temp.path, 'publish'),
        manifestPaths: [p.join(dist.path, manifestName)],
      );
      expect(
        stageRelease(
          tag: 'v1.0.1-pre.1',
          channel: 'stable',
          keyFile: keys.keyPath,
          out: p.join(temp.path, 'stable'),
          manifestPaths: [p.join(dist.path, manifestName)],
        ),
        throwsA(isA<PackageError>()),
      );
    });

    test('pins the signing key to the one the manifests record', () async {
      final otherKeys = await writeSigningKeyPair(p.join(temp.path, 'other'));
      final withOtherKey = await _dist(
        'stage_other_key',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
        updatePublicKeyBase64: File(
          otherKeys.pubPath,
        ).readAsStringSync().trim(),
      );
      final withoutKey = await _dist(
        'stage_no_key',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
      );

      for (final dist in [withOtherKey, withoutKey]) {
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
      }
    });

    test('reads the manifest file it is given, not the default one', () async {
      final dist = await _dist(
        'stage_named',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
        updatePublicKeyBase64: pubKey,
      );
      File(
        p.join(dist.path, manifestName),
      ).renameSync(p.join(dist.path, 'merged-manifest.json'));

      final latest = await stageRelease(
        tag: 'v1.0.1',
        channel: 'stable',
        keyFile: keys.keyPath,
        out: p.join(temp.path, 'publish'),
        manifestPaths: [p.join(dist.path, 'merged-manifest.json')],
      );
      expect(File(latest).existsSync(), isTrue);

      expect(
        stageRelease(
          tag: 'v1.0.1',
          channel: 'stable',
          keyFile: keys.keyPath,
          out: p.join(temp.path, 'publish2'),
          manifestPaths: [p.join(dist.path, 'missing.json')],
        ),
        throwsA(isA<PackageError>()),
      );
    });

    test('refuses a notes url that is not https', () async {
      final dist = await _dist(
        'stage_notes',
        'XGENT-HTTP-Proxy-1.0.1-macos-arm64.dmg',
        '1.0.1',
        updatePublicKeyBase64: pubKey,
      );

      expect(
        stageRelease(
          tag: 'v1.0.1',
          channel: 'stable',
          keyFile: keys.keyPath,
          out: p.join(temp.path, 'publish'),
          manifestPaths: [p.join(dist.path, manifestName)],
          notesUrl: 'http://download.xgent.ai/http-proxy/notes',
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
        updatePublicKeyBase64: pubKey,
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
        updatePublicKeyBase64: pubKey,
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
