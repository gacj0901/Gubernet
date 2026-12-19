import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';

import '../models/idc_record.dart';

enum DuplicateMatch { none, possible, exact }

class LocalDatabase {
  LocalDatabase._(this._database);

  final Database _database;

  static const int schemaVersion = 3;

  static Future<LocalDatabase> open({
    String? databasePath,
    DatabaseFactory? factory,
  }) async {
    final path = databasePath ?? '${await getDatabasesPath()}/idc.sqlite';
    final database = await (factory ?? databaseFactory).openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      ),
    );
    return LocalDatabase._(database);
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
          CREATE TABLE records (
            id TEXT PRIMARY KEY,
            jornada_id TEXT NOT NULL,
            filename_stem TEXT NOT NULL,
            dedupe_key TEXT NOT NULL,
            status TEXT NOT NULL,
            pending_path TEXT,
            sent_cut_path TEXT,
            created_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            vinculo TEXT NOT NULL DEFAULT 'simpatizante'
              CHECK (vinculo IN ('simpatizante', 'afiliado', 'comite')),
            estado_nacimiento TEXT,
            imagen_reverso TEXT,
            origen_captura TEXT NOT NULL DEFAULT 'credencial'
              CHECK (origen_captura IN ('credencial', 'fotocopia', 'galeria')),
            zona_telefono TEXT,
            estado TEXT NOT NULL DEFAULT 'PENDIENTE'
              CHECK (estado IN ('LISTO', 'REVISAR', 'PENDIENTE')),
            motivos_revision TEXT NOT NULL DEFAULT '[]',
            curp_hash TEXT,
            clave_elector_hash TEXT,
            UNIQUE(jornada_id, dedupe_key)
          )
        ''');
    await db.execute(
      'CREATE INDEX records_jornada_curp_hash ON records(jornada_id, curp_hash)',
    );
    await db.execute(
      'CREATE INDEX records_jornada_clave_hash ON records(jornada_id, clave_elector_hash)',
    );
  }

  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2 && newVersion >= 2) {
      await db.execute('''
        ALTER TABLE records ADD COLUMN vinculo TEXT NOT NULL
          DEFAULT 'simpatizante'
          CHECK (vinculo IN ('simpatizante', 'afiliado', 'comite'))
      ''');
      await db.execute('ALTER TABLE records ADD COLUMN estado_nacimiento TEXT');
      await db.execute('ALTER TABLE records ADD COLUMN imagen_reverso TEXT');
      await db.execute('''
        ALTER TABLE records ADD COLUMN origen_captura TEXT NOT NULL
          DEFAULT 'credencial'
          CHECK (origen_captura IN ('credencial', 'fotocopia', 'galeria'))
      ''');
      await db.execute('ALTER TABLE records ADD COLUMN zona_telefono TEXT');
      await db.execute('''
        ALTER TABLE records ADD COLUMN estado TEXT NOT NULL DEFAULT 'PENDIENTE'
          CHECK (estado IN ('LISTO', 'REVISAR', 'PENDIENTE'))
      ''');
      await db.execute(
        "ALTER TABLE records ADD COLUMN motivos_revision TEXT NOT NULL DEFAULT '[]'",
      );
    }
    if (oldVersion < 3 && newVersion >= 3) {
      await db.execute('ALTER TABLE records ADD COLUMN curp_hash TEXT');
      await db
          .execute('ALTER TABLE records ADD COLUMN clave_elector_hash TEXT');
      await db.execute(
        'CREATE INDEX records_jornada_curp_hash ON records(jornada_id, curp_hash)',
      );
      await db.execute(
        'CREATE INDEX records_jornada_clave_hash ON records(jornada_id, clave_elector_hash)',
      );
    }
  }

  Future<bool> isDuplicate(String jornadaId, String dedupeKey) async {
    final rows = await _database.query(
      'records',
      columns: const ['id'],
      where: 'jornada_id = ? AND dedupe_key = ?',
      whereArgs: [jornadaId, dedupeKey],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  static String? _identityHash(String? value) {
    final normalized = (value ?? '').toUpperCase().replaceAll(
          RegExp(r'[^A-Z0-9]'),
          '',
        );
    if (normalized.isEmpty) return null;
    return sha256.convert(utf8.encode(normalized)).toString();
  }

  Future<DuplicateMatch> checkIdentityDuplicate({
    required String jornadaId,
    required String dedupeKey,
    required String? curp,
    required String? claveElector,
  }) async {
    return _findDuplicate(
      _database,
      jornadaId: jornadaId,
      dedupeKey: dedupeKey,
      curpHash: _identityHash(curp),
      claveHash: _identityHash(claveElector),
    );
  }

  static Future<DuplicateMatch> _findDuplicate(
    DatabaseExecutor executor, {
    required String jornadaId,
    required String dedupeKey,
    required String? curpHash,
    required String? claveHash,
  }) async {
    final conditions = <String>['dedupe_key = ?'];
    final args = <Object?>[jornadaId, dedupeKey];
    if (curpHash != null) {
      conditions.add('curp_hash = ?');
      args.add(curpHash);
    }
    if (claveHash != null) {
      conditions.add('clave_elector_hash = ?');
      args.add(claveHash);
    }
    final rows = await executor.query(
      'records',
      columns: const ['dedupe_key', 'curp_hash', 'clave_elector_hash'],
      where: 'jornada_id = ? AND (${conditions.join(' OR ')})',
      whereArgs: args,
    );
    var possible = false;
    for (final row in rows) {
      final sameCurp = curpHash != null && row['curp_hash'] == curpHash;
      final sameClave =
          claveHash != null && row['clave_elector_hash'] == claveHash;
      if (row['dedupe_key'] == dedupeKey) {
        return DuplicateMatch.exact;
      }
      if (sameCurp || sameClave) possible = true;
    }
    return possible ? DuplicateMatch.possible : DuplicateMatch.none;
  }

  Future<bool> containsId(String id) async {
    final rows = await _database.query(
      'records',
      columns: const ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<IdcRecord> registerPending(IdcRecord record, String path) async {
    record.validate();
    final curpHash = _identityHash(record.curp);
    final claveHash = _identityHash(record.claveElector);
    return _database.transaction<IdcRecord>((txn) async {
      final match = await _findDuplicate(
        txn,
        jornadaId: record.jornadaId,
        dedupeKey: record.dedupeKey,
        curpHash: curpHash,
        claveHash: claveHash,
      );
      if (match == DuplicateMatch.exact) {
        throw StateError('Registro duplicado dentro de esta jornada.');
      }
      final stored = match == DuplicateMatch.possible
          ? record.withDuplicatePossibleReview()
          : record;
      final now = DateTime.now().toIso8601String();
      await txn.insert('records', {
        'id': stored.id,
        'jornada_id': stored.jornadaId,
        'filename_stem': stored.filenameStem,
        'dedupe_key': stored.dedupeKey,
        'status': SyncStatus.pending.name,
        'pending_path': path,
        'created_at': stored.createdAt.toIso8601String(),
        'updated_at': now,
        'vinculo': stored.vinculo.name,
        'estado_nacimiento': stored.estadoNacimiento,
        'imagen_reverso': stored.imagenReverso,
        'origen_captura': stored.origenCaptura.name,
        'zona_telefono': stored.zonaTelefono,
        'estado': stored.estado.code,
        'motivos_revision': jsonEncode(
          stored.motivosRevision.map((motivo) => motivo.code).toList(),
        ),
        'curp_hash': curpHash,
        'clave_elector_hash': claveHash,
      });
      return stored;
    });
  }

  Future<List<Map<String, Object?>>> recordsForBackup() =>
      _database.query('records', orderBy: 'id');

  Future<bool> isEmpty() async =>
      (await _database.query('records', columns: const ['id'], limit: 1))
          .isEmpty;

  Future<void> restoreRecords(List<Map<String, Object?>> records) async {
    const expectedColumns = <String>{
      'id',
      'jornada_id',
      'filename_stem',
      'dedupe_key',
      'status',
      'pending_path',
      'sent_cut_path',
      'created_at',
      'updated_at',
      'vinculo',
      'estado_nacimiento',
      'imagen_reverso',
      'origen_captura',
      'zona_telefono',
      'estado',
      'motivos_revision',
      'curp_hash',
      'clave_elector_hash',
    };
    await _database.transaction((txn) async {
      if ((await txn.query('records', columns: const ['id'], limit: 1))
          .isNotEmpty) {
        throw StateError(
            'La base local no está vacía; restauración cancelada.');
      }
      for (final record in records) {
        if (record.keys.toSet().difference(expectedColumns).isNotEmpty ||
            expectedColumns.difference(record.keys.toSet()).isNotEmpty) {
          throw const FormatException(
              'El respaldo contiene un esquema incompatible.');
        }
        await txn.insert('records', record);
      }
    });
  }

  Future<void> removePendingRecord(String id) async {
    await _database.delete(
      'records',
      where: 'id = ? AND status = ?',
      whereArgs: [id, SyncStatus.pending.name],
    );
  }

  Future<void> markSent(String id, String sentCutPath) =>
      markSentBatch({id: sentCutPath});

  /// Marca el corte completo como enviado o no cambia ningún registro.
  Future<void> markSentBatch(Map<String, String> sentCutPaths) async {
    if (sentCutPaths.isEmpty) {
      throw StateError('No hay registros para marcar como enviados.');
    }
    await _database.transaction((txn) async {
      for (final entry in sentCutPaths.entries) {
        final updated = await txn.update(
          'records',
          {
            'status': SyncStatus.sent.name,
            'pending_path': null,
            'sent_cut_path': entry.value,
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [entry.key],
        );
        if (updated != 1) {
          throw StateError(
            'SQLite no encontró el registro confirmado: ${entry.key}',
          );
        }
      }
    });
  }

  Future<void> markDeletedLocally(String id) async {
    await _database.update(
      'records',
      {
        'status': SyncStatus.deletedLocal.name,
        'pending_path': null,
        'sent_cut_path': null,
        'updated_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> close() => _database.close();
}
