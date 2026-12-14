import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _notices = [
  'mihomo',
  'prism_ui',
  'code_forge',
  'dynamic_color',
  'GeoLite2',
  'JetBrains Mono',
  'Twemoji',
  'ca-certificates.crt',
];

const _appName = 'XGENT.ai HTTP Proxy';

const _backupDomains = ['sharedpref', 'database', 'file', 'root', 'external'];

void main() {
  test('the fork ships no GitHub workflows', () {
    expect(
      Directory('.github/workflows').existsSync(),
      isFalse,
      reason:
          'CI directories carry the upstream project\'s release identity; '
          'the fork builds and signs releases locally',
    );
  });

  test('submodules clone anonymously over HTTPS', () {
    final gitmodules = File('.gitmodules').readAsStringSync();

    expect(gitmodules, contains('url = https://'));
    expect(
      gitmodules,
      isNot(contains('git@')),
      reason:
          'a git@ URL needs an SSH key that a fresh clone has no reason '
          'to hold',
    );
  });

  test('rust_api states its license instead of a placeholder', () {
    final license = File('plugins/rust_api/LICENSE').readAsStringSync();

    expect(license, isNot(contains('TODO')));
    expect(license, contains('GNU GENERAL PUBLIC LICENSE'));
  });

  test('third-party notices name every bundled work', () {
    final notices = File('THIRD_PARTY_NOTICES.md').readAsStringSync();

    for (final work in _notices) {
      expect(notices, contains(work), reason: work);
    }
  });

  test('the Dart identity constants name this fork, not upstream', () {
    final constant = File('lib/common/constant.dart').readAsStringSync();
    final releaseAsset = File(
      'lib/common/release_asset.dart',
    ).readAsStringSync();
    final protocol = File('lib/common/protocol.dart').readAsStringSync();

    expect(constant, contains("appName = '$_appName'"));
    expect(
      constant,
      contains("sourceRepositoryUrl = 'https://github.com/XGENT-ai/"),
    );
    expect(constant, isNot(contains("repository = 'chen08209/FlClash'")));
    expect(releaseAsset, contains("releaseFilePrefix = 'XGENT-HTTP-Proxy'"));
    expect(protocol, contains("['clash', 'clashmeta', 'xgent']"));
    expect(protocol, isNot(contains("'flclash'")));
  });

  test('the Android identity carries the new application id and scheme', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final strings = File(
      'android/common/src/main/res/values/strings.xml',
    ).readAsStringSync();

    expect(gradle, contains('applicationId = "ai.xgent.httpproxy"'));
    expect(gradle, contains('namespace = "com.follow.clash"'));
    expect(manifest, contains('android:scheme="xgent"'));
    expect(manifest, isNot(contains('android:scheme="flclash"')));
    expect(strings, contains('<string name="app_name">$_appName</string>'));
    expect(
      File('android/app/src/debug/AndroidManifest.xml').existsSync(),
      isFalse,
    );
  });

  test('the macOS identity carries the new product name and bundle id', () {
    final xcconfig = File(
      'macos/Runner/Configs/AppInfo.xcconfig',
    ).readAsStringSync();
    final pbxproj = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final plist = File('macos/Runner/Info.plist').readAsStringSync();
    final dmg = File('macos/packaging/dmg/make_config.yaml').readAsStringSync();

    expect(xcconfig.split('\n'), contains('PRODUCT_NAME = XGENT HTTP Proxy'));
    expect(
      xcconfig,
      contains('PRODUCT_BUNDLE_IDENTIFIER = ai.xgent.httpproxy'),
    );
    expect('CFBundleDisplayName'.allMatches(pbxproj), hasLength(3));
    expect(
      pbxproj.contains('INFOPLIST_KEY_CFBundleDisplayName = "$_appName"'),
      isTrue,
    );
    expect(
      pbxproj,
      contains('PRODUCT_BUNDLE_IDENTIFIER = ai.xgent.httpproxy.debug'),
    );
    expect(plist, contains('<string>xgent</string>'));
    expect(plist, isNot(contains('<string>flclash</string>')));
    expect(dmg, contains('title: XGENT HTTP Proxy'));
    expect(dmg, contains('path: XGENT HTTP Proxy.app'));
  });

  test('every locale names the fork and keeps only the core binary name', () {
    final arbFiles = Directory('arb')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.arb'))
        .toList();

    expect(arbFiles, hasLength(7));
    for (final file in arbFiles) {
      final content = file.readAsStringSync();
      expect(content, contains(_appName), reason: file.path);
      final upstream = 'FlClash'
          .allMatches(content)
          .where((match) => !content.startsWith('Core', match.end))
          .toList();
      expect(upstream, isEmpty, reason: file.path);
    }
  });

  test(
    'the Android quick actions split trusted entries from the confirm entry',
    () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();

      String? exported(String activity) => RegExp(
        'android:name="$activity"[\\s\\S]*?android:exported="(\\w+)"',
      ).firstMatch(manifest)?.group(1);

      expect(exported('.QuickActionActivity'), 'false');
      expect(exported('.QuickActionConfirmActivity'), 'true');
      for (final action in ['START', 'STOP', 'TOGGLE']) {
        expect(
          manifest.contains('"\${applicationId}.action.$action"'),
          isTrue,
          reason: 'confirm entry must keep taking $action',
        );
      }
      expect(manifest, contains('android:scheme="xgent"'));
    },
  );

  test('Android keeps app data out of system backups', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    expect(manifest, contains('android:allowBackup="false"'));
    expect(manifest, contains('android:fullBackupContent="false"'));
    expect(
      manifest,
      contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
    );

    final rules = File(
      'android/app/src/main/res/xml/data_extraction_rules.xml',
    ).readAsStringSync();
    for (final section in ['cloud-backup', 'device-transfer']) {
      final block = RegExp(
        '<$section>[\\s\\S]*?</$section>',
      ).firstMatch(rules)?.group(0);
      expect(block, isNotNull, reason: section);
      for (final domain in _backupDomains) {
        expect(block!, contains('domain="$domain"'), reason: section);
      }
    }
  });

  test('the Android apk carries no root certificate paths', () {
    final caStore = File(
      'android/app/src/main/kotlin/com/follow/clash/SystemCaStore.kt',
    ).readAsStringSync();
    for (final member in [
      'install',
      'remove',
      'hasRootAccess',
      'rootAvailable',
      'withScripts',
      'runAsRoot',
      'preferences',
      'moduleEntries',
    ]) {
      expect(caStore, isNot(contains(RegExp('\\b$member\\b'))), reason: member);
    }

    final appPlugin = File(
      'android/app/src/main/kotlin/com/follow/clash/plugins/AppPlugin.kt',
    ).readAsStringSync();
    for (final kase in [
      'installCaCertificateWithRoot',
      'removeCaCertificateWithRoot',
      'hasRootAccess',
    ]) {
      expect(appPlugin, isNot(contains(kase)), reason: kase);
    }
    expect(
      Directory('android/app/src/main/assets/mitm_ca').existsSync(),
      isFalse,
      reason: 'the Magisk module assets ship no more',
    );

    final providers = File('lib/providers/app.dart').readAsStringSync();
    expect(providers, isNot(contains('hasRootAccess')));
    expect(
      providers,
      contains('Future<bool> rootAccess(Ref ref) async => false'),
      reason: 'the read contract stays constant false without a platform call',
    );
  });

  test('the release version line starts the fork\'s own tag series', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();

    expect(pubspec, contains('version: 1.0.0+1'));
    expect(pubspec, isNot(contains('version: 0.9.5')));
  });
}
