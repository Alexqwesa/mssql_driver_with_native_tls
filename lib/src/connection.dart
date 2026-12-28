import 'dart:async';
import 'dart:io';

import 'auth/azure_ad_auth.dart';
import 'auth/ntlm_auth.dart';
import 'auth/sql_auth.dart';
import 'connection_string.dart';
import 'exception.dart';
import 'info_message.dart';
import 'isolation.dart';
import 'native_tls/native_tls_bridge.dart';
import 'params.dart';
import 'protocol_limits.dart';
import 'query_deadline.dart';
import 'result.dart';
import 'server_endpoint.dart';
import 'tcp_options.dart';
import 'tds/buf.dart';
import 'tds/bulk.dart';
import 'tds/constants.dart';
import 'tds/login7.dart';
import 'tds/prelogin.dart';
import 'tds/rpc.dart';
import 'tds/sql_browser.dart';
import 'tds/transport.dart';
import 'tds/token_stream.dart';

/// A Bulk Load operation you can cancel independently.
///
/// You can call [cancel] more than once. It waits until the driver reads SQL
/// Server's Attention acknowledgement or the operation finishes on its own.
/// If cancellation succeeds, [result] throws [MssqlOperationCancelledException].
final class MssqlBulkOperation {
  /// Rows inserted when the operation completes normally.
  final Future<int> result;

  /// Completes with `true` immediately before BCP packet transfer begins.
  ///
  /// It completes with `false` if validation, setup, or cancellation ends the
  /// operation before SQL Server accepts the `INSERT BULK` request.
  final Future<bool> transferStarted;

  final Future<void> Function() _cancel;
  Future<void>? _cancellation;

  MssqlBulkOperation._({
    required this.result,
    required this.transferStarted,
    required this._cancel,
  }) {
    // A caller may await only cancel(). Handle errors here so they still
    // reach callers awaiting result without becoming unhandled async errors.
    result.ignore();
  }

  /// Requests TDS Attention and waits for the driver to drain the response.
  Future<void> cancel() => _cancellation ??= _cancel();
}

/// Opens and manages a single connection to SQL Server.
///
/// ```dart
/// final conn = await MssqlConnection.connect(
///   host: 'localhost',
///   port: 1433,
///   user: 'sa',
///   password: 'YourPassword',
///   database: 'master',
/// );
/// final result = await conn.query('SELECT name FROM sys.tables');
/// for (final row in result) print(row['name']);
/// await conn.close();
/// ```
class MssqlConnection {
  static const _attentionAckTimeout = Duration(seconds: 10);

  String _host;
  InternetAddress? _resolvedAddress;
  int _port;
  String? _instanceName;
  bool _resolveNamedInstancePort;
  final String _database;
  final String _appName;
  final int _packetSize;
  final SqlAuth? _sqlAuth;
  final AzureAdAuth? _azureAdAuth;
  final NtlmAuth? _ntlmAuth;
  final bool _encrypt;
  final bool _trustServerCertificate;
  final String? _trustedCertificateFile;
  final String? _trustedCertificateDirectory;
  final String? _hostNameInCertificate;

  /// Login deadline for TCP, PRELOGIN, optional TLS, LOGIN7, and NTLM.
  final Duration _timeout;

  /// Default query deadline. Override it per call or leave it null for no timeout.
  final Duration? _queryTimeout;
  final MssqlProtocolLimits _protocolLimits;

  /// Always On ApplicationIntent=ReadOnly (LOGIN7 `fReadOnlyIntent`).
  final bool _readOnlyIntent;

  /// Database mirroring partner (go-mssqldb `FailoverPartner`).
  /// The driver tries it only if the primary connection fails.
  final String? _failoverPartner;
  final int? _failoverPort;

  /// Try all DNS A and AAAA addresses in parallel for multi-subnet listeners.
  final bool _multiSubnetFailover;

  /// TCP keepalive interval (go-mssqldb `keepAlive`). [Duration.zero] disables it.
  final Duration _keepAlive;

  /// Batch to run after login and [resetSession] (go-mssqldb
  /// `Connector.SessionInitSQL`), e.g. `SET XACT_ABORT ON; SET LOCK_TIMEOUT 5000`.
  final String? _sessionInitSql;

  late TdsBuffer _buf;
  late Socket _socket;
  bool _connected = false;
  bool _busy = false;
  _RequestWrite _requestWrite = _RequestWrite.idle;
  _BulkCancellation? _activeBulk;
  String _currentDatabase = '';

  /// Login database from ENVCHANGE. The pool resets to this database
  /// if the configuration omits one.
  String _initialDatabase = '';

  /// Optional handler for TDS INFO tokens (PRINT / low-severity RAISERROR).
  ///
  /// Set before running queries (pool sets this from [MssqlPoolConfig.onInfoMessage]).
  void Function(MssqlInfoMessage info)? onInfoMessage;

  MssqlConnection._({
    required this._host,
    required this._port,
    this._instanceName,
    this._resolveNamedInstancePort = false,
    required this._database,
    this._appName = 'mssql-dart',
    this._packetSize = defaultPacketSize,
    this._sqlAuth,
    this._azureAdAuth,
    this._ntlmAuth,
    required this._encrypt,
    required this._trustServerCertificate,
    this._trustedCertificateFile,
    this._trustedCertificateDirectory,
    this._hostNameInCertificate,
    required this._timeout,
    this._queryTimeout,
    this._protocolLimits = const MssqlProtocolLimits(),
    this._readOnlyIntent = false,
    this._failoverPartner,
    this._failoverPort,
    this._multiSubnetFailover = false,
    this._keepAlive = const Duration(seconds: 30),
    this._sessionInitSql,
  });

  // Factory constructors

