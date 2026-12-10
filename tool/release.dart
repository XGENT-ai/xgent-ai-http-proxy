import 'dart:io';

import 'package:args/args.dart';

import 'src/package/steps.dart';
import 'src/release/stage.dart';

ArgParser createReleaseArgParser() {
  return ArgParser()
    ..addOption(
      'out',
      help:
          'Directory keygen writes into, or the publish '
          'tree stage writes and verify reads.',
    )
    ..addOption('tag', help: 'Release tag the staged manifests belong to.')
    ..addOption(
      'channel',
      allowed: publishChannels,
      help: 'Update channel the staged manifest serves.',
    )
    ..addOption(
      'key-file',
      help: 'Signing key file stage signs latest.json with.',
    )
    ..addOption(
      'pub-key-file',
      help: 'Public key file verify checks the signatures against.',
    )
    ..addOption(
      'publish-dir',
      help: 'Local publish directory verify reads; no URLs.',
    )
    ..addMultiOption(
      'manifest',
      help: 'A dist/manifest.json to merge, once per producing machine.',
    )
    ..addOption('notes', help: 'Release notes the manifest carries.')
    ..addOption('notes-url', help: 'Release page the manifest links.')
    ..addFlag('help', abbr: 'h', negatable: false);
}

void _usage(ArgParser parser) {
  stderr
    ..writeln('Usage: dart tool/release.dart <keygen|stage|verify> [options]')
    ..writeln()
    ..writeln(
      'keygen: writes update-signing.key and update-signing.pub into --out.',
    )
    ..writeln(
      'stage: signs and merges dist/manifest.json runs into a publish tree.',
    )
    ..writeln('verify: checks a local publish tree against --pub-key-file.')
    ..writeln()
    ..writeln(parser.usage);
}

Future<int> _keygen(ArgResults results) async {
  final out = results['out'] as String?;
  if (out == null) {
    throw const PackageError('keygen needs --out <dir>');
  }
  final paths = await writeSigningKeyPair(out);
  stdout
    ..writeln('wrote ${paths.keyPath} (keep it offline)')
    ..writeln(
      'wrote ${paths.pubPath} (this is the value UPDATE_PUBLIC_KEY carries)',
    );
  return 0;
}

Future<int> _stage(ArgResults results) async {
  final manifests = results['manifest'] as List<String>;
  final missing = [
    if (results['tag'] == null) '--tag',
    if (results['channel'] == null) '--channel',
    if (results['key-file'] == null) '--key-file',
    if (results['out'] == null) '--out',
    if (manifests.isEmpty) '--manifest',
  ];
  if (missing.isNotEmpty) {
    throw PackageError('stage needs ${missing.join(', ')}');
  }
  final latest = await stageRelease(
    tag: results['tag'] as String,
    channel: results['channel'] as String,
    keyFile: results['key-file'] as String,
    out: results['out'] as String,
    manifestPaths: manifests,
    notes: results['notes'] as String?,
    notesUrl: results['notes-url'] as String?,
  );
  stdout.writeln('wrote $latest and $latestSigName');
  return 0;
}

Future<int> _verify(ArgResults results) async {
  final missing = [
    if (results['publish-dir'] == null) '--publish-dir',
    if (results['pub-key-file'] == null) '--pub-key-file',
  ];
  if (missing.isNotEmpty) {
    throw PackageError('verify needs ${missing.join(', ')}');
  }
  await verifyPublishDirectory(
    directory: results['publish-dir'] as String,
    pubKeyFile: results['pub-key-file'] as String,
  );
  return 0;
}

Future<void> main(List<String> arguments) async {
  final parser = createReleaseArgParser();
  try {
    final results = parser.parse(arguments.skip(1).toList());
    if (results['help'] as bool) {
      _usage(parser);
      exit(0);
    }
    if (results.rest.isNotEmpty) {
      stderr.writeln('release: unexpected ${results.rest.join(' ')}');
      _usage(parser);
      exit(64);
    }
    exit(await switch (arguments.firstOrNull) {
      'keygen' => _keygen(results),
      'stage' => _stage(results),
      'verify' => _verify(results),
      _ => throw const PackageError(
        'the first argument must be keygen, stage or verify',
      ),
    });
  } on PackageError catch (error) {
    stderr.writeln('release: $error');
    exit(1);
  } on FormatException catch (error) {
    stderr.writeln('release: ${error.message}');
    _usage(parser);
    exit(64);
  }
}
