import 'dart:convert';
import 'dart:io';

/// The only database containers that may receive integration-test traffic.
const testContainers = {
  14334: 'mssql-dart-live',
  14335: 'mssql-dart-live-force-tls',
  14170: 'mssql-dart-live-2017',
  14171: 'mssql-dart-live-2017-force-tls',
  14190: 'mssql-dart-live-2019',
  14191: 'mssql-dart-live-2019-force-tls',
  14220: 'mssql-dart-live-2022',
  14221: 'mssql-dart-live-2022-force-tls',
  14250: 'mssql-dart-live-2025',
  14251: 'mssql-dart-live-2025-force-tls',
};

Never _reject() => throw StateError(
  'Live tests require the disposable loopback SQL Server Compose stack.',
);

String _docker(List<String> args) {
  final result = Process.runSync('docker', args);
  if (result.exitCode != 0) _reject();
  return (result.stdout as String).trim();
}

void checkDockerEndpoint(String endpoint) {
  if (!endpoint.startsWith('unix:///') &&
      !endpoint.startsWith('npipe:////./pipe/')) {
    _reject();
  }
}

void _localEngine() {
  final host = Platform.environment['DOCKER_HOST'];
  if (host != null && host.isNotEmpty) checkDockerEndpoint(host);
  checkDockerEndpoint(
    _docker(['context', 'inspect', '--format', '{{.Endpoints.docker.Host}}']),
  );
}

String _inspect(String container) => _docker([
  'inspect',
  '--type',
  'container',
  '--format',
  '{{index .Config.Labels "org.mssql.dart.disposable"}}|'
      '{{.Name}}|{{.State.Running}}|'
      '{{json (index .NetworkSettings.Ports "1433/tcp")}}|'
      '{{range .Mounts}}{{.Destination}};{{end}}',
  container,
]);

void checkTestContainer(int port, String details, {bool preparing = false}) {
  final parts = details.split('|');
  if (!testContainers.containsKey(port) ||
      parts.length != 5 ||
      parts[0] != 'true' ||
      parts[1] != '/${testContainers[port]}' ||
      parts[4]
          .split(';')
          .any(
            (mount) => mount.isNotEmpty && mount != '/var/opt/mssql/mssql.conf',
          )) {
    _reject();
  }
  if (preparing && parts[2] == 'false') return;
  if (parts[2] != 'true') _reject();
  final bindings = jsonDecode(parts[3]);
  if (bindings is! List ||
      bindings.length != 1 ||
      bindings.single['HostIp'] != '127.0.0.1' ||
      bindings.single['HostPort'] != '$port') {
    _reject();
  }
}

Set<int> testPorts(Map<String, String> env) {
  if (env['MSSQL_LIVE_TESTS'] != '1' ||
      (env['MSSQL_HOST'] ?? '127.0.0.1') != '127.0.0.1' ||
      (env['MSSQL_DATABASE'] ?? 'master') != 'master') {
    _reject();
  }
  final normal = int.tryParse(env['MSSQL_PORT'] ?? '14334');
  final forced = int.tryParse(env['MSSQL_FORCE_TLS_PORT'] ?? '14335');
  if (normal == null ||
      forced == null ||
      !testContainers.containsKey(normal) ||
      !testContainers.containsKey(forced) ||
      forced.isEven ||
      (normal != forced && normal + 1 != forced)) {
    _reject();
  }
  return {normal, forced};
}

void verifyLiveTargets() {
  final ports = testPorts(Platform.environment);
  _localEngine();
  for (final port in ports) {
    checkTestContainer(port, _inspect(testContainers[port]!));
  }
}

/// Preflight before Compose may recreate an existing container.
void main(List<String> args) {
  if (args.length != 1 || !{'live', 'matrix'}.contains(args.single)) _reject();
  _localEngine();
  final names = _docker(['ps', '-a', '--format', '{{.Names}}'])
      .split(RegExp(r'\r?\n'))
      .toSet();
  for (final entry in testContainers.entries) {
    if ((entry.key >= 14334) != (args.single == 'live')) continue;
    if (names.contains(entry.value)) {
      checkTestContainer(entry.key, _inspect(entry.value), preparing: true);
    }
  }
}