  /// Connects with a SQL Server username and password.
  ///
  /// TLS is on by default. Set [encrypt] to `false` only for local LAN or
  /// Docker instances that don't support TLS. Set [trustServerCertificate] to
  /// `true` to accept an untrusted certificate, such as a self-signed one on
  /// a local Docker instance. This option has no effect without TLS.
  ///
  /// Use [trustedCertificateFile] or [trustedCertificateDirectory] to supply
  /// PEM trust roots to OpenSSL. The driver ignores these roots when
  /// [trustServerCertificate] is `true`.
  ///
  /// [hostNameInCertificate] defaults to [host] for SNI and certificate
  /// validation. Override it if you connect by IP address or through an Always
  /// On listener and the certificate's CN or SAN uses a different DNS name.
  ///
  /// [timeout] covers the full login, from TCP through PRELOGIN, optional TLS,
  /// and LOGIN7. For transient failures (see [MssqlTransient]), [connectRetries]
  /// sets the number of extra attempts. The default is `0`.
  ///
  /// [queryTimeout] applies to [query], [queryMultiple], [execute],
  /// [queryStream], and [bulkInsert]. Override it per call with `timeout:`.
  /// If a SQL batch or RPC times out during transmission, the driver closes the
  /// connection. After transmission, it sends Attention and waits for SQL Server
  /// to acknowledge cancellation before reusing the connection.
  ///
  /// [protocolLimits] caps the sizes of tokens and values reported by the
  /// server. The default limits are those of [MssqlProtocolLimits].
  ///
  /// SQL Server reports [appName] as `program_name` in `sys.dm_exec_sessions`.
  ///
  /// For a named instance, pass `host: r'HOST\INSTANCE'` or [instanceName].
  /// The driver asks SQL Browser on UDP port 1434 for the port unless you supply
  /// [port] or use `host,port`. PRELOGIN INSTOPT carries the instance name
  /// even when you specify a port.
  ///
  /// For Always On and database mirroring, you can use these options.
  ///
  /// - [readOnlyIntent] sets `ApplicationIntent=ReadOnly` in LOGIN7 TypeFlags.
  ///   Supply [database] so the server can route the connection to a secondary
  ///   through ENVCHANGE.
  /// - [failoverPartner] and [failoverPort] identify the mirroring partner
  ///   (go-mssqldb `FailoverPartner`). The driver tries it only if the primary
  ///   connection fails.
  /// - [multiSubnetFailover] tries all DNS A and AAAA addresses for a
  ///   multi-subnet listener in parallel.
  ///
  /// [keepAlive] defaults to 30 seconds, as in go-mssqldb. TCP keepalive can
  /// help with LAN firewalls that drop idle sockets. Use [Duration.zero] to
  /// disable it.
  ///
  /// [sessionInitSql] runs after login and after [resetSession] (go-mssqldb
  /// `SessionInitSQL`). For example, use `SET XACT_ABORT ON;`.
  static Future<MssqlConnection> connect({
    required String host,
    int port = defaultPort,
    String? instanceName,
    required String user,
    required String password,
    String database = '',
    String appName = 'mssql-dart',
    int packetSize = defaultPacketSize,
    bool encrypt = true,
    bool trustServerCertificate = false,
    String? trustedCertificateFile,
    String? trustedCertificateDirectory,
    String? hostNameInCertificate,
    Duration timeout = const Duration(seconds: 15),
    Duration? queryTimeout,
    MssqlProtocolLimits protocolLimits = const MssqlProtocolLimits(),
    int connectRetries = 0,
    bool readOnlyIntent = false,
    String? failoverPartner,
    int? failoverPort,
    bool multiSubnetFailover = false,
    Duration keepAlive = const Duration(seconds: 30),
    String? sessionInitSql,
  }) {
    _validateHaOptions(
      database: database,
      readOnlyIntent: readOnlyIntent,
      failoverPartner: failoverPartner,
    );
    final ep =
        ServerEndpoint.parse(host, port: port, instanceName: instanceName);
    return MssqlTransient.retry(
      () => MssqlConnection._(
        host: ep.host,
        port: ep.port,
        instanceName: ep.instanceName,
        resolveNamedInstancePort: ep.shouldResolvePort,
        database: database,
        appName: appName,
        packetSize: packetSize,
        sqlAuth: SqlAuth(username: user, password: password),
        encrypt: encrypt,
        trustServerCertificate: trustServerCertificate,
        trustedCertificateFile: trustedCertificateFile,
        trustedCertificateDirectory: trustedCertificateDirectory,
        hostNameInCertificate: hostNameInCertificate,
        timeout: timeout,
        queryTimeout: queryTimeout,
        protocolLimits: protocolLimits,
        readOnlyIntent: readOnlyIntent,
        failoverPartner: failoverPartner,
        failoverPort: failoverPort,
        multiSubnetFailover: multiSubnetFailover,
        keepAlive: keepAlive,
        sessionInitSql: sessionInitSql,
      )._open(),
      retries: connectRetries,
    );
  }

  /// Connects using an ADO.NET / ODBC keyword string or `sqlserver://` URL.
  ///
  /// See [MssqlConnectionString.parse]. `User Id=DOMAIN\user` (or URL form)
  /// opens via [connectNtlm].
  static Future<MssqlConnection> connectFromString(
    String connectionString, {
    String? sessionInitSql,
    MssqlProtocolLimits protocolLimits = const MssqlProtocolLimits(),
    String? trustedCertificateFile,
    String? trustedCertificateDirectory,
  }) {
    final c = MssqlConnectionString.parse(connectionString);
    if (c.useNtlm) {
      return connectNtlm(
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
        trustedCertificateFile:
            trustedCertificateFile ?? c.trustedCertificateFile,
        trustedCertificateDirectory:
            trustedCertificateDirectory ?? c.trustedCertificateDirectory,
        hostNameInCertificate: c.hostNameInCertificate,
        timeout: c.connectionTimeout,
        queryTimeout: c.queryTimeout,
        protocolLimits: protocolLimits,
        readOnlyIntent: c.readOnlyIntent,
        failoverPartner: c.failoverPartner,
        failoverPort: c.failoverPort,
        multiSubnetFailover: c.multiSubnetFailover,
        keepAlive: c.keepAlive,
        sessionInitSql: sessionInitSql,
      );
    }
    return connect(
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
      trustedCertificateFile:
          trustedCertificateFile ?? c.trustedCertificateFile,
      trustedCertificateDirectory:
          trustedCertificateDirectory ?? c.trustedCertificateDirectory,
      hostNameInCertificate: c.hostNameInCertificate,
      timeout: c.connectionTimeout,
      queryTimeout: c.queryTimeout,
      protocolLimits: protocolLimits,
      readOnlyIntent: c.readOnlyIntent,
      failoverPartner: c.failoverPartner,
      failoverPort: c.failoverPort,
      multiSubnetFailover: c.multiSubnetFailover,
      keepAlive: c.keepAlive,
      sessionInitSql: sessionInitSql,
    );
  }

