import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/common/update_manifest.dart';
import 'package:path/path.dart' as p;

import '../package/manifest.dart';
import '../package/steps.dart';

const latestJsonName = 'latest.json';

const latestSigName = '$latestJsonName.sig';

const publishChannels = ['stable', 'pre'];

/// A fresh Ed25519 signing key pair for keygen: the private file carries the
/// marker so it cannot pass for a public key, and neither target may exist.
Future<({String keyPath, String pubPath})> writeSigningKeyPair(
  String out,
) async {
  final keyPath = p.join(out, updateSigningKeyName);
  final pubPath = p.join(out, updateSigningPubName);
  for (final path in [keyPath, pubPath]) {
    if (File(path).existsSync()) {
      throw PackageError(
        '$path already exists; keygen refuses to overwrite a signing identity',
      );
    }
  }
  final keyPair = await newSigningKeyPair();
  Directory(out).createSync(recursive: true);
  final keyFile = File(keyPath)..createSync(exclusive: true);
  final pubFile = File(pubPath);
  try {
    pubFile.createSync(exclusive: true);
  } on FileSystemException {
    keyFile.deleteSync();
    rethrow;
  }
  if (!Platform.isWindows) {
    final result = await Process.run('chmod', ['600', keyPath]);
    if (result.exitCode != 0) {
      keyFile.deleteSync();
      pubFile.deleteSync();
      throw PackageError('chmod 600 $keyPath exited with ${result.exitCode}');
    }
  }
  keyFile.writeAsStringSync(
    '${signingPrivateKeyContent(base64.encode(await keyPair.extractPrivateKeyBytes()))}\n',
  );
  pubFile.writeAsStringSync(
    '${base64.encode((await keyPair.extractPublicKey()).bytes)}\n',
  );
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
  final version = ReleaseVersion.tryParse(releaseVersionOfTag(tag));
  if (version == null) {
    throw PackageError('--tag $tag is not a release version');
  }
  if (channel == stableUpdateChannel && version.isPrerelease) {
    throw PackageError(
      'the $stableUpdateChannel channel serves stable versions only; '
      '$tag is a prerelease',
    );
  }
  final stagedNotes = notes?.isEmpty ?? true ? null : notes;
  if (utf8.encode(stagedNotes ?? '').length > maxManifestNotesBytes) {
    throw const PackageError(
      '--notes is longer than the $maxManifestNotesBytes bytes '
      'a manifest carries',
    );
  }
  final stagedNotesUrl = notesUrl?.isEmpty ?? true ? null : notesUrl;
  if (stagedNotesUrl != null && !isValidNotesUrl(stagedNotesUrl)) {
    throw PackageError(
      '--notes-url $stagedNotesUrl is not an https URL with a host',
    );
  }
  final key = await _readSigningKey(keyFile);
  final signingKeyBase64 = base64.encode((await key.extractPublicKey()).bytes);
  String? recordedKey;
  final staged = <({ManifestEntry entry, String directory})>[];
  final names = <String>{};
  for (final manifestPath in manifestPaths) {
    final Map<String, dynamic> document;
    try {
      document = manifestJsonAt(manifestPath);
    } on FileSystemException {
      throw PackageError('$manifestPath does not exist or is unreadable');
    } on FormatException {
      throw PackageError('$manifestPath does not hold a JSON manifest');
    } on TypeError {
      throw PackageError('$manifestPath does not hold a JSON object');
    }
    final directory = p.dirname(manifestPath);
    final buildMode = readManifestBuildModeOf(document);
    if (buildMode != productionBuildMode) {
      throw PackageError(
        '$manifestPath records buildMode $buildMode; stage only publishes '
        '$productionBuildMode builds',
      );
    }
    final updatePublicKeyBase64 = switch (document['updatePublicKey']) {
      final String key when key.isNotEmpty => key,
      _ => '',
    };
    if (updatePublicKeyBase64.isEmpty) {
      throw PackageError(
        '$manifestPath records no updatePublicKey; rebuild it with the '
        'current tool so stage can pin the signing key',
      );
    }
    if (recordedKey == null) {
      recordedKey = updatePublicKeyBase64;
    } else if (recordedKey != updatePublicKeyBase64) {
      throw const PackageError('the manifests disagree on updatePublicKey');
    }
    final manifestVersion = releaseVersionOfTag(tag);
    for (final entry in readManifestOf(document)) {
      if (entry.version != manifestVersion) {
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
  if (recordedKey != signingKeyBase64) {
    throw PackageError(
      'the manifests record the update public key $recordedKey, but '
      '--key-file $keyFile signs with $signingKeyBase64; stage refuses to '
      'publish under another key',
    );
  }
  final sorted = [...staged]
    ..sort((a, b) => a.entry.name.compareTo(b.entry.name));
  final manifestBytes = utf8.encode(
    '${const JsonEncoder.withIndent('  ').convert({
      'schema': 1,
      'channel': channel,
      'tag': tag,
      'publishedAt': DateTime.now().toUtc().toIso8601String(),
      'notes': ?stagedNotes,
      'notesUrl': ?stagedNotesUrl,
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
  final String publicKeyBase64;
  try {
    publicKeyBase64 = decodeUpdatePublicKeyFile(pubKeyFile);
  } on ReleaseManifestException catch (error) {
    throw PackageError('--pub-key-file $pubKeyFile ${error.reason}');
  }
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
  try {
    return await signingKeyPairOf(
      signingSeedOfFileContent(File(keyFile).readAsStringSync()),
    );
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
