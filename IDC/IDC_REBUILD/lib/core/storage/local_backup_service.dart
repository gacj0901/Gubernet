import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'local_database.dart';
import 'storage_layout.dart';

/// Creates and restores portable, local-only ZIP backups of IDC records.
class LocalBackupService {
  LocalBackupService({required this.database, required this.layout});

  static const _manifestName = 'idc-backup.json';
  static const _filesPrefix = 'files/';
  static const _format = 'idc-local-backup';
  static const _version = 1;

  final LocalDatabase database;
  final StorageLayout layout;

  /// Exports SQLite rows and all operational files to a new local ZIP file.
  /// The destination must be outside the live storage root and must not exist.
  Future<void> exportTo(File destination) async {
    final rootPath = p.normalize(p.absolute(layout.root.path));
    final destinationPath = p.normalize(p.absolute(destination.path));
    if (p.isWithin(rootPath, destinationPath)) {
      throw ArgumentError(
          'El respaldo debe guardarse fuera del almacenamiento local.');
    }
    if (await destination.exists()) {
      throw StateError('El archivo de respaldo ya existe.');
    }

    final files = await _readOperationalFiles();
    final rows = await database.recordsForBackup();
    final backupRows = <Map<String, Object?>>[];
    for (final row in rows) {
      final copy = Map<String, Object?>.from(row);
      copy['pending_path'] = _encodeDatabasePath(
        row['pending_path'],
        files,
        expectFile: true,
      );
      copy['sent_cut_path'] = _encodeDatabasePath(
        row['sent_cut_path'],
        files,
        expectFile: false,
      );
      backupRows.add(copy);
    }

    final archive = Archive();
    for (final entry in files.entries) {
      archive
          .addFile(ArchiveFile.bytes('$_filesPrefix${entry.key}', entry.value));
    }
    archive.addFile(
      ArchiveFile.string(
        _manifestName,
        jsonEncode({
          'format': _format,
          'version': _version,
          'schema_version': LocalDatabase.schemaVersion,
          'records': backupRows,
          'files': files.keys.toList()..sort(),
        }),
      ),
    );

    final bytes = ZipEncoder().encode(archive);
    await destination.parent.create(recursive: true);
    final temporary = File(
      '${destination.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(destination.path);
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }

  /// Restores a ZIP only into an empty database and empty operational folders.
  /// Paths stored in the archive are relative and are remapped to this device.
  Future<void> restoreFrom(File source) async {
    if (!await source.exists()) {
      throw StateError('No existe el archivo de respaldo.');
    }
    if (!await database.isEmpty()) {
      throw StateError('La base local no está vacía; restauración cancelada.');
    }
    await layout.root.create(recursive: true);
    final operationalDirs = <Directory>[
      layout.pending,
      layout.sent,
      if (layout.hasActiveProfile) layout.images,
    ];
    for (final directory in operationalDirs) {
      if (await directory.exists() && await _hasEntries(directory)) {
        throw StateError(
            'El almacenamiento local no está vacío; restauración cancelada.');
      }
    }

    final decoded =
        ZipDecoder().decodeBytes(await source.readAsBytes(), verify: true);
    ArchiveFile? manifestFile;
    final archivedFiles = <String, List<int>>{};
    for (final entry in decoded.files) {
      if (!entry.isFile || entry.isSymbolicLink) {
        throw const FormatException(
            'El respaldo contiene una entrada no permitida.');
      }
      if (entry.name == _manifestName) {
        if (manifestFile != null) {
          throw const FormatException(
              'El respaldo contiene manifiestos repetidos.');
        }
        manifestFile = entry;
        continue;
      }
      if (!entry.name.startsWith(_filesPrefix)) {
        throw const FormatException(
            'El respaldo contiene una ruta no permitida.');
      }
      final relative = _validateStorageRelative(
        entry.name.substring(_filesPrefix.length),
      );
      final canonicalName = '$_filesPrefix$relative';
      if (canonicalName != entry.name || archivedFiles.containsKey(relative)) {
        throw const FormatException(
            'El respaldo contiene una ruta inválida o repetida.');
      }
      archivedFiles[relative] = entry.readBytes() ?? const <int>[];
    }
    if (manifestFile == null) {
      throw const FormatException('Falta el manifiesto del respaldo.');
    }

    final dynamic decodedManifest =
        jsonDecode(utf8.decode(manifestFile.readBytes()!));
    if (decodedManifest is! Map<String, dynamic> ||
        decodedManifest['format'] != _format ||
        decodedManifest['version'] != _version ||
        decodedManifest['schema_version'] != LocalDatabase.schemaVersion) {
      throw const FormatException(
          'El formato o esquema del respaldo no es compatible.');
    }
    final rawFiles = decodedManifest['files'];
    final rawRecords = decodedManifest['records'];
    if (rawFiles is! List ||
        rawFiles.any((value) => value is! String) ||
        rawRecords is! List ||
        rawRecords.any((value) => value is! Map)) {
      throw const FormatException(
          'El manifiesto del respaldo está incompleto.');
    }
    final manifestPaths = rawFiles.cast<String>().toSet();
    if (manifestPaths.length != rawFiles.length ||
        manifestPaths.length != archivedFiles.length ||
        !manifestPaths.containsAll(archivedFiles.keys)) {
      throw const FormatException(
          'La lista de archivos no coincide con el contenido del respaldo.');
    }

    final restoredRows = <Map<String, Object?>>[];
    for (final rawRecord in rawRecords) {
      final row = Map<String, Object?>.from(rawRecord as Map);
      row['pending_path'] = _restoreDatabasePath(
        row['pending_path'],
        archivedFiles,
        expectFile: true,
      );
      row['sent_cut_path'] = _restoreDatabasePath(
        row['sent_cut_path'],
        archivedFiles,
        expectFile: false,
      );
      restoredRows.add(row);
    }

    final stage = Directory(
      p.join(layout.root.path,
          '.restore-${DateTime.now().microsecondsSinceEpoch}'),
    );
    final installed = <Directory>[];
    try {
      for (final name in [
        StorageLayout.pendingName,
        StorageLayout.sentName,
        if (layout.hasActiveProfile) StorageLayout.imagesName,
      ]) {
        await Directory(p.join(stage.path, name)).create(recursive: true);
      }
      for (final entry in archivedFiles.entries) {
        final target =
            File(p.joinAll([stage.path, ...p.posix.split(entry.key)]));
        await target.parent.create(recursive: true);
        await target.writeAsBytes(entry.value, flush: true);
      }

      for (final name in [
        StorageLayout.pendingName,
        StorageLayout.sentName,
        if (layout.hasActiveProfile) StorageLayout.imagesName,
      ]) {
        final target = Directory(p.join(layout.root.path, name));
        if (await target.exists()) await target.delete(recursive: true);
        await Directory(p.join(stage.path, name)).rename(target.path);
        installed.add(target);
      }
      await database.restoreRecords(restoredRows);
    } catch (_) {
      if (await database.isEmpty()) {
        for (final directory in installed) {
          if (await directory.exists()) await directory.delete(recursive: true);
        }
        await layout.pending.create(recursive: true);
        await layout.sent.create(recursive: true);
        if (layout.hasActiveProfile) {
          await layout.images.create(recursive: true);
        }
      }
      rethrow;
    } finally {
      if (await stage.exists()) await stage.delete(recursive: true);
    }
  }

  Future<bool> _hasEntries(Directory directory) async {
    await for (final _ in directory.list(followLinks: false)) {
      return true;
    }
    return false;
  }

  Future<Map<String, List<int>>> _readOperationalFiles() async {
    final files = <String, List<int>>{};
    final operational = <Directory>[
      layout.pending,
      layout.sent,
      if (layout.hasActiveProfile) layout.images,
    ];
    for (final directory in operational) {
      if (!await directory.exists()) continue;
      await for (final entity
          in directory.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        final relative = _relativeFromRoot(entity.path);
        files[relative] = await entity.readAsBytes();
      }
    }
    return files;
  }

  String? _encodeDatabasePath(
    Object? rawPath,
    Map<String, List<int>> files, {
    required bool expectFile,
  }) {
    if (rawPath == null) return null;
    if (rawPath is! String || rawPath.isEmpty) {
      throw const FormatException('La base local contiene una ruta inválida.');
    }
    final path =
        p.isAbsolute(rawPath) ? rawPath : p.join(layout.root.path, rawPath);
    final relative = _relativeFromRoot(path);
    if (expectFile) {
      if (!files.containsKey(relative)) {
        throw StateError(
            'Falta un archivo registrado en el almacenamiento local.');
      }
    } else if (!files.keys.any((file) => file.startsWith('$relative/'))) {
      throw StateError('Falta un corte registrado en el almacenamiento local.');
    }
    return relative;
  }

  String? _restoreDatabasePath(
    Object? rawPath,
    Map<String, List<int>> files, {
    required bool expectFile,
  }) {
    if (rawPath == null) return null;
    if (rawPath is! String || rawPath.isEmpty) {
      throw const FormatException(
          'El respaldo contiene una ruta de base inválida.');
    }
    final relative = _validateStorageRelative(rawPath);
    if (expectFile) {
      if (!files.containsKey(relative)) {
        throw const FormatException(
            'Falta un archivo registrado en el respaldo.');
      }
    } else if (!files.keys.any((file) => file.startsWith('$relative/'))) {
      throw const FormatException('Falta un corte registrado en el respaldo.');
    }
    return p.joinAll([layout.root.path, ...p.posix.split(relative)]);
  }

  String _relativeFromRoot(String path) {
    final rootPath = p.normalize(p.absolute(layout.root.path));
    final absolutePath = p.normalize(p.absolute(path));
    if (!p.isWithin(rootPath, absolutePath)) {
      throw StateError('Una ruta de registro sale del almacenamiento local.');
    }
    final relative =
        p.relative(absolutePath, from: rootPath).replaceAll(r'\', '/');
    return _validateStorageRelative(relative);
  }

  String _validateStorageRelative(String value) {
    final normalized = value.replaceAll(r'\', '/');
    final segments = p.posix.split(normalized);
    if (normalized.isEmpty ||
        normalized.startsWith('/') ||
        p.posix.normalize(normalized) != normalized ||
        segments.length < 2 ||
        !(segments.first == StorageLayout.pendingName ||
            segments.first == StorageLayout.sentName ||
            (layout.hasActiveProfile &&
                segments.first == StorageLayout.imagesName)) ||
        segments.any((segment) =>
            segment.isEmpty || segment == '.' || segment == '..')) {
      throw const FormatException('El respaldo contiene una ruta insegura.');
    }
    return normalized;
  }
}
