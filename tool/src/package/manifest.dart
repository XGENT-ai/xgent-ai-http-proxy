import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'steps.dart';

const productionBuildMode = 'production';

const developmentBuildMode = 'development';

const manifestName = 'manifest.json';

class ManifestEntry {
  const ManifestEntry({
    required this.name,
    required this.sha256,
    required this.size,
    required this.line,
    required this.version,
    required this.channel,
    required this.os,
    required this.arch,
    required this.form,
    required this.commit,
  });

  factory ManifestEntry.fromJson(Map<String, dynamic> json) {
    return ManifestEntry(
      name: json['name'] as String,
      sha256: json['sha256'] as String,
      size: json['size'] as int,
      line: ReleaseLine.values.byName(json['line'] as String),
      version: json['version'] as String,
      channel: json['channel'] as String,
      os: ReleaseOs.values.byName(json['os'] as String),
      arch: ReleaseArch.values.byName(json['arch'] as String),
      form: switch (json['form']) {
        final String form => ReleaseForm.values.byName(form),
        _ => null,
      },
      commit: json['commit'] as String,
    );
  }

  final String name;
  final String sha256;
  final int size;
  final ReleaseLine line;
  final String version;
  final String channel;
  final ReleaseOs os;
  final ReleaseArch arch;
  final ReleaseForm? form;
  final String commit;

  Map<String, Object?> toJson() => {
    'name': name,
    'sha256': sha256,
    'size': size,
    'line': line.name,
    'version': version,
    'channel': channel,
    'os': os.name,
    'arch': arch.name,
    'form': form?.name,
    'commit': commit,
  };
}

Future<ManifestEntry> describeArtifact(
  PackageContext context,
  PlannedArtifact artifact,
) async {
  final file = File(context.outputPath(artifact.name));
  if (!file.existsSync()) {
    throw PackageError('${file.path} was planned but not written');
  }
  return ManifestEntry(
    name: artifact.name,
    sha256: (await sha256.bind(file.openRead()).first).toString(),
    size: file.lengthSync(),
    line: context.line,
    version: context.version,
    channel: context.channel,
    os: context.os,
    arch: artifact.arch,
    form: artifact.form,
    commit: context.commit,
  );
}

String checksumsText(List<ManifestEntry> entries) {
  return entries.map((entry) => '${entry.sha256}  ${entry.name}\n').join();
}

String writeManifest(
  String directory,
  List<ManifestEntry> entries, {
  required String buildMode,
  String updatePublicKeyBase64 = '',
}) {
  final lines = {for (final entry in entries) (entry.line, entry.version)};
  if (lines.length != 1) {
    throw PackageError(
      'one manifest holds one line and version, these artifacts have $lines',
    );
  }
  final checksums = releaseChecksumsName(lines.single.$2);
  final sorted = [...entries]..sort((a, b) => a.name.compareTo(b.name));
  File(p.join(directory, checksums)).writeAsStringSync(checksumsText(sorted));
  File(p.join(directory, manifestName)).writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert({
      'checksums': checksums,
      'buildMode': buildMode,
      if (updatePublicKeyBase64.isNotEmpty) 'updatePublicKey': updatePublicKeyBase64,
      'artifacts': [for (final entry in sorted) entry.toJson()],
    })}\n',
  );
  return checksums;
}

List<ManifestEntry> readManifest(String directory) {
  return readManifestOf(manifestJson(directory));
}

List<ManifestEntry> readManifestOf(Map<String, dynamic> document) {
  return [
    for (final entry in document['artifacts'] as List)
      ManifestEntry.fromJson(entry as Map<String, dynamic>),
  ];
}

Map<String, dynamic> manifestJson(String directory) {
  return manifestJsonAt(p.join(directory, manifestName));
}

/// Reads the manifest at the exact [path], not the default file beside it.
Map<String, dynamic> manifestJsonAt(String path) {
  final json = jsonDecode(File(path).readAsStringSync());
  return json as Map<String, dynamic>;
}

/// A manifest without the field predates the build modes and stays
/// non-production; a present value must name a known mode, or the merger
/// would treat it as uninitialized and pin a later production key onto a
/// build nobody configured.
String readManifestBuildMode(String directory) {
  return readManifestBuildModeOf(manifestJson(directory));
}

String readManifestBuildModeOf(Map<String, dynamic> document) {
  final buildMode = document['buildMode'];
  return switch (buildMode) {
    productionBuildMode => productionBuildMode,
    developmentBuildMode => developmentBuildMode,
    null => developmentBuildMode,
    _ => throw PackageError(
      'records buildMode ${jsonEncode(buildMode)}; rebuild it with the '
      'current tool so the merged manifest names a known build mode',
    ),
  };
}

/// Gathers the artifacts of several runs, as CI's per-platform jobs leave
/// them, into one directory with one manifest and one checksum file.
Future<String> mergeManifests(List<String> inputs, String output) async {
  Directory(output).createSync(recursive: true);
  final entries = <ManifestEntry>[];
  final names = <String>{};
  var buildMode = '';
  var updatePublicKey = '';
  for (final input in inputs) {
    final document = manifestJson(input);
    final mode = readManifestBuildModeOf(document);
    if (buildMode.isEmpty) {
      buildMode = mode;
    } else if (buildMode != mode) {
      throw const PackageError('the manifests disagree on buildMode');
    }
    final key = switch (document['updatePublicKey']) {
      final String key when key.isNotEmpty => key,
      _ => '',
    };
    if (key.isEmpty && mode == productionBuildMode) {
      throw PackageError(
        '$input records no updatePublicKey; rebuild it with the current '
        'tool so the merged manifest pins the signing key',
      );
    }
    if (updatePublicKey.isEmpty) {
      updatePublicKey = key;
    } else if (updatePublicKey != key) {
      throw const PackageError('the manifests disagree on updatePublicKey');
    }
    for (final entry in readManifestOf(document)) {
      if (!names.add(entry.name)) {
        throw PackageError('${entry.name} appears in more than one manifest');
      }
      final source = File(p.join(input, entry.name));
      final digest = (await sha256.bind(source.openRead()).first).toString();
      if (digest != entry.sha256) {
        throw PackageError('${source.path} does not match its manifest');
      }
      if (!p.equals(input, output)) {
        source.copySync(p.join(output, entry.name));
      }
      entries.add(entry);
    }
  }
  return writeManifest(
    output,
    entries,
    buildMode: buildMode,
    updatePublicKeyBase64: updatePublicKey,
  );
}
