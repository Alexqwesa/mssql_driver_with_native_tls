import 'dart:io';

import 'package:mssql_driver_with_native_tls/mssql_driver_with_native_tls.dart';

import 'test_sql_target.dart';

/// Same packet-splitting behaviour, but over cleartext TCP: isolates whether
/// SQL Server rejects small non-final TDS packets or only the TLS framing.
Future<void> main() async {
  verifyLiveTargets();
  final conn = await MssqlConnection.connect(
    host: '127.0.0.1',
    port: int.parse(Platform.environment['MSSQL_PORT'] ?? '14334'),
    user: 'sa',
    password: Platform.environment['MSSQL_PASSWORD']!,
    database: 'master',
    encrypt: false,
    queryTimeout: const Duration(seconds: 3),
  );
  for (var i = 1; i <= 120; i++) {
    try {
      await conn.query('SELECT 1 AS n');
      if (i % 20 == 0) stdout.writeln('ok $i');
    } catch (_) {
      stderr.writeln('Query failed at $i');
      exit(1);
    }
  }
  stdout.writeln('survived 120');
  exit(0);
}
