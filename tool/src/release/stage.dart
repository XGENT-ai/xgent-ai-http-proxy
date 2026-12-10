import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/update_manifest.dart';
import 'package:path/path.dart' as p;

import '../package/manifest.dart';
import '../package/steps.dart';

const updateSigningKeyName = 'update-signing.key';

const updateSigningPubName = 'update-signing.pub';

const latestJsonName = 'latest.json';

const latestSigName = '$latestJsonName.sig';

const publishChannels = ['stable', 'pre'];

/// A fresh Ed25519 signing key pair for keygen.
Future<({String keyPath, String pubPath})> writeSigningKeyPair(
  String out,
) async {
  final keyPair = await newSigningKeyPair();
  final keyPath = p.join(out, updateSigningKeyName);
  final pubPath = p.join(out, updateSigningPubName);
  Directory(out).createSync(recursive: true);
  File(keyPath).writeAsStringSync(
    '${base64.encode(await keyPair.extractPrivateKeyBytes())}\n',
  );
  File(pubPath).writeAsStringSync(
    '${base64.encode((await keyPair.extractPublicKey()).bytes)}\n',
  );
  if (!Platform.isWindows) {
    final result = await Process.run('chmod', ['600', keyPath]);
    if (result.exitCode != 0) {
      throw PackageError('chmod 600 $keyPath exited with ${result.exitCode}');
    }
  }
  return (keyPath: keyPath, pubPath: pubPath);
}

/// Merges one or more dist/manifest.json runs into a publish tree: the signed
/// `<out>/<channel>/latest.json` plus the artifacts under `<out>/<tag>/`.
/// Returns the latest.json it wrote.
Future<String> stageRelease({
  required String tag,
  required String channel,
  required String keyFile,
  required String out,
  required List<String> manifestPaths,
  String? notes,
  String? notesUrl,
}) async {
  if (!namesReleaseFiles(tag)) {
    throw PackageError('--tag $tag cannot name release files');
  }
  if (!publishChannels.contains(channel)) {
    throw PackageError(
      '--channel must be one of ${publishChannels.join(', ')}',
    );
  }
  final version = releaseVersionOfTag(tag);
  final key = await _readSigningKey(keyFile);
  final staged = <({ManifestEntry entry, String directory})>[];
  final names = <String>{};
  for (final manifestPath in manifestPaths) {
    final directory = p.dirname(manifestPath);
    final buildMode = readManifestBuildMode(directory);
    if (buildMode != productionBuildMode) {
      throw PackageError(
        '$manifestPath records buildMode $buildMode; stage only publishes '
        '$productionBuildMode builds',
      );
    }
    for (final entry in readManifest(directory)) {
      if (entry.version != version) {
        throw PackageError(
          '$manifestPath holds version ${entry.version}, not the --tag $tag',
        );
      }
      if (!names.add(entry.name)) {
        throw PackageError('${entry.name} appears in more than one manifest');
      }
      await _checkArtifact(directory, entry);
      staged.add((entry: entry, directory: directory));
    }
  }
  if (staged.isEmpty) {
    throw const PackageError('the manifests name no artifacts');
  }
  final sorted = [...staged]
    ..sort((a, b) => a.entry.name.compareTo(b.entry.name));
  final manifestBytes = utf8.encode(
    '${const JsonEncoder.withIndent('  ').convert({
      'schema': 1,
      'channel': channel,
      'tag': tag,
      'notes': ?(notes?.isEmpty ?? true ? null : notes),
      'notesUrl': ?(notesUrl?.isEmpty ?? true ? null : notesUrl),
      'artifacts': [
        for (final staged in sorted) {'name': staged.entry.name, 'size': staged.entry.size, 'sha256': staged.entry.sha256, 'os': staged.entry.os.name, 'arch': staged.entry.arch.name, 'form': staged.entry.form?.name},
      ],
    })}\n',
  );
  final channelDirectory = Directory(p.join(out, channel));
  channelDirectory.createSync(recursive: true);
  final latest = File(p.join(channelDirectory.path, latestJsonName));
  latest.writeAsBytesSync(manifestBytes);
  await File(
    p.join(channelDirectory.path, latestSigName),
  ).writeAsString('${await signManifestBytes(manifestBytes, key)}\n');
  final tagDirectory = Directory(p.join(out, tag));
  tagDirectory.createSync(recursive: true);
  for (final (:entry, :directory) in sorted) {
    File(
      p.join(directory, entry.name),
    ).copySync(p.join(tagDirectory.path, entry.name));
    stdout.writeln('copied ${entry.name} into ${tagDirectory.path}');
  }
  return latest.path;
}

/// Runs the client's parse and signature check over every published channel
/// of a local publish directory, then checks each artifact's size and sha256
/// against the manifest.
Future<void> verifyPublishDirectory({
  required String directory,
  required String pubKeyFile,
}) async {
  final publicKeyBase64 = File(pubKeyFile).readAsStringSync().trim();
  var channels = 0;
  for (final channel in publishChannels) {
    final latest = File(p.join(directory, channel, latestJsonName));
    if (!latest.existsSync()) continue;
    channels++;
    final manifestBytes = await latest.readAsBytes();
    final signature = base64.decode(
      (await File('${latest.path}.sig').readAsString()).trim(),
    );
    final publicKey = base64.decode(publicKeyBase64);
    if (!await verifyManifestSignature(manifestBytes, signature, publicKey)) {
      throw PackageError('$latest does not match its signature');
    }
    final manifest = UpdateManifest.parse(manifestBytes, channel: channel);
    for (final artifact in manifest.artifacts) {
      final file = File(p.join(directory, manifest.tag, artifact.name));
      if (!file.existsSync()) {
        throw PackageError('${artifact.name} is missing from $directory');
      }
      if (file.lengthSync() != artifact.size) {
        throw PackageError(
          '${artifact.name} holds ${file.lengthSync()} bytes, '
          'not the ${artifact.size} the manifest records',
        );
      }
      final digest = (await sha256.bind(file.openRead()).first).toString();
      if (digest != artifact.sha256) {
        throw PackageError('${artifact.name} does not match its sha256');
      }
    }
    stdout.writeln(
      '${latest.path}: ${manifest.artifacts.length} artifacts verified',
    );
  }
  if (channels == 0) {
    throw PackageError('no <channel>/$latestJsonName under $directory');
  }
}

Future<SimpleKeyPair> _readSigningKey(String keyFile) async {
  final seed = File(keyFile).readAsStringSync().trim();
  try {
    return await signingKeyPairOf(seed);
  } on FormatException {
    throw PackageError('$keyFile does not hold a base64 32-byte seed');
  } on ArgumentError {
    throw PackageError('$keyFile does not hold a base64 32-byte seed');
  }
}

Future<void> _checkArtifact(String directory, ManifestEntry entry) async {
  final source = File(p.join(directory, entry.name));
  if (!source.existsSync()) {
    throw PackageError('${entry.name} is missing beside its manifest');
  }
  final digest = (await sha256.bind(source.openRead()).first).toString();
  if (digest != entry.sha256) {
    throw PackageError('${source.path} does not match its manifest');
  }
}
