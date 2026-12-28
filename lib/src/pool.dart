import 'dart:async';

import 'auth/azure_ad_auth.dart';
import 'connection.dart';
import 'connection_string.dart';
import 'exception.dart';
import 'info_message.dart';
import 'isolation.dart';
import 'params.dart';
import 'protocol_limits.dart';
import 'result.dart';
import 'tds/constants.dart';

/// Configuration for [MssqlPool].
class MssqlPoolConfig {
  final String host;
  final int port;

  /// Named instance, such as `SQLEXPRESS`. The driver also accepts
  /// `host\INSTANCE` or `host\INSTANCE,port` in [host].
  final String? instanceName;
  final String user;
  final String password;
  final String database;
  final String appName;
  final int packetSize;
  final bool encrypt;
  final bool trustServerCertificate;

  /// Optional PEM trust roots for native TLS certificate validation.
  final String? trustedCertificateFile;
  final String? trustedCertificateDirectory;

  /// Hostname for SNI / certificate validation (defaults to [host]).
  final String? hostNameInCertificate;

  final Duration connectionTimeout;

  /// Default query deadline applied to pooled connections (null = none).
  final Duration? queryTimeout;

  /// Optional caps for server-controlled token and value lengths.
  final MssqlProtocolLimits protocolLimits;

  /// If set, [MssqlPool] uses [MssqlConnection.connectAzureAd] (FedAuth).
  /// This takes precedence over [ntlmDomain] and SQL authentication.
  final AzureAdAuth? azureAdAuth;

  /// NTLM domain for [MssqlConnection.connectNtlm] (Windows SSPI / NTLMv2).
  /// The pool uses it only when [azureAdAuth] is null.
  final String? ntlmDomain;

  /// Optional workstation name for NTLM (used only when [ntlmDomain] is set).
  final String? ntlmWorkstation;

  /// Minimum number of idle connections to keep open (default 0).
  final int min;

  /// Maximum number of open connections, including idle ones (default 10).
  final int max;

  /// Close idle connections that have been unused for this duration (default 30s).
  final Duration idleTimeout;

  /// How long to wait for a free connection before throwing [MssqlException]
  /// (default 15 seconds).
  final Duration acquireTimeout;

  /// By default, the pool runs `SELECT 1` before reusing an idle connection.
  /// It discards sockets left half-open by a server KILL, reboot, or firewall.
  final bool validateOnAcquire;

  /// By default, [MssqlPool.release] calls [MssqlConnection.resetSession]
  /// (TDS RESETCONNECTION) to clear temporary tables, `SET` options, and
  /// database changes from `USE` before the next borrower takes the connection.
  final bool resetOnRelease;

  /// Extra connect attempts on transient failure (default `2`). See
  /// [MssqlTransient].
  final int connectRetries;

  /// Always On ApplicationIntent=ReadOnly.
  final bool readOnlyIntent;

  /// Database mirroring partner for initial-connect failover.
  final String? failoverPartner;
  final int? failoverPort;

  /// Try all DNS A and AAAA addresses in parallel for multi-subnet listeners.
  final bool multiSubnetFailover;

  /// TCP keepalive interval (30 seconds as in go-mssqldb).
  /// Use [Duration.zero] to disable it.
  final Duration keepAlive;

  /// Batch run after each new connection login and after [resetSession]
  /// (go-mssqldb `SessionInitSQL`).
  final String? sessionInitSql;

  /// Optional INFO token handler applied to every pooled connection.
  final void Function(MssqlInfoMessage info)? onInfoMessage;

  /// Receives a [MssqlPoolEvent] when the pool creates, lends, or takes back
  /// connections. You can also set [MssqlPool.onEvent] after creating the pool.
  final void Function(MssqlPoolEvent event)? onPoolEvent;

