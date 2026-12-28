import 'dart:async';
import 'package:test/test.dart';
import 'package:mssql_driver_with_native_tls/mssql_driver_with_native_tls.dart';

import 'live_test_config.dart';
import 'live_test_gate.dart';

// Exercises login and query tokens, type decoding, and pool behavior
// that lcov flagged as untested.

final _config = liveTestConfig;
String get _host => _config.host;
int get _port => _config.port;
String get _user => _config.user;
String get _password => _config.password;

Future<MssqlConnection> openConn() => MssqlConnection.connect(
      host: _config.host,
      port: _config.port,
      user: _config.user,
      password: _config.password,
      database: 'master',
      encrypt: false,
      trustServerCertificate: true,
    );

MssqlPool openPool({int max = 3, Duration? acquireTimeout}) => MssqlPool(
      MssqlPoolConfig(
        host: _config.host,
        port: _config.port,
        user: _config.user,
        password: _config.password,
        database: 'master',
        encrypt: false,
        trustServerCertificate: true,
        min: 0,
        max: max,
        acquireTimeout: acquireTimeout ?? const Duration(seconds: 5),
      ),
    );

void main() {
  if (!beginLiveSuite()) return;
  // Invalid credentials trigger tokenError during login.

  group('login error', () {
    test('wrong password throws MssqlException', () async {
      await expectLater(
        MssqlConnection.connect(
          host: _host,
          port: _port,
          user: _user,
          password: 'definitely_wrong_password!',
          database: 'master',
          encrypt: false,
          trustServerCertificate: true,
        ),
        throwsA(isA<MssqlException>()),
      );
    });

    test('wrong user throws MssqlException', () async {
      await expectLater(
        MssqlConnection.connect(
          host: _host,
          port: _port,
          user: 'no_such_user',
          password: _password,
          database: 'master',
          encrypt: false,
          trustServerCertificate: true,
        ),
        throwsA(isA<MssqlException>()),
      );
    });
  });

  // PRINT sends tokenInfo (0xAB) before the query result.

  group('tokenInfo in query response', () {
    late MssqlConnection conn;
    setUpAll(() async => conn = await openConn());
    tearDownAll(() async => conn.close());

    test('PRINT before SELECT does not crash (tokenInfo skipped)', () async {
      final r = await conn.query("PRINT 'hi'; SELECT 42 AS v");
      expect(r[0]['v'], equals(42));
    });

    test('connection usable after PRINT query', () async {
      await conn.query("PRINT 'test'");
      final r = await conn.query('SELECT 1 AS ok');
      expect(r[0]['ok'], equals(1));
    });
  });

  // INFO tokens in queryStream

  group('tokenInfo in queryStream', () {
    late MssqlConnection conn;
    setUpAll(() async => conn = await openConn());
    tearDownAll(() async => conn.close());

    test('PRINT before SELECT in queryStream does not crash', () async {
      final rows = <int>[];
      await for (final row
          in conn.queryStream("PRINT 'stream'; SELECT 99 AS v")) {
        rows.add(row['v'] as int);
      }
      expect(rows, equals([99]));
    });
  });

  // BEGIN TRANSACTION sends an envChange token inside the response stream.

  group('envChange in queryStream', () {
    late MssqlConnection conn;
    setUpAll(() async => conn = await openConn());
    tearDownAll(() async => conn.close());

    test('batch with BEGIN/COMMIT TRAN in queryStream emits envChange',
        () async {
      final rows = <int>[];
      await for (final row in conn.queryStream(
          'BEGIN TRANSACTION; SELECT 5 AS v; COMMIT TRANSACTION')) {
        rows.add(row['v'] as int);
      }
      expect(rows, equals([5]));
    });
  });

  // The typeNumericN case uses _decodeDecimal() for NUMERIC values.

  group('numeric type', () {
    late MssqlConnection conn;
    setUpAll(() async => conn = await openConn());
    tearDownAll(() async => conn.close());

    test('NUMERIC(5,2) returns MssqlDecimal', () async {
      final r = await conn.query("SELECT CAST(3.14 AS numeric(5,2)) AS v");
      expect((r[0]['v'] as MssqlDecimal).toString(), equals('3.14'));
    });

    test('NUMERIC(10,4) negative value', () async {
      final r =
          await conn.query("SELECT CAST(-1234.5678 AS numeric(10,4)) AS v");
      expect((r[0]['v'] as MssqlDecimal).toString(), equals('-1234.5678'));
    });

    test('NULL NUMERIC is returned as null', () async {
      final r = await conn.query('SELECT CAST(NULL AS numeric(5,2)) AS v');
      expect(r[0]['v'], isNull);
    });
  });

  // Pool acquire timeout

  group('pool acquire timeout', () {
    test('acquire timeout throws MssqlException when pool full', () async {
      final pool =
          openPool(max: 1, acquireTimeout: const Duration(milliseconds: 200));
      final conn = await pool.acquire();
      try {
        // The next acquire must time out because the pool is full.
        await expectLater(
          pool.acquire(),
          throwsA(isA<MssqlException>()
              .having((e) => e.message, 'message', contains('timeout'))),
        );
      } finally {
        await pool.release(conn);
        await pool.close();
      }
    });
  });

  // release() should hand the connection directly to the next waiter.

  group('pool pending handoff', () {
    test('release hands off to pending waiter directly', () async {
      final pool = openPool(max: 1);
      final conn = await pool.acquire();

      // Queue a second acquire while pool is at capacity.
      final pending = pool.acquire();

      // Release the only connection to unblock the waiting caller.
      await pool.release(conn);

      final conn2 = await pending;
      expect(conn2.isOpen, isTrue);
      await pool.release(conn2);
      await pool.close();
    });
  });

  // acquire() must replace connections that die while idle.

  group('pool dead idle connection', () {
    test('pool creates new connection when idle one is dead', () async {
      final pool = openPool(max: 2);

      final conn = await pool.acquire();
      await pool.release(conn); // conn is alive and goes to idle list

      // Close the connection while the pool still lists it as idle.
      await conn.close();

      // acquire() should detect isOpen=false and open a fresh connection.
      final conn2 = await pool.acquire();
      expect(conn2.isOpen, isTrue);
      final r = await conn2.query('SELECT 1 AS v');
      expect(r[0]['v'], equals(1));
      await pool.release(conn2);
      await pool.close();
    });
  });

  // Streaming through pool.queryStream

  group('pool queryStream', () {
    late MssqlPool pool;
    setUpAll(() async => pool = openPool());
    tearDownAll(() async => pool.close());

    test('pool.queryStream returns rows', () async {
      final rows = <int>[];
      await for (final row
          in pool.queryStream('SELECT 1 AS v UNION SELECT 2')) {
        rows.add(row['v'] as int);
      }
      expect(rows, containsAll([1, 2]));
    });
  });

  // The PLP path decodes VARCHAR(MAX) with String.fromCharCodes(data).

  group('VARCHAR(MAX) large content', () {
    late MssqlConnection conn;
    setUpAll(() async {
      conn = await openConn();
      await conn.execute('CREATE TABLE #vmax_t (v VARCHAR(MAX))');
      // Use 5000 'A' characters to exercise the BigVarChar PLP path.
      await conn.execute(
          "INSERT INTO #vmax_t VALUES (REPLICATE(CAST('A' AS varchar(max)), 5000))");
    });
    tearDownAll(() async => conn.close());

    test('VARCHAR(MAX) with 5000 chars returned as String', () async {
      final r = await conn.query('SELECT v FROM #vmax_t');
      expect((r[0]['v'] as String).length, equals(5000));
    });

    test('VARCHAR(MAX) content is correct', () async {
      final r = await conn.query('SELECT v FROM #vmax_t');
      expect(r[0]['v'], equals('A' * 5000));
    });
  });

  // Errors in queryStream

  group('error in queryStream', () {
    test('queryStream propagates server error', () async {
      final conn = await openConn();
      try {
        await expectLater(
          conn.queryStream("SELECT 1/0 AS v").toList(),
          throwsA(isA<MssqlException>()),
        );
      } finally {
        await conn.close();
      }
    });
  });
}
