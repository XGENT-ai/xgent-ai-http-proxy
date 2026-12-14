// tool/release.dart imports this on the plain Dart VM: no Flutter imports.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/release_asset.dart';
import 'package:fl_clash/common/release_version.dart';
import 'package:path/path.dart' as p;

const _manifestSchemaKey = 'schema';

const _manifestSchema = 1;

const _publicKeyLength = 32;

const _loopbackHosts = ['127.0.0.1', 'localhost', '::1'];

const stableUpdateChannel = 'stable';

const maxManifestNotesBytes = 64 * 1024;

const updateSigningKeyName = 'update-signing.key';

const updateSigningPubName = 'update-signing.pub';

/// keygen's marker line: a bare 32-byte seed is indistinguishable from a
/// public key, so keygen makes the private file self-identifying instead.
const signingPrivateKeyMarker = 'xgent update signing private key v1';

String signingPrivateKeyContent(String seedBase64) =>
    '$signingPrivateKeyMarker\n$seedBase64';

final _ed25519 = Ed25519();

/// The update source's base URL without its trailing slash.
String normalizeUpdateBaseUrl(String baseUrl) {
  final base = baseUrl.endsWith('/')
      ? baseUrl.substring(0, baseUrl.length - 1)
      : baseUrl;
  final uri = Uri.tryParse(base);
  final host = uri?.host ?? '';
  final loopback = _loopbackHosts.contains(host);
  if (uri == null ||
      host.isEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !(uri.scheme == 'https' || (uri.scheme == 'http' && loopback))) {
    throw const ReleaseManifestException('insecure base url');
  }
  return base;
}

bool isValidNotesUrl(String url) {
  final uri = Uri.tryParse(url);
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
}

final _publishedAtPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})[Tt](\d{2}):(\d{2}):(\d{2})(\.\d+)?([Zz]|[+-]\d{2}:\d{2})$',
);

bool isValidPublishedAt(String value) {
  final match = _publishedAtPattern.firstMatch(value);
  if (match == null) return false;
  int part(int group) => int.parse(match.group(group)!);
  if (part(4) > 23 || part(5) > 59 || part(6) > 59) return false;
  final offset = match.group(8)!;
  if (offset.length > 1 &&
      (int.parse(offset.substring(1, 3)) > 23 ||
          int.parse(offset.substring(4)) > 59)) {
    return false;
  }
  const daysInMonth = [31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  final year = part(1);
  final month = part(2);
  final day = part(3);
  if (month < 1 || month > 12 || day < 1) return false;
  var days = daysInMonth[month - 1];
  if (month == 2 && year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) {
    days = 29;
  }
  // RFC 3339 allows a lowercase t before the time; Dart's parser does not.
  return day <= days &&
      DateTime.tryParse(value.replaceRange(10, 11, 'T')) != null;
}

/// The base64 public key a --update-pub-key input holds; a signing private
/// key file never passes.
String decodeUpdatePublicKeyFile(String path) {
  if (_namesSigningPrivateKeyFile(path)) {
    throw const ReleaseManifestException(
      'is a signing key file, not a public key',
    );
  }
  final content = File(path).readAsStringSync().trim();
  final lines = const LineSplitter().convert(content);
  if (lines.isNotEmpty && lines.first == signingPrivateKeyMarker) {
    throw const ReleaseManifestException(
      'holds a signing private key, not a public key',
    );
  }
  final Uint8List key;
  try {
    key = base64.decode(content);
  } on FormatException {
    throw const ReleaseManifestException('does not hold a base64 public key');
  }
  if (key.length != _publicKeyLength) {
    throw ReleaseManifestException(
      'holds a ${key.length}-byte public key, expected $_publicKeyLength',
    );
  }
  return content;
}

bool _namesSigningPrivateKeyFile(String path) {
  // Lowercased: a case-variant path opens the same file on macOS.
  final name = p.basename(path).toLowerCase();
  return name == updateSigningKeyName || name.endsWith('.key');
}

/// The seed a signing key file holds, marker form or the bare legacy form.
String signingSeedOfFileContent(String content) {
  final lines = const LineSplitter().convert(content.trim());
  return lines.length == 2 && lines.first == signingPrivateKeyMarker
      ? lines.last
      : content.trim();
}

Future<Uint8List> _fetchBytes(
  Dio dio,
  String url,
  CancelToken? cancelToken,
) async {
  try {
    final response = await dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
      cancelToken: cancelToken,
    );
    return Uint8List.fromList(response.data!);
  } on DioException catch (error) {
    final status = error.response?.statusCode;
    if (status == HttpStatus.notFound) {
      throw const _ManifestMissing();
    }
    if (status != null && status >= 300 && status < 400) {
      throw const ReleaseManifestException('redirect');
    }
    rethrow;
  }
}