  const MssqlPoolConfig({
    required this.host,
    this.port = 1433,
    this.instanceName,
    required this.user,
    required this.password,
    this.database = '',
    this.appName = 'mssql-dart',
    this.packetSize = defaultPacketSize,
    this.encrypt = true,
    this.trustServerCertificate = false,
    this.trustedCertificateFile,
    this.trustedCertificateDirectory,
    this.hostNameInCertificate,
    this.connectionTimeout = const Duration(seconds: 15),
    this.queryTimeout,
    this.protocolLimits = const MssqlProtocolLimits(),
    this.azureAdAuth,
    this.ntlmDomain,
    this.ntlmWorkstation,
    this.min = 0,
    this.max = 10,
    this.idleTimeout = const Duration(seconds: 30),
    this.acquireTimeout = const Duration(seconds: 15),
    this.validateOnAcquire = true,
    this.resetOnRelease = true,
    this.connectRetries = 2,
    this.readOnlyIntent = false,
    this.failoverPartner,
    this.failoverPort,
    this.multiSubnetFailover = false,
    this.keepAlive = const Duration(seconds: 30),
    this.sessionInitSql,
    this.onInfoMessage,
    this.onPoolEvent,
  });

  /// Builds a pool configuration from an ADO.NET string or `sqlserver://` URL.
  ///
  /// Pass pool settings such as [min] and [max] separately. A username in
  /// `DOMAIN\user` form selects NTLM.
  factory MssqlPoolConfig.fromConnectionString(
    String connectionString, {
    int min = 0,
    int max = 10,
    Duration idleTimeout = const Duration(seconds: 30),
    Duration acquireTimeout = const Duration(seconds: 15),
    bool validateOnAcquire = true,
    bool resetOnRelease = true,
    int connectRetries = 2,
    MssqlProtocolLimits protocolLimits = const MssqlProtocolLimits(),
    String? sessionInitSql,
    void Function(MssqlInfoMessage info)? onInfoMessage,
    void Function(MssqlPoolEvent event)? onPoolEvent,
  }) {
    final c = MssqlConnectionString.parse(connectionString);
    if (c.useNtlm) {
      return MssqlPoolConfig.ntlm(
        host: c.host,
        port: c.port,
        instanceName: c.instanceName,
        domain: c.ntlmDomain!,
        user: c.user,
        password: c.password,
        workstation: c.workstation,
        database: c.database,
        appName: c.appName,
        packetSize: c.packetSize,
        encrypt: c.encrypt,
        trustServerCertificate: c.trustServerCertificate,
        trustedCertificateFile: c.trustedCertificateFile,
        trustedCertificateDirectory: c.trustedCertificateDirectory,
        hostNameInCertificate: c.hostNameInCertificate,
        connectionTimeout: c.connectionTimeout,
        queryTimeout: c.queryTimeout,
        protocolLimits: protocolLimits,
        min: min,
        max: max,
        idleTimeout: idleTimeout,
        acquireTimeout: acquireTimeout,
        validateOnAcquire: validateOnAcquire,
        resetOnRelease: resetOnRelease,
        connectRetries: connectRetries,
        readOnlyIntent: c.readOnlyIntent,
        failoverPartner: c.failoverPartner,
        failoverPort: c.failoverPort,
        multiSubnetFailover: c.multiSubnetFailover,
        keepAlive: c.keepAlive,
        sessionInitSql: sessionInitSql,
        onInfoMessage: onInfoMessage,
        onPoolEvent: onPoolEvent,
      );
    }
    return MssqlPoolConfig(
      host: c.host,
      port: c.port,
      instanceName: c.instanceName,
      user: c.user,
      password: c.password,
      database: c.database,
      appName: c.appName,
      packetSize: c.packetSize,
      encrypt: c.encrypt,
      trustServerCertificate: c.trustServerCertificate,
      trustedCertificateFile: c.trustedCertificateFile,
      trustedCertificateDirectory: c.trustedCertificateDirectory,
      hostNameInCertificate: c.hostNameInCertificate,
      connectionTimeout: c.connectionTimeout,
      queryTimeout: c.queryTimeout,
      protocolLimits: protocolLimits,
      min: min,
      max: max,
      idleTimeout: idleTimeout,
      acquireTimeout: acquireTimeout,
      validateOnAcquire: validateOnAcquire,
      resetOnRelease: resetOnRelease,
      connectRetries: connectRetries,
      readOnlyIntent: c.readOnlyIntent,
      failoverPartner: c.failoverPartner,
      failoverPort: c.failoverPort,
      multiSubnetFailover: c.multiSubnetFailover,
      keepAlive: c.keepAlive,
      sessionInitSql: sessionInitSql,
      onInfoMessage: onInfoMessage,
      onPoolEvent: onPoolEvent,
    );
  }