  /// Connects using Azure AD authentication (bearer token).
  static Future<MssqlConnection> connectAzureAd({
    required String host,
    int port = defaultPort,
    String? instanceName,
    required AzureAdAuth azureAdAuth,
    String database = '',
    String appName = 'mssql-dart',
    int packetSize = defaultPacketSize,
    bool trustServerCertificate = false,
    String? trustedCertificateFile,
    String? trustedCertificateDirectory,
    String? hostNameInCertificate,
    Duration timeout = const Duration(seconds: 15),
    Duration? queryTimeout,
    MssqlProtocolLimits protocolLimits = const MssqlProtocolLimits(),
    int connectRetries = 0,
    bool readOnlyIntent = false,
    String? failoverPartner,
    int? failoverPort,
    bool multiSubnetFailover = false,
    Duration keepAlive = const Duration(seconds: 30),
    String? sessionInitSql,
  }) {
    _validateHaOptions(
      database: database,
      readOnlyIntent: readOnlyIntent,
      failoverPartner: failoverPartner,
    );
    final ep =
        ServerEndpoint.parse(host, port: port, instanceName: instanceName);
    return MssqlTransient.retry(
      () => MssqlConnection._(
        host: ep.host,
        port: ep.port,
        instanceName: ep.instanceName,
        resolveNamedInstancePort: ep.shouldResolvePort,
        database: database,
        appName: appName,
        packetSize: packetSize,
        azureAdAuth: azureAdAuth,
        encrypt: true, // Azure AD always requires TLS
        trustServerCertificate: trustServerCertificate,
        trustedCertificateFile: trustedCertificateFile,
        trustedCertificateDirectory: trustedCertificateDirectory,
        hostNameInCertificate: hostNameInCertificate,
        timeout: timeout,
        queryTimeout: queryTimeout,
        protocolLimits: protocolLimits,
        readOnlyIntent: readOnlyIntent,
        failoverPartner: failoverPartner,
        failoverPort: failoverPort,
        multiSubnetFailover: multiSubnetFailover,
        keepAlive: keepAlive,
        sessionInitSql: sessionInitSql,
      )._open(),
      retries: connectRetries,
    );
  }

  /// Connects using Windows NTLM (SSPI) authentication.
  ///
  /// For domain-joined SQL Servers, the driver sends a Type 1 negotiate
  /// message in LOGIN7. It answers the server's [tokenSSPI] challenge (Type 2)
  /// with a Type 3 [packSSPIMessage] to complete the handshake.
  static Future<MssqlConnection> connectNtlm({
    required String host,
    int port = defaultPort,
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
    Duration timeout = const Duration(seconds: 15),
    Duration? queryTimeout,
    MssqlProtocolLimits protocolLimits = const MssqlProtocolLimits(),
    int connectRetries = 0,
    bool readOnlyIntent = false,
    String? failoverPartner,
    int? failoverPort,
    bool multiSubnetFailover = false,
    Duration keepAlive = const Duration(seconds: 30),
    String? sessionInitSql,
  }) {
    _validateHaOptions(
      database: database,
      readOnlyIntent: readOnlyIntent,
      failoverPartner: failoverPartner,
    );
    final ep =
        ServerEndpoint.parse(host, port: port, instanceName: instanceName);
    return MssqlTransient.retry(
      () => MssqlConnection._(
        host: ep.host,
        port: ep.port,
        instanceName: ep.instanceName,
        resolveNamedInstancePort: ep.shouldResolvePort,
        database: database,
        appName: appName,
        packetSize: packetSize,
        ntlmAuth: NtlmAuth(
          domain: domain,
          username: user,
          password: password,
          workstation: workstation,
        ),
        encrypt: encrypt,
        trustServerCertificate: trustServerCertificate,
        trustedCertificateFile: trustedCertificateFile,
        trustedCertificateDirectory: trustedCertificateDirectory,
        hostNameInCertificate: hostNameInCertificate,
        timeout: timeout,
        queryTimeout: queryTimeout,
        protocolLimits: protocolLimits,
        readOnlyIntent: readOnlyIntent,
        failoverPartner: failoverPartner,
        failoverPort: failoverPort,
        multiSubnetFailover: multiSubnetFailover,
        keepAlive: keepAlive,
        sessionInitSql: sessionInitSql,
      )._open(),
      retries: connectRetries,
    );
  }

  // Public query API

  /// Executes [sql] with optional named [parameters] and returns all rows.
  ///
  /// Use `@paramName` placeholders for named parameters.
  /// ```dart
  /// await conn.query('SELECT * FROM users WHERE id = @id', {'id': 42});
  /// ```
  ///
  /// [timeout] overrides the connection's default [queryTimeout] for this call
  /// (pass an empty map when you need a timeout without parameters).
  Future<MssqlResult> query(
    String sql, [
    Map<String, Object?> parameters = const {},
    Duration? timeout,
  ]) async {
    _assertOpen();
    _assertNotBusy();
    _busy = true;
    try {
      final budget = _queryDeadline(timeout);
      await _sendRequest(budget, () => _send(sql, parameters));
      final internal = await _awaitQuery(
        _tokenStream().processQueryResponse(),
        budget,
      );
      return MssqlResult(internal: internal);
    } catch (error) {
      _closeIfTransportDead(error);
      rethrow;
    } finally {
      _finishRequest();
    }
  }

  /// Executes [sql] and returns all result sets (one per SELECT statement).
  ///
  /// Use this when calling stored procedures that return multiple SELECT results.
  ///
  /// ```dart
  /// final multi = await conn.queryMultiple('EXEC dbo.MyProc');
  /// final users = multi.first;
  /// final orders = multi.second;
  /// ```
  Future<MssqlMultiResult> queryMultiple(
    String sql, [
    Map<String, Object?> parameters = const {},
    Duration? timeout,
  ]) async {
    _assertOpen();
    _assertNotBusy();
    _busy = true;
    try {
      final budget = _queryDeadline(timeout);
      await _sendRequest(budget, () => _send(sql, parameters));
      final sets = await _awaitQuery(
        _tokenStream().processAllQueryResponses(),
        budget,
      );
      return MssqlMultiResult(sets);
    } finally {
      _finishRequest();
    }
  }

