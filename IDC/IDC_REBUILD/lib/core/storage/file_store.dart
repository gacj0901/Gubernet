import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:path/path.dart' as p;
import 'package:synchronized/synchronized.dart';

import '../batch/batch_mapper.dart';
import '../models/idc_record.dart';
import '../naming/dedupe_key.dart';
import '../naming/filename_builder.dart';
import 'local_database.dart';
import 'storage_layout.dart';

class FileStore {
  FileStore(this.layout, this.database);

  final StorageLayout layout;
  final LocalDatabase database;
  final _storageLock = Lock();

  Future<List<FileSystemEntity>> listPending() async =>
      (await layout.pending.list(followLinks: false).toList())
          .where((entity) =>
              entity is File && entity.path.toLowerCase().endsWith('.json'))
          .toList();

  Future<IdcRecord> readPendingRecord(String path) async {
    final file = File(path);
    if (!await file.exists() || !file.path.toLowerCase().endsWith('.json')) {
      throw StateError('No existe un registro pendiente válido.');
    }
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Registro JSON inválido.');
    }
    return IdcRecord.fromJson(decoded);
  }

  Future<List<IdcRecord>> readAllPendingRecords() async {
    final files = await listPending();
    final records = <IdcRecord>[];
    for (final file in files) {
      records.add(await readPendingRecord(file.path));
    }
    return records;
  }

  Future<List<Directory>> listSentCuts() async => (await layout.sent
          .list(followLinks: false)
          .where((entity) => entity is Directory)
          .toList())
      .whereType<Directory>()
      .toList();

  Future<IdcRecord> createPending({
    required String jornadaId,
    required String nombre,
    required String paterno,
    required String materno,
    required DateTime fechaNacimiento,
    required String municipioInegi,
    String? curp,
    String? claveElector,
    String? sourceImagePath,
    String? numeroTelefonico,
    String? calle,
    String? numeroDomicilio,
    String? colonia,
    String? cp,
    String? seccion,
    String? municipio,
    String? referente,
    Vinculo vinculo = Vinculo.simpatizante,
    OrigenCaptura origenCaptura = OrigenCaptura.credencial,
  }) async {
    return _storageLock.synchronized(() async {
      final createdAt = DateTime.now();
      final personStem = FilenameBuilder.buildStem(
        nombres: nombre,
        paterno: paterno,
        materno: materno,
        fechaNacimiento: fechaNacimiento,
        municipioResidencia: municipio ?? '',
      );
      final dedupe = DedupeKey.fromIdentity(
        jornadaId: jornadaId,
        nombres: nombre,
        paterno: paterno,
        materno: materno,
        fechaNacimiento: fechaNacimiento,
        municipioInegi: municipioInegi,
        curp: curp,
        claveElector: claveElector,
      );

      if (await database.isDuplicate(jornadaId, dedupe)) {
        throw StateError('Registro duplicado dentro de esta jornada.');
      }

      final file = await _uniquePendingFile(personStem);
      final fileName = file.uri.pathSegments.last;
      final id =
          fileName.replaceFirst(RegExp(r'\.json$', caseSensitive: false), '');
      String? sourceImageFilename;
      File? copiedImage;
      if (sourceImagePath != null) {
        final source = File(sourceImagePath);
        if (await source.exists()) {
          sourceImageFilename = '$id.png';
          copiedImage = await _copyAsPng(
            source,
            '${layout.images.path}/$sourceImageFilename',
          );
        }
      }

      final record = IdcRecord(
        id: id,
        jornadaId: jornadaId,
        nombre: nombre,
        paterno: paterno,
        materno: materno,
        fechaNacimiento: fechaNacimiento,
        municipioInegi: municipioInegi,
        filenameStem: id,
        filename: fileName,
        dedupeKey: dedupe,
        createdAt: createdAt,
        vinculo: vinculo,
        origenCaptura: origenCaptura,
        curp: curp,
        claveElector: claveElector,
        sourceImageFilename: sourceImageFilename,
        numeroTelefonico: numeroTelefonico,
        calle: calle,
        numeroDomicilio: numeroDomicilio,
        colonia: colonia,
        cp: cp,
        seccion: seccion,
        municipio: municipio,
        referente: referente,
      );
      await _writeJson(file, record.toJson());
      try {
        await database.registerPending(record, file.path);
      } catch (_) {
        await file.delete();
        if (copiedImage != null && await copiedImage.exists()) {
          await copiedImage.delete();
        }
        rethrow;
      }
      return record;
    });
  }

  /// T09a: reescribe el JSON pendiente con el registro editado y actualiza
  /// su fila SQLite. Orden JSON → BD; si la BD falla, se restaura el JSON
  /// previo (rollback) para que ficha y fila nunca queden en estados
  /// distintos. No reescribe stem, filename ni id.
  Future<IdcRecord> saveEditedRecord(IdcRecord record) =>
      _storageLock.synchronized(() => _saveEditedRecordLocked(record));

  /// Cuerpo de [saveEditedRecord] sin adquirir el lock: lo reutiliza la
  /// transición enviado→editado, que ya corre bajo el mismo lock.
  Future<IdcRecord> _saveEditedRecordLocked(IdcRecord record) async {
    final file = File('${layout.pending.path}/${record.filename}');
    if (!await file.exists()) {
      throw StateError('No existe el registro pendiente: ${record.filename}');
    }
    final previous = await file.readAsString();
    await _writeJson(file, record.toJson());
    try {
      await database.updateEditedRecord(record);
    } catch (_) {
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(previous, flush: true);
      await temp.rename(file.path);
      rethrow;
    }
    return record;
  }

  /// T09b1: lectura unificada del lote desde las filas de la BD
  /// (`batchRows`: pendientes y enviados). El JSON se lee desde
  /// `pending_path` cuando la fila está pendiente y desde el corte
  /// enviado (`sent_cut_path`) cuando está enviada, pero el
  /// [BatchEntry] conserva el status de la BD, no el del JSON.
  Future<List<BatchEntry>> readBatch() async {
    final rows = await database.batchRows();
    final entries = <BatchEntry>[];
    for (final row in rows) {
      final id = row['id'];
      if (id is! String || id.trim().isEmpty) {
        throw StateError('Fila del lote sin id válido.');
      }
      final status = _statusFromRow(row['status'], id);
      final pendingPath = _stringOrNull(row['pending_path']);
      final sentCutPath = _stringOrNull(row['sent_cut_path']);
      final jsonPath = _batchJsonPath(
        id: id,
        status: status,
        pendingPath: pendingPath,
        sentCutPath: sentCutPath,
      );
      if (jsonPath == null) {
        throw StateError('El registro $id no tiene JSON localizable '
            '(pending_path y sent_cut_path vacíos).');
      }
      final file = File(jsonPath);
      if (!await file.exists()) {
        throw StateError('No existe el JSON del registro $id: $jsonPath');
      }
      final record = await readPendingRecord(jsonPath);
      if (record.id != id) {
        throw StateError('La identidad del JSON no coincide con la fila: $id');
      }
      entries.add(
        BatchEntry(
          record: record,
          status: status,
          pendingPath: pendingPath,
          sentCutPath: sentCutPath,
        ),
      );
    }
    return entries;
  }

  /// T09b1: edición de un registro YA ENVIADO, bajo lock y en la misma
  /// fila (sin copia ni migración):
  ///
  /// 1. Foto de la fila enviada con `rowById` + validaciones previas
  ///    (status `sent`, acuse presente, JSON del corte legible y con la
  ///    misma identidad, sin JSON pendiente previo).
  /// 2. Restaura una COPIA del JSON enviado a `pending/` (el archivo del
  ///    corte nunca se mueve ni se toca).
  /// 3. Transición BD `sent → pending` conservando `sent_cut_path`.
  /// 4. Aplica la edición con la misma lógica de [saveEditedRecord]
  ///    (JSON → BD con rollback del JSON si la BD falla).
  ///
  /// Ante cualquier falla posterior al paso 2, rollback completo:
  /// restaura la fila fotografiada con `restoreRecordRow`, retira el
  /// JSON restaurado de `pending/` y deja el enviado intacto. Si el
  /// propio rollback falla, se reporta explícitamente.
  Future<IdcRecord> saveEditedSentRecord(IdcRecord edited) async {
    return _storageLock.synchronized(() async {
      final id = edited.id;
      if (id.trim().isEmpty || edited.filename != '$id.json') {
        throw StateError('Nombre de registro no válido: ${edited.filename}');
      }
      final rowBefore = await database.rowById(id);
      if (rowBefore == null) {
        throw StateError('SQLite no encontró el registro enviado: $id');
      }
      if (rowBefore['status'] != SyncStatus.sent.name) {
        throw StateError('El registro $id no está enviado; no aplica '
            'la edición de enviado.');
      }
      final sentCut = _stringOrNull(rowBefore['sent_cut_path']);
      if (sentCut == null) {
        throw StateError('El registro $id no conserva acuse de envío '
            '(sent_cut_path vacío).');
      }
      final sentJsonPath = sentCut.toLowerCase().endsWith('.json')
          ? sentCut
          : '$sentCut/${edited.filename}';
      final sentFile = File(sentJsonPath);
      if (!await sentFile.exists()) {
        throw StateError(
            'No existe el JSON enviado del registro $id: $sentJsonPath');
      }
      final sentContent = await sentFile.readAsString();
      final decoded = jsonDecode(sentContent);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Registro JSON inválido.');
      }
      final sentRecord = IdcRecord.fromJson(decoded);
      if (sentRecord.id != id || sentRecord.filename != edited.filename) {
        throw StateError('La identidad del JSON enviado no coincide: $id');
      }
      final pendingFile = File('${layout.pending.path}/${edited.filename}');
      if (await pendingFile.exists()) {
        throw StateError('Ya existe un JSON pendiente para este registro: '
            '${edited.filename}');
      }
      // El id/filename se conservan; solo el status del JSON pasa a
      // pendiente porque la fila manda.
      final pending = IdcRecord(
        id: edited.id,
        jornadaId: edited.jornadaId,
        nombre: edited.nombre,
        paterno: edited.paterno,
        materno: edited.materno,
        fechaNacimiento: edited.fechaNacimiento,
        municipioInegi: edited.municipioInegi,
        filenameStem: edited.filenameStem,
        filename: edited.filename,
        dedupeKey: edited.dedupeKey,
        createdAt: edited.createdAt,
        status: SyncStatus.pending,
        vinculo: edited.vinculo,
        origenCaptura: edited.origenCaptura,
        estado: edited.estado,
        motivosRevision: edited.motivosRevision,
        curp: edited.curp,
        claveElector: edited.claveElector,
        sourceImageFilename: edited.sourceImageFilename,
        numeroTelefonico: edited.numeroTelefonico,
        calle: edited.calle,
        numeroDomicilio: edited.numeroDomicilio,
        colonia: edited.colonia,
        cp: edited.cp,
        seccion: edited.seccion,
        municipio: edited.municipio,
        referente: edited.referente,
        estadoNacimiento: edited.estadoNacimiento,
        imagenReverso: edited.imagenReverso,
        zonaTelefono: edited.zonaTelefono,
      );

      var pendingWriteAttempted = false;
      var transitioned = false;
      try {
        pendingWriteAttempted = true;
        final temp = File('${pendingFile.path}.tmp');
        await temp.writeAsString(sentContent, flush: true);
        await temp.rename(pendingFile.path);
        await database.transitionSentToPendingPreservingSentCut(
          id,
          pendingPath: pendingFile.path,
        );
        transitioned = true;
        return await _saveEditedRecordLocked(pending);
      } catch (_) {
        Object? rollbackError;
        if (transitioned) {
          try {
            await database.restoreRecordRow(rowBefore);
          } catch (error) {
            rollbackError = error;
          }
        }
        if (pendingWriteAttempted) {
          try {
            if (await pendingFile.exists()) await pendingFile.delete();
          } catch (error) {
            rollbackError ??= error;
          }
          try {
            final temp = File('${pendingFile.path}.tmp');
            if (await temp.exists()) await temp.delete();
          } catch (error) {
            rollbackError ??= error;
          }
        }
        if (rollbackError != null) {
          throw StateError('Falló la edición del enviado $id y el '
              'rollback quedó incompleto: $rollbackError. Revisar '
              'manualmente la fila y pending/; el JSON del corte '
              'enviado no se movió.');
        }
        rethrow;
      }
    });
  }

  SyncStatus _statusFromRow(Object? raw, String id) {
    for (final status in SyncStatus.values) {
      if (status.name == raw) return status;
    }
    throw StateError('Status desconocido en la fila $id: $raw');
  }

  String? _stringOrNull(Object? raw) =>
      raw is String && raw.trim().isNotEmpty ? raw : null;

  String? _batchJsonPath({
    required String id,
    required SyncStatus status,
    required String? pendingPath,
    required String? sentCutPath,
  }) {
    if (status == SyncStatus.pending && pendingPath != null) {
      return pendingPath;
    }
    if (sentCutPath != null) {
      return sentCutPath.toLowerCase().endsWith('.json')
          ? sentCutPath
          : '$sentCutPath/$id.json';
    }
    return pendingPath;
  }

  Future<Directory> moveConfirmedBatch({
    required List<IdcRecord> records,
    required String destinationLink,
    DateTime? sentAt,
  }) async {
    return _storageLock.synchronized(() async {
      if (records.isEmpty) throw StateError('El lote está vacío.');

      // Validar todo antes del primer rename evita cortes parciales por datos
      // corruptos, IDs repetidos o archivos que no pertenecen al registro.
      final seenIds = <String>{};
      final jornadaId = records.first.jornadaId;
      final items = <_ArchiveItem>[];
      for (final record in records) {
        if (!seenIds.add(record.id)) {
          throw StateError('El corte contiene un ID repetido: ${record.id}');
        }
        if (record.jornadaId != jornadaId) {
          throw StateError('Un corte no puede mezclar jornadas.');
        }
        _validateArchiveFilenames(record);
        final jsonSource = File('${layout.pending.path}/${record.filename}');
        if (!await jsonSource.exists()) {
          throw StateError(
              'No existe el registro pendiente: ${record.filename}');
        }
        final stored = await readPendingRecord(jsonSource.path);
        if (stored.id != record.id ||
            stored.jornadaId != record.jornadaId ||
            stored.dedupeKey != record.dedupeKey ||
            stored.filename != record.filename ||
            stored.filenameStem != record.filenameStem) {
          throw StateError(
            'La identidad del JSON no coincide: ${record.filename}',
          );
        }
        File? imageSource;
        final imageName = record.sourceImageFilename;
        if (imageName != null) {
          imageSource = File('${layout.images.path}/$imageName');
          if (!await imageSource.exists()) {
            throw StateError('Falta el respaldo de imagen: $imageName');
          }
        }
        items.add(_ArchiveItem(record, jsonSource, imageSource));
      }

      final timestamp = sentAt ?? DateTime.now();
      final cut = await _createUniqueSentCut(
        FilenameBuilder.cutFolderName(timestamp, destinationLink),
      );
      final completedMoves = <_CompletedMove>[];

      try {
        for (final item in items) {
          await _moveIntoCut(
            item.jsonSource,
            cut,
            item.record.filename,
            completedMoves,
          );
          final image = item.imageSource;
          if (image != null) {
            await _moveIntoCut(
              image,
              cut,
              item.record.sourceImageFilename!,
              completedMoves,
            );
          }
        }

        await _writeJson(File('${cut.path}/manifest.json'), {
          'schema_version': 2,
          'cut_folder': cut.path,
          'sent_at': timestamp.toIso8601String(),
          'destination_link_suffix':
              FilenameBuilder.linkSuffix(destinationLink),
          'jornada_id': jornadaId,
          'record_count': records.length,
          'records': records
              .map(
                (record) => {
                  'id': record.id,
                  'filename': record.filename,
                  'source_image_filename': record.sourceImageFilename,
                },
              )
              .toList(),
        });

        // SQLite confirma todas las filas en una sola transacción. Si falla,
        // catch revierte también los archivos ya movidos.
        await database.markSentBatch({
          for (final record in records) record.id: cut.path,
        });
        return cut;
      } catch (_) {
        final rollbackErrors = await _rollbackMoves(completedMoves);
        if (rollbackErrors.isNotEmpty) {
          throw StateError(
            'No se pudo cerrar el corte y su reversa quedó incompleta. '
            'Los archivos se conservaron para recuperación: '
            '${rollbackErrors.join('; ')}',
          );
        }
        await _removeEmptyFailedCut(cut);
        rethrow;
      }
    });
  }

  void _validateArchiveFilenames(IdcRecord record) {
    if (record.id.isEmpty ||
        record.id.contains(RegExp(r'[/\\]')) ||
        record.filename != '${record.id}.json') {
      throw StateError('Nombre de registro no válido: ${record.filename}');
    }
    final image = record.sourceImageFilename;
    if (image != null && image != '${record.id}.png') {
      throw StateError('Nombre de respaldo no válido: $image');
    }
  }

  Future<Directory> _createUniqueSentCut(String baseName) async {
    await layout.sent.create(recursive: true);
    for (var index = 0; index < 10000; index++) {
      final suffix =
          index == 0 ? '' : '-${(index + 1).toString().padLeft(2, '0')}';
      final candidate = layout.sentCut('$baseName$suffix');
      if (await candidate.exists() || await File(candidate.path).exists()) {
        continue;
      }
      await candidate.create();
      return candidate;
    }
    throw StateError('No se pudo reservar un nombre único para el corte.');
  }

  Future<void> _moveIntoCut(
    File source,
    Directory cut,
    String filename,
    List<_CompletedMove> completedMoves,
  ) async {
    final target = File('${cut.path}/$filename');
    if (await target.exists()) {
      throw StateError('El destino ya contiene un archivo: $filename');
    }
    await source.rename(target.path);
    completedMoves.add(_CompletedMove(source, target));
  }

  Future<List<String>> _rollbackMoves(
    List<_CompletedMove> completedMoves,
  ) async {
    final errors = <String>[];
    for (final move in completedMoves.reversed) {
      try {
        if (await move.source.exists()) {
          throw StateError('el origen ya fue ocupado: ${move.source.path}');
        }
        if (await move.target.exists()) {
          await move.target.rename(move.source.path);
        }
      } catch (error) {
        errors.add('${move.target.path}: $error');
      }
    }
    return errors;
  }

  Future<void> _removeEmptyFailedCut(Directory cut) async {
    final manifest = File('${cut.path}/manifest.json');
    if (await manifest.exists()) await manifest.delete();
    if (await cut.exists() && await cut.list().isEmpty) {
      await cut.delete();
    }
  }

  Future<void> deleteLocalFile(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  /// Borra un archivo o subcarpeta operativa solicitada por el operador.
  /// Conserva la huella de deduplicación en SQLite.
  Future<void> deleteOperatorItem(String path) async {
    final entity = FileSystemEntity.typeSync(path);
    if (entity == FileSystemEntityType.notFound) {
      throw StateError('No existe el elemento: $path');
    }
    if (!_isOperationalChild(path)) {
      throw StateError(
          'Sólo se pueden borrar elementos dentro de las carpetas operativas.');
    }

    if (entity == FileSystemEntityType.file) {
      await _markJsonDeleted(File(path));
      return;
    }

    final directory = Directory(path);
    await for (final item
        in directory.list(recursive: true, followLinks: false)) {
      if (item is File &&
          item.path.toLowerCase().endsWith('.json') &&
          item.uri.pathSegments.last != 'manifest.json') {
        await _markJsonDeleted(item);
      }
    }
    await directory.delete(recursive: true);
  }

  Future<File> _uniquePendingFile(String stem) async {
    var suffix = 1;
    while (true) {
      final candidateStem = suffix == 1 ? stem : '$stem-$suffix';
      final candidate = File('${layout.pending.path}/$candidateStem.json');
      final image = File('${layout.images.path}/$candidateStem.png');
      if (!await candidate.exists() &&
          !await image.exists() &&
          !await database.containsId(candidateStem)) {
        return candidate;
      }
      suffix++;
    }
  }

  Future<File> _copyAsPng(File source, String destinationPath) async {
    final codec = await ui.instantiateImageCodec(await source.readAsBytes());
    try {
      final frame = await codec.getNextFrame();
      try {
        final data =
            await frame.image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) {
          throw StateError('No se pudo generar el respaldo PNG de la imagen.');
        }
        final bytes = data.buffer.asUint8List(
          data.offsetInBytes,
          data.lengthInBytes,
        );
        final destination = File(destinationPath);
        await destination.writeAsBytes(bytes, flush: true);
        return destination;
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
  }

  bool _isOperationalChild(String path) {
    final candidate = p.normalize(p.absolute(path));
    final pending = p.normalize(layout.pending.absolute.path);
    final sent = p.normalize(layout.sent.absolute.path);
    final images = p.normalize(layout.images.absolute.path);
    return p.isWithin(pending, candidate) ||
        p.isWithin(sent, candidate) ||
        p.isWithin(images, candidate);
  }

  Future<void> _markJsonDeleted(File file) async {
    if (file.uri.pathSegments.last == 'manifest.json') {
      await file.delete();
      return;
    }
    if (!file.path.toLowerCase().endsWith('.json')) {
      await file.delete();
      return;
    }

    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) {
      throw StateError('La ficha no contiene un objeto JSON válido.');
    }
    final rawId = decoded['id'] ?? decoded['identification_code'];
    if (rawId is! String || rawId.trim().isEmpty) {
      throw StateError('La ficha no tiene un ID válido; no se eliminó.');
    }
    final imageName = decoded['source_image_filename'];
    if (imageName != null &&
        (imageName is! String ||
            imageName.isEmpty ||
            p.basename(imageName) != imageName)) {
      throw StateError('La ficha tiene un respaldo de imagen no válido.');
    }

    // Nunca sacrificar el único archivo legible si SQLite no pudo registrar
    // la operación. Si falla el borrado posterior, el error queda visible.
    await database.markDeletedLocally(rawId);
    await file.delete();
    if (imageName is String) {
      final image = File('${file.parent.path}/$imageName');
      if (await image.exists()) await image.delete();
      if (layout.hasActiveProfile) {
        final profileImage = File('${layout.images.path}/$imageName');
        if (await profileImage.exists()) await profileImage.delete();
      }
    }
  }

  Future<void> _writeJson(File file, Map<String, Object?> data) async {
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(data),
      flush: true,
    );
    await temp.rename(file.path);
  }
}

class _ArchiveItem {
  const _ArchiveItem(this.record, this.jsonSource, this.imageSource);

  final IdcRecord record;
  final File jsonSource;
  final File? imageSource;
}

class _CompletedMove {
  const _CompletedMove(this.source, this.target);

  final File source;
  final File target;
}