  /// Pool config that opens connections with Azure AD (FedAuth).
  ///
  /// Azure AD requires TLS, so [encrypt] is always true. The shared
  /// configuration includes [user] and [password], but FedAuth ignores them.
  factory MssqlPoolConfig.azureAd({
    required String host,
    int port = 1433,
    String? instanceName,
    required AzureAdAuth azureAdAuth,
    String database = '',
    String appName = 'mssql-dart',
    int packetSize = defaultPacketSize,
    bool trustServerCertificate = false,
    String? trustedCertificateFile,
    String? trustedCertificateDirectory,
    String? hostNameInCertificate,
    Duration connectionTimeout = const Duration(seconds: 15),
    Duration? queryTimeout,
    MssqlProtocolLimits protocolLimits = const MssqlProtocolLimits(),
    int min = 0,
    int max = 10,
    Duration idleTimeout = const Duration(seconds: 30),
    Duration acquireTimeout = const Duration(seconds: 15),
    bool validateOnAcquire = true,
    bool resetOnRelease = true,
    int connectRetries = 2,
    bool readOnlyIntent = false,
    String? failoverPartner,
    int? failoverPort,
    bool multiSubnetFailover = false,
    Duration keepAlive = const Duration(seconds: 30),
    String? sessionInitSql,
    void Function(MssqlInfoMessage info)? onInfoMessage,
    void Function(MssqlPoolEvent event)? onPoolEvent,
  }) {
    return MssqlPoolConfig(
      host: host,
      port: port,
      instanceName: instanceName,
      user: '',
      password: '',
      database: database,
      appName: appName,
      packetSize: packetSize,
      encrypt: true,
      trustServerCertificate: trustServerCertificate,
      trustedCertificateFile: trustedCertificateFile,
      trustedCertificateDirectory: trustedCertificateDirectory,
      hostNameInCertificate: hostNameInCertificate,
      connectionTimeout: connectionTimeout,
      queryTimeout: queryTimeout,
      protocolLimits: protocolLimits,
      azureAdAuth: azureAdAuth,
      min: min,
      max: max,
      idleTimeout: idleTimeout,
      acquireTimeout: acquireTimeout,
      validateOnAcquire: validateOnAcquire,
      resetOnRelease: resetOnRelease,
      connectRetries: connectRetries,
      readOnlyIntent: readOnlyIntent,
      failoverPartner: failoverPartner,
      failoverPort: failoverPort,
      multiSubnetFailover: multiSubnetFailover,
      keepAlive: keepAlive,
      sessionInitSql: sessionInitSql,
      onInfoMessage: onInfoMessage,
      onPoolEvent: onPoolEvent,
    );
  }