  /// Streams the first result set one row at a time as data arrives.
  ///
  /// The driver drains and discards any additional result sets. To stop early
  /// and keep the connection open, call [cancel] from another async context.
  /// Breaking out of `await for` without cancelling leaves unread tokens, so
  /// the driver closes the connection.
  ///
  /// If [timeout] or the default [queryTimeout] expires, the stream reports a
  /// timeout even if it has already emitted rows. You can reuse the connection
  /// after the server acknowledges Attention.
  ///
  /// ```dart
  /// await for (final row in conn.queryStream('SELECT * FROM bigTable')) {
  ///   process(row);
  /// }
  /// ```
  Stream<MssqlRow> queryStream(
    String sql, [
    Map<String, Object?> parameters = const {},
    Duration? timeout,
  ]) async* {
    _assertOpen();
    _assertNotBusy();
    _busy = true;
    bool streamCompleted = false;
    final effective = timeout ?? _queryTimeout;
    final tokens = _tokenStream();
    Timer? deadline;
    Timer? ackDeadline;
    Future<void>? attentionWrite;
    MssqlException? timeoutError;
    void abortStream() {
      _connected = false;
      _socket.destroy();
    }

    try {
      final budget = _queryDeadline(timeout);
      await _sendRequest(budget, () => _send(sql, parameters));
      if (effective != null) {
        deadline = Timer(budget.remaining!, () {
          timeoutError = MssqlException(
            'Query timed out after ${effective.inMilliseconds}ms',
          );
          ackDeadline = Timer(_attentionAckTimeout, abortStream);
          if (!_buf.attentionSent) {
            attentionWrite =
                _buf.sendAttention().timeout(_attentionAckTimeout).catchError((_) => abortStream());
          }
        });
      }
      await for (final (cols, values) in tokens.streamQueryResponse()) {
        if (timeoutError == null) yield MssqlRow(cols, values);
      }
      streamCompleted = true;
    } on MssqlProtocolLimitException {
      await _forceClose();
      rethrow;
    } catch (_) {
      if (timeoutError == null) rethrow;
      streamCompleted = tokens.lastResponseCancelled;
    } finally {
      deadline?.cancel();
      if (attentionWrite != null) await attentionWrite;
      ackDeadline?.cancel();
      if (!streamCompleted && _connected) {
        // The caller stopped reading without cancelling. Unread tokens would
        // corrupt the next response if this connection returned to the pool.
        abortStream();
      }
      _finishRequest();
    }
    if (timeoutError != null) throw timeoutError!;
  }

  /// Executes [sql] and returns the number of rows affected.
  Future<int> execute(
    String sql, [
    Map<String, Object?> parameters = const {},
    Duration? timeout,
  ]) async {
    final result = await query(sql, parameters, timeout);
    return result.rowsAffected;
  }

  /// Inserts [rows] using TDS Bulk Load (BCP) and returns the number inserted.
  ///
  /// The driver bracket-quotes [table] and [columns]. A table name can include
  /// a schema, such as `dbo.MyTable`. Empty [rows] returns 0 without a request.
  ///
  /// The first non-null value in each column determines its SQL type. The
  /// driver maps `int` to bigint, `String` to nvarchar(4000), `bool` to bit,
  /// `double` to float, and `DateTime` to datetime2. If a [BulkColumn] omits
  /// `nullable`, the driver queries the destination metadata. Set it for every
  /// entry in [columnTypes] to skip that query.
  ///
  /// As in go-mssqldb `CopyIn` / `Bulk`, the driver sends `INSERT BULK` followed
  /// by a [packBulkLoadBCP] stream of COLMETADATA, ROW, and DONE tokens.
  ///
  /// ```dart
  /// await conn.bulkInsert(
  ///   'dbo.Items',
  ///   ['Id', 'Name', 'Active'],
  ///   [
  ///     [1, 'a', true],
  ///     [2, 'b', false],
  ///   ],
  /// );
  /// ```
  Future<int> bulkInsert(
    String table,
    List<String> columns,
    List<List<Object?>> rows, {
    List<BulkColumn>? columnTypes,
    Duration? timeout,
  }) async =>
      startBulkInsert(
        table,
        columns,
        rows,
        columnTypes: columnTypes,
        timeout: timeout,
      ).result;

  /// Starts a cancellable Bulk Load operation.
  ///
  /// The driver checks for cancellation between TDS packets. It finishes the
  /// current packet, sends Attention, and stops sending BCP data. Once
  /// [MssqlBulkOperation.cancel] drains the server response, you can reuse
  /// the connection.
  MssqlBulkOperation startBulkInsert(
    String table,
    List<String> columns,
    List<List<Object?>> rows, {
    List<BulkColumn>? columnTypes,
    Duration? timeout,
  }) {
    _assertOpen();
    _assertNotBusy();
    final cancellation = _BulkCancellation();
    _busy = true;
    _activeBulk = cancellation;
    final result = _runBulkInsert(
      table,
      columns,
      rows,
      columnTypes: columnTypes,
      timeout: timeout,
      cancellation: cancellation,
    );
    return MssqlBulkOperation._(
      result: result,
      transferStarted: cancellation.transferStarted.future,
      cancel: () => _cancelBulk(cancellation),
    );
  }

  Future<int> _runBulkInsert(
    String table,
    List<String> columns,
    List<List<Object?>> rows, {
    required List<BulkColumn>? columnTypes,
    required Duration? timeout,
    required _BulkCancellation cancellation,
  }) async {
    try {
      if (columns.isEmpty) {
        throw ArgumentError('columns must not be empty');
      }
      if (rows.isEmpty) return 0;
      for (final row in rows) {
        if (row.length != columns.length) {
          throw ArgumentError(
            'Each row must have ${columns.length} values (got ${row.length})',
          );
        }
      }

      var cols = columnTypes ?? BulkLoad.inferColumns(columns, rows);
      if (cols.length != columns.length) {
        throw ArgumentError('columnTypes length must match columns');
      }

      if (cols.any((column) => column.nullable == null)) {
        final metadata = await _runBulkQuery(
          BulkLoad.selectMetadataSql(table, columns),
          timeout: timeout,
          cancellation: cancellation,
        );
        _throwIfBulkCancelled(cancellation);
        if (metadata.columns.length != columns.length) {
          throw StateError(
            'Destination metadata returned ${metadata.columns.length} columns, '
            'expected ${columns.length}',
          );
        }
        cols = [
          for (var i = 0; i < cols.length; i++)
            cols[i].withResolvedNullable(metadata.columns[i].nullable),
        ];
      }

      BulkLoad.validateRows(cols, rows);
      _throwIfBulkCancelled(cancellation);

      final sql = BulkLoad.insertBulkSql(table, cols);
      await _runBulkQuery(
        sql,
        timeout: timeout,
        cancellation: cancellation,
      );
      _throwIfBulkCancelled(cancellation);

      final tokenStream = _tokenStream();
      cancellation.requestInFlight = true;
      cancellation.transferStarted.complete(true);
      try {
        final budget = _queryDeadline(timeout);
        final fullySent = await budget.send(() => BulkLoad.send(
          _buf,
          cols,
          rows,
          shouldAbort: () => cancellation.requested,
        ));
        final result = await _awaitQuery(
          tokenStream.processQueryResponse(),
          budget,
        );
        if (!fullySent || tokenStream.lastResponseCancelled) {
          throw const MssqlOperationCancelledException(
            'Bulk insert was cancelled',
          );
        }
        return result.rowsAffected > 0 ? result.rowsAffected : rows.length;
      } finally {
        cancellation.requestInFlight = false;
      }
    } catch (error) {
      _closeIfTransportDead(error);
      rethrow;
    } finally {
      if (!cancellation.transferStarted.isCompleted) {
        cancellation.transferStarted.complete(false);
      }
      cancellation.completed = true;
      if (identical(_activeBulk, cancellation)) {
        _activeBulk = null;
      }
      _finishRequest();
      cancellation.done.complete();
    }
  }

