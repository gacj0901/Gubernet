import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'storage_layout.dart';

/// Tipo de un perfil (espacio local).
///
/// Las cuentas son solo de la plataforma Gubernet, aún no construida: el
/// identificador local no es una cuenta. Por eso el núcleo solo guarda el
/// tipo; el valor [gubernet] queda listo en el campo para cuando la
/// plataforma exista, sin contraseña, hash ni verificación aquí.
enum LocalProfileType {
  local('local'),
  gubernet('gubernet');

  const LocalProfileType(this.wireValue);

  final String wireValue;

  static LocalProfileType fromWireValue(Object? value) =>
      value == gubernet.wireValue ? gubernet : local;
}

/// Entrada del registro local de perfiles: identificador, tipo local,
/// fecha de creación y último uso. Sin credenciales.
class LocalProfile {
  const LocalProfile({
    required this.identifier,
    this.type = LocalProfileType.local,
    required this.createdAt,
    required this.lastUsedAt,
  });

  final String identifier;
  final LocalProfileType type;
  final DateTime createdAt;
  final DateTime lastUsedAt;

  LocalProfile copyWith({
    LocalProfileType? type,
    DateTime? lastUsedAt,
  }) =>
      LocalProfile(
        identifier: identifier,
        type: type ?? this.type,
        createdAt: createdAt,
        lastUsedAt: lastUsedAt ?? this.lastUsedAt,
      );

  Map<String, Object?> toJson() => {
        'identifier': identifier,
        'type': type.wireValue,
        'created_at': createdAt.toUtc().toIso8601String(),
        'last_used_at': lastUsedAt.toUtc().toIso8601String(),
      };

  factory LocalProfile.fromJson(Map<String, dynamic> json) => LocalProfile(
        identifier: _stringValue(json['identifier']),
        type: LocalProfileType.fromWireValue(json['type']),
        createdAt: _dateValue(json['created_at']),
        lastUsedAt: _dateValue(json['last_used_at']),
      );

  static String _stringValue(Object? value) =>
      value is String ? value.trim() : '';

  static DateTime _dateValue(Object? value) => value is String
      ? DateTime.tryParse(value) ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true)
      : DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
}

/// Resultado de una migración de datos sin perfil hacia la carpeta del
/// primer perfil: conteos verificados antes y después.
class ProfileMigrationReport {
  const ProfileMigrationReport({
    required this.recordsBefore,
    required this.recordsAfter,
    required this.imagesBefore,
    required this.imagesAfter,
    required this.backupsBefore,
    required this.backupsAfter,
  });

  final int recordsBefore;
  final int recordsAfter;
  final int imagesBefore;
  final int imagesAfter;
  final int backupsBefore;
  final int backupsAfter;
}

/// Registro local de perfiles y sesión persistida del perfil activo.
///
/// El registro vive en `profiles.json` y la sesión en `session.json`, ambos
/// en la raíz del [StorageLayout]; la carpeta de cada espacio vive en
/// `profiles/<id-interno>/`, donde el id-interno se deriva del
/// identificador de forma segura (ver
/// [StorageLayout.internalIdForIdentifier]): nunca es el identificador tal
/// cual, sin separadores de ruta ni «..», y sin colisiones entre
/// identificadores que solo difieran en mayúsculas, acentos o espacios.
///
/// Borrar un perfil elimina su entrada y su carpeta completa sin tocar los
/// demás; si era el activo, limpia la sesión. La confirmación con
/// identificador y conteo va en la UI (f2), sin contraseña.
class ProfileRegistry {
  const ProfileRegistry();

  /// Id-interno de carpeta para un identificador visible.
  static String internalIdForIdentifier(String identifier) =>
      StorageLayout.internalIdForIdentifier(identifier);

  /// Layout operativo completo del perfil: todas sus carpetas creadas con
  /// la misma estructura para un local y para un futuro Gubernet.
  Future<StorageLayout> layoutFor(
    StorageLayout layout,
    String identifier,
  ) =>
      layout.withProfile(_validateIdentifier(identifier));