  /// Pool config that opens connections with Windows NTLM (SSPI).
  factory MssqlPoolConfig.ntlm({
    required String host,
    int port = 1433,
    String? instanceName,
    required String domain,
    required String user,
    required String password,
    String? workstation,
    String database = '',
    String appName = 'mssql-dart',
    int packetSize = defaultPacketSize,
    bool encrypt = true,
    bool trustServerCertificate = false,
    String? trustedCertificateFile,
    String? trustedCertificateDirectory,
    String? hostNameInCertificate,
    Duration connectionTimeout = const Duration(seconds: 15),
    Duration? queryTimeout,
    MssqlProtocolLimits protocolLimits = const MssqlProtocolLimits(),
    int min = 0,
    int max = 10,
    Duration idleTimeout = const Duration(seconds: 30),
    Duration acquireTimeout = const Duration(seconds: 15),
    bool validateOnAcquire = true,
    bool resetOnRelease = true,
    int connectRetries = 2,
    bool readOnlyIntent = false,
    String? failoverPartner,
    int? failoverPort,
    bool multiSubnetFailover = false,
    Duration keepAlive = const Duration(seconds: 30),
    String? sessionInitSql,
    void Function(MssqlInfoMessage info)? onInfoMessage,
    void Function(MssqlPoolEvent event)? onPoolEvent,
  }) {
    return MssqlPoolConfig(
      host: host,
      port: port,
      instanceName: instanceName,
      user: user,
      password: password,
      database: database,
      appName: appName,
      packetSize: packetSize,
      encrypt: encrypt,
      trustServerCertificate: trustServerCertificate,
      trustedCertificateFile: trustedCertificateFile,
      trustedCertificateDirectory: trustedCertificateDirectory,
      hostNameInCertificate: hostNameInCertificate,
      connectionTimeout: connectionTimeout,
      queryTimeout: queryTimeout,
      protocolLimits: protocolLimits,
      ntlmDomain: domain,
      ntlmWorkstation: workstation,
      min: min,
      max: max,
      idleTimeout: idleTimeout,
      acquireTimeout: acquireTimeout,
      validateOnAcquire: validateOnAcquire,
      resetOnRelease: resetOnRelease,
      connectRetries: connectRetries,
      readOnlyIntent: readOnlyIntent,
      failoverPartner: failoverPartner,
      failoverPort: failoverPort,
      multiSubnetFailover: multiSubnetFailover,
      keepAlive: keepAlive,
      sessionInitSql: sessionInitSql,
      onInfoMessage: onInfoMessage,
      onPoolEvent: onPoolEvent,
    );
  }
}

/// Current [MssqlPool] size and lifetime counters (node-mssql / tarn style).
///
/// [total] is the sum of [idle] and [inUse]. When the pool reaches [max],
/// [pending] counts callers waiting for [MssqlPool.acquire].
class MssqlPoolStats {
  /// Open connections (idle + borrowed).
  final int total;

  /// Idle connections available for reuse.
  final int idle;

  /// Connections currently checked out (`total - idle`).
  final int inUse;

  /// Callers waiting for a free connection.
  final int pending;

  /// Configured [MssqlPoolConfig.max].
  final int max;

  /// Connections that completed TCP setup and login.
  final int created;

  /// Connections closed after an idle timeout, failed check, discard, or shutdown.
  final int destroyed;

  /// Successful [MssqlPool.acquire] completions (including waiter handoff).
  final int acquired;

  /// Successful [MssqlPool.release] completions (idle return or waiter handoff).
  final int released;

  /// [MssqlPool.acquire] futures that hit [MssqlPoolConfig.acquireTimeout].
  final int acquireTimeouts;

  /// Idle probes that failed under [MssqlPoolConfig.validateOnAcquire].
  final int validationFailures;

  /// [MssqlConnection.resetSession] / [MssqlConnection.resetDatabase] failures
  /// during [MssqlPool.release].
  final int resetFailures;

  const MssqlPoolStats({
    required this.total,
    required this.idle,
    required this.inUse,
    required this.pending,
    required this.max,
    required this.created,
    required this.destroyed,
    required this.acquired,
    required this.released,
    required this.acquireTimeouts,
    required this.validationFailures,
    required this.resetFailures,
  });

  @override
  String toString() =>
      'MssqlPoolStats(total=$total idle=$idle inUse=$inUse pending=$pending '
      'max=$max created=$created destroyed=$destroyed acquired=$acquired '
      'released=$released timeouts=$acquireTimeouts '
      'validateFails=$validationFailures resetFails=$resetFailures)';
}

/// Pool lifecycle event kinds for [MssqlPoolEvent] / [MssqlPool.onEvent].
enum MssqlPoolEventKind {
  created,
  destroyed,
  acquired,
  released,
  acquireTimeout,
  validationFailed,
  resetFailed,
}

/// One pool lifecycle notification (create/acquire/release/…).
class MssqlPoolEvent {
  final MssqlPoolEventKind kind;
  final DateTime at;
  final MssqlPoolStats stats;

