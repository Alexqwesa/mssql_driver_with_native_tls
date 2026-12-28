import 'dart:io';

import '../../tool/test_sql_target.dart';

import 'package:mssql_driver_with_native_tls/mssql_driver_with_native_tls.dart';

/// Reads live test settings from the environment. The default Docker
/// endpoint is `mssql-dart-live` on port 14334.
///
/// Forced TLS tests use the same host with `MSSQL_FORCE_TLS_PORT` (default
/// 14335). They set encryption explicitly and ignore [LiveTestConfig.encrypt].
class LiveTestConfig {
  final String host;
  final int port;
  final String user;
  final String password;
  final bool encrypt;
  final bool trustServerCertificate;

  const LiveTestConfig({
    required this.host,
    required this.port,
    required this.user,
    required this.password,
    required this.encrypt,
    required this.trustServerCertificate,
  });

  factory LiveTestConfig.fromEnvironment() {
    verifyLiveTargets();
    final environment = Platform.environment;
    final port = int.tryParse(environment['MSSQL_PORT'] ?? '14334');
    if (port == null || port < 1 || port > 65535) {
      throw StateError('MSSQL_PORT must be an integer from 1 through 65535.');
    }
    final password = environment['MSSQL_PASSWORD'] ?? '';
    if (password.isEmpty) {
      throw StateError('MSSQL_PASSWORD must be set when MSSQL_LIVE_TESTS=1.');
    }
    return LiveTestConfig(
      host: environment['MSSQL_HOST'] ?? '127.0.0.1',
      port: port,
      user: environment['MSSQL_USER'] ?? 'sa',
      password: password,
      // Default cleartext / optional-TLS for normal live suites.
      encrypt: environment['MSSQL_ENCRYPT'] == '1',
      trustServerCertificate:
          environment['MSSQL_TRUST_SERVER_CERTIFICATE'] != '0',
    );
  }

  Future<MssqlConnection> open({
    String database = 'master',
    String appName = 'mssql-dart-live-tests',
    Duration timeout = const Duration(seconds: 10),
    bool? encrypt,
  }) {
    return MssqlConnection.connect(
      host: host,
      port: port,
      user: user,
      password: password,
      database: database,
      appName: appName,
      encrypt: encrypt ?? this.encrypt,
      trustServerCertificate: trustServerCertificate,
      timeout: timeout,
    );
  }
}

LiveTestConfig? _liveTestConfig;

LiveTestConfig get liveTestConfig =>
    _liveTestConfig ??= LiveTestConfig.fromEnvironment();
