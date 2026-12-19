import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  group('LocalDatabase schema v2', () {
    late Directory temporaryDirectory;
    late String databasePath;

    setUp(() async {
      temporaryDirectory =
          await Directory.systemTemp.createTemp('idc-db-migration-test-');
      databasePath =
          '${temporaryDirectory.path}${Platform.pathSeparator}test.sqlite';
    });

    tearDown(() async {
      await databaseFactoryFfi.deleteDatabase(databasePath);
      await temporaryDirectory.delete(recursive: true);
    });

    test('migrates v1 records without loss and applies v2 defaults', () async {
      final version1 = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) async {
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
                UNIQUE(jornada_id, dedupe_key)
              )
            ''');
          },
        ),
      );
      const legacyRows = [
        {
          'id': 'test-record-1',
          'jornada_id': 'test-jornada',
          'filename_stem': 'test-file-1',
          'dedupe_key': 'test-key-1',
          'status': 'pending',
          'pending_path': 'pending/test-file-1.jpg',
          'sent_cut_path': null,
          'created_at': '2026-01-02T03:04:05.000Z',
          'updated_at': '2026-01-02T03:04:06.000Z',
        },
        {
          'id': 'test-record-2',
          'jornada_id': 'test-jornada',
          'filename_stem': 'test-file-2',
          'dedupe_key': 'test-key-2',
          'status': 'sent',
          'pending_path': null,
          'sent_cut_path': 'sent/test-file-2.jpg',
          'created_at': '2026-01-03T03:04:05.000Z',
          'updated_at': '2026-01-03T03:04:06.000Z',
        },
      ];
      for (final row in legacyRows) {
        await version1.insert('records', row);
      }
      await version1.close();

      final migrated = await LocalDatabase.open(
        databasePath: databasePath,
        factory: databaseFactoryFfi,
      );
      expect(await migrated.containsId('test-record-1'), isTrue);
      expect(await migrated.containsId('test-record-2'), isTrue);
      expect(await migrated.isDuplicate('test-jornada', 'test-key-1'), isTrue);
      await migrated.close();

      final database = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(version: LocalDatabase.schemaVersion),
      );
      expect(await database.getVersion(), LocalDatabase.schemaVersion);
      final rows = await database.query('records', orderBy: 'id');
      expect(rows, hasLength(2));
      expect(rows[0], containsPair('id', 'test-record-1'));
      expect(rows[0], containsPair('filename_stem', 'test-file-1'));
      expect(rows[0], containsPair('dedupe_key', 'test-key-1'));
      expect(rows[0], containsPair('status', 'pending'));
      expect(rows[0], containsPair('pending_path', 'pending/test-file-1.jpg'));
      expect(rows[0], containsPair('sent_cut_path', isNull));
      expect(rows[0], containsPair('vinculo', 'simpatizante'));
      expect(rows[0], containsPair('estado_nacimiento', isNull));
      expect(rows[0], containsPair('imagen_reverso', isNull));
      expect(rows[0], containsPair('origen_captura', 'credencial'));
      expect(rows[0], containsPair('zona_telefono', isNull));
      expect(rows[0], containsPair('estado', 'PENDIENTE'));
      expect(rows[0], containsPair('motivos_revision', '[]'));
      expect(rows[1], containsPair('id', 'test-record-2'));
      expect(rows[1], containsPair('status', 'sent'));
      expect(rows[1], containsPair('sent_cut_path', 'sent/test-file-2.jpg'));
      await database.close();
    });

    test('stores v2 model fields for new records', () async {
      final database = await LocalDatabase.open(
        databasePath: databasePath,
        factory: databaseFactoryFfi,
      );
      final record = IdcRecord(
        id: 'test-new-record',
        jornadaId: 'test-jornada',
        nombre: 'TEST',
        paterno: 'PERSONA',
        materno: '',
        fechaNacimiento: DateTime.utc(2000, 1, 1),
        municipioInegi: '00000',
        filenameStem: 'test-new-file',
        filename: 'test-new-file.jpg',
        dedupeKey: 'test-new-key',
        createdAt: DateTime.utc(2026, 1, 1),
        vinculo: Vinculo.comite,
        estadoNacimiento: 'ZZ',
        imagenReverso: 'records/test-reverse.jpg',
        origenCaptura: OrigenCaptura.fotocopia,
        zonaTelefono: 'records/test-phone-zone.jpg',
        estado: EstadoRegistro.revisar,
        motivosRevision: const [MotivoRevision.cpInvalido],
      );
      await database.registerPending(record, 'pending/test-new-file.jpg');
      await database.close();

      final rawDatabase = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(version: LocalDatabase.schemaVersion),
      );
      final rows = await rawDatabase.query(
        'records',
        where: 'id = ?',
        whereArgs: ['test-new-record'],
      );
      expect(rows, hasLength(1));
      expect(rows.single['vinculo'], 'comite');
      expect(rows.single['estado_nacimiento'], 'ZZ');
      expect(rows.single['imagen_reverso'], 'records/test-reverse.jpg');
      expect(rows.single['origen_captura'], 'fotocopia');
      expect(rows.single['zona_telefono'], 'records/test-phone-zone.jpg');
      expect(rows.single['estado'], 'REVISAR');
      expect(jsonDecode(rows.single['motivos_revision']! as String),
          ['CP_INVALIDO']);
      await rawDatabase.close();
    });
  });
}
