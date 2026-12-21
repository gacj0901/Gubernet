import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/batch/batch_mapper.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late StorageLayout layout;
  late LocalDatabase database;
  late FileStore store;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('idc_batch_t09b1_');
    layout = StorageLayout.forTesting(temp);
    await layout.pending.create(recursive: true);
    await layout.sent.create(recursive: true);
    database = await LocalDatabase.open(
      databasePath: '${temp.path}/idc_batch_t09b1.sqlite',
      factory: databaseFactoryFfi,
    );
    store = FileStore(layout, database);
  });

  tearDown(() async {
    await database.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  IdcRecord withOverrides(
    IdcRecord record, {
    String? id,
    String? nombre,
  }) =>
      IdcRecord(
        id: id ?? record.id,
        jornadaId: record.jornadaId,
        nombre: nombre ?? record.nombre,
        paterno: record.paterno,
        materno: record.materno,
        fechaNacimiento: record.fechaNacimiento,
        municipioInegi: record.municipioInegi,
        filenameStem: record.filenameStem,
        filename: record.filename,
        dedupeKey: record.dedupeKey,
        createdAt: record.createdAt,
        status: record.status,
        vinculo: record.vinculo,
        origenCaptura: record.origenCaptura,
        estado: record.estado,
        motivosRevision: record.motivosRevision,
        curp: record.curp,
        claveElector: record.claveElector,
        sourceImageFilename: record.sourceImageFilename,
        numeroTelefonico: record.numeroTelefonico,
        calle: record.calle,
        numeroDomicilio: record.numeroDomicilio,
        colonia: record.colonia,
        cp: record.cp,
        seccion: record.seccion,
        municipio: record.municipio,
        referente: record.referente,
        estadoNacimiento: record.estadoNacimiento,
        imagenReverso: record.imagenReverso,
        zonaTelefono: record.zonaTelefono,
      );

  Future<IdcRecord> sendOneRecord() async {
    final created = await store.createPending(
      jornadaId: 'j-batch-t09b1',
      nombre: 'Ana',
      paterno: 'Paz',
      materno: 'Ruiz',
      fechaNacimiento: DateTime(1990, 5, 17),
      municipioInegi: '001',
      municipio: 'Municipio',
      calle: 'Calle',
      numeroDomicilio: '10',
      colonia: 'Centro',
      cp: '12345',
      seccion: '1',
    );
    await store.moveConfirmedBatch(
      records: [created],
      destinationLink: 'https://chat.invalid/t09b1',
    );
    return created;
  }

  void expectRowFields(
    Map<String, Object?> actual,
    Map<String, Object?> expected,
  ) {
    for (final key in expected.keys) {
      expect(actual[key], expected[key], reason: 'campo $key');
    }
  }

  test(
      'round-trip: enviado → editado queda pendiente con acuse '
      'conservado y palomita amarilla', () async {
    final created = await sendOneRecord();
    final rowSent = await database.rowById(created.id);
    expect(rowSent, isNotNull);
    expect(rowSent!['status'], SyncStatus.sent.name);
    final sentCutPath = rowSent['sent_cut_path'] as String;
    expect(sentCutPath, isNotEmpty);
    final sentFile = File('$sentCutPath/${created.filename}');
    final sentContentBefore = await sentFile.readAsString();

    // Antes de editar: lote unificado en verde.
    final before = await store.readBatch();
    expect(before, hasLength(1));
    expect(before.single.status, SyncStatus.sent);
    expect(
      before.single.syncCheck(syncConfigured: true),
      BatchSyncCheck.enviadoAlDia,
    );
    expect(before.single.matches(BatchFilter.enviados), isTrue);

    final edited = withOverrides(created, nombre: 'Ana Maria');
    final saved = await store.saveEditedSentRecord(edited);
    expect(saved.status, SyncStatus.pending);
    expect(saved.nombre, 'Ana Maria');

    // Misma fila: pendiente, acuse intacto (sin copia ni migración).
    final rowAfter = await database.rowById(created.id);
    expect(rowAfter, isNotNull);
    expect(rowAfter!['id'], rowSent['id']);
    expect(rowAfter['created_at'], rowSent['created_at']);
    expect(rowAfter['status'], SyncStatus.pending.name);
    expect(rowAfter['sent_cut_path'], sentCutPath);
    expect(
      rowAfter['pending_path'],
      '${layout.pending.path}/${created.filename}',
    );

    // JSON pendiente restaurado y editado; JSON del corte intacto.
    final pendingRecord = await store.readPendingRecord(
      '${layout.pending.path}/${created.filename}',
    );
    expect(pendingRecord.nombre, 'Ana Maria');
    expect(await sentFile.readAsString(), sentContentBefore);
    final sentDecoded =
        jsonDecode(await sentFile.readAsString()) as Map<String, dynamic>;
    expect(IdcRecord.fromJson(sentDecoded).nombre, 'Ana');

    // Lote tras editar: amarillo y contado como Interno.
    final after = await store.readBatch();
    expect(after, hasLength(1));
    expect(after.single.status, SyncStatus.pending);
    expect(after.single.sentCutPath, sentCutPath);
    expect(
      after.single.syncCheck(syncConfigured: true),
      BatchSyncCheck.enviadoEditadoSinActualizacion,
    );
    expect(
      after.single.syncCheck(syncConfigured: false),
      BatchSyncCheck.ninguna,
    );
    expect(after.single.matches(BatchFilter.interno), isTrue);
    expect(after.single.matches(BatchFilter.enviados), isFalse);
  });

  test(
      'rollback SQLite: restaurar la foto devuelve la fila enviada '
      'exacta', () async {
    final created = await sendOneRecord();
    final rowBefore = await database.rowById(created.id);
    expect(rowBefore, isNotNull);

    await database.transitionSentToPendingPreservingSentCut(
      created.id,
      pendingPath: '${layout.pending.path}/${created.filename}',
    );
    final rowPending = await database.rowById(created.id);
    expect(rowPending!['status'], SyncStatus.pending.name);
    expect(rowPending['sent_cut_path'], rowBefore!['sent_cut_path']);

    await database.restoreRecordRow(rowBefore);
    final rowRestored = await database.rowById(created.id);
    expect(rowRestored, isNotNull);
    expectRowFields(rowRestored!, rowBefore);
    expect(rowRestored['status'], SyncStatus.sent.name);
    expect(rowRestored['pending_path'], isNull);
  });

  test(
      'rollback FileStore: edición inválida deja fila, JSON pendiente '
      'y corte enviado como estaban', () async {
    final created = await sendOneRecord();
    final rowBefore = await database.rowById(created.id);
    expect(rowBefore, isNotNull);
    final sentCutPath = rowBefore!['sent_cut_path'] as String;
    final sentFile = File('$sentCutPath/${created.filename}');
    final sentContentBefore = await sentFile.readAsString();

    // Filename ya no corresponde al id: la orquestación debe rechazar
    // antes de tocar fila o archivos.
    final invalid = withOverrides(created, id: 'registro-distinto');
    await expectLater(
      store.saveEditedSentRecord(invalid),
      throwsStateError,
    );

    final rowAfter = await database.rowById(created.id);
    expect(rowAfter, isNotNull);
    expectRowFields(rowAfter!, rowBefore);
    expect(
      await File('${layout.pending.path}/${created.filename}').exists(),
      isFalse,
    );
    expect(await sentFile.readAsString(), sentContentBefore);

    final batch = await store.readBatch();
    expect(batch.single.status, SyncStatus.sent);
    expect(
      batch.single.syncCheck(syncConfigured: true),
      BatchSyncCheck.enviadoAlDia,
    );
  });
}