  Future<MssqlResult> _runBulkQuery(
    String sql, {
    required Duration? timeout,
    required _BulkCancellation cancellation,
  }) async {
    final tokenStream = _tokenStream();
    cancellation.requestInFlight = true;
    try {
      final budget = _queryDeadline(timeout);
      await _sendRequest(budget, () => RpcRequest.sendBatch(_buf, sql));
      final result = await _awaitQuery(
        tokenStream.processQueryResponse(),
        budget,
      );
      if (tokenStream.lastResponseCancelled) {
        throw const MssqlOperationCancelledException(
          'Bulk insert was cancelled',
        );
      }
      return MssqlResult(internal: result);
    } finally {
      cancellation.requestInFlight = false;
    }
  }

  void _throwIfBulkCancelled(_BulkCancellation cancellation) {
    if (cancellation.requested) {
      throw const MssqlOperationCancelledException(
        'Bulk insert was cancelled',
      );
    }
  }

  Future<void> _cancelBulk(_BulkCancellation cancellation) async {
    if (cancellation.completed) return;
    cancellation.requested = true;
    if (identical(_activeBulk, cancellation) &&
        cancellation.requestInFlight &&
        !cancellation.attentionDispatched) {
      cancellation.attentionDispatched = true;
      await _sendExplicitAttention();
    }
    await cancellation.done.future;
  }

  /// Invokes a stored procedure directly over TDS RPC without an `EXEC` batch.
  ///
  /// Mark OUTPUT / INPUT-OUTPUT parameters with [MssqlOutput]. The response
  /// includes [MssqlProcedureResult.returnStatus] (`RETURN` integer) and
  /// [MssqlProcedureResult.output] (RETURNVALUE tokens).
  ///
  /// ```dart
  /// final r = await conn.call('dbo.dart_sp_output', {
  ///   'in': 5,
  ///   'out': MssqlOutput(0),
  /// });
  /// print(r.output['out']); // 15
  /// ```
  Future<MssqlProcedureResult> call(
    String procedure, [
    Map<String, Object?> parameters = const {},
    Duration? timeout,
  ]) async {
    _assertOpen();
    _assertNotBusy();
    _busy = true;
    try {
      final budget = _queryDeadline(timeout);
      await _sendRequest(budget, () => RpcRequest.sendProcedure(_buf, procedure, parameters));
      final ts = _tokenStream();
      final sets = await _awaitQuery(
        ts.processAllQueryResponses(),
        budget,
      );
      return MssqlProcedureResult(
        returnStatus: ts.lastReturnStatus,
        output:
            Map.unmodifiable(Map<String, Object?>.from(ts.lastReturnValues)),
        resultSets: [for (final s in sets) MssqlResult.fromInternal(s)],
      );
    } finally {
      _finishRequest();
    }
  }

  /// Requests cancellation of the current operation. Does nothing when idle.
  ///
  /// During a SQL batch or RPC write, cancellation closes the connection and
  /// the operation throws [MssqlOperationCancelledException]. After the write,
  /// the driver sends TDS Attention. The active [query], [queryMultiple], or
  /// [queryStream] should finish when SQL Server acknowledges it. If the
  /// acknowledgement never arrives, the driver closes the connection.
  ///
  /// For Bulk Load, prefer the handle returned by [startBulkInsert]. This
  /// method delegates to that handle and waits until the connection is reusable.
  Future<void> cancel() async {
    _assertOpen();
    if (!_busy) return;
    final bulk = _activeBulk;
    if (bulk != null) {
      await _cancelBulk(bulk);
      return;
    }
    await _sendExplicitAttention();
  }

  Future<void> _sendExplicitAttention() async {
    if (_requestWrite == _RequestWrite.sending) {
      // Sending Attention between fragments leaves an incomplete TDS message.
      _requestWrite = _RequestWrite.cancelled;
      _abortQuery();
      return;
    }
    await _buf.sendAttention(timeout: _attentionAckTimeout, abort: _abortQuery);
  }

  Future<void> _sendRequest(QueryDeadline budget, Future<void> Function() write) async {
    _requestWrite = _RequestWrite.sending;
    try {
      await budget.send(write);
      if (_requestWrite != _RequestWrite.cancelled) return;
    } catch (_) {
      if (_requestWrite != _RequestWrite.cancelled) rethrow;
    } finally {
      _requestWrite = _RequestWrite.idle;
    }
    throw const MssqlOperationCancelledException(
      'Cancelled during request transmission',
    );
  }

  /// The database currently active on this connection.
  ///
  /// Updated from login ENVCHANGE and any later `USE` / ENVCHANGE type 1.
  String get database => _currentDatabase;

  /// Database established at login (before any mid-session `USE`).
  String get initialDatabase => _initialDatabase;

  /// Whether this connection is open.
  ///
  /// Becomes `false` after [close], login failure, or when the underlying
  /// socket reports done/error (server KILL, firewall drop, etc.).
  bool get isOpen => _connected;

  /// Application name sent at login (`program_name` in DMVs).
  String get appName => _appName;