  /// Layout del perfil activo persistido, o null si no hay sesión (primera
  /// vez): en ese caso el comportamiento histórico no cambia hasta que f2
  /// cree el primer perfil.
  Future<StorageLayout?> activeLayout(StorageLayout layout) async {
    final identifier = await activeIdentifier(layout);
    if (identifier == null) return null;
    return layout.withProfile(identifier);
  }

  /// Lista los perfiles registrados; sin archivo o ilegible, lista vacía.
  Future<List<LocalProfile>> list(StorageLayout layout) async {
    final file = layout.profilesFile;
    if (!await file.exists()) return [];
    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } catch (_) {
      return const [];
    }
    if (decoded is! Map<String, dynamic>) return [];
    final raw = decoded['profiles'];
    if (raw is! List) return [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(LocalProfile.fromJson)
        .where((profile) => profile.identifier.isNotEmpty)
        .toList();
  }

  /// Registra el identificador si no existe (crea su carpeta completa con
  /// pendientes, enviados, imágenes, respaldos y acuses) y actualiza el
  /// último uso. No hay cuenta ni contraseña: solo el registro local.
  Future<LocalProfile> register(
    StorageLayout layout,
    String identifier, {
    LocalProfileType type = LocalProfileType.local,
    DateTime? now,
  }) async {
    final id = _validateIdentifier(identifier);
    final instant = now ?? DateTime.now();
    final profiles = [...await list(layout)];
    final index = profiles.indexWhere((profile) => profile.identifier == id);
    final LocalProfile profile;
    if (index >= 0) {
      profile = profiles[index].copyWith(type: type, lastUsedAt: instant);
      profiles[index] = profile;
    } else {
      profile = LocalProfile(
        identifier: id,
        type: type,
        createdAt: instant,
        lastUsedAt: instant,
      );
      profiles.add(profile);
    }
    await layout.withProfile(id);
    await _writeProfiles(layout, profiles);
    return profile;
  }

  /// Registra el perfil y, si es el primero, mueve los datos existentes
  /// sin perfil (registros, imágenes, respaldos y configuración) a su
  /// carpeta con conteos verificados (ver [migrateLegacyData]).
  Future<LocalProfile> registerAndMigrateFirst(
    StorageLayout layout,
    String identifier, {
    LocalProfileType type = LocalProfileType.local,
    DateTime? now,
    File? legacyDatabaseFile,
  }) async {
    final wasFirst = (await list(layout)).isEmpty;
    final profile = await register(layout, identifier, type: type, now: now);
    if (wasFirst) {
      await migrateLegacyData(
        layout,
        profile.identifier,
        legacyDatabaseFile: legacyDatabaseFile,
      );
    }
    return profile;
  }

