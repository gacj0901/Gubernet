import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory temporaryDirectory;
  late LocalDatabase database;
  late String databasePath;

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('idc-dedupe-test-');
    databasePath =
        '${temporaryDirectory.path}${Platform.pathSeparator}test.sqlite';
    database = await LocalDatabase.open(
      databasePath: databasePath,
      factory: databaseFactoryFfi,
    );
  });

  tearDown(() async {
    await database.close();
    await databaseFactoryFfi.deleteDatabase(databasePath);
    await temporaryDirectory.delete(recursive: true);
  });

  test('marks a match on both identifiers as REVISAR/DUPLICADO_POSIBLE',
      () async {
    await database.registerPending(_record(), 'synthetic/pending-a.json');

    final match = await database.checkIdentityDuplicate(
      jornadaId: 'fixture-jornada',
      dedupeKey: 'fixture-dedupe-b',
      curp: 'CURP_FIXTURE_A',
      claveElector: 'ELECTOR_FIXTURE_A',
    );
    final stored = await database.registerPending(
      _record(id: 'fixture-record-b', dedupeKey: 'fixture-dedupe-b'),
      'synthetic/pending-b.json',
    );

    expect(match, DuplicateMatch.possible);
    expect(stored.estado, EstadoRegistro.revisar);
    expect(stored.motivosRevision, [MotivoRevision.duplicadoPosible]);
  });

  test('rejects a matching dedupe key even when identifiers differ', () async {
    await database.registerPending(_record(), 'synthetic/pending-a.json');

    await expectLater(
      database.registerPending(
        _record(
          id: 'fixture-record-b',
          dedupeKey: 'fixture-dedupe-a',
          curp: 'CURP_FIXTURE_B',
          claveElector: 'ELECTOR_FIXTURE_B',
        ),
        'synthetic/pending-b.json',
      ),
      throwsStateError,
    );
  });

  test('marks a CURP-only match as REVISAR/DUPLICADO_POSIBLE', () async {
    await database.registerPending(_record(), 'synthetic/pending-a.json');

    final match = await database.checkIdentityDuplicate(
      jornadaId: 'fixture-jornada',
      dedupeKey: 'fixture-dedupe-b',
      curp: 'CURP_FIXTURE_A',
      claveElector: 'ELECTOR_FIXTURE_B',
    );
    final stored = await database.registerPending(
      _record(
        id: 'fixture-record-b',
        dedupeKey: 'fixture-dedupe-b',
        claveElector: 'ELECTOR_FIXTURE_B',
      ),
      'synthetic/pending-b.json',
    );

    expect(match, DuplicateMatch.possible);
    expect(stored.estado, EstadoRegistro.revisar);
    expect(stored.motivosRevision, [MotivoRevision.duplicadoPosible]);
  });

  test('marks a voter-key-only match as REVISAR/DUPLICADO_POSIBLE', () async {
    await database.registerPending(_record(), 'synthetic/pending-a.json');

    final match = await database.checkIdentityDuplicate(
      jornadaId: 'fixture-jornada',
      dedupeKey: 'fixture-dedupe-b',
      curp: 'CURP_FIXTURE_B',
      claveElector: 'ELECTOR_FIXTURE_A',
    );
    final stored = await database.registerPending(
      _record(
        id: 'fixture-record-b',
        dedupeKey: 'fixture-dedupe-b',
        curp: 'CURP_FIXTURE_B',
      ),
      'synthetic/pending-b.json',
    );

    expect(match, DuplicateMatch.possible);
    expect(stored.estado, EstadoRegistro.revisar);
    expect(stored.motivosRevision, [MotivoRevision.duplicadoPosible]);
  });

  test('returns none when neither identity nor dedupe key matches', () async {
    await database.registerPending(_record(), 'synthetic/pending-a.json');

    final match = await database.checkIdentityDuplicate(
      jornadaId: 'fixture-jornada',
      dedupeKey: 'fixture-dedupe-c',
      curp: 'CURP_FIXTURE_C',
      claveElector: 'ELECTOR_FIXTURE_C',
    );

    expect(match, DuplicateMatch.none);
    final stored = await database.registerPending(
      _record(
        id: 'fixture-record-c',
        dedupeKey: 'fixture-dedupe-c',
        curp: 'CURP_FIXTURE_C',
        claveElector: 'ELECTOR_FIXTURE_C',
      ),
      'synthetic/pending-c.json',
    );
    expect(stored.estado, EstadoRegistro.pendiente);
    expect(stored.motivosRevision, isEmpty);
  });
}

IdcRecord _record({
  String id = 'fixture-record-a',
  String dedupeKey = 'fixture-dedupe-a',
  String curp = 'CURP_FIXTURE_A',
  String claveElector = 'ELECTOR_FIXTURE_A',
}) =>
    IdcRecord(
      id: id,
      jornadaId: 'fixture-jornada',
      nombre: 'FIXTURE',
      paterno: 'PERSONA',
      materno: '',
      fechaNacimiento: DateTime.utc(2000, 1, 1),
      municipioInegi: '00000',
      filenameStem: id,
      filename: '$id.json',
      dedupeKey: dedupeKey,
      createdAt: DateTime.utc(2026, 1, 1),
      curp: curp,
      claveElector: claveElector,
    );
