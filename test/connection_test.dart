import 'package:mssql_driver_with_native_tls/mssql_driver_with_native_tls.dart';
import 'package:test/test.dart';

void main() {
  group('MssqlRow', () {
    test('access by name and index', () {
      // See unit_test.dart for the offline MssqlRow name and index assertions.
    });
  });

  group('MssqlException', () {
    test('toString includes code', () {
      final e = MssqlException('syntax error', errorCode: 102);
      expect(e.toString(), contains('102'));
      expect(e.toString(), isNot(contains('syntax error')));
    });

    test('protocol limit exception is an MssqlException', () {
      final e = MssqlProtocolLimitException(
        context: 'PLP value',
        value: 65,
        maximum: 64,
      );
      expect(e, isA<MssqlException>());
      expect(e.context, equals('PLP value'));
      expect(e.message, contains('exceeds configured maximum'));
    });
  });
}
