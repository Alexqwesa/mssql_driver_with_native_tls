import 'exception.dart';

/// Configurable safety limits for server-controlled TDS response sizes.
///
/// The defaults limit memory use when decoding responses. Choose
/// [sqlServerMaximums] for SQL Server's documented limits or [unlimited]
/// for compatibility with older versions that imposed no size limits.
class MssqlProtocolLimits {
  static const int mebibyte = 1024 * 1024;

  /// SQL Server documented max bytes for varchar(max), varbinary(max), xml,
  /// text, and image values.
  static const int sqlServerMaximumLongValueBytes = 0x7FFFFFFF;

  /// SQL Server documented max columns in a SELECT statement.
  static const int sqlServerMaximumSelectColumns = 4096;

  static const int defaultMaximumTokenBytes = 16 * mebibyte;
  static const int defaultMaximumValueBytes = 64 * mebibyte;
  static const int defaultMaximumPlpChunkBytes = 4 * mebibyte;
  static const int defaultMaximumColumns = sqlServerMaximumSelectColumns;
  static const int defaultMaximumResultSets = 256;

  /// Maximum byte length for one token body or token-owned payload.
  final int? maximumTokenBytes;

  /// Maximum byte length for one decoded column / output value.
  final int? maximumValueBytes;

  /// Maximum byte length for a single PLP chunk.
  final int? maximumPlpChunkBytes;

  /// Maximum number of columns in one result set.
  final int? maximumColumns;

  /// Maximum number of result sets buffered by `queryMultiple` / drained by
  /// response parsers.
  final int? maximumResultSets;

  /// Cumulative TDS payload plus an allowance for buffered row references.
  /// Streaming queries keep their per-value limits without a total row budget.
  final int? maximumBufferedBytes;
  final int? maximumBufferedRows;
  final int? maximumErrors;

  const MssqlProtocolLimits({
    this.maximumBufferedBytes = 128 * mebibyte,
    this.maximumBufferedRows = 1000000,
    this.maximumErrors = 256,
    this.maximumTokenBytes = defaultMaximumTokenBytes,
    this.maximumValueBytes = defaultMaximumValueBytes,
    this.maximumPlpChunkBytes = defaultMaximumPlpChunkBytes,
    this.maximumColumns = defaultMaximumColumns,
    this.maximumResultSets = defaultMaximumResultSets,
  })  : assert(maximumTokenBytes == null || maximumTokenBytes >= 0),
        assert(maximumValueBytes == null || maximumValueBytes >= 0),
        assert(maximumPlpChunkBytes == null || maximumPlpChunkBytes >= 0),
        assert(maximumColumns == null || maximumColumns >= 0),
        assert(maximumBufferedBytes == null || maximumBufferedBytes >= 0),
        assert(maximumBufferedRows == null || maximumBufferedRows >= 0),
        assert(maximumErrors == null || maximumErrors >= 0),
        assert(maximumResultSets == null || maximumResultSets >= 0);

  const MssqlProtocolLimits._unlimited()
      : maximumTokenBytes = null,
        maximumValueBytes = null,
        maximumPlpChunkBytes = null,
        maximumColumns = null,
        maximumBufferedBytes = null,
        maximumBufferedRows = null,
        maximumErrors = null,
        maximumResultSets = null;

  /// Compatibility profile: no configured protocol size limits.
  static const unlimited = MssqlProtocolLimits._unlimited();

  /// SQL Server's documented limits for values and column counts.
  ///
  /// A single value can take up to about 2 GiB. Use lower limits if your
  /// application can't allocate that much memory.
  static const sqlServerMaximums = MssqlProtocolLimits(
    maximumTokenBytes: sqlServerMaximumLongValueBytes,
    maximumValueBytes: sqlServerMaximumLongValueBytes,
    maximumPlpChunkBytes: sqlServerMaximumLongValueBytes,
    maximumColumns: sqlServerMaximumSelectColumns,
    maximumBufferedBytes: null,
    maximumBufferedRows: null,
    maximumErrors: null,
    maximumResultSets: null,
  );

  void checkBufferedBytes(int count) =>
      _checkMaximum(count, maximumBufferedBytes, 'buffered response bytes');

  void checkBufferedRows(int count) =>
      _checkMaximum(count, maximumBufferedRows, 'buffered rows');

  void checkErrors(int count) =>
      _checkMaximum(count, maximumErrors, 'server errors');

  void checkTokenBytes(int length, String context) {
    _checkNonNegative(length, context);
    _checkMaximum(length, maximumTokenBytes, context);
  }

  void checkValueBytes(int length, String context) {
    _checkNonNegative(length, context);
    _checkMaximum(length, maximumValueBytes, context);
  }

  void checkPlpChunkBytes(int length, String context) {
    _checkNonNegative(length, context);
    _checkMaximum(length, maximumPlpChunkBytes, context);
    _checkMaximum(length, maximumValueBytes, context);
  }

  void checkColumns(int count, String context) {
    _checkNonNegative(count, context);
    _checkMaximum(count, maximumColumns, context);
  }

  void checkResultSets(int count, String context) {
    _checkNonNegative(count, context);
    _checkMaximum(count, maximumResultSets, context);
  }

  static void _checkNonNegative(int value, String context) {
    if (value < 0) {
      throw FormatException('$context length is negative: $value');
    }
  }

  static void _checkMaximum(int value, int? maximum, String context) {
    if (maximum != null && value > maximum) {
      throw MssqlProtocolLimitException(
        context: context,
        value: value,
        maximum: maximum,
      );
    }
  }
}
