import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';

import 'native_tls_asset.dart';

DynamicLibrary? _loaded;

/// Loads the TLS helper on the first encrypted connection in each isolate.
///
/// The loader tries these locations in order.
///
/// 1. The absolute path in `MSSQL_TLS_LIBRARY`
/// 2. The code asset registered by `hook/build.dart` ([nativeTlsAssetId])
/// 3. The Apple framework beside the application executable
/// 4. The platform linker name (bundled library, `PATH`, or working directory)
/// 5. A local desktop build under `native/bin/...` or `dist/macos/...`
///
/// On Windows, `dart run` and `dart test` replace the bundled DLL each time.
/// Windows locks loaded DLLs, so the loader uses [privateNativeTlsCopy] to
/// let a second command run while the first still uses the helper.
DynamicLibrary loadMssqlTls() => _loaded ??= _loadMssqlTls();

DynamicLibrary _loadMssqlTls() {
  final platform = Platform.operatingSystem;
  final name = nativeTlsLibraryName(platform);
  final override = Platform.environment['MSSQL_TLS_LIBRARY'];
  if (override != null && override.isNotEmpty) {
    return DynamicLibrary.open(override);
  }

  if (platform == 'windows') {
    final copy = _privateCopyOfBundledAsset();
    if (copy != null) return copy;
  }

  Object? codeAssetError;
  try {
    // Present on Dart 3.13+ stable; analyzer marks it @Since(3.14).
    // ignore: sdk_version_since
    return DynamicLibrary.codeAsset(nativeTlsAssetId);
  } catch (error) {
    codeAssetError = error;
    // Hooks may be unavailable (older tooling) or not yet run.
  }

  final candidates = [
    if (platform == 'macos' || platform == 'ios') _appleFrameworkPath(platform),
    ...nativeTlsLibraryCandidates(
      operatingSystem: platform,
      currentDirectory: Directory.current.path,
      pathSeparator: Platform.pathSeparator,
      architecture: _currentArchitecture(),
    ),
  ];
  Object? lastError;
  for (final candidate in candidates) {
    try {
      return DynamicLibrary.open(candidate);
    } catch (error) {
      lastError = error;
    }
  }
  throw UnsupportedError(
    'Encrypted SQL Server connections need the native TLS helper ($name); '
    'cleartext connections (encrypt: false) do not. The package build hook '
    'downloads it when the program is started or built by the Dart or Flutter '
    'tool (`dart run`, `dart test`, `dart build`, `flutter run`, '
    '`flutter build`; not `dart pub get`). Without network access, see '
    "DEV_README.md, 'Native TLS — local build'. Or set MSSQL_TLS_LIBRARY to "
    'the library file. Code asset error: $codeAssetError. Fallback error: '
    '$lastError',
  );
}

/// Opens a private copy of the DLL bundled by `dart run` or `dart test`.
/// Returns null for compiled or Flutter apps and on failure so the loader
/// can try the code asset directly.
DynamicLibrary? _privateCopyOfBundledAsset() {
  try {
    final packageConfig = Isolate.packageConfigSync;
    if (packageConfig == null || !packageConfig.isScheme('file')) return null;
    final mapping = File.fromUri(packageConfig.resolve('native_assets.yaml'));
    if (!mapping.existsSync()) return null;
    final bundled = nativeAssetPathFromMapping(
      mapping.readAsStringSync(),
      target: Abi.current().toString(),
      assetId: nativeTlsAssetId,
    );
    if (bundled == null || !File(bundled).existsSync()) return null;
    return DynamicLibrary.open(privateNativeTlsCopy(File(bundled)));
  } catch (_) {
    return null;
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
String privateNativeTlsCopy(File source, {Directory? root}) {
  final sep = Platform.pathSeparator;
  final bytes = source.readAsBytesSync();
  final digest = sha256.convert(bytes).toString();
  final dir = Directory(
    '${(root ?? Directory.systemTemp).path}${sep}mssql_driver_with_native_tls$sep$digest',
  );
  final copy = File('${dir.path}$sep${source.uri.pathSegments.last}');
  if (copy.existsSync() && copy.lengthSync() == bytes.length) return copy.path;

  dir.createSync(recursive: true);
  // Isolates share a pid, so a pid-based filename is not unique. Keep each
  // writer in its own directory on the same filesystem for an atomic rename.
  final staging = dir.createTempSync('copy-');
  final partial = File('${staging.path}${sep}library.partial');
  try {
    partial.writeAsBytesSync(bytes, flush: true);
    try {
      partial.renameSync(copy.path);
    } on FileSystemException {
      // Another process/isolate published the copy and may have loaded it.
      if (!copy.existsSync() || copy.lengthSync() != bytes.length) rethrow;
    }
  } finally {
    staging.deleteSync(recursive: true);
  }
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

/// Returns the helper filename for a supported native TLS platform.
String nativeTlsLibraryName(String operatingSystem) =>
    switch (operatingSystem) {
      'windows' => 'mssql_tls.dll',
      'linux' || 'android' => 'libmssql_tls.so',
      'macos' || 'ios' => 'libmssql_tls.dylib',
      _ => throw UnsupportedError(
        'Native SQL Server TLS is not supported on $operatingSystem.',
      ),
    };

/// Returns path-based lookup candidates after the code-asset attempt.
///
/// Mobile dynamic linkers resolve libraries bundled into the app by name.
/// Desktop development keeps a checked-out helper as a convenient fallback.
List<String> nativeTlsLibraryCandidates({
  required String operatingSystem,
  required String currentDirectory,
  required String pathSeparator,
  String? override,
  String? architecture,
}) {
  final name = nativeTlsLibraryName(operatingSystem);
  return <String>[
    if (override != null && override.isNotEmpty) override,
    name,
    if (operatingSystem == 'linux' || operatingSystem == 'windows')
      '$currentDirectory${pathSeparator}native${pathSeparator}bin'
          '$pathSeparator${operatingSystem == 'windows' ? 'windows-x64' : 'linux-x64'}'
          '$pathSeparator$name',
    if (operatingSystem == 'macos' && architecture != null)
      '$currentDirectory${pathSeparator}dist${pathSeparator}macos'
          '$pathSeparator${architecture == 'x64' ? 'x86_64' : architecture}'
          '$pathSeparator$name',
  ];
}

String? _currentArchitecture() {
  final abi = Abi.current();
  if (abi == Abi.androidArm || abi == Abi.iosArm) return 'arm';
  if (abi == Abi.androidArm64 ||
      abi == Abi.iosArm64 ||
      abi == Abi.linuxArm64 ||
      abi == Abi.macosArm64 ||
      abi == Abi.windowsArm64) {
    return 'arm64';
  }
  if (abi == Abi.androidX64 ||
      abi == Abi.iosX64 ||
      abi == Abi.linuxX64 ||
      abi == Abi.macosX64 ||
      abi == Abi.windowsX64) {
    return 'x64';
  }
  return null;
}
