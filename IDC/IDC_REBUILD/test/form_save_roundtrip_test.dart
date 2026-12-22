import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:idc_rebuild/features/form/form_save_plan.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Round-trip T09a de `FileStore.saveEditedRecord` con SQLite real
/// (sqflite_common_ffi): texto editado en el JSON, hashes/metadatos en BD
/// y rollback del JSON previo ante fallo de BD.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late StorageLayout layout;
  late LocalDatabase database;
  late FileStore store;
  late String dbPath;

  IdcRecord baseRecord(String id) {
    return IdcRecord(
      id: id,
      jornadaId: 'jornada-t09a',
      nombre: 'Juan',
      paterno: 'Pérez',
      materno: 'López',
      fechaNacimiento: DateTime(1990, 5, 17),
      municipioInegi: '09001',
      filenameStem: id,
      filename: '$id.json',
      dedupeKey: 'dedupe-$id',
      createdAt: DateTime(2026, 12, 20, 10),
      estado: EstadoRegistro.listo,
      curp: 'ABCD900517HDFXXXXX',
      calle: 'Calle Original',
      colonia: 'Centro',
    );
  }

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('idc-t09a-');
    layout = StorageLayout.forTesting(Directory('${root.path}/IDC'));
    await Directory(layout.pending.path).create(recursive: true);
    await Directory(layout.sent.path).create(recursive: true);
    dbPath = '${root.path}/idc_t09a.sqlite';
    database = await LocalDatabase.open(
      databasePath: dbPath,
      factory: databaseFactoryFfi,
    );
    store = FileStore(layout, database);
  });

  tearDown(() async {
    await database.close();
    await databaseFactoryFfi.deleteDatabase(dbPath);
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('saveEditedRecord persiste texto en JSON y hashes/metadatos en BD',
      () async {
    final record = baseRecord('rec-001');
    await store.createPending(
      jornadaId: record.jornadaId,
      nombre: record.nombre,
      paterno: record.paterno,
      materno: record.materno,
      fechaNacimiento: record.fechaNacimiento,
      municipioInegi: record.municipioInegi,
      curp: record.curp,
      calle: record.calle,
      colonia: record.colonia,
    );
    // createPending genera su propio id/stem: recuperar el registro por el
    // JSON que quedó en pendientes.
    final pendingFiles = Directory(layout.pending.path)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    expect(pendingFiles, hasLength(1));
    final created =
        IdcRecord.fromJson(jsonDecode(await pendingFiles.first.readAsString()));
    final rowBefore = await database.rowById(created.id);
    expect(rowBefore, isNotNull);
    expect(rowBefore!['status'], 'pending');
    final curpHashBefore = rowBefore['curp_hash'] as String?;

    // Editar nombre/calle/curp y vínculo vía plan puro + applyToRecord.
    final plan = FormSavePlan.fromRecord(created);
    final edited = FormSavePlan.applyToRecord(
      created,
      const <String, String>{
        'nombre': 'Juan Carlos',
        'calle': 'Calle Editada',
        'curp': 'WXYZ123456HDFYYYY7',
        'vinculo': 'afiliado',
      },
      plan,
    );
    final saved = await store.saveEditedRecord(edited);
    expect(saved.id, created.id);
    expect(saved.filename, created.filename);

    // Texto editado quedó en el JSON pendiente.
    final json = jsonDecode(
      await File('${layout.pending.path}/${created.filename}').readAsString(),
    ) as Map<String, dynamic>;
    expect(json['nombre'], 'Juan Carlos');
    expect(json['calle'], 'Calle Editada');
    expect(json['curp'], 'WXYZ123456HDFYYYY7');
    expect(json['vinculo'], 'afiliado');

    // Hashes/metadatos en BD: curp cambió ⇒ hash distinto; vínculo y
    // updated_at actualizados; status sigue pending. El estado persiste el
    // revalidado: createPending deja PENDIENTE y applyToRecord, al guardar
    // la CURP corregida con dígito válido, retira CURP_INVALIDA (spec §4)
    // ⇒ LISTO, a diferencia del estado de creación.
    final rowAfter = await database.rowById(created.id);
    expect(rowAfter, isNotNull);
    expect(rowAfter!['status'], 'pending');
    expect(rowAfter['vinculo'], 'afiliado');
    expect(rowAfter['curp_hash'], isNot(curpHashBefore));
    expect(rowAfter['curp_hash'], isNotNull);
    expect(rowAfter['updated_at'], isNot(rowBefore['updated_at']));
    expect(rowAfter['estado'], EstadoRegistro.listo.code);
  });

  test('rollback: si la BD falla, el JSON previo se restaura', () async {
    final record = baseRecord('rec-002');
    await store.createPending(
      jornadaId: record.jornadaId,
      nombre: record.nombre,
      paterno: record.paterno,
      materno: record.materno,
      fechaNacimiento: record.fechaNacimiento,
      municipioInegi: record.municipioInegi,
      curp: record.curp,
      calle: record.calle,
      colonia: record.colonia,
    );
    final pendingFiles = Directory(layout.pending.path)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    final created =
        IdcRecord.fromJson(jsonDecode(await pendingFiles.first.readAsString()));
    final jsonPath = '${layout.pending.path}/${created.filename}';
    final originalJson = await File(jsonPath).readAsString();

    final failingStore = FileStore(layout, _FailingUpdateDatabase());

    final plan = FormSavePlan.fromRecord(created);
    final edited = FormSavePlan.applyToRecord(
      created,
      const <String, String>{'nombre': 'Nombre Que No Debe Persistir'},
      plan,
    );
    await expectLater(
      failingStore.saveEditedRecord(edited),
      throwsStateError,
    );

    // El JSON volvió a su contenido previo (rollback) y la BD no cambió.
    expect(await File(jsonPath).readAsString(), originalJson);
    expect(
      (jsonDecode(originalJson) as Map<String, dynamic>)['nombre'],
      'Juan',
    );
    final row = await database.rowById(created.id);
    expect(row!['status'], 'pending');
  });

  test('updateEditedRecord rechaza un id inexistente sin tocar la BD',
      () async {
    final ghost = baseRecord('rec-fantasma');
    await expectLater(
      database.updateEditedRecord(ghost),
      throwsStateError,
    );
    expect(await database.rowById(ghost.id), isNull);
  });
}

/// Envuelve la BD real (vía `noSuchMethod`) y hace fallar solo
/// `updateEditedRecord`, para probar el rollback del JSON en
/// `FileStore.saveEditedRecord` sin tocar la BD real.
class _FailingUpdateDatabase extends Fake implements LocalDatabase {
  _FailingUpdateDatabase();

  @override
  Future<void> updateEditedRecord(IdcRecord record) async {
    throw StateError('Fallo BD simulado para rollback T09a');
  }
}