/// Runs steps 1 to 4 of the update flow: source guard, manifest and signature
/// fetch, Ed25519 verification and parse. Null when the channel has no
/// manifest published (404), which callers treat as "no update".
Future<UpdateManifest?> fetchUpdateManifest({
  required String baseUrl,
  required String publicKeyBase64,
  required String channel,
  Dio? dio,
  CancelToken? cancelToken,
}) async {
  if (baseUrl.isEmpty || publicKeyBase64.isEmpty) {
    throw const ReleaseManifestException('update source not configured');
  }
  final base = normalizeUpdateBaseUrl(baseUrl);
  final client = dio ?? Dio(BaseOptions(followRedirects: false));
  Uint8List manifest;
  Uint8List signature;
  Uint8List publicKey;
  try {
    manifest = await _fetchBytes(
      client,
      '$base/$channel/latest.json',
      cancelToken,
    );
    signature = base64.decode(
      utf8
          .decode(
            await _fetchBytes(
              client,
              '$base/$channel/latest.json.sig',
              cancelToken,
            ),
          )
          .trim(),
    );
    publicKey = base64.decode(publicKeyBase64.trim());
  } on _ManifestMissing {
    return null;
  } on FormatException {
    throw const ReleaseManifestException('signature');
  }
  if (publicKey.length != _publicKeyLength ||
      !await verifyManifestSignature(manifest, signature, publicKey)) {
    throw const ReleaseManifestException('signature');
  }
  return UpdateManifest.parse(manifest, channel: channel);
}

/// The detached Ed25519 check latest.json.sig carries, shared with
/// tool/release.dart verify.
Future<bool> verifyManifestSignature(
  List<int> manifest,
  List<int> signature,
  List<int> publicKey,
) {
  return _ed25519.verify(
    manifest,
    signature: Signature(
      signature,
      publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
    ),
  );
}

/// The base64 latest.json.sig body for [manifest], signed with [keyPair].
Future<String> signManifestBytes(
  List<int> manifest,
  SimpleKeyPair keyPair,
) async {
  return base64.encode((await _ed25519.sign(manifest, keyPair: keyPair)).bytes);
}

Future<SimpleKeyPair> signingKeyPairOf(String seedBase64) async {
  return _ed25519.newKeyPairFromSeed(base64.decode(seedBase64));
}

Future<SimpleKeyPair> newSigningKeyPair() => _ed25519.newKeyPair();

final class UpdateArtifact {
  const UpdateArtifact({
    required this.name,
    required this.size,
    required this.sha256,
    required this.os,
    required this.arch,
    required this.form,
  });

  final String name;
  final int size;
  final String sha256;
  final ReleaseOs os;
  final ReleaseArch arch;
  final ReleaseForm? form;
}

final class UpdateManifest {
  const UpdateManifest({
    required this.channel,
    required this.tag,
    required this.version,
    required this.notes,
    required this.notesUrl,
    required this.artifacts,
  });

  final String channel;
  final String tag;
  final ReleaseVersion version;
  final String notes;
  final String? notesUrl;
  final List<UpdateArtifact> artifacts;

