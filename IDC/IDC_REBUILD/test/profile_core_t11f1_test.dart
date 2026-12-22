import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/local_backup_service.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:idc_rebuild/core/storage/profile_registry.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// T11f1 — núcleo de perfiles y carpetas (sin UI; el acceso y Opciones
/// van en f2). Directorios temporales, sin datos reales.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  const registry = ProfileRegistry();
  late Directory tempRoot;
  late StorageLayout globalLayout;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('idc-t11f1-');
    globalLayout = StorageLayout.forTesting(Directory('${tempRoot.path}/IDC'));
    await globalLayout.root.create(recursive: true);
    await globalLayout.pending.create(recursive: true);
    await globalLayout.sent.create(recursive: true);
    await globalLayout.profilesRoot.create(recursive: true);
  });

  tearDown(() async {
    // En Windows una base FFI abierta retiene su archivo un instante;
    // el teardown no debe tumbar la prueba por el temporal.
    if (await tempRoot.exists()) {
      try {
        await tempRoot.delete(recursive: true);
      } catch (_) {
        // Se limpia en el siguiente arranque del sistema operativo.
      }
    }
  });

  Future<FileStore> storeFor(
    StorageLayout layout, {
    required String dbName,
  }) async {
    final db = await LocalDatabase.open(
      databasePath: '${tempRoot.path}/$dbName.sqlite',
      factory: databaseFactoryFfi,
    );
    return FileStore(layout, db);
  }

  Future<IdcRecord> capture(
    FileStore store, {
    required String nombre,
    required String paterno,
    String? sourceImagePath,
  }) =>
      store.createPending(
        jornadaId: 'jornada-t11f1',
        nombre: nombre,
        paterno: paterno,
        materno: 'Prueba',
        fechaNacimiento: DateTime(1990, 5, 17),
        municipioInegi: '09001',
        sourceImagePath: sourceImagePath,
      );

  test(
      'id-interno: determinista, sin separadores ni «..», nunca el '
      'identificador tal cual, sin colisiones por mayúsculas/acentos/espacios',
      () {
    final ids = <String, String>{};
    for (final identifier in [
      '../x',
      'Juan Pérez',
      'JUAN PÉREZ',
      'juan perez',
      'juan-perez',
      'Espacio Uno',
      'espacio-uno',
      'ÑOÑO ÁÉÍ',
      'a/b',
      r'a\b',
      '...',
      '  con espacios  ',
    ]) {
      final internal = StorageLayout.internalIdForIdentifier(identifier);
      final internal2 = StorageLayout.internalIdForIdentifier(identifier);
      expect(internal, internal2, reason: 'determinista: $identifier');
      expect(internal, isNot(identifier.trim()),
          reason: 'nunca el identificador tal cual: $identifier');
      expect(internal, isNot(contains('/')));
      expect(internal, isNot(contains(r'\')));
      expect(internal, isNot(contains('..')));
      expect(internal, isNot(startsWith('.')));
      expect(internal, matches(RegExp(r'^[a-z0-9][a-z0-9-]*$')),
          reason: 'solo segmentos seguros: $identifier → $internal');
      ids[identifier] = internal;
    }
    // Solo difieren en mayúsculas, acentos o espacios: no colisionan.
    final values = ids.values.toList();
    expect(values.toSet(), hasLength(values.length));
    expect(
      StorageLayout.internalIdForIdentifier('JUAN'),
      isNot(StorageLayout.internalIdForIdentifier('juan')),
    );
    expect(
      StorageLayout.internalIdForIdentifier('José'),
      isNot(StorageLayout.internalIdForIdentifier('Jose')),
    );
    expect(
      StorageLayout.internalIdForIdentifier('con espacios'),
      isNot(StorageLayout.internalIdForIdentifier('con-espacios')),
    );
  });

  test(
      'identificadores adversarios no escapan de profiles/ y cada uno '
      'tiene su carpeta propia', () async {
    final created = DateTime.utc(2026, 12, 20, 8);
    for (final identifier in [
      '../x',
      'Juan Pérez',
      'JUAN PÉREZ',
      'Espacio Uno',
      'espacio-uno',
    ]) {
      await registry.register(globalLayout, identifier, now: created);
      final dir = globalLayout.profileDirectory(identifier);
      final absProfiles = p.normalize(globalLayout.profilesRoot.absolute.path);
      final absDir = p.normalize(dir.absolute.path);
      expect(p.isWithin(absProfiles, absDir), isTrue,
          reason: '$identifier debe vivir dentro de profiles/');
      expect(await dir.exists(), isTrue);
      // Misma estructura completa para cualquier identificador.
      for (final sub in [
        StorageLayout.pendingName,
        StorageLayout.sentName,
        StorageLayout.imagesName,
        StorageLayout.backupsName,
        StorageLayout.acksName,
      ]) {
        expect(await Directory('${dir.path}/$sub').exists(), isTrue,
            reason: '$identifier/$sub');
      }
    }
    final children = await globalLayout.profilesRoot.list().toList();
    expect(children, hasLength(5));
    // Nada escapó a la raíz global.
    expect(await Directory('${tempRoot.path}/x').exists(), isFalse);
    expect(p.normalize(globalLayout.profileDirectory('../x').parent.path),
        p.normalize(globalLayout.profilesRoot.absolute.path));
  });

  test(
      'dos perfiles: registros, imágenes y respaldos separados y cero '
      'mezcla al cambiar el activo (stores reales)', () async {
    final created = DateTime.utc(2026, 12, 20, 8);
    final first =
        await registry.register(globalLayout, 'espacio-uno', now: created);
    final second =
        await registry.register(globalLayout, 'espacio-dos', now: created);
    expect(first.type, LocalProfileType.local);
    expect(second.type, LocalProfileType.local);

    final layoutOne = await registry.layoutFor(globalLayout, 'espacio-uno');
    final layoutTwo = await registry.layoutFor(globalLayout, 'espacio-dos');
    final storeOne = await storeFor(layoutOne, dbName: 'uno');
    final storeTwo = await storeFor(layoutTwo, dbName: 'dos');

    final uno = await capture(storeOne, nombre: 'Uno', paterno: 'Primero');
    final dos = await capture(storeTwo, nombre: 'Dos', paterno: 'Segundo');

    // Cada ficha en su carpeta propia; la imagen de captura va a imagenes/.
    expect(await File('${layoutOne.pending.path}/${uno.filename}').exists(),
        isTrue);
    expect(await File('${layoutTwo.pending.path}/${uno.filename}').exists(),
        isFalse);
    expect(await File('${layoutOne.pending.path}/${dos.filename}').exists(),
        isFalse);
    expect(await File('${layoutTwo.pending.path}/${dos.filename}').exists(),
        isTrue);
    expect(uno.sourceImageFilename, isNull);
    expect(layoutOne.images.path, contains('imagenes'));
    expect(layoutOne.backupsDirectory.path, contains('respaldos'));

    // Respaldos Excel por puerto dentro de cada perfil, generados desde
    // el lote de cada store: cero mezcla.
    await storeOne.database.close();
    await storeTwo.database.close();
    final storeOneB = await storeFor(layoutOne, dbName: 'uno');
    final storeTwoB = await storeFor(layoutTwo, dbName: 'dos');
    final batchOne = await storeOneB.readBatch();
    final batchTwo = await storeTwoB.readBatch();
    expect(batchOne.single.record.id, uno.id);
    expect(batchTwo.single.record.id, dos.id);

    // Cambiar el activo persiste y el layout resuelto cambia de carpeta.
    await registry.setActive(globalLayout, 'espacio-uno', now: created);
    final activeOne = await registry.activeLayout(globalLayout);
    expect(activeOne!.profileIdentifier, 'espacio-uno');
    expect(activeOne.root.path, layoutOne.root.path);
    await registry.setActive(globalLayout, 'espacio-dos', now: created);
    final activeTwo = await registry.activeLayout(globalLayout);
    expect(activeTwo!.profileIdentifier, 'espacio-dos');
    expect(activeTwo.root.path, layoutTwo.root.path);
    expect(activeTwo.root.path, isNot(activeOne.root.path));

    // Un archivo escrito por el store del segundo perfil no aparece en
    // el primero al releer su lote.
    final againOne = await storeOneB.readBatch();
    expect(againOne.map((e) => e.record.id), [uno.id]);
    await storeOneB.database.close();
    await storeTwoB.database.close();
  });

  test(
      'perfil tipo gubernet simulado (sin red ni contraseña): carpeta '
      'propia, misma estructura, cero mezcla con un local', () async {
    final created = DateTime.utc(2026, 12, 21, 10);
    await registry.register(globalLayout, 'espacio-local', now: created);
    // Simulado, sin red ni contraseña: solo el tipo en el registro.
    final gov = await registry.register(
      globalLayout,
      'usuario-gubernet',
      type: LocalProfileType.gubernet,
      now: created,
    );
    expect(gov.type, LocalProfileType.gubernet);

    final govLayout =
        await registry.layoutFor(globalLayout, 'usuario-gubernet');
    final localLayout = await registry.layoutFor(globalLayout, 'espacio-local');
    for (final layout in [govLayout, localLayout]) {
      expect(await layout.pending.exists(), isTrue);
      expect(await layout.sent.exists(), isTrue);
      expect(await layout.images.exists(), isTrue);
      expect(await layout.backupsDirectory.exists(), isTrue);
      expect(await layout.acksDirectory.exists(), isTrue);
      expect(layout.configFile.path, contains('${layout.root.path}/'));
      expect(layout.databaseFile.path, contains('${layout.root.path}/'));
    }
    expect(govLayout.root.path, isNot(localLayout.root.path));

    final storeGov = await storeFor(govLayout, dbName: 'gov');
    final storeLocal = await storeFor(localLayout, dbName: 'local');
    final govRecord =
        await capture(storeGov, nombre: 'Gov', paterno: 'Simulado');
    expect((await storeGov.readBatch()).single.record.id, govRecord.id);
    expect(await storeLocal.readBatch(), isEmpty);
    expect(
        await File('${localLayout.pending.path}/${govRecord.filename}')
            .exists(),
        isFalse);

    // Ni la base, ni la configuración, ni los acuses se mezclan.
    await File(govLayout.configFile.path).writeAsString('{"k":"gov"}');
    expect(await localLayout.configFile.exists(), isFalse);
    await File(govLayout.ackFile('puerto-1').path).writeAsString('{}');
    expect(await localLayout.ackFile('puerto-1').exists(), isFalse);
    expect(govLayout.excelBackupFile('puerto-1').path,
        contains('profiles/${govLayout.profileIdentifier}'));
    await storeGov.database.close();
    await storeLocal.database.close();
  });

  test(
      'migración idempotente: conteos verificados, origen conservado '
      'hasta verificar y doble corrida sin duplicar ni perder', () async {
    // Datos sin perfil en el layout global: 2 registros, 1 imagen en
    // pendientes, 1 corte enviado con su ficha, 1 PNG de respaldo
    // histórico fuera de la raíz y 1 configuración.
    final legacyDbPath = '${tempRoot.path}/legacy.sqlite';
    final legacyDb = await LocalDatabase.open(
      databasePath: legacyDbPath,
      factory: databaseFactoryFfi,
    );
    final legacyStore = FileStore(globalLayout, legacyDb);
    final recA = await capture(legacyStore, nombre: 'Legado', paterno: 'Uno');
    final recB = await capture(legacyStore, nombre: 'Legado', paterno: 'Dos');
    // Corte enviado legado con su ficha dentro.
    final cutDir =
        Directory('${globalLayout.sent.path}/2026-12-20-corte-legado');
    await cutDir.create(recursive: true);
    await File('${cutDir.path}/legado-corte.json')
        .writeAsString(jsonEncode({'id': 'legado-corte'}));
    // Respaldo Excel histórico (fuera de la raíz global).
    final backupHistorico =
        File('${globalLayout.root.parent.path}/respaldo_local.xlsx');
    await backupHistorico.writeAsString('xlsx-historico');
    await File(globalLayout.configFile.path).writeAsString('{"k":"v"}');
    await legacyDb.close();

    final report = await registry.migrateLegacyData(
      globalLayout,
      'primer-espacio',
      legacyDatabaseFile: File(legacyDbPath),
    );
    expect(report.recordsBefore, report.recordsAfter);
    expect(report.recordsBefore, greaterThanOrEqualTo(3));
    expect(report.imagesBefore, report.imagesAfter);
    expect(report.backupsBefore, report.backupsAfter);
    expect(report.backupsBefore, 1);

    // Todo aterrizó en la carpeta del perfil.
    final profileLayout =
        await registry.layoutFor(globalLayout, 'primer-espacio');
    expect(
        await File('${profileLayout.pending.path}/${recA.filename}').exists(),
        isTrue);
    expect(
        await File('${profileLayout.pending.path}/${recB.filename}').exists(),
        isTrue);
    expect(
        await File(
                '${profileLayout.sent.path}/2026-12-20-corte-legado/legado-corte.json')
            .exists(),
        isTrue);
    expect(await profileLayout.databaseFile.exists(), isTrue);
    expect(await profileLayout.configFile.exists(), isTrue);
    expect(
        await File('${profileLayout.backupsDirectory.path}/respaldo_local.xlsx')
            .exists(),
        isTrue);

    // El origen se conservó hasta verificar y ya se retiró.
    expect(await globalLayout.pending.list().toList(), isEmpty);
    expect(await backupHistorico.exists(), isFalse);
    expect(await File(legacyDbPath).exists(), isFalse);

    // Las rutas de la base migrada se reescriben a la carpeta del perfil
    // y el lote se lee desde ahí.
    final migratedDb = await LocalDatabase.open(
      databasePath: profileLayout.databaseFile.path,
      factory: databaseFactoryFfi,
    );
    final rewritten = await migratedDb.rewriteRecordPaths(
      oldRoot: globalLayout.globalRoot.path,
      newRoot: profileLayout.root.path,
    );
    expect(rewritten, 2);
    final migratedStore = FileStore(profileLayout, migratedDb);
    final batch = await migratedStore.readBatch();
    expect(batch.map((e) => e.record.id), containsAll([recA.id, recB.id]));

    // Segunda corrida: no duplica ni pierde.
    final second = await registry.migrateLegacyData(
      globalLayout,
      'primer-espacio',
      legacyDatabaseFile: File(legacyDbPath),
    );
    expect(second.recordsBefore, second.recordsAfter);
    expect(second.recordsBefore, report.recordsAfter);
    expect(second.backupsBefore, second.backupsAfter);
    final afterSecond = await migratedStore.readBatch();
    expect(afterSecond, hasLength(batch.length));
  });

  test('perfil activo persiste al reabrir el registro', () async {
    final created = DateTime.utc(2026, 12, 20, 8);
    await registry.register(globalLayout, 'espacio-uno', now: created);
    await registry.setActive(globalLayout, 'espacio-uno', now: created);

    // Reapertura: registro nuevo sobre el mismo layout en disco.
    const reopened = ProfileRegistry();
    expect(await reopened.activeIdentifier(globalLayout), 'espacio-uno');
    final profiles = await reopened.list(globalLayout);
    expect(profiles.single.identifier, 'espacio-uno');
    final reopenedLayout = await reopened.activeLayout(globalLayout);
    expect(reopenedLayout!.profileIdentifier, 'espacio-uno');
    expect(await reopenedLayout.pending.exists(), isTrue);
  });

  test(
      'borrar elimina registro y carpeta; el otro espacio queda intacto '
      'y borrar el activo limpia la sesión', () async {
    final created = DateTime.utc(2026, 12, 20, 8);
    await registry.register(globalLayout, 'espacio-uno', now: created);
    await registry.register(globalLayout, 'espacio-dos', now: created);
    await registry.setActive(globalLayout, 'espacio-uno', now: created);

    final layoutOne = await registry.layoutFor(globalLayout, 'espacio-uno');
    final layoutTwo = await registry.layoutFor(globalLayout, 'espacio-dos');
    await File('${layoutOne.pending.path}/uno.json').writeAsString('uno');
    await File('${layoutTwo.pending.path}/dos.json')
        .writeAsString('dos-intacto');

    await registry.deleteProfile(globalLayout, 'espacio-uno');

    expect(
      (await registry.list(globalLayout)).map((profile) => profile.identifier),
      ['espacio-dos'],
    );
    expect(await layoutOne.root.exists(), isFalse);
    expect(await layoutTwo.root.exists(), isTrue);
    expect(
      await File('${layoutTwo.pending.path}/dos.json').readAsString(),
      'dos-intacto',
    );
    expect(await globalLayout.sessionFile.exists(), isFalse);
    expect(await registry.activeIdentifier(globalLayout), isNull);
    expect(await registry.activeLayout(globalLayout), isNull);
  });

  test(
      'sin perfil activo el layout global conserva el comportamiento '
      'actual (primera vez)', () async {
    expect(globalLayout.hasActiveProfile, isFalse);
    expect(globalLayout.root.path, globalLayout.globalRoot.path);
    expect(globalLayout.images.path, globalLayout.pending.path);
    expect(globalLayout.excelProtectedRoot, globalLayout.root);
    expect(await registry.activeLayout(globalLayout), isNull);
    final store = await storeFor(globalLayout, dbName: 'global');
    final record = await capture(store, nombre: 'Global', paterno: 'Uno');
    await store.database.close();
    expect(
        await File('${globalLayout.pending.path}/${record.filename}').exists(),
        isTrue);
  });

  test(
      'respaldo ZIP dentro de un perfil: exporta y restaura sin salir '
      'de su carpeta', () async {
    final created = DateTime.utc(2026, 12, 20, 8);
    await registry.register(globalLayout, 'espacio-uno', now: created);
    final profileLayout = await registry.layoutFor(globalLayout, 'espacio-uno');
    final store = await storeFor(profileLayout, dbName: 'uno');
    final record = await capture(store, nombre: 'Zip', paterno: 'Uno');
    final backupService =
        LocalBackupService(database: store.database, layout: profileLayout);

    final zipPath = '${tempRoot.path}/respaldo-perfil.zip';
    await backupService.exportTo(File(zipPath));
    expect(await File(zipPath).exists(), isTrue);
    final decoded = await File(zipPath).readAsBytes();
    expect(decoded, isNotEmpty);

    // Restaurar en otro perfil vacio con la misma estructura: su carpeta
    // recibe los archivos y su base vacia la fila, sin tocar el origen.
    await registry.register(globalLayout, 'espacio-vacio', now: created);
    final emptyLayout = await registry.layoutFor(globalLayout, 'espacio-vacio');
    final emptyDb = await LocalDatabase.open(
      databasePath: '${tempRoot.path}/uno-restaurada.sqlite',
      factory: databaseFactoryFfi,
    );
    final restoreService =
        LocalBackupService(database: emptyDb, layout: emptyLayout);
    await restoreService.restoreFrom(File(zipPath));
    final rows = await emptyDb.batchRows();
    expect(rows.single['id'], record.id);
    // La ruta restaurada vive dentro de la carpeta del perfil destino.
    expect(rows.single['pending_path'], contains('profiles'));
    expect(
        rows.single['pending_path'], isNot(contains(profileLayout.root.path)));
    // El perfil origen conserva su ficha intacta.
    expect(
        await File('${profileLayout.pending.path}/${record.filename}').exists(),
        isTrue);
  });
}
