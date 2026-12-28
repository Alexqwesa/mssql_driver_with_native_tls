/// Thrown when SQL Server reports an error or the TDS protocol fails.
class MssqlException implements Exception {
  final String message;
  final int errorCode;
  final int? severity;

  /// ERROR token state (1 to 127), when present.
  final int? state;

  /// Server name from the ERROR token, when present.
  final String? serverName;

  /// Procedure name from the ERROR token, when present.
  final String? procName;

  /// Line number from the ERROR token, when present.
  final int? lineNo;

  /// All errors in response order, or an empty list for a single error.
  ///
  /// One statement can trigger several errors. For example, CREATE TABLE
  /// can violate two constraints. The last error supplies [message] and
  /// [errorCode] and also appears at the end of this list.
  final List<MssqlException> precedingErrors;

  const MssqlException(
    this.message, {
    this.errorCode = 0,
    this.severity,
    this.state,
    this.serverName,
    this.procName,
    this.lineNo,
    this.precedingErrors = const [],
  });

  @override
  String toString() => 'MssqlException(code=$errorCode, severity=$severity, state=$state)';
}

/// Thrown when a server-controlled TDS size exceeds [MssqlProtocolLimits].
class MssqlProtocolLimitException extends MssqlException {
  final String context;
  final int value;
  final int maximum;

  MssqlProtocolLimitException({
    required this.context,
    required this.value,
    required this.maximum,
  }) : super(
          '$context $value exceeds configured maximum $maximum',
        );
}

/// Thrown when an in-flight operation is cancelled before normal completion.
class MssqlOperationCancelledException extends MssqlException {
  const MssqlOperationCancelledException(
      [super.message = 'Operation cancelled']);
}
