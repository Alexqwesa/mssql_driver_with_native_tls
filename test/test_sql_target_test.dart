import 'package:test/test.dart';

import '../tool/test_sql_target.dart';

void main() {
  const env = {'MSSQL_LIVE_TESTS': '1'};
  const valid =
      'true|/mssql-dart-live|true|'
      '[{"HostIp":"127.0.0.1","HostPort":"14334"}]|';

  test('accepts only the designated test pair', () {
    expect(testPorts(env), {14334, 14335});
    checkTestContainer(14334, valid);
    checkDockerEndpoint('unix:///var/run/docker.sock');
    checkDockerEndpoint('npipe:////./pipe/docker_engine');
  });

  test('rejects unknown, remote or cross-edition targets', () {
    expect(() => testPorts({}), throwsStateError);
    for (final change in [
      {'MSSQL_HOST': 'db.invalid'},
      {'MSSQL_PORT': '1433'},
      {'MSSQL_FORCE_TLS_PORT': '14191'},
      {'MSSQL_DATABASE': 'shared'},
    ]) {
      expect(() => testPorts({...env, ...change}), throwsStateError);
    }
    expect(
      () => checkDockerEndpoint('tcp://db.invalid:2376'),
      throwsStateError,
    );
  });

  test('refuses unlabelled, shared, unbound and persistent containers', () {
    for (final details in [
      valid.replaceFirst('true', 'false'),
      valid.replaceFirst('127.0.0.1', '0.0.0.0'),
      valid.replaceFirst('14334', '1433'),
      valid.replaceFirst('mssql-dart-live', 'other'),
      '${valid}/var/opt/mssql/data;',
    ]) {
      expect(() => checkTestContainer(14334, details), throwsStateError);
    }
  });
}
