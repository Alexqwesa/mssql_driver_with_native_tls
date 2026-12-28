import 'dart:io';

import 'package:test/test.dart';

import 'live_test_config.dart';

/// Opt-in gate for `test/live`. Set `MSSQL_LIVE_TESTS=1` to enable.
bool get liveTestsEnabled => Platform.environment['MSSQL_LIVE_TESTS'] == '1';

void registerLiveTestsDisabled() {
  test(
    'live SQL Server tests are disabled',
    () {},
    skip: 'Set MSSQL_LIVE_TESTS=1 to run test/live.',
  );
}

/// Call at the start of each live suite `main()`.
/// Returns `false` when the caller should `return` without registering tests.
bool beginLiveSuite() {
  if (!liveTestsEnabled) {
    registerLiveTestsDisabled();
    return false;
  }
  // Force the once-per-suite Docker checks before registering any operation.
  if (liveTestConfig.host != '127.0.0.1') {
    throw StateError('Expected a local test server');
  }
  return true;
}
