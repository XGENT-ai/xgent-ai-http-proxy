import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'context.dart';
import 'steps.dart';

const macosProductsPath = 'build/macos/Build/Products/Release';

const macosDebugProductsPath = 'build/macos/Build/Products/Debug';

const developerIdIdentityName = 'Developer ID Application';

String macosProductsPathOf(PackageContext context) =>
    context.release ? macosProductsPath : macosDebugProductsPath;

/// The one "Developer ID Application" identity in the login keychain; the
/// packager reads its subject from the keychain instead of hardcoding it.
Future<String> developerIdIdentity() async {
  final result = await Process.run(
    'security',
    ['find-identity', '-v', '-p', 'codesigning'],
    stdoutEncoding: utf8,
    stderrEncoding: utf8,
  );
  final identities = [
    for (final match in _identityPattern.allMatches(
      '${result.stdout}${result.stderr}',
    ))
      if (match[1]!.contains(developerIdIdentityName)) match[1]!,
  ];
  if (identities.length != 1) {
    throw PackageError(
      'the keychain holds ${identities.length} '
      '$developerIdIdentityName identities, expected 1: ${identities.join(', ')}',
    );
  }
  return identities.single;
}

final _identityPattern = RegExp(
  r'^\s*\d+\)\s+[0-9A-F]{40}\s+"([^"]*)"',
  multiLine: true,
);

/// appdmg writes the window layout into `.DS_Store` itself, so packaging
/// never drives Finder.
TargetPlan planDmg(PackageContext context) {
  final config = context.makeConfig('dmg');
  if (config case {'background': final String background}) {
    config['background'] = context.path(background);
  }
  final name = context.assetName(context.arch, 'dmg');
  final products = macosProductsPathOf(context);
  final stage = context.stagingPath('dmg');
  final spec = p.join(stage, 'appdmg.json');
  final output = context.outputPath(name);

  return TargetPlan(
    steps: [
      Task(
        'copy the .app from $products into $stage and write $spec',
        () async {
          await recreateDirectory(stage);
          final apps = Directory(
            context.path(products),
          ).listSync().where((entity) => entity.path.endsWith('.app')).toList();
          if (apps.length != 1) {
            throw PackageError(
              '$products holds ${apps.length} .app bundles, expected 1',
            );
          }
          await Command('cp', [
            '-RH',
            apps.single.path,
            stage,
          ]).run(verbose: false);
          File(spec).writeAsStringSync(jsonEncode(config));
          final previous = File(output);
          if (previous.existsSync()) previous.deleteSync();
        },
      ),
      if (context.release) ...[
        Task('timestamp-sign the copied .app for notarization', () async {
          final identity = await developerIdIdentity();
          final copiedApp = Directory(
            stage,
          ).listSync().where((entity) => entity.path.endsWith('.app')).single;
          // Go builds FlClashCore unsigned and the runner executable comes
          // out without a secure timestamp, so notarization rejects both.
          await Command('codesign', [
            '--force',
            '--timestamp',
            '--options',
            'runtime',
            '--sign',
            identity,
            p.join(copiedApp.path, 'Contents', 'MacOS', 'FlClashCore'),
          ]).run(verbose: false);
          await Command('codesign', [
            '--force',
            '--timestamp',
            '--options',
            'runtime',
            '--entitlements',
            'macos/Runner/Release.entitlements',
            '--sign',
            identity,
            copiedApp.path,
          ]).run(verbose: false);
        }),
      ],
      Command('appdmg', [spec, output]),
      if (context.release) ...[
        Task('sign $name with the Developer ID identity', () async {
          await Command('codesign', [
            '--timestamp',
            '--sign',
            await developerIdIdentity(),
            output,
          ]).run(verbose: false);
        }),
        Command('xcrun', [
          'notarytool',
          'submit',
          output,
          '--keychain-profile',
          context.notaryProfile!,
          '--wait',
        ]),
        Command('xcrun', ['stapler', 'staple', output]),
      ],
    ],
    artifacts: [PlannedArtifact(name: name, arch: context.arch)],
  );
}