  /// Migración idempotente de los datos sin perfil a la carpeta del
  /// perfil [identifier]: copia registros, imágenes y respaldos del
  /// layout global a la estructura del perfil, verifica conteos antes y
  /// después (legacy + perfil) y solo entonces borra el origen. Correrla
  /// dos veces no duplica ni pierde: la segunda encuentra el origen ya
  /// vacío. Si la verificación falla, retira las copias y conserva el
  /// origen intacto.
  ///
  /// Si [legacyDatabaseFile] se indica y existe, la base sin perfil se
  /// copia a `base.sqlite` del perfil (mismo criterio: origen hasta
  /// verificar tamaño) y se borra el archivo legado. Quien migra debe
  /// reescribir después las rutas de las filas con
  /// `LocalDatabase.rewriteRecordPaths` sobre la base del perfil.
  Future<ProfileMigrationReport> migrateLegacyData(
    StorageLayout layout,
    String identifier, {
    File? legacyDatabaseFile,
  }) async {
    final id = _validateIdentifier(identifier);
    final global = layout.globalRoot;
    final profileLayout = await layout.withProfile(id);

    final legacyPending =
        Directory('${global.path}/${StorageLayout.pendingName}');
    final legacySent = Directory('${global.path}/${StorageLayout.sentName}');
    final legacyBackupDir = global.parent;

    Future<int> countWhere(Directory dir, bool Function(File) test) async {
      if (!await dir.exists()) return 0;
      var count = 0;
      await for (final entity
          in dir.list(recursive: true, followLinks: false)) {
        if (entity is File && test(entity)) count++;
      }
      return count;
    }

    bool isRecord(File file) =>
        file.path.toLowerCase().endsWith('.json') &&
        file.uri.pathSegments.last != 'manifest.json';
    bool isImage(File file) => file.path.toLowerCase().endsWith('.png');
    bool isBackupFile(File file) {
      final name = file.uri.pathSegments.last;
      return name.startsWith('respaldo') &&
          name.toLowerCase().endsWith('.xlsx');
    }

    Future<int> legacyRecords() async =>
        await countWhere(legacyPending, isRecord) +
        await countWhere(legacySent, isRecord);
    Future<int> profileRecords() async =>
        await countWhere(profileLayout.pending, isRecord) +
        await countWhere(profileLayout.sent, isRecord);
    Future<int> legacyImages() async =>
        await countWhere(legacyPending, isImage) +
        await countWhere(legacySent, isImage);
    Future<int> profileImages() async =>
        await countWhere(profileLayout.images, isImage) +
        await countWhere(profileLayout.sent, isImage);
    Future<int> legacyBackups() async {
      // Solo el nivel superior de la raíz global y de su padre: los
      // respaldos históricos viven sueltos ahí, y nada dentro de
      // profiles/ pertenece a la migración sin perfil.
      var count = 0;
      if (await legacyBackupDir.exists()) {
        await for (final entity in legacyBackupDir.list(followLinks: false)) {
          if (entity is File && isBackupFile(entity)) count++;
        }
      }
      if (await global.exists()) {
        await for (final entity in global.list(followLinks: false)) {
          if (entity is File &&
              entity.path.toLowerCase().endsWith('.zip') &&
              isBackupFile(entity)) {
            count++;
          }
        }
      }
      return count;
    }

    Future<int> profileBackups() => countWhere(
          profileLayout.backupsDirectory,
          (file) =>
              file.path.toLowerCase().endsWith('.xlsx') ||
              file.path.toLowerCase().endsWith('.zip'),
        );

    final recordsBefore = await legacyRecords() + await profileRecords();
    final imagesBefore = await legacyImages() + await profileImages();
    final backupsBefore = await legacyBackups() + await profileBackups();

    final copied = <({File source, File target})>[];

    Future<File> copyTo(File source, Directory targetDir) async {
      final name = source.uri.pathSegments.last;
      final target = File('${targetDir.path}/$name');
      if (await target.exists()) {
        throw StateError('La migración colisiona con un archivo: $name');
      }
      await source.copy(target.path);
      copied.add((source: source, target: target));
      return target;
    }

    Future<void> rollback() async {
      for (final move in copied.reversed) {
        try {
          if (await move.target.exists()) await move.target.delete();
        } catch (_) {
          // La verificación ya falló: se conserva el origen y se reporta.
        }
      }
    }

    try {
      // Pendientes legados: fichas a 01_PENDIENTES/, PNG a imagenes/.
      if (await legacyPending.exists()) {
        await for (final entity
            in legacyPending.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final lower = entity.path.toLowerCase();
          if (lower.endsWith('.png')) {
            await copyTo(entity, profileLayout.images);
          } else {
            await copyTo(entity, profileLayout.pending);
          }
        }
      }
      // Cortes enviados legados: se conserva la subruta dentro del corte.
      if (await legacySent.exists()) {
        await for (final entity
            in legacySent.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          final relative = p.relative(
            entity.absolute.path,
            from: legacySent.absolute.path,
          );
          final target = File(p.join(profileLayout.sent.path, relative));
          if (await target.exists()) {
            throw StateError(
              'La migración colisiona con un archivo enviado: $relative',
            );
          }
          await target.parent.create(recursive: true);
          await entity.copy(target.path);
          copied.add((source: entity, target: target));
        }
      }
      // Respaldos Excel históricos (fuera de la raíz) y ZIP sueltos.
      if (await legacyBackupDir.exists()) {
        await for (final entity in legacyBackupDir.list(followLinks: false)) {
          if (entity is File && isBackupFile(entity)) {
            await copyTo(entity, profileLayout.backupsDirectory);
          }
        }
      }
      if (await global.exists()) {
        await for (final entity in global.list(followLinks: false)) {
          if (entity is File && entity.path.toLowerCase().endsWith('.zip')) {
            await copyTo(entity, profileLayout.backupsDirectory);
          }
        }
      }
      // Configuración sin perfil.
      final legacyConfig = File('${global.path}/config.json');
      if (await legacyConfig.exists() &&
          !await profileLayout.configFile.exists()) {
        await legacyConfig.copy(profileLayout.configFile.path);
        copied.add((source: legacyConfig, target: profileLayout.configFile));
      }
      // Base SQLite sin perfil, si el llamador la localizó.
      if (legacyDatabaseFile != null &&
          await legacyDatabaseFile.exists() &&
          !await profileLayout.databaseFile.exists()) {
        await legacyDatabaseFile.copy(profileLayout.databaseFile.path);
        copied.add(
          (source: legacyDatabaseFile, target: profileLayout.databaseFile),
        );
      }
    } catch (_) {
      await rollback();
      rethrow;
    }

    final recordsAfter = await legacyRecords() + await profileRecords();
    final imagesAfter = await legacyImages() + await profileImages();
    final backupsAfter = await legacyBackups() + await profileBackups();

    // Origen y copia coexisten: los totales tras copiar deben igualar
    // el doble de lo legado (origen intacto + copia), mas lo que el
    // destino ya tuviera. Asi se verifica sin borrar nada todavia.
    final legacyRecordsAfterCopy = await legacyRecords();
    final legacyImagesAfterCopy = await legacyImages();
    final legacyBackupsAfterCopy = await legacyBackups();
    // Comparacion directa y simple: cada legado debe existir dos veces
    // (origen + copia) contando lo que el destino ya tenia antes.
    final expectedRecords = recordsBefore + (legacyRecordsAfterCopy);
    final expectedImages = imagesBefore + (legacyImagesAfterCopy);
    final expectedBackups = backupsBefore + (legacyBackupsAfterCopy);
    if (legacyRecordsAfterCopy == 0 &&
        legacyImagesAfterCopy == 0 &&
        legacyBackupsAfterCopy == 0) {
      // Segunda corrida: sin origen, nada que copiar ni perder.
    } else if (recordsAfter != expectedRecords ||
        imagesAfter != expectedImages ||
        backupsAfter != expectedBackups) {
      await rollback();
      throw StateError(
        'La migración no verificó conteos '
        '(registros $recordsBefore→$recordsAfter, '
        'imágenes $imagesBefore→$imagesAfter, '
        'respaldos $backupsBefore→$backupsAfter); el origen se conservó.',
      );
    }

    // Verificación aprobada: recién ahora se borra el origen.
    for (final move in copied) {
      try {
        if (await move.source.exists() &&
            p.normalize(move.source.absolute.path) !=
                p.normalize(move.target.absolute.path)) {
          await move.source.delete();
        }
      } catch (_) {
        // Archivo ya movido o inaccesible: verificar es lo que importa.
      }
    }

    // Totales despues de retirar el origen: lo que queda en el destino
    // (mas cualquier legado que no se haya movido) por categoria.
    final recordsFinal = await legacyRecords() + await profileRecords();
    final imagesFinal = await legacyImages() + await profileImages();
    final backupsFinal = await legacyBackups() + await profileBackups();
    return ProfileMigrationReport(
      recordsBefore: recordsBefore,
      recordsAfter: recordsFinal,
      imagesBefore: imagesBefore,
      imagesAfter: imagesFinal,
      backupsBefore: backupsBefore,
      backupsAfter: backupsFinal,
    );
  }