  const MssqlPoolEvent({
    required this.kind,
    required this.at,
    required this.stats,
  });

  @override
  String toString() => 'MssqlPoolEvent($kind at=$at stats=$stats)';
}

class _IdleEntry {
  final MssqlConnection connection;
  final DateTime idleSince;
  _IdleEntry(this.connection) : idleSince = DateTime.now();
}

/// A pool of [MssqlConnection] instances.
///
/// Like node-mssql / tarn, the pool keeps [min] idle connections and caps
/// the total at [max]. When all connections are busy at that limit, callers
/// wait for a release. The pool closes excess idle connections after
/// [idleTimeout]. Use [stats] for current counts and lifetime totals, and
/// [onEvent] for lifecycle changes.
///
/// ```dart
/// final pool = MssqlPool(MssqlPoolConfig(
///   host: 'localhost', user: 'sa', password: 'P@ssw0rd',
/// ));
/// await pool.open();
/// print(pool.stats); // total/idle/inUse/pending + counters
///
/// final result = await pool.query('SELECT * FROM users WHERE id = @id', {'id': 1});
///
/// await pool.close();
/// ```
///
/// Use [MssqlPoolConfig] for SQL authentication, [MssqlPoolConfig.azureAd]
/// for Azure AD, or [MssqlPoolConfig.ntlm] for a domain-joined SQL Server
/// that accepts Windows SSPI.
class MssqlPool {
  final MssqlPoolConfig config;

  final _idle = <_IdleEntry>[];
  final _pending = <Completer<MssqlConnection>>[];
  int _total = 0;
  bool _closed = false;
  Timer? _idleTimer;

  int _created = 0;
  int _destroyed = 0;
  int _acquired = 0;
  int _released = 0;
  int _acquireTimeouts = 0;
  int _validationFailures = 0;
  int _resetFailures = 0;

  /// Receives pool events. Defaults to [MssqlPoolConfig.onPoolEvent].
  void Function(MssqlPoolEvent event)? onEvent;

  MssqlPool(this.config) : onEvent = config.onPoolEvent;

  /// Current pool size and lifetime counters, available at any time.
  MssqlPoolStats get stats => MssqlPoolStats(
        total: _total,
        idle: _idle.length,
        inUse: _total - _idle.length,
        pending: _pending.length,
        max: config.max,
        created: _created,
        destroyed: _destroyed,
        acquired: _acquired,
        released: _released,
        acquireTimeouts: _acquireTimeouts,
        validationFailures: _validationFailures,
        resetFailures: _resetFailures,
      );

  /// Alias for [MssqlPoolStats.total] (node-mssql `pool.size`).
  int get size => _total;

  /// Alias for [MssqlPoolStats.idle] (node-mssql `pool.available`).
  int get available => _idle.length;

  /// Alias for [MssqlPoolStats.inUse] (node-mssql `pool.borrowed`).
  int get borrowed => _total - _idle.length;

  /// Alias for [MssqlPoolStats.pending] (node-mssql `pool.pending`).
  int get pending => _pending.length;

  /// Opens the pool and pre-creates [config.min] connections.
  Future<void> open() async {
    if (_closed) throw StateError('Pool is closed');
    _startIdleTimer();
    if (config.min > 0) {
      await Future.wait([
        for (int i = 0; i < config.min; i++) _createAndIdle(),
      ]);
    }
  }

