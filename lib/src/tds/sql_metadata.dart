/// Only application-owned identifiers and type metadata belong in SQL text.
/// Values are encoded separately in the RPC payload.
final _parameter = RegExp(r'^[\p{L}\p{Nd}_#$]+$', unicode: true);

void validateParameterName(String name) {
  // SQL Server counts the leading @ in the identifier length.
  if (name.length > 127 || !_parameter.hasMatch(name)) {
    throw ArgumentError('Invalid RPC parameter name');
  }
}

final _type = RegExp(
  r'^([a-z]+[0-9]*)(?: *\( *(max|[0-9]{1,4}) *(?:, *([0-9]{1,2}) *)?\))?$',
);

/// Parses the supported OUTPUT type grammar and emits its canonical form.
String outputType(String input) {
  if (input.length > 64) throw ArgumentError('Invalid OUTPUT type');
  final m = _type.firstMatch(input.trim().toLowerCase());
  if (m == null) throw ArgumentError('Invalid OUTPUT type');
  final name = m[1]!;
  final size = m[2];
  final scale = m[3];
  final n = int.tryParse(size ?? '');
  if (scale == null &&
      size == null &&
      const {
        'int',
        'bigint',
        'smallint',
        'tinyint',
        'bit',
        'float',
        'real',
        'money',
        'smallmoney',
        'date',
        'datetime',
        'smalldatetime',
        'datetime2',
        'time',
        'datetimeoffset',
        'uniqueidentifier',
        'xml',
        'image',
        'timestamp',
        'rowversion',
        'nvarchar',
        'varchar',
        'nchar',
        'char',
        'varbinary',
        'binary',
      }.contains(name)) {
    return name;
  }
  if (name == 'decimal' || name == 'numeric') {
    final precision = n ?? (size == null ? 18 : 0);
    final fraction = int.parse(scale ?? '0');
    if (precision >= 1 && precision <= 38 && fraction <= precision) {
      return '$name($precision,$fraction)';
    }
  }
  if (scale == null) {
    if (size == 'max' &&
        const {'nvarchar', 'varchar', 'varbinary'}.contains(name)) {
      return '$name(max)';
    }
    if (n != null) {
      final valid = switch (name) {
        'nvarchar' || 'nchar' => n >= 1 && n <= 4000,
        'varchar' || 'char' || 'binary' || 'varbinary' => n >= 1 && n <= 8000,
        'time' || 'datetime2' || 'datetimeoffset' => n <= 7,
        _ => false,
      };
      if (valid) return '$name($n)';
    }
  }
  throw ArgumentError('Unsupported OUTPUT type or invalid size');
}

final _identifier = RegExp(
  r'(?:\[(?:[^\]]|\]\])+\]|[\p{L}_#][\p{L}\p{Nd}_#$]*)',
  unicode: true,
);

/// Parse bracket escapes once so the RPC type and SQL declaration agree.
(String, String) parseTableType(String input) {
  if (input.length > 517 || RegExp(r'[\x00-\x1f\x7f]').hasMatch(input)) {
    throw ArgumentError('Invalid table type');
  }
  final text = input.trim();
  var offset = 0;
  String part() {
    final match = _identifier.matchAsPrefix(text, offset);
    if (match == null) throw ArgumentError('Invalid table type identifier');
    offset = match.end;
    var value = match[0]!;
    if (value.startsWith('[')) {
      value = value.substring(1, value.length - 1).replaceAll(']]', ']');
    }
    if (value.trim().isEmpty || value.length > 128) {
      throw ArgumentError('Invalid table type identifier length');
    }
    return value;
  }

  final first = part();
  if (offset == text.length) return ('', first);
  if (text[offset++] != '.') throw ArgumentError('Invalid table type');
  final second = part();
  if (offset != text.length) throw ArgumentError('Invalid table type');
  return (first, second);
}

String tableTypeDeclaration(String input) {
  final (schema, type) = parseTableType(input);
  String quote(String part) => '[${part.replaceAll(']', ']]')}]';
  final prefix = schema.isEmpty ? '' : '${quote(schema)}.';
  return '$prefix${quote(type)} READONLY';
}
