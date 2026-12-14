import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/macos_update.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show PlatformException;
import 'package:path/path.dart';
import 'package:url_launcher/url_launcher.dart';

sealed class UpdateDownload {
  const UpdateDownload(this.tag);

  final String tag;
}

final class UpdateDownloading extends UpdateDownload {
  const UpdateDownloading(super.tag, {this.received = 0, this.total = 0});

  final int received;

  /// Zero until the server reports a length.
  final int total;
}

final class UpdateReady extends UpdateDownload {
  const UpdateReady(super.tag, this.path);

  final String path;
}

@visibleForTesting
SelfUpdateAsset? Function() resolveSelfUpdateAsset = () => selfUpdateAssetFor(
  Abi.current(),
  replaceable: system.isWindows
      ? isInstalledWindowsBuild
      : macosAppUpdate?.canReplace ?? false,
);

String Function() resolveUpdateBaseUrl = () => updateBaseUrl;

String Function() resolveUpdatePublicKeyBase64 = () => updatePublicKeyBase64;
final MacosAppUpdate? macosAppUpdate = switch (system.isMacOS
    ? appBundleOf(Platform.resolvedExecutable)
    : null) {
  final bundle? => MacosAppUpdate(bundle),
  null => null,
};

Future<String> get macosInstallFailurePath async {
  return join(await appPath.updateDirPath, 'install-failed');
}

SelfUpdateAsset? get selfUpdateAsset => resolveSelfUpdateAsset();

@visibleForTesting
Future<bool> Function(Uri uri) launchReleasePage = launchUrl;

const appReleaseLine = ReleaseLine.dev;

const _builtReleaseTag = String.fromEnvironment('RELEASE_TAG');

/// A prerelease build carries only `X.Y.Z` as its version name, so the tag
/// tool/package.dart writes into env.json is what tells it apart.
ReleaseVersion installedReleaseVersion(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) {
  return ReleaseVersion.tryParse(builtTag) ??
      ReleaseVersion.tryParse(packageVersion) ??
      const ReleaseVersion(0, 0, 0);
}

/// About names a prerelease by its tag, which its version name leaves out.
String installedVersionLabel(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) => ReleaseVersion.tryParse(builtTag)?.toString() ?? 'v$packageVersion';

/// The installed version as the update card sets it beside a tag without its
/// leading `v`.
String installedVersionName(
  String packageVersion, {
  String builtTag = _builtReleaseTag,
}) => installedVersionLabel(
  packageVersion,
  builtTag: builtTag,
).replaceFirst(RegExp('^v'), '');

/// Opens the manifest's notes URL, or the platform asset's direct download
/// address when the manifest names none; false when neither exists.
Future<bool> openReleasePage({
  required String tag,
  String? notesUrl,
  SelfUpdateAsset? asset,
}) {
  if (notesUrl case final url? when url.isNotEmpty) {
    return launchReleasePage(Uri.parse(url));
  }
  final name = asset == null ? null : updateAssetName(tag, asset);
  return name == null
      ? Future.value(false)
      : launchReleasePage(releaseAssetUri(tag, name));
}

/// Opens a release's notes page or its verified download; false if none.
Future<bool> openReleaseDownload({
  required Map<String, dynamic> release,
  SelfUpdateAsset? asset,
}) {
  final notesUrl = release['notesUrl'] as String?;
  if (notesUrl case final url? when url.isNotEmpty) {
    return launchReleasePage(Uri.parse(url));
  }
  if (asset == null) return Future.value(false);
  final name = updateAssetName(release['tag_name'] as String, asset);
  for (final entry in release['assets'] as List? ?? const []) {
    if (entry is Map<String, dynamic> && entry['name'] == name) {
      final url = entry['url'];
      if (url is String) return launchReleasePage(Uri.parse(url));
    }
  }
  return Future.value(false);
}

Uri releaseAssetUri(String tag, String name) {
  final base = resolveUpdateBaseUrl();
  final trimmed = base.endsWith('/')
      ? base.substring(0, base.length - 1)
      : base;
  return Uri.parse('$trimmed/$tag/$name');
}

Future<String> fileSha256(String path) {
  return Isolate.run(() async {
    final digest = await sha256.bind(File(path).openRead()).first;
    return digest.toString();
  });
}

// The installer that relaunched the app may still hold its file open.
Future<void> clearUpdateDownloads() async {
  try {
    await app?.clearDownloads();
    await safeDeletePath(await appPath.updateDirPath);
  } on PlatformException catch (error) {
    commonPrint.log(
      'Clearing system downloads failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  } on FileSystemException catch (error) {
    commonPrint.log(
      'Clearing update downloads failed: ${compactError(error)}',
      logLevel: LogLevel.warning,
    );
  }
}

// Inno Setup writes unins000.exe beside the app; the portable zip has none.
bool get isInstalledWindowsBuild {
  return File(join(appPath.executableDirPath, 'unins000.exe')).existsSync();
}

// inno_setup.iss waits for `updatefrom` to exit, then relaunches the app.
String windowsUpdateArguments(int pid) {
  return '/SILENT /SUPPRESSMSGBOXES /NORESTART /SP- /updatefrom=$pid';
}
