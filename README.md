# mssql_driver_with_native_tls

[![pub.dev](https://img.shields.io/pub/v/mssql_driver_with_native_tls.svg)](https://pub.dev/packages/mssql_driver_with_native_tls)
[![Tests](https://github.com/Alexqwesa/mssql-dart/actions/workflows/publish.yml/badge.svg?branch=mssql_driver_with_native_tls)](https://github.com/Alexqwesa/mssql-dart/actions/workflows/publish.yml?query=branch%3Amssql_driver_with_native_tls)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Coverage](https://codecov.io/gh/Alexqwesa/mssql-dart/branch/mssql_driver_with_native_tls/graph/badge.svg)](https://codecov.io/gh/Alexqwesa/mssql-dart/tree/mssql_driver_with_native_tls)

This driver implements TDS 7.4 for Microsoft SQL Server in Dart, including
authentication, queries, pooling, transactions, SQL type conversions, and
Bulk Load. Only TLS uses native code.

On Windows, Linux, Android, macOS, and iOS, the OpenSSL helper lets a standard
Dart SDK send encrypted requests across multiple packets, run Bulk Load, and
cancel requests with TDS Attention.

```
dart pub add mssql_driver_with_native_tls
```

For TLS (`encrypt: true`, the default), `hook/build.dart` downloads the
prebuilt helper from the GitHub release pinned by the package. On
[supported platforms](#native-tls-helper), you don't need to copy files or
install CMake or OpenSSL. Cleartext connections (`encrypt: false`) use only
Dart and TCP.

If you supply your own helper, set `MSSQL_TLS_LIBRARY` to its absolute path
and `MSSQL_TLS_LIBRARY_SHA256` to the expected SHA-256 from a trusted build.
The runtime verifies the file before opening it. See
[DEV_README.md](https://github.com/Alexqwesa/mssql-dart/blob/mssql_driver_with_native_tls/DEV_README.md) for offline builds, local helpers, tests, and
releases.

## Choosing a SQL Server package

These API and platform details come from the packages' public documentation
as of 2026-11-09. We compared this branch at 0.5.11 with `mssql` 0.2.0,
`mssql_native` 0.2.0, `mssql_connection` 3.1.0, `mssql_io` 0.0.6, and
`mssql_connect` 0.0.3. The links point to those versions. We didn't benchmark
performance.

### Architecture and platforms

| Package | SQL Server protocol / transport | Native dependency | Platforms |
| --- | --- | --- | --- |
| **`mssql_driver_with_native_tls`** | TDS implemented in Dart; native TLS | Bundled OpenSSL TLS helper | Windows, Linux, Android, macOS, iOS |
| [`mssql`](https://pub.dev/packages/mssql/versions/0.2.0) | TDS implemented in Dart; Dart `SecureSocket` | None | Windows, Linux, Android, macOS, iOS |
| [`mssql_native`](https://pub.dev/packages/mssql_native/versions/0.2.0) | Dart FFI around FreeTDS | Bundled FreeTDS libraries | Windows, Linux, Android, macOS, iOS |
| [`mssql_connection`](https://pub.dev/packages/mssql_connection/versions/3.1.0) | Dart FFI around FreeTDS | FreeTDS | Windows, Linux, Android, macOS, iOS |
| [`mssql_io`](https://pub.dev/packages/mssql_io/versions/0.0.6) | Flutter plugin around FreeTDS | FreeTDS; backend proxy for Web | Windows, Linux, Android, macOS, iOS, Web via proxy |
| [`mssql_connect`](https://pub.dev/packages/mssql_connect/versions/0.0.3) | Flutter plugin with platform implementations | Platform-specific | Android, Windows |

`mssql_driver_with_native_tls`, `mssql`, `mssql_native`, and `mssql_connection`
can be used from Dart as well as Flutter. `mssql_io` and `mssql_connect` require
Flutter.

### Selected documented APIs

"Not documented" means the package docs don't list a public API for that
operation. FreeTDS or SQL Server may still support it internally.

| Package | Connection pooling | Streaming rows | Explicit query cancellation | Bulk insert API |
| --- | --- | --- | --- | --- |
| **`mssql_driver_with_native_tls`** | Yes | Yes | Yes, TDS Attention | Yes, TDS Bulk Load |
| `mssql` | Yes | Yes | Not documented | Not supported |
| `mssql_native` | Yes | Yes | Yes | Yes, bulk copy |
| `mssql_connection` | Not documented | Not documented | Not documented | Yes, FreeTDS BCP |
| `mssql_io` | Not documented | Not documented | Not documented | Yes, `bulkInsert()` |
| `mssql_connect` | Not documented | Not documented | Not documented | Not documented |

Bulk insert APIs can differ in wire protocol and performance.
`mssql_connection` documents a login timeout and reconnect behavior. A login
timeout doesn't limit how long a running query can take. `mssql_connect` also
has methods for SQL Server Change Tracking.

### Native TLS versus pure-Dart TLS

`mssql_driver_with_native_tls` supports Bulk Load, cancellation, and encrypted
multi-packet requests on a standard Dart SDK if you can bundle the native TLS
helper. It uses TDS 7.4 and doesn't support TDS 8.0 strict encryption.

The published `mssql` package needs no native library and supports TDS 8.0 strict
encryption. For legacy TDS 7.x encryption, it documents a workaround using
512-byte packets and message padding, with a 1 ms pause between packets for very
large statements. Its strict mode starts TLS before TDS and avoids that legacy
workaround. The compared version does not support the TDS Bulk Load protocol.
See its [TLS behavior and limitations](https://pub.dev/packages/mssql/versions/0.2.0).

If you prefer FreeTDS, `mssql_native` supports pooling, streaming, cancellation,
stored procedures, and bulk copy. Check the API and deployment requirements
for each platform you target.

See [DEV_README.md](DEV_README.md#experimental-pure-dart-tls-fork) for the
experimental fork that runs on a patched Dart SDK.

## Quick start

```dart
import 'package:mssql_driver_with_native_tls/mssql_driver_with_native_tls.dart';

final conn = await MssqlConnection.connect(
  host: 'localhost',
  port: 1433,
  user: 'sa',
  password: 'P@ssw0rd',
  database: 'MyDb',
);

final result = await conn.query('SELECT id, name FROM users WHERE id = @id', {'id': 1});
print(result[0]['name']); // Alice

await conn.close();
```

## LAN and on-premises connections

Use a server name covered by the certificate and a trusted CA. For a private
CA, supply `trustedCertificateFile` or `trustedCertificateDirectory`. Keep
certificate verification enabled for production and for server redirects.
The driver rejects `Encrypt=Strict` because it requires TDS 8.0. Specify
`Encrypt=true` for verified TLS over TDS 7.4. Supply each TLS option once.

### Connection strings

```dart
final conn = await MssqlConnection.connectFromString(
  'Server=10.0.0.5,1433;Database=app;User Id=sa;Password=…;'
  'Encrypt=true;TrustServerCertificate=false;App Name=my-pos;',
);
// Named instance (SQL Browser UDP 1434 when port omitted):
// Server=sql01\SQLEXPRESS;User Id=sa;Password=…;Encrypt=false;
// URL form: sqlserver://sa:…@10.0.0.5:1433?database=app&encrypt=true
```

Use `User Id=DOMAIN\user` for NTLM. To create a pool configuration from the
same string, call `MssqlPoolConfig.fromConnectionString(…, max: 10)`.

### Timeouts and application name

```dart
final conn = await MssqlConnection.connect(
  host: '10.0.0.5',
  user: 'sa',
  password: '…',
  database: 'app',
  encrypt: true,
  appName: 'my-pos',          // sys.dm_exec_sessions.program_name
  timeout: Duration(seconds: 10),       // full login handshake
  queryTimeout: Duration(seconds: 30),  // Attention + drain on expiry
);
await conn.query('SELECT 1', const {}, Duration(seconds: 2)); // per-call
```

### Protocol limits

Buffered responses have a 128 MiB budget for payload and row references,
a limit of one million rows and a cap of 256 errors. The byte budget is
an estimate. Process memory can exceed it. Use `queryStream` for larger
results. Streaming retains the per-value limits. Adjust individual limits
to fit the application. Both `MssqlProtocolLimits.sqlServerMaximums` and
`MssqlProtocolLimits.unlimited` disable the aggregate limits.

```dart
final conn = await MssqlConnection.connect(
  host: '10.0.0.5',
  user: 'sa',
  password: '…',
  encrypt: true,
  // Limits below are equivalent to the default: const MssqlProtocolLimits().
  protocolLimits: const MssqlProtocolLimits(
    maximumTokenBytes: 16 * 1024 * 1024,
    maximumValueBytes: 64 * 1024 * 1024,
    maximumPlpChunkBytes: 4 * 1024 * 1024,
    maximumColumns: 4096,
    maximumResultSets: 256,
    maximumBufferedBytes: 128 * 1024 * 1024,
    maximumBufferedRows: 1000000,
    maximumErrors: 256,
  ),
);
```

### Pool health and session reset

```dart
final pool = MssqlPool(MssqlPoolConfig(
  host: '10.0.0.5',
  user: 'sa',
  password: '…',
  database: 'app',
  encrypt: true,
  validateOnAcquire: true, // default — SELECT 1; discard dead sockets
  resetOnRelease: true,    // default — TDS RESETCONNECTION (clears #temp / USE)
));
final conn = await pool.acquire();
try {
  await conn.execute('…');
} finally {
  await pool.release(conn); // async — always await
}
```

`resetOnRelease` clears temporary tables and restores the login database.
Disable it only if you want borrowers to share `#temp` tables.

### Named instances

```dart
await MssqlConnection.connect(
  host: r'sql01\SQLEXPRESS', // or host: 'sql01', instanceName: 'SQLEXPRESS'
  user: 'sa',
  password: '…',
  encrypt: true,
);
// Explicit port skips Browser: r'sql01\SQLEXPRESS,15001'
```

### Bulk insert and table-valued parameters

```dart
await conn.bulkInsert('dbo.Items', ['Id', 'Name'], [
  [1, 'a'],
  [2, 'b'],
]);

// Destination nullability is detected automatically. To skip that metadata
// query, describe every column explicitly:
await conn.bulkInsert(
  'dbo.Items',
  ['Id', 'Name'],
  const [
    [3, 'c'],
  ],
  columnTypes: const [
    BulkColumn('Id', BulkColumnType.bigInt, nullable: false),
    BulkColumn('Name', BulkColumnType.nVarChar, nullable: true),
  ],
);

// Use an operation handle when Bulk Load must be cancellable. cancel()
// completes after SQL Server acknowledges Attention and the connection is
// reusable; result throws MssqlOperationCancelledException if cancellation wins.
final bulk = conn.startBulkInsert(
  'dbo.Items',
  ['Id', 'Name'],
  List.generate(100000, (i) => [i, 'item-$i']),
);
final result = bulk.result;
if (await bulk.transferStarted) {
  await bulk.cancel();
}
try {
  await result;
} on MssqlOperationCancelledException {
  // The Bulk Load statement was cancelled and its response was drained.
}

// Requires: CREATE TYPE dbo.IdList AS TABLE (Id BIGINT);
await conn.query('SELECT Id FROM @ids', {
  'ids': MssqlTvp(
    typeName: 'dbo.IdList',
    columns: [BulkColumn('Id', BulkColumnType.bigInt)],
    rows: [[1], [2], [3]],
  ),
});
```

### NTLM for domain accounts

```dart
await MssqlConnection.connectNtlm(
  host: 'sql01',
  domain: 'CONTOSO',
  user: 'bob',
  password: '…',
  encrypt: true,
  trustServerCertificate: false,
);
```

### Stored procedures (OUTPUT / RETURN)

```dart
final r = await conn.call('dbo.MyProc', {
  'inVal': 5,
  'outVal': MssqlOutput(0), // or MssqlOutput(null, 'nvarchar(100)')
});
print(r.returnStatus);   // RETURN integer, if any
print(r.output['outVal']);
print(r.resultSets);     // SELECT sets inside the proc
```

### Diagnostics and retries for transient errors

```dart
conn.onInfoMessage = (info) {
  print('INFO ${info.number}: ${info.message}'); // PRINT / RAISERROR < 11
};

// Pool: connectRetries default 2; optional INFO fan-out
final pool = MssqlPool(MssqlPoolConfig(
  host: '10.0.0.5',
  user: 'sa',
  password: '…',
  encrypt: true,
  connectRetries: 2,
  onInfoMessage: (info) => print(info.message),
));

// App-level retry for deadlocks / brief disconnects
await MssqlTransient.retry(
  () => conn.query('UPDATE …'),
  retries: 2,
);
```

### Isolation and savepoints

```dart
await conn.transaction((c) async {
  await c.execute('INSERT …');
  await c.savepoint('sp1');
  await c.execute('UPDATE …');
  await c.rollbackTo('sp1'); // outer txn still open
}, isolation: MssqlIsolationLevel.repeatableRead);
```

### Parameters and SQL Server-specific types

The driver infers SQL Server parameter types from ordinary Dart values.

```dart
await conn.query('SELECT @id, @price, @enabled, @name, @created, @data, @none', {
  'id': 42,                         // bigint
  'price': 19.99,                   // float
  'enabled': true,                  // bit
  'name': 'Ada',                    // nvarchar
  'created': DateTime.now().toUtc(), // datetime2
  'data': [0xDE, 0xAD],             // varbinary(max)
  'none': null,
});
```

Use an `Mssql*` helper for SQL Server types that have no direct Dart
equivalent or when you need a specific width, encoding, precision, or legacy
type.

```dart
await conn.query('SELECT @g, @m, @d, @dec, @v, @day, @tod, @dt, @sd, @x, @b, @n, @c, @bin, @rv', {
  'g': MssqlGuid('6F9619FF-8B86-D011-B42D-00C04FC964FF'),
  'm': MssqlMoney(1234.56),
  'd': MssqlDateTimeOffset(
    DateTime.utc(2024, 1, 1, 4, 30),
    offset: Duration(hours: 5, minutes: 30),
  ),
  'dec': MssqlDecimal(19.99, precision: 10, scale: 2),
  'v': MssqlVarchar('bob'),
  'day': MssqlDate(2024, 7, 24),
  'tod': MssqlTime(hour: 14, minute: 30, second: 0),
  'dt': MssqlDateTime(DateTime.utc(2024, 3, 15, 10, 30)),
  'sd': MssqlSmallDateTime(DateTime.utc(2024, 3, 15, 10, 30)),
  'x': MssqlXml('<root/>'),
  'b': MssqlVarbinary([0xDE, 0xAD], length: 16),
  'n': MssqlNVarchar('lan', length: 32),
  'c': MssqlNChar('ab', length: 4),
  'bin': MssqlBinary([1, 2], length: 4),
  'rv': MssqlRowVersion.parse('0x00000000000000FF'),
});
```

### Always On and failover

When opening a connection, the driver can request Always On read-only routing,
try multiple listener addresses in parallel, or fall back to a database
mirroring partner. If a role change breaks the connection during a command,
your application must handle the retry.

```dart
// Read-only routing via AG listener (database required)
final ro = await MssqlConnection.connect(
  host: 'ag-listener',
  database: 'app',
  user: 'sa',
  password: '…',
  readOnlyIntent: true,       // ApplicationIntent=ReadOnly
  multiSubnetFailover: true,  // parallel-dial multi-subnet listener
);

// Mirroring partner if primary is down at connect time
final conn = await MssqlConnection.connectFromString(
  'Server=sql1;Failover Partner=sql2;Database=app;'
  'User Id=sa;Password=…;Encrypt=true;TrustServerCertificate=true;',
);
```

### TCP keepalive and session initialization

```dart
final conn = await MssqlConnection.connect(
  host: '10.0.0.5',
  user: 'sa',
  password: '…',
  encrypt: true,
  keepAlive: Duration(seconds: 30), // TCP keepalive (0 = off)
  sessionInitSql: 'SET XACT_ABORT ON; SET LOCK_TIMEOUT 5000;',
);

// Same knobs on the pool; SessionInitSQL re-runs after resetOnRelease
final pool = MssqlPool(MssqlPoolConfig(
  host: '10.0.0.5',
  user: 'sa',
  password: '…',
  encrypt: true,
  keepAlive: Duration(seconds: 30),
  sessionInitSql: 'SET XACT_ABORT ON;',
));
```

## API reference

### MssqlConnection

#### Connecting

```dart
// SQL Server authentication (username + password)
final conn = await MssqlConnection.connect(
  host: 'localhost',      // required
  port: 1433,             // optional, default 1433
  user: 'sa',             // required
  password: 'P@ssw0rd',  // required
  database: 'MyDb',       // optional, default ''
  encrypt: true,          // optional, default true; set false for local dev containers
  trustServerCertificate: false, // verify the server certificate
  timeout: Duration(seconds: 15), // optional, full login handshake (default 15s)
  queryTimeout: Duration(seconds: 30), // optional, default query deadline
  appName: 'mssql-dart',  // optional, program_name in DMVs
);

// Azure AD authentication
final conn = await MssqlConnection.connectAzureAd(
  host: 'server.database.windows.net',
  azureAdAuth: AzureAdAuth.fromToken(token),   // pre-acquired bearer token
  database: 'MyDb',
  trustServerCertificate: false,
);
```

#### Querying

```dart
// Returns all rows buffered in a MssqlResult
final result = await conn.query('SELECT id, name FROM users');

// With named parameters (@name syntax)
final result = await conn.query(
  'SELECT * FROM orders WHERE customer = @cust AND active = @flag',
  {'cust': 'Acme', 'flag': true},
);

// Access by column name or zero-based index
final name   = result[0]['name'];       // by name
final first  = result[0].valueAt(0);    // by index
final cols   = result[0].columnNames;   // ['id', 'name']
final values = result[0].values;        // [1, 'Alice']

// Rows and counts
result.rows;         // List<MssqlRow>
result.rowsAffected; // int
result.length;       // row count
result.isEmpty;      // bool
```

#### Executing (DML / DDL)

```dart
// Returns rows affected
final n = await conn.execute(
  'INSERT INTO logs (msg) VALUES (@msg)',
  {'msg': 'hello'},
);
print(n); // 1
```

#### Multiple result sets

```dart
final multi = await conn.queryMultiple('SELECT 1 AS a; SELECT 2 AS b');
final first  = multi.first;   // MssqlResult for first SELECT
final second = multi.second;  // MssqlResult for second SELECT
final all    = multi.all;     // List<MssqlResult>
```

#### Streaming large result sets

```dart
await for (final row in conn.queryStream('SELECT * FROM bigTable')) {
  process(row);
}

// With parameters
await for (final row in conn.queryStream(
  'SELECT * FROM events WHERE date > @since',
  {'since': DateTime.now().subtract(Duration(days: 7))},
)) {
  print(row['event_type']);
}
```

#### Transactions

```dart
// Callback form — commits on success, rolls back on any exception
await conn.transaction((c) async {
  await c.execute('INSERT INTO accounts (id, balance) VALUES (1, 100)');
  await c.execute('INSERT INTO accounts (id, balance) VALUES (2, 200)');
}, isolation: MssqlIsolationLevel.serializable);

// Manual form + savepoints (SQL Server SAVE / ROLLBACK TRANSACTION)
await conn.beginTransaction(isolation: MssqlIsolationLevel.readCommitted);
try {
  await conn.execute('UPDATE accounts SET balance = balance - 50 WHERE id = 1');
  await conn.savepoint('after_debit');
  await conn.execute('UPDATE accounts SET balance = balance + 50 WHERE id = 2');
  // undo only the credit:
  await conn.rollbackTo('after_debit');
  await conn.commitTransaction();
} catch (_) {
  await conn.rollbackTransaction();
  rethrow;
}
```

#### Connection state

```dart
conn.isOpen;           // bool — false after close() or a fatal error
conn.database;         // String — current database (tracks USE / ENVCHANGE)
conn.initialDatabase;  // String — database from login
conn.appName;          // String — login program_name

await conn.resetSession();   // TDS RESETCONNECTION + SELECT 1
await conn.resetDatabase();  // USE back to initialDatabase
await conn.cancel();         // Attention cancel in-flight query
await conn.close();
```

### MssqlPool

MssqlPool follows the node-mssql / tarn model. You can set the minimum and
maximum pool sizes, when to close idle connections, and how long callers wait
for a connection.

#### Creating a pool

```dart
final pool = MssqlPool(MssqlPoolConfig(
  host: 'localhost',
  port: 1433,
  user: 'sa',
  password: 'P@ssw0rd',
  database: 'MyDb',
  encrypt: true,
  trustServerCertificate: false,

  min: 2,                              // minimum idle connections (default 0)
  max: 10,                             // maximum total connections (default 10)
  idleTimeout: Duration(seconds: 30),  // close idle connections after (default 30s)
  acquireTimeout: Duration(seconds: 15), // throw if no connection within (default 15s)
  connectionTimeout: Duration(seconds: 15), // full login handshake (default 15s)
  validateOnAcquire: true,               // probe idle sockets (default true)
  resetOnRelease: true,                  // TDS RESETCONNECTION (default true)
));

// Pre-warm min connections (optional)
await pool.open();
```

#### Pool statistics and events

```dart
print(pool.stats);
// MssqlPoolStats(total=2 idle=1 inUse=1 pending=0 max=10 created=… …)

print('${pool.size} ${pool.available} ${pool.borrowed} ${pool.pending}');

pool.onEvent = (e) {
  // created / destroyed / acquired / released / acquireTimeout /
  // validationFailed / resetFailed
  log.info('${e.kind} ${e.stats}');
};
```

#### Pool query methods

```dart
// Same signatures as MssqlConnection
final result = await pool.query('SELECT * FROM users WHERE id = @id', {'id': 1});
final n      = await pool.execute('DELETE FROM tmp WHERE expired = 1');
final multi  = await pool.queryMultiple('SELECT 1; SELECT 2');

await for (final row in pool.queryStream('SELECT * FROM bigTable')) {
  process(row);
}
```

#### Pool transactions

```dart
await pool.transaction((conn) async {
  await conn.execute('INSERT INTO orders ...');
  await conn.execute('UPDATE inventory ...');
  // commits on return, rolls back on throw
});
```

#### Acquiring and releasing connections manually

```dart
final conn = await pool.acquire();
try {
  await conn.execute('...');
} finally {
  await pool.release(conn);
}
```

#### Closing the pool

```dart
await pool.close(); // closes idle connections, rejects any pending acquires
```

### MssqlException

Catch `MssqlException` to inspect driver and SQL Server errors.

```dart
try {
  await conn.query('SELECT * FROM nonexistent');
} on MssqlException catch (e) {
  print(e.message);           // SQL Server error message
  print(e.errorCode);         // SQL Server error number (e.g. 208 = invalid object name)
  print(e.severity);          // TDS severity level (nullable int)
  print(e.precedingErrors);   // List<MssqlException> — earlier errors from the same batch
}
```

### Parameters

Use `@name` placeholders for named parameters. The Dart value determines the SQL Server type.

| Dart type    | SQL Server type             |
|--------------|-----------------------------|
| `int`        | BIGINT                      |
| `double`     | FLOAT                       |
| `bool`       | BIT                         |
| `String`     | NVARCHAR(MAX) or NVARCHAR   |
| `List<int>`  | VARBINARY(MAX)              |
| `DateTime`   | DATETIME2(7)                |
| `MssqlGuid`  | uniqueidentifier            |
| `MssqlMoney` / `MssqlSmallMoney` | money / smallmoney |
| `MssqlDateTimeOffset` | datetimeoffset       |
| `MssqlDecimal` | decimal(p,s) / numeric(p,s) |
| `MssqlVarchar` | varchar (Latin-1; bare `String` → nvarchar) |
| `MssqlDate`    | date |
| `MssqlTime`    | time(s) |
| `MssqlDateTime` / `MssqlSmallDateTime` | datetime / smalldatetime |
| `MssqlXml`     | xml (bare `String` → nvarchar) |
| `MssqlVarbinary` | varbinary(n) / varbinary(max) (bare `List<int>` → max) |
| `MssqlNVarchar` / `MssqlNChar` | nvarchar(n\|max) / nchar(n) |
| `MssqlBinary` / `MssqlRowVersion` | binary(n) / rowversion compare (`binary(8)`) |
| `MssqlTvp`   | user-defined table type (`… READONLY`) |
| `MssqlOutput`| OUTPUT / INPUT-OUTPUT (with [call]) |
| `null`       | NULL (any type)             |

### Supported SQL Server types (read)

| Category     | Types                                                                        |
|--------------|------------------------------------------------------------------------------|
| Integer      | TINYINT, SMALLINT, INT, BIGINT, BIT                                          |
| Float        | REAL (→ `double`), FLOAT (→ `double`)                                        |
| Decimal      | DECIMAL, NUMERIC (→ `MssqlDecimal`)                                          |
| Money        | MONEY (→ `MssqlMoney`), SMALLMONEY (→ `MssqlSmallMoney`)                     |
| String       | VARCHAR, NVARCHAR, CHAR, NCHAR, TEXT, NTEXT, VARCHAR(MAX), NVARCHAR(MAX)     |
| Binary       | VARBINARY, BINARY, IMAGE, VARBINARY(MAX) (→ `List<int>`)                    |
| Date/Time    | DATE, DATETIME, DATETIME2, SMALLDATETIME, TIME, DATETIMEOFFSET (→ `DateTime`) |
| GUID         | UNIQUEIDENTIFIER (→ `String` in `xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx` form) |
| XML          | XML (→ `String`)                                                             |
| Misc         | SQL_VARIANT (→ decoded inner value), UDT (→ raw `List<int>`)                |
| Null         | NULL for any type (→ `null`)                                                 |

## TLS encryption

TDS 7.x carries the TLS handshake in PRELOGIN packets, then switches to raw TLS
for the rest of the session. The bundled OpenSSL transport serializes reads
and writes so multi-packet requests, Bulk Load, and Attention cancellation
can share the connection.

On macOS and iOS, Security.framework checks the certificate chain and hostname
against the system trust store by default. If you set `trustedCertificateFile`
or `trustedCertificateDirectory`, OpenSSL uses the PEM roots you supply.

```dart
// Production (Azure SQL, SQL Server with TLS)
final conn = await MssqlConnection.connect(
  host: 'server.database.windows.net',
  encrypt: true,                  // default true
  trustServerCertificate: false,  // validate cert (default false)
  // Optional: custom PEM trust roots
  // trustedCertificateFile: 'ca.pem',
  // trustedCertificateDirectory: 'certs',
  // After Always On redirect to an IP, keep validating against the AG name:
  // hostNameInCertificate: 'ag-listener.contoso.local',
  ...
);

// Local dev container (no TLS)
final conn = await MssqlConnection.connect(
  host: 'localhost',
  encrypt: false,
  ...
);

// Local dev container with self-signed cert
final conn = await MssqlConnection.connect(
  host: 'localhost',
  encrypt: true,
  trustServerCertificate: true,
  ...
);
```

If the server requires encryption (`forceencryption=1`) and you pass
`encrypt: false`, the driver immediately throws `MssqlException`
(`Server requires encryption…`). Advertising no TLS support and then
upgrading caused SQL Server error 17828.

Both keyword connection strings and `sqlserver://` URLs accept `Encrypt`,
`TrustServerCertificate`, `TrustedCertificateFile` (`CAFile`),
`TrustedCertificateDirectory` (`CAPath`), and `HostNameInCertificate`.
You can also set these options on `MssqlPoolConfig` or use
`MssqlPoolConfig.fromConnectionString`.

## Migrating to 0.7.0

- Keep variable values in bound parameters. Use simple parameter names,
  supported SQL types for OUTPUT parameters and one- or two-part table type
  names for TVPs. Invalid metadata fails before the request is sent.
- Use error codes and typed properties for diagnostics. The default string
  representation omits server messages and returned values. Treat the raw
  fields as sensitive.
- Use the bundled native asset or configure both override variables above.
  Desktop builds no longer search the working directory for a library.

## Requirements

- Dart SDK >= 3.13
- macOS 12+ or iOS 15+ when targeting Apple platforms
- SQL Server 2008 R2 or later (TDS 7.4 / protocol 0x04000074)
- Azure SQL Database / Azure SQL Edge
- Access from the Dart process to port 1433 or your custom SQL Server port
- For `encrypt: true`, network access on the first build so `hook/build.dart`
  can download the helper, or a [local build](https://github.com/Alexqwesa/mssql-dart/blob/mssql_driver_with_native_tls/DEV_README.md)

## Native TLS helper

The helper is an OpenSSL shared library. Several Dart package versions can
use the same native release, so its tag may be older than the package version.
The build hook rejects downloads that don't match both the SHA-256 pins in
`lib/src/native_tls/native_tls_pins.dart` and the archive's `SHA256SUMS`.
The hook also checks the digest of cached helpers and any local helper
selected with `local_only`. Each release includes GitHub artifact
attestations and a CycloneDX inventory. Release helpers require TLS 1.2
or later.

| Platform | Library | Release asset |
| --- | --- | --- |
| Windows x64 | `mssql_tls.dll` | `mssql-tls-windows-x64.zip` |
| Linux x64 | `libmssql_tls.so` | `mssql-tls-linux-x64.zip` |
| Android | `libmssql_tls.so` | `mssql-tls-android.zip` (per ABI) |
| macOS arm64 / x64 | `libmssql_tls.dylib` | `mssql-tls-macos.zip` |
| iOS device arm64; Simulator arm64 / x64 | `libmssql_tls.dylib` | `mssql-tls-ios.zip` |

Flutter bundles and signs Apple code assets with the app. If your iOS app
connects to SQL Server on the local network, explain why in
`NSLocalNetworkUsageDescription` in `Info.plist`.

See [DEV_README.md](https://github.com/Alexqwesa/mssql-dart/blob/mssql_driver_with_native_tls/DEV_README.md) for local builds, CI artifacts, tests,
and releases.

## Limitations

- We test against SQL Server 2017, 2019, 2022, and 2025. Earlier versions
  from SQL Server 2012 onward should work with TDS 7.4 but remain untested.
- TLS requires the native OpenSSL helper on all supported platforms. Version
  0.5.0 has no pure-Dart fallback. Use 0.4.1 only if you can work within its
  limits on encrypted multi-packet requests and Bulk Load.
- For Azure AD login, supply a bearer token before connecting, for example
  through `azure_identity`. The connection doesn't request a token during login.
- The driver doesn't support prepared statement handles (`sp_prepare` /
  `sp_execute`). It uses `sp_executesql` for parameterized queries. SQL Server
  caches plans by query hash, so repeated queries usually perform similarly.
