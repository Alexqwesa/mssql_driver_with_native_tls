import 'dart:io';

import 'test_sql_target.dart';

Future<void> main() async {
  verifyLiveTargets();
  try {
    final s = await Socket.connect(
      '127.0.0.1',
      int.parse(Platform.environment['MSSQL_PORT'] ?? '14334'),
      timeout: const Duration(seconds: 2),
    );
    await s.close();
    stdout.writeln('UP');
  } catch (_) {
    stdout.writeln('DOWN');
  }
}