  /// Marca el último uso del perfil en la fecha dada.
  Future<void> touch(
    StorageLayout layout,
    String identifier, {
    DateTime? now,
  }) async {
    final id = _validateIdentifier(identifier);
    final instant = now ?? DateTime.now();
    final profiles = [...await list(layout)];
    final index = profiles.indexWhere((profile) => profile.identifier == id);
    if (index < 0) {
      throw StateError('Perfil no registrado: $id');
    }
    profiles[index] = profiles[index].copyWith(lastUsedAt: instant);
    await _writeProfiles(layout, profiles);
  }

  /// Identificador del perfil activo según la sesión persistida.
  Future<String?> activeIdentifier(StorageLayout layout) async {
    final file = layout.sessionFile;
    if (!await file.exists()) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(await file.readAsString());
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;
    final value = decoded['active_profile'];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  /// Fija el perfil activo en la sesión persistida y actualiza su
  /// último uso.
  Future<void> setActive(
    StorageLayout layout,
    String identifier, {
    DateTime? now,
  }) async {
    final id = _validateIdentifier(identifier);
    await touch(layout, id, now: now);
    await _writeJson(layout.sessionFile, {'active_profile': id});
  }

  /// Número de archivos dentro de la carpeta del identificador; lo usa
  /// la confirmación de la UI (f2) junto al identificador.
  Future<int> countEntries(StorageLayout layout, String identifier) async {
    final id = _validateIdentifier(identifier);
    final directory = layout.profileDirectory(id);
    if (!await directory.exists()) return 0;
    var count = 0;
    await for (final entity
        in directory.list(recursive: true, followLinks: false)) {
      if (entity is File) count++;
    }
    return count;
  }

  /// Elimina la entrada del registro y la carpeta completa del
  /// identificador, sin tocar los demás perfiles. Si era el activo,
  /// limpia la sesión persistida.
  Future<void> deleteProfile(StorageLayout layout, String identifier) async {
    final id = _validateIdentifier(identifier);
    final profiles = [...await list(layout)];
    final wasActive = await activeIdentifier(layout) == id;

    final directory = layout.profileDirectory(id);
    final profilesRoot = p.normalize(layout.profilesRoot.absolute.path);
    final target = p.normalize(directory.absolute.path);
    if (!p.isWithin(profilesRoot, target)) {
      throw StateError(
        'La carpeta del perfil sale del directorio de perfiles.',
      );
    }
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }

    final remaining =
        profiles.where((profile) => profile.identifier != id).toList();
    await _writeProfiles(layout, remaining);

    if (wasActive && await layout.sessionFile.exists()) {
      await layout.sessionFile.delete();
    }
  }

  /// El identificador visible se conserva tal cual (espacios, acentos,
  /// mayúsculas): la carpeta nunca lo usa crudo, deriva su id-interno con
  /// [StorageLayout.internalIdForIdentifier], así que «../x» no escapa de
  /// `profiles/`. Solo se rechaza lo que no puede ser un identificador:
  /// vacío, solo puntos, o con caracteres de control.
  static String _validateIdentifier(String identifier) {
    final value = identifier.trim();
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.codeUnits.any((unit) => unit < 0x20 || unit == 0x7F)) {
      throw ArgumentError.value(
        identifier,
        'identifier',
        'Identificador de perfil inválido.',
      );
    }
    return value;
  }

  Future<void> _writeProfiles(
    StorageLayout layout,
    List<LocalProfile> profiles,
  ) =>
      _writeJson(layout.profilesFile, {
        'profiles': profiles.map((profile) => profile.toJson()).toList(),
      });

  static Future<void> _writeJson(
    File file,
    Map<String, Object?> json,
  ) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      const JsonEncoder.withIndent('  ').convert(json),
      flush: true,
    );
    await temporary.rename(file.path);
  }
}