  /// Acquires a connection from the pool.
  ///
  /// The pool reuses an idle connection or opens one if it's below capacity.
  /// With [MssqlPoolConfig.validateOnAcquire] enabled, it checks idle
  /// connections before reuse and replaces dead ones.
  ///
  /// At capacity, callers wait for a connection. Throws [MssqlException] if
  /// the wait exceeds [config.acquireTimeout].
  Future<MssqlConnection> acquire() async {
    if (_closed) throw StateError('Pool is closed');

    // Return an idle connection if available (and still healthy).
    while (_idle.isNotEmpty) {
      final entry = _idle.removeLast();
      if (!entry.connection.isOpen) {
        _accountDestroyed();
        continue;
      }
      if (config.validateOnAcquire) {
        final ok = await entry.connection.validate();
        if (_closed) {
          _accountDestroyed();
          await entry.connection.close();
          throw MssqlException('Pool closed');
        }
        if (!ok) {
          _validationFailures++;
          _emit(MssqlPoolEventKind.validationFailed);
          _accountDestroyed();
          continue;
        }
      }
      _noteAcquired();
      return entry.connection;
    }

    // Create a new connection if under the cap.
    if (_total < config.max) {
      _total++;
      var reserved = true;
      try {
        final conn = await _openConnection();
        if (_closed) {
          // The pool closed while the connection was opening.
          unawaited(conn.close());
          _accountDestroyed();
          reserved = false;
          throw MssqlException('Pool closed');
        }
        _created++;
        _emit(MssqlPoolEventKind.created);
        _noteAcquired();
        return conn;
      } catch (_) {
        // Release the reservation. A failed open doesn't count as a destroy.
        if (reserved) _total--;
        rethrow;
      }
    }

    // Wait for a release when all slots are taken.
    final completer = Completer<MssqlConnection>();
    _pending.add(completer);
    return completer.future.timeout(
      config.acquireTimeout,
      onTimeout: () {
        _pending.remove(completer);
        _acquireTimeouts++;
        _emit(MssqlPoolEventKind.acquireTimeout);
        throw MssqlException(
          'Pool acquire timeout: no connection available within '
          '${config.acquireTimeout.inSeconds}s (pool size: ${config.max})',
        );
      },
    );
  }

  /// Releases a connection back to the pool.
  ///
  /// If [MssqlPoolConfig.resetOnRelease] is true, the pool calls
  /// [MssqlConnection.resetSession] (TDS RESETCONNECTION and `SELECT 1`).
  /// It discards the connection if the reset fails.
  ///
  /// The next waiting caller gets the connection directly. If nobody is
  /// waiting, the pool adds it to the idle list.
  Future<void> release(MssqlConnection conn) async {
    if (_closed) {
      _discard(conn);
      return;
    }
    if (!conn.isOpen) {
      _discard(conn);
      await _replaceDiscardedForPending();
      return;
    }

    if (config.resetOnRelease) {
      final ok = await conn.resetSession();
      if (!ok || !conn.isOpen) {
        _resetFailures++;
        _emit(MssqlPoolEventKind.resetFailed);
        _discard(conn);
        await _replaceDiscardedForPending();
        return;
      }
      // Switch back to the configured database if the reset selected another one.
      if (config.database.isNotEmpty &&
          conn.database.toLowerCase() != config.database.toLowerCase()) {
        final dbOk = await conn.resetDatabase(config.database);
        if (!dbOk || !conn.isOpen) {
          _resetFailures++;
          _emit(MssqlPoolEventKind.resetFailed);
          _discard(conn);
          await _replaceDiscardedForPending();
          return;
        }
      }
    }

    // close() can run while the session or database reset is in flight.
    if (_closed) {
      _accountDestroyed();
      await conn.close();
      return;
    }
    _released++;

    // Hand off to the next waiter first.
    while (_pending.isNotEmpty) {
      final completer = _pending.removeAt(0);
      if (!completer.isCompleted) {
        completer.complete(conn);
        _emit(MssqlPoolEventKind.released);
        _noteAcquired();
        return;
      }
    }

    // Keep the connection idle until the next acquire.
    _idle.add(_IdleEntry(conn));
    _emit(MssqlPoolEventKind.released);
  }

  // Query methods

  /// Runs [sql] on an acquired connection, releases it when done.
  Future<MssqlResult> query(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) async {
    final conn = await acquire();
    try {
      return await conn.query(sql, parameters);
    } finally {
      await release(conn);
    }
  }

  /// Runs [sql] and returns all result sets.
  Future<MssqlMultiResult> queryMultiple(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) async {
    final conn = await acquire();
    try {
      return await conn.queryMultiple(sql, parameters);
    } finally {
      await release(conn);
    }
  }

