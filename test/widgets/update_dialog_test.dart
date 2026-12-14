import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/update_manifest.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:prism_ui/common_button.dart';

import '../helpers/app_paths.dart';
import '../helpers/test_app.dart';
import '../helpers/host_scaffold.dart';

class _ReleaseAdapter implements HttpClientAdapter {
  _ReleaseAdapter(this.manifest, this.signature, this.asset);

  final List<int> manifest;
  final List<int> signature;
  final ResponseBody Function() asset;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.uri.path;
    if (path.endsWith('/stable/latest.json.sig')) {
      return ResponseBody.fromBytes(signature, 200);
    }
    if (path.endsWith('/stable/latest.json')) {
      return ResponseBody.fromBytes(manifest, 200);
    }
    return asset();
  }

  @override
  void close({bool force = false}) {}
}

const _runningVersion = '0.8.95';

const _payload =
    '{"schemaVersion":2,"versions":[{"version":"0.8.96","tag":"v0.8.96",'
    '"date":"2026-08-16","prerelease":false,"groups":['
    '{"type":"breaking","entries":[{"id":"af20769","text":'
    '"Re-import backups"}]},'
    '{"type":"feat","entries":[{"id":"1a2b3c4","text":'
    '"Override scripts"}]}]}]}';

const _bulletsOnly =
    '<!-- flclash:changelog:begin -->\n'
    '- Override scripts\n'
    '<!-- flclash:changelog:end -->\n';

String _bodyWith(String payload) =>
    '$_bulletsOnly\n<!-- flclash:changelog:json\n$payload\n-->\n';

Map<String, dynamic> release(String? body) => <String, dynamic>{
  'tag_name': 'v0.8.96',
  'channel': 'stable',
  'body': body,
};

Future<ProviderContainer> pumpApp(WidgetTester tester, {Locale? locale}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  // appSettingProvider is autoDispose; in the app `configProvider` keeps it
  // alive, so the test has to hold a listener or edits are dropped.
  container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
  container
      .read(viewSizeProvider.notifier)
      .update((_) => const Size(1200, 800));

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: locale,
        child: const HostScaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  await tester.pump();
  return container;
}