  /// Parses a verified latest.json: schema 1, the requested channel, a tag
  /// release files can be named after, and every artifact named exactly as
  /// releaseAssetName computes it.
  factory UpdateManifest.parse(Uint8List bytes, {required String channel}) {
    Object? document;
    try {
      document = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const ReleaseManifestException('manifest');
    }
    if (document is! Map<String, dynamic>) {
      throw const ReleaseManifestException('manifest');
    }
    if (document[_manifestSchemaKey] != _manifestSchema) {
      throw const ReleaseManifestException('schema');
    }
    if (document['channel'] != channel) {
      throw const ReleaseManifestException('channel');
    }
    final tag = document['tag'];
    if (tag is! String) {
      throw const ReleaseManifestException('tag');
    }
    final version = ReleaseVersion.tryParse(releaseVersionOfTag(tag));
    if (version == null) {
      throw const ReleaseManifestException('tag');
    }
    if (channel == stableUpdateChannel && version.isPrerelease) {
      throw const ReleaseManifestException('prerelease');
    }
    final publishedAt = document['publishedAt'];
    if (publishedAt is! String || !isValidPublishedAt(publishedAt)) {
      throw const ReleaseManifestException('publishedAt');
    }
    final notes = switch (document['notes']) {
      final String notes => notes,
      _ => '',
    };
    if (utf8.encode(notes).length > maxManifestNotesBytes) {
      throw const ReleaseManifestException('notes');
    }
    final notesUrl = switch (document['notesUrl']) {
      final String notesUrl when notesUrl.isNotEmpty => notesUrl,
      _ => null,
    };
    if (notesUrl != null && !isValidNotesUrl(notesUrl)) {
      throw const ReleaseManifestException('notesUrl');
    }
    final artifacts = document['artifacts'];
    if (artifacts is! List || artifacts.isEmpty) {
      throw const ReleaseManifestException('artifacts');
    }
    return UpdateManifest(
      channel: channel,
      tag: tag,
      version: version,
      notes: notes,
      notesUrl: notesUrl,
      artifacts: [
        for (final artifact in artifacts)
          _artifactOf(artifact, tag: tag, version: version),
      ],
    );
  }

  UpdateArtifact? artifactNamed(String name) {
    for (final artifact in artifacts) {
      if (artifact.name == name) return artifact;
    }
    return null;
  }

  /// The release map about.dart and the update actions consume.
  Map<String, dynamic> toReleaseMap(String baseUrl) => {
    'tag_name': tag,
    'channel': channel,
    'body': notes,
    'notesUrl': ?notesUrl,
    'assets': [
      for (final artifact in artifacts)
        {
          'name': artifact.name,
          'size': artifact.size,
          'sha256': artifact.sha256,
          'url': '$baseUrl/$tag/${artifact.name}',
        },
    ],
  };
}

UpdateArtifact _artifactOf(
  Object? artifact, {
  required String tag,
  required ReleaseVersion version,
}) {
  if (artifact is! Map<String, dynamic>) {
    throw const ReleaseManifestException('artifacts');
  }
  final name = artifact['name'];
  final size = artifact['size'];
  final sha256 = artifact['sha256'];
  if (name is! String || size is! int || sha256 is! String || sha256.isEmpty) {
    throw const ReleaseManifestException('artifacts');
  }
  final ReleaseOs os;
  final ReleaseArch arch;
  final ReleaseForm? form;
  try {
    os = ReleaseOs.values.byName(artifact['os'] as String);
    arch = ReleaseArch.values.byName(artifact['arch'] as String);
    form = switch (artifact['form']) {
      null => null,
      final String form => ReleaseForm.values.byName(form),
      _ => throw const ReleaseManifestException('artifacts'),
    };
  } on ArgumentError {
    throw const ReleaseManifestException('artifacts');
  } on TypeError {
    throw const ReleaseManifestException('artifacts');
  }
  final extension = name.contains('.')
      ? name.substring(name.lastIndexOf('.') + 1)
      : '';
  if (name !=
      releaseAssetName(
        version: releaseVersionOfTag(tag),
        os: os,
        arch: arch,
        form: form,
        extension: extension,
      )) {
    throw const ReleaseManifestException('artifacts');
  }
  return UpdateArtifact(
    name: name,
    size: size,
    sha256: sha256,
    os: os,
    arch: arch,
    form: form,
  );
}

class _ManifestMissing implements Exception {
  const _ManifestMissing();
}