  /// Switches the session database with `USE` if needed.
  ///
  /// [database] defaults to [initialDatabase]. No-op when already on target
  /// (case-insensitive). Returns `false` and closes the connection on failure.
  Future<bool> resetDatabase([String? database]) async {
    final target =
        (database == null || database.isEmpty) ? _initialDatabase : database;
    if (target.isEmpty) return true;
    if (!_connected) return false;
    if (_busy) {
      throw StateError('Cannot resetDatabase while a query is in progress');
    }
    if (_dbEquals(_currentDatabase, target)) return true;
    try {
      await query('USE ${_bracketIdent(target)}');
      return _connected && _dbEquals(_currentDatabase, target);
    } catch (_) {
      await close();
      return false;
    }
  }

  /// Marks the next Batch/RPC packet with TDS [statusResetConn] (0x08).
  ///
  /// Before running that request, SQL Server clears temporary tables, `SET`
  /// options, and session context, then restores the login database. This
  /// matches go-mssqldb `ResetSession`. Use [resetSession] to reset immediately,
  /// for example when returning a connection to the pool.
  void requestSessionReset() {
    _assertOpen();
    _buf.resetConnectionPending = true;
  }

  /// Resets the session with TDS RESETCONNECTION and `SELECT 1`.
  ///
  /// SQL Server clears temporary tables and most session settings and restores
  /// the login database (ENVCHANGE). The driver restores the isolation level
  /// in the same round trip because RESETCONNECTION leaves it unchanged.
  ///
  /// [MssqlPool] calls this method when [MssqlPoolConfig.resetOnRelease] is
  /// enabled. [MssqlPoolConfig.sessionInitSql] runs afterward and can select
  /// a different isolation level. A failed reset closes the connection and
  /// returns `false`.
  Future<bool> resetSession() async {
    if (!_connected) return false;
    if (_busy) {
      throw StateError('Cannot resetSession while a query is in progress');
    }
    try {
      requestSessionReset();
      final r = await query(
        'SET TRANSACTION ISOLATION LEVEL READ COMMITTED; SELECT 1 AS ok',
      );
      if (r.isEmpty || r[0]['ok'] != 1) {
        await close();
        return false;
      }
      // Prefer ENVCHANGE; fall back to known login DB if server omitted it.
      if (_initialDatabase.isNotEmpty &&
          !_dbEquals(_currentDatabase, _initialDatabase)) {
        _currentDatabase = _initialDatabase;
      }
      // Re-apply session defaults wiped by RESETCONNECTION (go-mssqldb).
      await _runSessionInitSql();
      return true;
    } catch (_) {
      await close();
      return false;
    }
  }

  /// Runs `SELECT 1` to check whether the session is still alive.
  ///
  /// Returns `false` and closes the connection on failure. Used by
  /// [MssqlPool] when [MssqlPoolConfig.validateOnAcquire] is enabled.
  Future<bool> validate({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!_connected) return false;
    if (_busy) return true; // Assume a busy connection is still valid.
    try {
      final r = await query('SELECT 1 AS ok', const {}, timeout);
      return !r.isEmpty && r[0]['ok'] == 1;
    } catch (_) {
      await close();
      return false;
    }
  }

  /// Closes the connection.
  ///
  Future<void> close() async {
    _connected = false;
    try {
      await _socket.close();
    } catch (_) {}
    try {
      _socket.destroy();
    } catch (_) {}
  }

  // Transaction helpers

  /// Begins a transaction.
  ///
  /// When [isolation] is set, runs `SET TRANSACTION ISOLATION LEVEL …` first
  /// (session-scoped until changed again).
  Future<void> beginTransaction({MssqlIsolationLevel? isolation}) async {
    if (isolation != null) {
      await execute(
        'SET TRANSACTION ISOLATION LEVEL ${isolation.sqlName}',
      );
    }
    await execute('BEGIN TRANSACTION');
  }

  Future<void> commitTransaction() => execute('COMMIT TRANSACTION');
  Future<void> rollbackTransaction() => execute('ROLLBACK TRANSACTION');

  /// Creates a SQL Server savepoint (`SAVE TRANSACTION [name]`).
  ///
  /// [name] must be a simple identifier (`^[A-Za-z_][A-Za-z0-9_]*$`, ≤32 chars).
  /// [rollbackTo] undoes changes since this savepoint and keeps the transaction open.
  Future<void> savepoint(String name) async {
    assertSavepointName(name);
    await execute('SAVE TRANSACTION [$name]');
  }

  /// Rolls back to a [savepoint] (`ROLLBACK TRANSACTION [name]`).
  ///
  /// The outer transaction stays open. Call [commitTransaction] or
  /// [rollbackTransaction] when finished.
  Future<void> rollbackTo(String name) async {
    assertSavepointName(name);
    await execute('ROLLBACK TRANSACTION [$name]');
  }

  /// Runs [fn] in a transaction that commits on success and rolls back on error.
  ///
  /// Optional [isolation] is applied before `BEGIN TRANSACTION`.
  Future<T> transaction<T>(
    Future<T> Function(MssqlConnection conn) fn, {
    MssqlIsolationLevel? isolation,
  }) async {
    await beginTransaction(isolation: isolation);
    try {
      final result = await fn(this);
      await commitTransaction();
      return result;
    } catch (_) {
      try {
        await rollbackTransaction();
      } catch (_) {}
      rethrow;
    }
  }

  // Internal methods

  Future<MssqlConnection> _open() async {
    try {
      return await _openWithFailover();
    } on SocketException catch (e) {
      unawaited(_forceClose());
      throw MssqlException('TCP connect failed: $e');
    } on MssqlException {
      await _forceClose();
      rethrow;
    } catch (error) {
      unawaited(_forceClose());
      throw MssqlException('Login handshake failed: $error');
    }
  }

  /// Primary connect (with Always On routing); on failure try [failoverPartner].
  Future<MssqlConnection> _openWithFailover() async {
    try {
      return await _openWithRouting();
    } catch (e) {
      final partner = _failoverPartner;
      if (partner == null || partner.isEmpty) rethrow;
      await _forceClose();
      final ep = ServerEndpoint.parse(
        partner,
        port: _failoverPort ?? defaultPort,
      );
      _host = ep.host;
      _resolvedAddress = null;
      _port = ep.port;
      _instanceName = ep.instanceName;
      _resolveNamedInstancePort = ep.shouldResolvePort;
      return await _openWithRouting();
    }
  }