  /// Runs [sql] and returns rows affected.
  Future<int> execute(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) async {
    final conn = await acquire();
    try {
      return await conn.execute(sql, parameters);
    } finally {
      await release(conn);
    }
  }

  /// Invokes a stored procedure via TDS RPC (see [MssqlConnection.call]).
  Future<MssqlProcedureResult> call(
    String procedure, [
    Map<String, Object?> parameters = const {},
    Duration? timeout,
  ]) async {
    final conn = await acquire();
    try {
      return await conn.call(procedure, parameters, timeout);
    } finally {
      await release(conn);
    }
  }

  /// Streams rows from [sql] on an acquired connection.
  Stream<MssqlRow> queryStream(
    String sql, [
    Map<String, Object?> parameters = const {},
  ]) async* {
    final conn = await acquire();
    try {
      await for (final row in conn.queryStream(sql, parameters)) {
        yield row;
      }
    } finally {
      await release(conn);
    }
  }

  /// Runs [fn] inside a transaction on an acquired connection.
  ///
  /// Commits on success, rolls back on error, then releases the connection.
  Future<T> transaction<T>(
    Future<T> Function(MssqlConnection conn) fn, {
    MssqlIsolationLevel? isolation,
  }) async {
    final conn = await acquire();
    try {
      return await conn.transaction(fn, isolation: isolation);
    } finally {
      await release(conn);
    }
  }

  /// Rejects pending requests and closes idle connections.
  ///
  /// Borrowed connections close when callers release them. This future
  /// completes once the idle connections have closed.
  Future<void> close() async {
    _closed = true;
    _idleTimer?.cancel();
    _idleTimer = null;

    // Reject any pending waiters.
    for (final c in _pending) {
      if (!c.isCompleted) {
        c.completeError(MssqlException('Pool closed'));
      }
    }
    _pending.clear();

    // Close all idle connections.
    final closing = <Future<void>>[];
    for (final e in _idle) {
      _accountDestroyed();
      closing.add(e.connection.close());
    }
    _idle.clear();
    await Future.wait(closing, eagerError: false);
  }

  // Internals

  void _noteAcquired() {
    _acquired++;
    _emit(MssqlPoolEventKind.acquired);
  }

  void _accountDestroyed() {
    _total--;
    if (_total < 0) _total = 0;
    _destroyed++;
    _emit(MssqlPoolEventKind.destroyed);
  }

  void _emit(MssqlPoolEventKind kind) {
    final handler = onEvent;
    if (handler == null) return;
    handler(MssqlPoolEvent(kind: kind, at: DateTime.now(), stats: stats));
  }

