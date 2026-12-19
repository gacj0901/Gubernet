import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/local_backup_service.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(sqfliteFfiInit);

  late Directory temporaryDirectory;
  final databases = <LocalDatabase>[];
  final databasePaths = <String>[];

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('idc-backup-test-');
    databases.clear();
    databasePaths.clear();
  });

  tearDown(() async {
    for (final database in databases) {
      await database.close();
    }
    for (final path in databasePaths) {
      await databaseFactoryFfi.deleteDatabase(path);
    }
    await temporaryDirectory.delete(recursive: true);
  });

  test('restores synthetic records, relative paths, JSON, and image bytes',
      () async {
    final sourceLayout = StorageLayout.forTesting(
      Directory(
          '${temporaryDirectory.path}${Platform.pathSeparator}source-data'),
    );
    await sourceLayout.pending.create(recursive: true);
    await sourceLayout.sent.create(recursive: true);
    final sourceDatabase = await _openDatabase(
      'source.sqlite',
      temporaryDirectory,
      databases,
      databasePaths,
    );
    final record = _fixtureRecord();
    final jsonFile = File('${sourceLayout.pending.path}/${record.filename}');
    final imageFile = File(
      '${sourceLayout.pending.path}/${record.sourceImageFilename}',
    );
    await jsonFile.writeAsString(jsonEncode(record.toJson()), flush: true);
    final imageFixture = [80, 78, 71, 13, 10, 26, 10, 0, 1, 2, 3];
    await imageFile.writeAsBytes(imageFixture, flush: true);
    await sourceDatabase.registerPending(record, jsonFile.path);

    final backup = File('${temporaryDirectory.path}/fixture-backup.zip');
    await LocalBackupService(
      database: sourceDatabase,
      layout: sourceLayout,
    ).exportTo(backup);

    final decoded =
        ZipDecoder().decodeBytes(await backup.readAsBytes(), verify: true);
    expect(decoded.find('idc-backup.json'), isNotNull);
    expect(decoded.find('files/01_PENDIENTES/${record.filename}'), isNotNull);
    expect(
      decoded.find('files/01_PENDIENTES/${record.sourceImageFilename}'),
      isNotNull,
    );

    final restoredLayout = StorageLayout.forTesting(
      Directory(
          '${temporaryDirectory.path}${Platform.pathSeparator}restored-data'),
    );
    final restoredDatabase = await _openDatabase(
      'restored.sqlite',
      temporaryDirectory,
      databases,
      databasePaths,
    );
    final restoreService = LocalBackupService(
      database: restoredDatabase,
      layout: restoredLayout,
    );
    await restoreService.restoreFrom(backup);

    expect(await restoredDatabase.containsId(record.id), isTrue);
    final rows = await restoredDatabase.recordsForBackup();
    expect(rows, hasLength(1));
    expect(
        rows.single['pending_path'], jsonFileFor(restoredLayout, record).path);
    expect(
      await File('${restoredLayout.pending.path}/${record.filename}').exists(),
      isTrue,
    );
    expect(
      await File('${restoredLayout.pending.path}/${record.sourceImageFilename}')
          .readAsBytes(),
      imageFixture,
    );
    final restoredJson = jsonDecode(
      await File('${restoredLayout.pending.path}/${record.filename}')
          .readAsString(),
    ) as Map<String, dynamic>;
    expect(IdcRecord.fromJson(restoredJson).id, record.id);

    await expectLater(restoreService.restoreFrom(backup), throwsStateError);
    expect(await restoredDatabase.containsId(record.id), isTrue);
  });
}

Future<LocalDatabase> _openDatabase(
  String filename,
  Directory temporaryDirectory,
  List<LocalDatabase> databases,
  List<String> databasePaths,
) async {
  final path = '${temporaryDirectory.path}${Platform.pathSeparator}$filename';
  databasePaths.add(path);
  final database = await LocalDatabase.open(
    databasePath: path,
    factory: databaseFactoryFfi,
  );
  databases.add(database);
  return database;
}

File jsonFileFor(StorageLayout layout, IdcRecord record) =>
    File(p.normalize(p.join(layout.pending.path, record.filename)));

IdcRecord _fixtureRecord() => IdcRecord(
      id: 'fixture-record',
      jornadaId: 'fixture-jornada',
      nombre: 'FIXTURE',
      paterno: 'PERSONA',
      materno: '',
      fechaNacimiento: DateTime.utc(2000, 1, 1),
      municipioInegi: '00000',
      filenameStem: 'fixture-record',
      filename: 'fixture-record.json',
      dedupeKey: 'fixture-dedupe-key',
      createdAt: DateTime.utc(2026, 1, 1),
      sourceImageFilename: 'fixture-record.png',
      curp: 'CURP_FIXTURE_A',
      claveElector: 'ELECTOR_FIXTURE_A',
    );