  /// Completes handshake; if LOGIN ENVCHANGE routing is present, reconnect once.
  Future<MssqlConnection> _openWithRouting() async {
    var redirected = false;
    while (true) {
      final loginResult = await _openHandshakeTimed();
      final routing = loginResult.routing;
      if (routing == null) {
        await _runSessionInitSql();
        return this;
      }
      if (!_encrypt || _trustServerCertificate) {
        await _forceClose();
        throw const MssqlException(
          'Server routing requires TLS with certificate verification',
        );
      }
      if (routing.server.trim().isEmpty ||
          routing.server.contains('\x00') ||
          routing.port < 1 || routing.port > 65535) {
        await _forceClose();
        throw const MssqlException('Invalid server routing destination');
      }
      if (redirected) {
        await _forceClose();
        throw MssqlException(
          'Server requested a second Always On routing redirect '
          '(${routing.server}:${routing.port}); only one is allowed',
        );
      }
      redirected = true;
      await _forceClose();
      final parts = routing.server.split(r'\');
      _host = parts[0];
      _resolvedAddress = null;
      _instanceName = parts.length > 1 ? parts[1] : null;
      _port = routing.port;
      _resolveNamedInstancePort = false; // port is explicit from ENVCHANGE
    }
  }

  Future<LoginResult> _openHandshakeTimed() async {
    try {
      return await _openHandshake().timeout(
        _timeout,
        onTimeout: () {
          unawaited(_forceClose());
          throw MssqlException(
            'Login timed out after ${_timeout.inMilliseconds}ms '
            '(host=$_host port=$_port)',
          );
        },
      );
    } on MssqlProtocolLimitException {
      unawaited(_forceClose());
      rethrow;
    } on SocketException catch (e) {
      unawaited(_forceClose());
      throw MssqlException('TCP connect failed: $e');
    }
  }

  Future<LoginResult> _openHandshake() async {
    // 0. Named instance → SQL Browser (UDP 1434) when no explicit port
    if (_resolveNamedInstancePort && _instanceName != null) {
      final resolved = await SqlBrowser.resolve(_host, _instanceName!);
      _resolvedAddress = resolved.address;
      _port = resolved.port;
    }

    // 1. TCP
    _socket = await _dialTcp(_resolvedAddress ?? _host, _port);
    _watchSocket(_socket);
    _buf = TdsBuffer(
      _socket,
      packetSize: _packetSize,
      limits: _protocolLimits,
    );

    // 2. PRELOGIN
    // encryptNotSupported (0x02) = client will not do TLS (cleartext / LAN).
    // encryptOn (0x01) = request TLS for the whole session.
    // Do not advertise encryptOff and then upgrade. If the server requires
    // encryption, fail with a clear error instead.
    final requireTls = _encrypt || _azureAdAuth != null;

    await Prelogin.send(
      _buf,
      requestEncrypt: requireTls ? encryptOn : encryptNotSupported,
      fedAuthRequired: _azureAdAuth != null,
      instanceName: _instanceName,
    );
    final prelogin = await Prelogin.read(_buf);

    // 3. TLS upgrade only when the client requested encryption.
    if (prelogin.requiresTls) {
      if (!requireTls) {
        throw MssqlException(
          'Server requires encryption, but encrypt: false was set. '
          'Pass encrypt: true (and trustServerCertificate: true for '
          'self-signed certificates).',
        );
      }
      await _upgradeTls();
    }
    if (requireTls && !_buf.isTls) {
      throw MssqlException(
        'Server does not support encryption. This login requires TLS.',
      );
    }

    // 4. LOGIN7
    await _sendLogin7();

    // 5. Login response (may include SSPI challenge for NTLM)
    final loginResult = await _tokenStream().processLoginResponse(
      onSspi: _ntlmAuth == null
          ? null
          : (challengeBytes) async {
              final challenge = NtlmChallenge.parse(challengeBytes);
              return _ntlmAuth.authenticateMessage(challenge);
            },
    );
    _currentDatabase = loginResult.database;
    _initialDatabase =
        loginResult.database.isNotEmpty ? loginResult.database : _database;
    _buf.packetSize = loginResult.packetSize;
    // Encrypted TDS: keep packets within one TLS plaintext fragment (≤16 383).
    if ((_encrypt || _azureAdAuth != null) && _buf.packetSize > 16383) {
      _buf.packetSize = 16383;
    }
    // Routing: stay unconnected until caller reconnects to the alternate.
    if (loginResult.routing == null) {
      _connected = true;
    }
    return loginResult;
  }

  /// Opens a TCP connection. With [multiSubnetFailover], the driver tries
  /// all DNS addresses in parallel.
  Future<Socket> _dialTcp(Object host, int port) async {
    if (!_multiSubnetFailover || host is InternetAddress) {
      final sock = await Socket.connect(host, port, timeout: _timeout);
      applyMssqlTcpOptions(sock, keepAlive: _keepAlive);
      return sock;
    }
    final addrs = await InternetAddress.lookup(host as String);
    if (addrs.isEmpty) {
      throw SocketException('Failed host lookup: "$host"');
    }
    final unique = <InternetAddress>[];
    final seen = <String>{};
    for (final a in addrs) {
      if (seen.add(a.address)) unique.add(a);
    }
    if (unique.length == 1) {
      final sock = await Socket.connect(unique.first, port, timeout: _timeout);
      applyMssqlTcpOptions(sock, keepAlive: _keepAlive);
      return sock;
    }

    final completer = Completer<Socket>();
    var failures = 0;
    Object? lastError;
    for (final addr in unique) {
      unawaited(
        Socket.connect(addr, port, timeout: _timeout).then((sock) {
          if (completer.isCompleted) {
            sock.destroy();
          } else {
            applyMssqlTcpOptions(sock, keepAlive: _keepAlive);
            completer.complete(sock);
          }
        }, onError: (Object e) {
          lastError = e;
          failures++;
          if (failures >= unique.length && !completer.isCompleted) {
            completer.completeError(lastError!);
          }
        }),
      );
    }
    return completer.future;
  }

  /// Runs [sessionInitSql] after login / reset (go-mssqldb SessionInitSQL).
  Future<void> _runSessionInitSql() async {
    final sql = _sessionInitSql;
    if (sql == null || sql.trim().isEmpty) return;
    await execute(sql);
  }

  static void _validateHaOptions({
    required String database,
    required bool readOnlyIntent,
    String? failoverPartner,
  }) {
    if (readOnlyIntent && database.isEmpty) {
      throw ArgumentError(
        'database must be specified when ApplicationIntent / readOnlyIntent '
        'is ReadOnly (Always On read-only routing)',
      );
    }
    if (failoverPartner != null && failoverPartner.isEmpty) {
      throw ArgumentError('failoverPartner must not be empty when set');
    }
  }

  TokenStream _tokenStream() => TokenStream(
        _buf,
        onDatabaseChanged: (db) {
          _currentDatabase = db;
        },
        onInfoMessage: onInfoMessage,
      );

  static bool _dbEquals(String a, String b) =>
      a.toLowerCase() == b.toLowerCase();

  /// Bracket-quotes a SQL identifier (`]` → `]]`).
  static String _bracketIdent(String name) => '[${name.replaceAll(']', ']]')}]';

  /// Marks the connection dead when the peer closes or errors.
  void _watchSocket(Socket sock) {
    sock.done.then((_) {
      _connected = false;
    }, onError: (_) {
      _connected = false;
    });
  }

  /// Performs the TDS-wrapped TLS handshake (ms-tds §2.1.1 PRELOGIN encryption).
  ///
  /// PRELOGIN packets carry the handshake records. The native transport then
  /// takes over the encrypted TCP stream.
  Future<void> _upgradeTls() async {
    final rawSocket = _socket;
    final nativeTransport = await NativeTlsBridge.upgrade(
      rawSocket: rawSocket,
      rawReader: _buf.rawReader,
      host: _hostNameInCertificate ?? _host,
      trustServerCertificate: _trustServerCertificate,
      trustedCertificateFile: _trustedCertificateFile,
      trustedCertificateDirectory: _trustedCertificateDirectory,
    );
    final ntlm = _ntlmAuth;
    if (ntlm != null) {
      final certificate = nativeTransport.peerCertificateDer();
      if (certificate.isNotEmpty) {
        ntlm.channelBindings =
            NtlmAuth.channelBindingTokenFromCertificate(certificate);
      }
    }
    nativeTransport.start();
    _buf.replaceTransport(NativeTlsTdsTransport(nativeTransport));
  }

  Future<void> _sendLogin7() async {
    // go-mssqldb: ServerName includes instance when set (host\INSTANCE).
    final serverName = _instanceName != null && _instanceName!.isNotEmpty
        ? '$_host\\$_instanceName'
        : _host;

    final ntlm = _ntlmAuth;
    // Negotiate the larger packet size in LOGIN7 so both peers agree on
    // boundaries and each TDS packet fits in one TLS plaintext fragment.
    final loginPacketSize =
        _encrypt || _azureAdAuth != null ? 16383 : _packetSize;
    if (ntlm != null) {
      await Login7.send(
        _buf,
        LoginConfig(
          host: _host,
          username: '',
          password: '',
          appName: _appName,
          serverName: serverName,
          database: _database,
          packetSize: loginPacketSize,
          sspi: ntlm.negotiateMessage(),
          readOnlyIntent: _readOnlyIntent,
        ),
      );
      return;
    }

    final auth = _sqlAuth;
    await Login7.send(
      _buf,
      LoginConfig(
        host: _host,
        username: auth?.username ?? '',
        password: auth?.password ?? '',
        appName: _appName,
        serverName: serverName,
        database: _database,
        packetSize: loginPacketSize,
        fedAuthToken: _azureAdAuth?.bearerToken,
        readOnlyIntent: _readOnlyIntent,
      ),
    );
  }

  Future<void> _send(String sql, Map<String, Object?> parameters) async {
    // Parameterless queries use a direct batch so temp tables and SET statements
    // are session-scoped (sp_executesql scopes them to the procedure call).
    if (parameters.isEmpty) {
      await RpcRequest.sendBatch(_buf, sql);
    } else {
      await RpcRequest.sendExecuteSql(_buf, sql, parameters);
    }
  }

  QueryDeadline _queryDeadline(Duration? timeout) =>
      QueryDeadline(timeout ?? _queryTimeout, _abortQuery);

  void _abortQuery() {
    _connected = false;
    _socket.destroy();
  }

  void _finishRequest() {
    // A late cancellation may arrive after the response parser's final DONE
    // check. Once the reader exits, an outstanding exchange prevents reuse.
    if (_connected && _buf.attentionOutstanding) _abortQuery();
    _busy = false;
  }

  Future<T> _awaitQuery<T>(Future<T> response, QueryDeadline budget) async {
    try {
      final remaining = budget.remaining;
      if (remaining == null) return await response;
      return await response.timeout(remaining);
    } on MssqlProtocolLimitException {
      _abortQuery();
      rethrow;
    } on TimeoutException {
      // The token parser clears attentionSent only after consuming DONE_ATTN.
      final ack = response.then<void>((_) {
        if (_buf.attentionSent) {
          throw StateError('Response finished without an Attention acknowledgement');
        }
      }, onError: (Object error) {
        if (error is MssqlProtocolLimitException || _buf.attentionSent) throw error;
      });
      try {
        await budget.cancel(_buf.sendAttention, ack, _attentionAckTimeout);
      } on MssqlProtocolLimitException {
        rethrow;
      } catch (_) {
        // The failed cancellation has already destroyed the connection.
      }
      throw budget.timeoutError;
    }
  }

  void _closeIfTransportDead(Object error) {
    if (error is StateError ||
        error is SocketException ||
        _sessionIsDead(error)) {
      _connected = false;
      unawaited(_forceClose());
    }
  }

  /// Severity 20+ ends the SQL Server session. Error 596 is the kill state.
  bool _sessionIsDead(Object error) {
    if (error is! MssqlException) return false;
    final severity = error.severity;
    if (severity != null && severity >= 20) return true;
    return error.errorCode == 596;
  }

  Future<void> _forceClose() async {
    _connected = false;
    try {
      await _socket.close();
    } catch (_) {}
    try {
      _socket.destroy();
    } catch (_) {}
  }

  void _assertOpen() {
    if (!_connected) throw StateError('Connection is not open');
  }

  void _assertNotBusy() {
    if (_busy) {
      throw StateError('A query is already in progress on this connection');
    }
  }
}

enum _RequestWrite { idle, sending, cancelled }

final class _BulkCancellation {
  final Completer<bool> transferStarted = Completer<bool>();
  final Completer<void> done = Completer<void>();

  bool requested = false;
  bool requestInFlight = false;
  bool attentionDispatched = false;
  bool completed = false;
}