  Future<MssqlConnection> _openConnection() async {
    final aad = config.azureAdAuth;
    late final MssqlConnection conn;
    if (aad != null) {
      conn = await MssqlConnection.connectAzureAd(
        host: config.host,
        port: config.port,
        instanceName: config.instanceName,
        azureAdAuth: aad,
        database: config.database,
        appName: config.appName,
        packetSize: config.packetSize,
        trustServerCertificate: config.trustServerCertificate,
        trustedCertificateFile: config.trustedCertificateFile,
        trustedCertificateDirectory: config.trustedCertificateDirectory,
        hostNameInCertificate: config.hostNameInCertificate,
        timeout: config.connectionTimeout,
        queryTimeout: config.queryTimeout,
        protocolLimits: config.protocolLimits,
        connectRetries: config.connectRetries,
        readOnlyIntent: config.readOnlyIntent,
        failoverPartner: config.failoverPartner,
        failoverPort: config.failoverPort,
        multiSubnetFailover: config.multiSubnetFailover,
        keepAlive: config.keepAlive,
        sessionInitSql: config.sessionInitSql,
      );
    } else {
      final domain = config.ntlmDomain;
      if (domain != null) {
        conn = await MssqlConnection.connectNtlm(
          host: config.host,
          port: config.port,
          instanceName: config.instanceName,
          domain: domain,
          user: config.user,
          password: config.password,
          workstation: config.ntlmWorkstation,
          database: config.database,
          appName: config.appName,
          packetSize: config.packetSize,
          encrypt: config.encrypt,
          trustServerCertificate: config.trustServerCertificate,
          trustedCertificateFile: config.trustedCertificateFile,
          trustedCertificateDirectory: config.trustedCertificateDirectory,
          hostNameInCertificate: config.hostNameInCertificate,
          timeout: config.connectionTimeout,
          queryTimeout: config.queryTimeout,
          protocolLimits: config.protocolLimits,
          connectRetries: config.connectRetries,
          readOnlyIntent: config.readOnlyIntent,
          failoverPartner: config.failoverPartner,
          failoverPort: config.failoverPort,
          multiSubnetFailover: config.multiSubnetFailover,
          keepAlive: config.keepAlive,
          sessionInitSql: config.sessionInitSql,
        );
      } else {
        conn = await MssqlConnection.connect(
          host: config.host,
          port: config.port,
          instanceName: config.instanceName,
          user: config.user,
          password: config.password,
          database: config.database,
          appName: config.appName,
          packetSize: config.packetSize,
          encrypt: config.encrypt,
          trustServerCertificate: config.trustServerCertificate,
          trustedCertificateFile: config.trustedCertificateFile,
          trustedCertificateDirectory: config.trustedCertificateDirectory,
          hostNameInCertificate: config.hostNameInCertificate,
          timeout: config.connectionTimeout,
          queryTimeout: config.queryTimeout,
          protocolLimits: config.protocolLimits,
          connectRetries: config.connectRetries,
          readOnlyIntent: config.readOnlyIntent,
          failoverPartner: config.failoverPartner,
          failoverPort: config.failoverPort,
          multiSubnetFailover: config.multiSubnetFailover,
          keepAlive: config.keepAlive,
          sessionInitSql: config.sessionInitSql,
        );
      }
    }
    conn.onInfoMessage = config.onInfoMessage;
    return conn;
  }

  Future<void> _createAndIdle() async {
    _total++;
    final MssqlConnection conn;
    try {
      conn = await _openConnection();
    } catch (_) {
      _total--;
      rethrow;
    }
    if (_closed) {
      _accountDestroyed();
      await conn.close();
      throw MssqlException('Pool closed');
    }
    _created++;
    _idle.add(_IdleEntry(conn));
    _emit(MssqlPoolEventKind.created);
  }

  void _discard(MssqlConnection conn) {
    _accountDestroyed();
    if (conn.isOpen) unawaited(conn.close());
  }

  Future<void> _replaceDiscardedForPending() async {
    while (!_closed && _pending.isNotEmpty && _total < config.max) {
      _total++;
      MssqlConnection replacement;
      try {
        replacement = await _openConnection();
      } catch (error, stackTrace) {
        _total--;
        while (_pending.isNotEmpty) {
          final waiter = _pending.removeAt(0);
          if (!waiter.isCompleted) {
            waiter.completeError(error, stackTrace);
            break;
          }
        }
        continue;
      }

      if (_closed) {
        unawaited(replacement.close());
        _accountDestroyed();
        return;
      }

      _created++;
      _emit(MssqlPoolEventKind.created);
      Completer<MssqlConnection>? waiter;
      while (_pending.isNotEmpty) {
        final candidate = _pending.removeAt(0);
        if (!candidate.isCompleted) {
          waiter = candidate;
          break;
        }
      }
      if (waiter == null) {
        _idle.add(_IdleEntry(replacement));
        return;
      }
      waiter.complete(replacement);
      _noteAcquired();
    }
  }

  void _startIdleTimer() {
    _idleTimer =
        Timer.periodic(const Duration(seconds: 10), (_) => _reapIdle());
  }

  void _reapIdle() {
    final cutoff = DateTime.now().subtract(config.idleTimeout);
    final toKeep = <_IdleEntry>[];
    for (final entry in _idle) {
      final overMin = (_idle.length - toKeep.length) > config.min;
      if (overMin && entry.idleSince.isBefore(cutoff)) {
        _discard(entry.connection);
      } else {
        toKeep.add(entry);
      }
    }
    _idle
      ..clear()
      ..addAll(toKeep);
  }
}
