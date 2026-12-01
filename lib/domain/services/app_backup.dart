import 'dart:convert';
import 'dart:typed_data';

const maxBackupBytes = 50 * 1024 * 1024;
const appBackupSchemaVersion = 2;

const _v1Tables = {'sessions', 'location_samples', 'minute_windows', 'places'};
const _v2Tables = {..._v1Tables, 'route_exclusions'};

class AppBackupArchive {
  const AppBackupArchive({
    required this.backupSchemaVersion,
    required this.databaseSchemaVersion,
    required this.exportedAt,
    required this.tables,
  });

  final int backupSchemaVersion;
  final int databaseSchemaVersion;
  final DateTime exportedAt;
  final Map<String, List<Map<String, Object?>>> tables;

  List<Map<String, Object?>> table(String name) => tables[name] ?? const [];
}

class BackupImportResult {
  const BackupImportResult({
    required this.importedSessions,
    required this.skippedSessions,
    required this.importedSamples,
    required this.importedWindows,
  });

  final int importedSessions;
  final int skippedSessions;
  final int importedSamples;
  final int importedWindows;
}

/// Versioned, bounded JSON codec for a complete local Sanbo backup.
abstract final class AppBackupCodec {
  static const requiredTables = _v2Tables;

  static String encode({
    required int databaseSchemaVersion,
    required Map<String, List<Map<String, Object?>>> tables,
    DateTime? exportedAt,
  }) {
    final encoded = jsonEncode({
      'export_kind': 'sanbo_backup',
      'backup_schema_version': appBackupSchemaVersion,
      'database_schema_version': databaseSchemaVersion,
      'exported_at': (exportedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'tables': tables,
    });
    if (utf8.encode(encoded).length > maxBackupBytes) {
      throw const FormatException('백업 파일이 50MB 제한을 초과합니다');
    }
    return encoded;
  }

  static AppBackupArchive decodeBytes(Uint8List bytes) {
    if (bytes.length > maxBackupBytes) {
      throw const FormatException('백업 파일이 50MB 제한을 초과합니다');
    }
    // The JSON decoder creates fresh strings for repeated column names.
    // Share a bounded set while decoding rows, without retaining free-text values.
    final columns = <String, String>{};
    String? lastSessionId;
    String sharedColumn(String name) {
      // Unknown columns stay compatible. Cap the cache for irregular files.
      return columns[name] ??
          (columns.length < 128 ? columns.putIfAbsent(name, () => name) : name);
    }

    final decoder = JsonDecoder((key, value) {
      if (key == 'session_id' && value is String) {
        if (value != lastSessionId) lastSessionId = value;
        return lastSessionId;
      }
      if (key is int && value is Map<String, dynamic>) {
        return {
          for (final entry in value.entries)
            sharedColumn(entry.key): entry.value,
        };
      }
      return value;
    });
    return _validate(utf8.decoder.fuse(decoder).convert(bytes));
  }

  static AppBackupArchive decode(String raw) {
    if (utf8.encode(raw).length > maxBackupBytes) {
      throw const FormatException('백업 파일이 50MB 제한을 초과합니다');
    }
    return _validate(jsonDecode(raw));
  }

  static AppBackupArchive _validate(Object? decoded) {
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('백업 최상위 형식이 올바르지 않습니다');
    }
    if (decoded['export_kind'] != 'sanbo_backup') {
      throw const FormatException('산보 전체 백업 파일이 아닙니다');
    }
    final backupSchemaVersion = decoded['backup_schema_version'];
    if (backupSchemaVersion is! int ||
        (backupSchemaVersion != 1 && backupSchemaVersion != 2)) {
      throw const FormatException('지원하지 않는 백업 버전입니다');
    }
    final databaseVersion = decoded['database_schema_version'];
    if (databaseVersion is! int || databaseVersion < 1) {
      throw const FormatException('데이터베이스 버전이 올바르지 않습니다');
    }
    final exportedAt = DateTime.tryParse(
      decoded['exported_at']?.toString() ?? '',
    );
    if (exportedAt == null) {
      throw const FormatException('백업 생성 시각이 올바르지 않습니다');
    }
    final rawTables = decoded['tables'];
    if (rawTables is! Map<String, dynamic>) {
      throw const FormatException('백업 테이블 형식이 올바르지 않습니다');
    }

    final expectedTables = backupSchemaVersion == 1 ? _v1Tables : _v2Tables;
    final tables = <String, List<Map<String, Object?>>>{};
    for (final name in expectedTables) {
      final rawRows = rawTables[name];
      if (rawRows is! List<dynamic>) {
        throw FormatException('$name 데이터가 없습니다');
      }
      if (rawRows.length > 500000) {
        throw FormatException('$name 행이 안전 제한을 초과합니다');
      }
      final rows = <Map<String, Object?>>[
        for (final row in rawRows)
          if (row is Map<String, dynamic>)
            row
          else
            throw FormatException('$name 행 형식이 올바르지 않습니다'),
      ];
      if (name == 'minute_windows') {
        for (final row in rows) {
          if (backupSchemaVersion == 1) {
            row['user_exclusion_id'] = null;
          } else if (!row.containsKey('user_exclusion_id') ||
              (row['user_exclusion_id'] != null &&
                  row['user_exclusion_id'] is! String)) {
            throw const FormatException('user_exclusion_id 형식이 올바르지 않습니다');
          }
        }
      }
      tables[name] = rows;
    }

    if (backupSchemaVersion == 1) tables['route_exclusions'] = const [];

    return AppBackupArchive(
      backupSchemaVersion: backupSchemaVersion,
      databaseSchemaVersion: databaseVersion,
      exportedAt: exportedAt,
      tables: Map.unmodifiable(tables),
    );
  }
}
