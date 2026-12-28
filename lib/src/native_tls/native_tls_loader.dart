import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'native_tls_asset.dart';
import 'native_tls_pins.dart';

DynamicLibrary? _loaded;

/// Loads a build-verified code asset or an explicitly pinned absolute path.
DynamicLibrary loadMssqlTls() => _loaded ??= _loadMssqlTls();

DynamicLibrary _loadMssqlTls() {
  final override = Platform.environment['MSSQL_TLS_LIBRARY'];
  if (override != null && override.isNotEmpty) {
    final path = verifiedNativeTlsOverride(
      override,
      Platform.environment['MSSQL_TLS_LIBRARY_SHA256'],
    );
    return DynamicLibrary.open(path);
  }
  if (Abi.current() == Abi.windowsX64) {
    final copy = _windowsAsset();
    if (copy != null) return DynamicLibrary.open(copy);
  }
  try {
    // ignore: sdk_version_since
    return DynamicLibrary.codeAsset(nativeTlsAssetId);
  } on ArgumentError {
    // Flutter may embed signed frameworks without a Dart asset mapping.
    if (Platform.isMacOS || Platform.isIOS) {
      return DynamicLibrary.open(_appleFrameworkPath(Platform.operatingSystem));
    }
    if (Platform.isAndroid) return DynamicLibrary.open('libmssql_tls.so');
    throw UnsupportedError('The native TLS code asset is unavailable.');
  }
}

String verifiedNativeTlsOverride(String path, String? digest) {
  final file = File(path);
  if (!file.isAbsolute ||
      digest == null ||
      !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(digest)) {
    throw ArgumentError(
      'An absolute TLS library path and SHA-256 are required.',
    );
  }
  final expected = digest.toLowerCase();
  if (Platform.isWindows) {
    return privateNativeTlsCopy(file, expectedDigest: expected);
  }
  _checkDigest(file, expected);
  return file.path;
}

// Windows locks loaded DLLs. Use a verified copy so Dart can refresh the
// bundle while a previous process still uses it. Debuggers can outlive the
// bundle, in which case the build-hook cache holds the same pinned bytes.
String? _windowsAsset() {
  final config =
      Isolate.packageConfigSync ??
      Directory.current.uri.resolve('.dart_tool/package_config.json');
  if (!config.isScheme('file')) return null;
  final mapping = File.fromUri(config.resolve('native_assets.yaml'));
  final bundled = Isolate.packageConfigSync != null && mapping.existsSync()
      ? nativeAssetPathFromMapping(
          mapping.readAsStringSync(),
          target: Abi.current().toString(),
          assetId: nativeTlsAssetId,
        )
      : null;
  final cached = File.fromUri(
    config.resolve(
      'hooks_runner/shared/mssql_driver_with_native_tls/build/'
      'mssql_tls/$nativeTlsPinnedReleaseTag/windows-x64/mssql_tls.dll',
    ),
  );
  final source = bundled != null && File(bundled).existsSync()
      ? File(bundled)
      : cached;
  if (!source.existsSync()) return null;
  return privateNativeTlsCopy(
    source,
    expectedDigest: nativeTlsPinnedSha256['windows/x64']!,
  );
}

void _checkDigest(File file, String expected) {
  if (FileSystemEntity.typeSync(file.path, followLinks: false) !=
          FileSystemEntityType.file ||
      sha256.convert(file.readAsBytesSync()).toString() != expected) {
    throw const FileSystemException('Unexpected native TLS helper checksum');
  }
}

/// Looks up [assetId] for [target] in `.dart_tool/native_assets.yaml`.
///
/// For `dart run` and `dart test`, Dart records the file by ABI
/// (`Abi.current()`, e.g. `windows_x64`). Returns null if no path matches.
String? nativeAssetPathFromMapping(
  String mapping, {
  required String target,
  required String assetId,
}) {
  // JSON after `#` comment lines.
  final json = const LineSplitter()
      .convert(mapping)
      .where((line) => !line.trimLeft().startsWith('#'))
      .join('\n');
  final decoded = jsonDecode(json);
  if (decoded is! Map) return null;
  final assets = decoded['native-assets'];
  if (assets is! Map) return null;
  final forTarget = assets[target];
  if (forTarget is! Map) return null;
  final entry = forTarget[assetId];
  if (entry is List &&
      entry.length == 2 &&
      entry[0] == 'absolute' &&
      entry[1] is String) {
    return entry[1] as String;
  }
  return null;
}

/// Returns the path to a private copy of [source], creating it if needed.
///
/// The copy lives in `<temp>/mssql_driver_with_native_tls/<SHA-256 of its content>/`.
/// [root] defaults to the user's temporary directory. Processes share copies
/// with the same hash. A changed helper gets a new directory so a running
/// process can keep the old DLL open.
String privateNativeTlsCopy(
  File source, {
  Directory? root,
  String? expectedDigest,
}) {
  final sep = Platform.pathSeparator;
  final bytes = source.readAsBytesSync();
  final digest = sha256.convert(bytes).toString();
  if (expectedDigest != null && digest != expectedDigest) {
    throw const FileSystemException('Unexpected native TLS helper checksum');
  }
  final dir = Directory(
    '${(root ?? Directory.systemTemp).path}${sep}mssql_driver_with_native_tls$sep$digest',
  );
  final copy = File('${dir.path}$sep${source.uri.pathSegments.last}');
  if (copy.existsSync()) {
    _checkDigest(copy, digest);
    return copy.path;
  }

  // Publish a complete directory. Renaming over a non-empty directory
  // fails, so readers never race a second writer replacing the DLL.
  dir.parent.createSync(recursive: true);
  final staging = dir.parent.createTempSync('copy-');
  final partial = File('${staging.path}$sep${source.uri.pathSegments.last}');
  try {
    partial.writeAsBytesSync(bytes, flush: true);
    try {
      staging.renameSync(dir.path);
    } on FileSystemException {
      if (!copy.existsSync()) rethrow;
    }
  } finally {
    if (staging.existsSync()) staging.deleteSync(recursive: true);
  }
  _checkDigest(copy, digest);
  return copy.path;
}

String _appleFrameworkPath(String platform) {
  final executableDir = File(Platform.resolvedExecutable).parent;

  final frameworksDir = platform == 'macos'
      ? executableDir.parent
      : executableDir;

  return '${frameworksDir.path}/Frameworks/'
      'mssql_tls.framework/mssql_tls';
}