/// The dialog blocks until the user answers, so tests must close it before
/// awaiting the call that opened it.
Future<void> tapCancel(WidgetTester tester) async {
  await tester.tap(find.byType(TextButton).first);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: 'FlClash',
      packageName: 'com.follow.clash',
      version: _runningVersion,
      buildNumber: '1',
    );
  });

  testWidgets('renders the grouped notes carried by the release', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bodyWith(_payload)));
    await tester.pumpAndSettle();

    expect(find.textContaining('v0.8.96'), findsOneWidget);
    expect(find.textContaining('Re-import backups'), findsOneWidget);
    expect(find.textContaining('Override scripts'), findsOneWidget);
    expect(find.textContaining('Breaking changes'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('localizes the group titles but not the entries', (tester) async {
    final container = await pumpApp(tester, locale: const Locale('zh', 'CN'));

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bodyWith(_payload)));
    await tester.pumpAndSettle();

    // Entry copy comes from the release payload and is English only; the group
    // headings still follow the app locale.
    expect(find.textContaining('新功能'), findsOneWidget);
    expect(find.textContaining('Override scripts'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('falls back to the bullets of a release without a payload', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bulletsOnly));
    await tester.pumpAndSettle();

    expect(find.textContaining('- Override scripts'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('stops reminding when an automatic check is dismissed', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bodyWith(_payload)));
    await tester.pumpAndSettle();
    await tapCancel(tester);
    await shown;

    expect(container.read(appSettingProvider).autoCheckUpdate, isFalse);
  });

  group('a build that updates itself', () {
    const asset = 'XGENT-HTTP-Proxy-0.8.96-android-arm64.apk';
    const armv7Asset = 'XGENT-HTTP-Proxy-0.8.96-android-armv7.apk';
    const updateBase = 'https://update.xgent.example/http-proxy/';
    final package = utf8.encode('package');
    final digest = sha256.convert(package).toString();
    late Directory home;
    late SelfUpdateAsset? Function() resolveAsset;
    late SelfUpdateAsset? Function() resolvePlatformAsset;
    late HttpClientAdapter adapter;
    late Future<bool> Function(Uri) launch;
    late String Function() previousBase;
    late String Function() previousPublicKey;
    final launched = <Uri>[];
    late SimpleKeyPair keyPair;
    late String publicKey;
    const prompt = 'The release carries no package for this platform.';

    setUp(() async {
      home = await Directory.systemTemp.createTemp('self_update');
      await useAppPaths(home);
      resolveAsset = resolveSelfUpdateAsset;
      resolvePlatformAsset = resolveDownloadAsset;
      resolveDownloadAsset = () => const (
        os: ReleaseOs.macos,
        arch: ReleaseArch.arm64,
        form: null,
        extension: 'dmg',
      );
      adapter = request.releaseDio.httpClientAdapter;
      launch = launchReleasePage;
      previousBase = resolveUpdateBaseUrl;
      previousPublicKey = resolveUpdatePublicKeyBase64;
      launched.clear();
      launchReleasePage = (uri) async {
        launched.add(uri);
        return true;
      };
      resolveSelfUpdateAsset = () => (
        os: ReleaseOs.android,
        arch: ReleaseArch.arm64,
        form: null,
        extension: 'apk',
      );
      keyPair = await newSigningKeyPair();
      publicKey = base64.encode((await keyPair.extractPublicKey()).bytes);
      resolveUpdateBaseUrl = () => updateBase;
      resolveUpdatePublicKeyBase64 = () => publicKey;
    });

    tearDown(() async {
      resolveSelfUpdateAsset = resolveAsset;
      resolveDownloadAsset = resolvePlatformAsset;
      request.releaseDio.httpClientAdapter = adapter;
      launchReleasePage = launch;
      resolveUpdateBaseUrl = previousBase;
      resolveUpdatePublicKeyBase64 = previousPublicKey;
      await home.delete(recursive: true);
    });

    Map<String, Object?> manifestAsset(String name, {String? arch}) => {
      'name': name,
      'size': package.length,
      'sha256': digest,
      'os': 'android',
      'arch': arch ?? 'arm64',
      'form': null,
    };

    Future<({List<int> manifest, List<int> signature})> signedManifest(
      List<Map<String, Object?>> artifacts,
    ) async {
      final manifest = utf8.encode(
        jsonEncode({
          'schema': 1,
          'channel': 'stable',
          'tag': 'v0.8.96',
          'publishedAt': '2026-08-16T00:00:00Z',
          'notes': '',
          'artifacts': artifacts,
        }),
      );
      return (
        manifest: manifest,
        // The library reads the .sig body as base64 text, as stage writes it.
        signature: utf8.encode(await signManifestBytes(manifest, keyPair)),
      );
    }

    /// Downloading touches the disk and an isolate, which only make progress
    /// outside the fake-async zone.
    Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 50 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    bool shows(String text) => find.text(text).evaluate().isNotEmpty;

    Future<ProviderContainer> startUpdate(
      WidgetTester tester, {
      Map<String, dynamic>? data,
    }) async {
      final container = await pumpApp(tester);
      final shown = container
          .read(commonActionProvider.notifier)
          .checkUpdateResultHandle(
            data: data ?? release(_bulletsOnly),
            isUser: true,
          );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Update'));
      await tester.pump();
      await shown;
      return container;
    }

    testWidgets('reports a file that fails its check', (tester) async {
      final (:manifest, :signature) = await signedManifest([
        manifestAsset(asset),
      ]);
      request.releaseDio.httpClientAdapter = _ReleaseAdapter(
        manifest,
        signature,
        () => ResponseBody.fromBytes(utf8.encode('tampered'), 200),
      );

      final container = await startUpdate(tester);
      expect(
        container.read(updateDownloadStateProvider),
        isA<UpdateDownloading>(),
      );
      await settleUntil(tester, () => shows('Update failed'));
      await tester.pumpAndSettle();

      expect(
        find.text('The downloaded update could not be verified.'),
        findsOneWidget,
      );
      expect(container.read(updateDownloadStateProvider), isNull);
      expect(File('${home.path}/update/$asset').existsSync(), isFalse);

      await tapCancel(tester);
    });

    testWidgets('prompts when the release lacks the platform package', (
      tester,
    ) async {
      final (:manifest, :signature) = await signedManifest([
        manifestAsset(armv7Asset, arch: 'armv7'),
      ]);
      request.releaseDio.httpClientAdapter = _ReleaseAdapter(
        manifest,
        signature,
        () => ResponseBody.fromBytes(package, 200),
      );

      final printed = <String>[];
      final previousPrint = debugPrint;
      debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
      addTearDown(() => debugPrint = previousPrint);

      final container = await startUpdate(tester);
      await settleUntil(tester, () => shows(prompt));
      await tester.pumpAndSettle();

      expect(container.read(updateDownloadStateProvider), isNull);
      expect(launched, isEmpty);
      expect(shows(prompt), isTrue);
      expect(shows('View release page'), isFalse);
      final banners = printed.where((line) => line.contains('banner: '));
      expect(banners, hasLength(1));
      expect(banners.single, contains('Downloading the update'));
      expect(shows('Update failed'), isFalse);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets(
      'opens the checked link and banners when the manifest drops the package',
      (tester) async {
        final (:manifest, :signature) = await signedManifest([
          manifestAsset(armv7Asset, arch: 'armv7'),
        ]);
        request.releaseDio.httpClientAdapter = _ReleaseAdapter(
          manifest,
          signature,
          () => ResponseBody.fromBytes(package, 200),
        );
        final printed = <String>[];
        final previousPrint = debugPrint;
        debugPrint = (message, {wrapWidth}) => printed.add(message ?? '');
        addTearDown(() => debugPrint = previousPrint);

        final container = await startUpdate(
          tester,
          data: <String, dynamic>{
            'tag_name': 'v0.8.96',
            'channel': 'stable',
            'body': _bulletsOnly,
            'assets': [
              {
                'name': asset,
                'size': package.length,
                'sha256': digest,
                'url': '$updateBase/v0.8.96/$asset',
              },
            ],
          },
        );
        await settleUntil(
          tester,
          () => printed.any((line) => line.contains('release page')),
        );
        await tester.pumpAndSettle();

        expect(launched, [Uri.parse('$updateBase/v0.8.96/$asset')]);
        expect(container.read(updateDownloadStateProvider), isNull);
        expect(shows(prompt), isFalse);
        expect(shows('Update failed'), isFalse);
        await tester.pump(const Duration(seconds: 10));
      },
    );

    testWidgets('downloads without blocking and waits to install', (
      tester,
    ) async {
      final (:manifest, :signature) = await signedManifest([
        manifestAsset(asset),
      ]);
      request.releaseDio.httpClientAdapter = _ReleaseAdapter(
        manifest,
        signature,
        () => ResponseBody.fromBytes(package, 200),
      );

      final container = await startUpdate(tester);
      expect(find.byType(ModalRoute), findsNothing);
      await settleUntil(
        tester,
        () => container.read(updateDownloadStateProvider) is UpdateReady,
      );

      final ready = container.read(updateDownloadStateProvider)! as UpdateReady;
      expect(ready.tag, 'v0.8.96');
      expect(File(ready.path).readAsBytesSync(), package);
      expect(shows('Update failed'), isFalse);

      await tester.runAsync(
        container.read(commonActionProvider.notifier).discardUpdate,
      );
      expect(container.read(updateDownloadStateProvider), isNull);
      expect(File(ready.path).existsSync(), isFalse);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('cancelling the download reports nothing', (tester) async {
      final partial = '${home.path}/update/$asset';
      final body = StreamController<Uint8List>();
      addTearDown(body.close);
      final (:manifest, :signature) = await signedManifest([
        manifestAsset(asset),
      ]);
      request.releaseDio.httpClientAdapter = _ReleaseAdapter(
        manifest,
        signature,
        () => ResponseBody(body.stream, 200),
      );

      final container = await startUpdate(tester);
      await settleUntil(tester, () => File(partial).existsSync());
      container.read(commonActionProvider.notifier).cancelUpdateDownload();
      await settleUntil(
        tester,
        () => container.read(updateDownloadStateProvider) == null,
      );
      await tester.pumpAndSettle();

      expect(container.read(updateDownloadStateProvider), isNull);
      expect(shows('Update failed'), isFalse);
    });

    testWidgets('a manual check offers the release page beside Update', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      final shown = container
          .read(commonActionProvider.notifier)
          .checkUpdateResultHandle(
            data: <String, dynamic>{
              'tag_name': 'v0.8.96',
              'channel': 'stable',
              'body': _bulletsOnly,
              'notesUrl': 'https://update.xgent.example/release-notes',
              'assets': [
                {
                  'name': asset,
                  'size': package.length,
                  'sha256': digest,
                  'url': '$updateBase/v0.8.96/$asset',
                },
              ],
            },
            isUser: true,
          );
      await tester.pumpAndSettle();

      expect(shows('View release page'), isTrue);
      await tester.tap(find.widgetWithText(TextButton, 'View release page'));
      await tester.pumpAndSettle();
      await shown;

      expect(launched, [
        Uri.parse('https://update.xgent.example/release-notes'),
      ]);
      expect(container.read(updateDownloadStateProvider), isNull);
    });

    testWidgets('the page action falls back to the platform package', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      const dmg = 'XGENT-HTTP-Proxy-0.8.96-macos-arm64.dmg';
      final shown = container
          .read(commonActionProvider.notifier)
          .checkUpdateResultHandle(
            data: <String, dynamic>{
              'tag_name': 'v0.8.96',
              'channel': 'stable',
              'body': _bulletsOnly,
              'assets': [
                {
                  'name': dmg,
                  'size': package.length,
                  'sha256': digest,
                  'url': '$updateBase/v0.8.96/$dmg',
                },
              ],
            },
            isUser: true,
          );
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(TextButton, 'View release page'));
      await tester.pumpAndSettle();
      await shown;

      expect(launched, [Uri.parse('$updateBase/v0.8.96/$dmg')]);
      expect(container.read(updateDownloadStateProvider), isNull);
    });

    testWidgets('a release without a page target offers no view action', (
      tester,
    ) async {
      final container = await pumpApp(tester);
      final shown = container
          .read(commonActionProvider.notifier)
          .checkUpdateResultHandle(data: release(_bulletsOnly), isUser: true);
      await tester.pumpAndSettle();

      expect(shows('View release page'), isFalse);
      await tapCancel(tester);
      await shown;

      expect(launched, isEmpty);
      expect(container.read(updateDownloadStateProvider), isNull);
    });
  });

  group('a build that cannot update itself', () {
    const dmg = 'XGENT-HTTP-Proxy-0.8.96-macos-arm64.dmg';
    const intelDmg = 'XGENT-HTTP-Proxy-0.8.96-macos-amd64.dmg';
    final dmgUrl = Uri.parse(
      'https://update.xgent.example/http-proxy/v0.8.96/$dmg',
    );
    final intelDmgUrl = Uri.parse(
      'https://update.xgent.example/http-proxy/v0.8.96/$intelDmg',
    );
    const notes = 'https://update.xgent.example/release-notes';
    const prompt = 'The release carries no package for this platform.';
    final launched = <Uri>[];
    late SelfUpdateAsset? Function() resolveAsset;
    late SelfUpdateAsset? Function() resolvePlatform;
    late Future<bool> Function(Uri) launch;

    setUp(() {
      resolveAsset = resolveSelfUpdateAsset;
      resolvePlatform = resolveDownloadAsset;
      launch = launchReleasePage;
      launched.clear();
      launchReleasePage = (uri) async {
        launched.add(uri);
        return true;
      };
      resolveSelfUpdateAsset = () => null;
      resolveDownloadAsset = () => const (
        os: ReleaseOs.macos,
        arch: ReleaseArch.arm64,
        form: null,
        extension: 'dmg',
      );
    });

    tearDown(() {
      resolveSelfUpdateAsset = resolveAsset;
      resolveDownloadAsset = resolvePlatform;
      launchReleasePage = launch;
    });

    bool shows(String text) => find.text(text).evaluate().isNotEmpty;

    Map<String, dynamic> releaseWith(
      List<Map<String, dynamic>> assets, {
      String? notesUrl,
    }) => <String, dynamic>{
      'tag_name': 'v0.8.96',
      'channel': 'stable',
      'body': _bulletsOnly,
      'notesUrl': ?notesUrl,
      'assets': assets,
    };

    Map<String, dynamic> assetNamed(String name, String os, String arch) => {
      'name': name,
      'size': 1,
      'sha256': '0' * 64,
      'os': os,
      'arch': arch,
      'form': null,
      'url': 'https://update.xgent.example/http-proxy/v0.8.96/$name',
    };

    Future<ProviderContainer> startGoDownload(
      WidgetTester tester,
      Map<String, dynamic> release,
    ) async {
      final container = await pumpApp(tester);
      final shown = container
          .read(commonActionProvider.notifier)
          .checkUpdateResultHandle(data: release, isUser: true);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Download'));
      await tester.pumpAndSettle();
      await shown;
      return container;
    }

    testWidgets('downloads the verified asset even with a notes page', (
      tester,
    ) async {
      final container = await startGoDownload(
        tester,
        releaseWith([assetNamed(dmg, 'macos', 'arm64')], notesUrl: notes),
      );

      expect(launched, [dmgUrl]);
      expect(container.read(updateDownloadStateProvider), isNull);
    });

    testWidgets('opens the asset without a notes page', (tester) async {
      await startGoDownload(
        tester,
        releaseWith([assetNamed(dmg, 'macos', 'arm64')]),
      );

      expect(launched, [dmgUrl]);
    });

    testWidgets('opens the Intel Mac asset by the same flow', (tester) async {
      resolveDownloadAsset = () => const (
        os: ReleaseOs.macos,
        arch: ReleaseArch.amd64,
        form: null,
        extension: 'dmg',
      );
      await startGoDownload(
        tester,
        releaseWith([assetNamed(intelDmg, 'macos', 'amd64')], notesUrl: notes),
      );

      expect(launched, [intelDmgUrl]);
    });

    testWidgets(
      'prompts without a package and opens the release page on demand',
      (tester) async {
        await startGoDownload(
          tester,
          releaseWith([
            assetNamed(
              'XGENT-HTTP-Proxy-0.8.96-android-armv7.apk',
              'android',
              'armv7',
            ),
          ], notesUrl: notes),
        );

        expect(launched, isEmpty);
        expect(shows(prompt), isTrue);

        await tester.tap(find.widgetWithText(TextButton, 'View release page'));
        await tester.pumpAndSettle();

        expect(launched, [Uri.parse(notes)]);
      },
    );

    testWidgets('offers no release page without notes or a package', (
      tester,
    ) async {
      await startGoDownload(
        tester,
        releaseWith([
          assetNamed(
            'XGENT-HTTP-Proxy-0.8.96-android-armv7.apk',
            'android',
            'armv7',
          ),
        ]),
      );

      expect(launched, isEmpty);
      expect(shows(prompt), isTrue);
      expect(shows('View release page'), isFalse);
    });
  });

  testWidgets('a manual check keeps the setting and reports a failure', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(isUser: true);
    await tester.pumpAndSettle();

    expect(find.text('Check for updates'), findsOneWidget);

    await tapCancel(tester);
    await shown;
    expect(container.read(appSettingProvider).autoCheckUpdate, isTrue);
  });
}
