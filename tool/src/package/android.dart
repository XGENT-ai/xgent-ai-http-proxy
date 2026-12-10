import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'steps.dart';

const apkOutputPath = 'build/app/outputs/flutter-apk';

const androidApplicationId = 'ai.xgent.httpproxy';

const androidKeystorePath = 'android/app/keystore.jks';

const androidSigningProperties = ['storePassword', 'keyAlias', 'keyPassword'];

const androidAbis = {
  ReleaseArch.arm64: 'arm64-v8a',
  ReleaseArch.armv7: 'armeabi-v7a',
  ReleaseArch.amd64: 'x86_64',
};

const androidFlutterTargets = {
  ReleaseArch.arm64: 'android-arm64',
  ReleaseArch.armv7: 'android-arm',
  ReleaseArch.amd64: 'android-x64',
};

String flutterApkName(ReleaseArch arch) {
  return arch == ReleaseArch.universal
      ? 'app-release.apk'
      : 'app-${androidAbis[arch]}-release.apk';
}

/// A production build needs the release keystore and its passwords before
/// Gradle runs; without them Gradle would silently fall back to the debug key.
void checkAndroidReleaseSigning(String root) {
  final keystore = File(p.join(root, androidKeystorePath));
  if (!keystore.existsSync()) {
    throw const PackageError('$androidKeystorePath is missing');
  }
  final properties = androidLocalProperties(root);
  final missing = [
    for (final name in androidSigningProperties)
      if ((properties[name] ?? '').trim().isEmpty) name,
  ];
  if (missing.isNotEmpty) {
    throw PackageError(
      'android/local.properties lacks ${missing.join(', ')} for the release keystore',
    );
  }
}

Map<String, String> androidLocalProperties(String root) {
  final properties = <String, String>{};
  final file = File(p.join(root, 'android/local.properties'));
  if (!file.existsSync()) return properties;
  for (final line in const LineSplitter().convert(file.readAsStringSync())) {
    final separator = line.indexOf('=');
    if (separator <= 0) continue;
    properties[line.substring(0, separator).trim()] = line
        .substring(separator + 1)
        .trim()
        .replaceAll(r'\:', ':');
  }
  return properties;
}

/// The newest build-tools version of the local SDK that ships [tool].
String androidBuildTool(String root, String tool) {
  final sdkDir = androidLocalProperties(root)['sdk.dir'];
  if (sdkDir == null || sdkDir.isEmpty) {
    throw const PackageError('android/local.properties lacks sdk.dir');
  }
  final versions =
      Directory(p.join(sdkDir, 'build-tools'))
          .listSync()
          .whereType<Directory>()
          .where((directory) => File(p.join(directory.path, tool)).existsSync())
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path));
  if (versions.isEmpty) {
    throw PackageError('no build-tools of the SDK at $sdkDir ships $tool');
  }
  return p.join(versions.first.path, tool);
}

/// Refuses an APK whose signer, package id or versionCode is not the one the
/// release publishes; apksigner accepts any valid key, so the packager has to
/// compare the certificate itself.
TargetPlan planApk(PackageContext context, List<ReleaseArch> arches) {
  final artifacts = [
    for (final arch in arches)
      PlannedArtifact(name: context.assetName(arch, 'apk'), arch: arch),
  ];
  return TargetPlan(
    steps: [
      Task('copy ${arches.map(flutterApkName).join(', ')} from $apkOutputPath '
          'into ${context.outputDirectory}', () async {
        for (final (index, arch) in arches.indexed) {
          File(
            context.path('$apkOutputPath/${flutterApkName(arch)}'),
          ).copySync(context.outputPath(artifacts[index].name));
        }
      }),
      if (context.release)
        Task(
          'verify the signature, package id and versionCode of the APKs',
          () async {
            final fingerprint = context.expectedSha256
                ?.replaceAll(':', '')
                .toLowerCase();
            if (fingerprint == null || fingerprint.length != 64) {
              throw const PackageError(
                '--release for android needs --expected-sha256 of the release certificate',
              );
            }
            final apksigner = androidBuildTool(context.root, 'apksigner');
            final aapt = androidBuildTool(context.root, 'aapt');
            for (final artifact in artifacts) {
              final apk = context.outputPath(artifact.name);
              final certs = await capture(apksigner, [
                'verify',
                '--print-certs',
                apk,
              ]);
              final signer = RegExp(
                r'Signer #\d+ certificate SHA-256 digest:\s*([0-9a-fA-F:]+)',
              ).firstMatch(certs)?[1]?.replaceAll(':', '').toLowerCase();
              if (signer != fingerprint) {
                throw PackageError(
                  '${artifact.name} is signed by ${signer ?? 'no certificate'}, '
                  'not the expected $fingerprint',
                );
              }
              final badging = await capture(aapt, ['dump', 'badging', apk]);
              final package = RegExp(
                "package: name='([^']*)' versionCode='([^']*)'",
              ).firstMatch(badging);
              if (package?[1] != androidApplicationId) {
                throw PackageError(
                  '${artifact.name} is the ${package?[1] ?? 'unknown'} package, '
                  'not $androidApplicationId',
                );
              }
              if (package?[2] != context.buildNumber) {
                throw PackageError(
                  '${artifact.name} carries versionCode ${package?[2]}, '
                  'not the pubspec build number ${context.buildNumber}',
                );
              }
            }
          },
        ),
    ],
    artifacts: artifacts,
  );
}
