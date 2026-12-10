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
}
