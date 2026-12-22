import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Rutas de almacenamiento de la app.
///
/// Hay una raíz global (`.../IDC`) con el registro de perfiles y la
/// sesión, y una raíz operativa: la global cuando no hay perfil activo
/// (comportamiento histórico, sin cambios) o la carpeta del perfil
/// activo (`profiles/<id-interno>/`) cuando sí lo hay. Todos los stores
/// escriben bajo [root]; ninguno escribe fuera de ella.
///
/// El layout es único para el identificador local de hoy y para un
/// futuro usuario Gubernet: la ruta no depende del tipo. Cada perfil
/// cae en su propio almacenamiento en el dispositivo, además del de la
/// plataforma, sin migración nueva de layout cuando ésta exista.
class StorageLayout {
  StorageLayout._(Directory globalRoot,
      {Directory? operationalRoot, this.profileIdentifier})
      : globalRoot = globalRoot,
        root = operationalRoot ?? globalRoot;

  @visibleForTesting
  StorageLayout.forTesting(this.globalRoot)
      : root = globalRoot,
        profileIdentifier = null;

  /// Raíz global de la app: registro de perfiles, sesión y, sin perfil
  /// activo, los datos operativos actuales.
  final Directory globalRoot;

  /// Raíz operativa: la global sin perfil activo; la carpeta del perfil
  /// cuando lo hay. Los stores solo escriben bajo esta raíz.
  final Directory root;

  /// Identificador visible del perfil activo; null en el layout global.
  final String? profileIdentifier;

  bool get hasActiveProfile => profileIdentifier != null;

  static const pendingName = '01_PENDIENTES';
  static const sentName = '02_CORTES_ENVIADOS';
  static const imagesName = 'imagenes';
  static const backupsName = 'respaldos';
  static const acksName = 'acuses';

  Directory get pending => Directory('${root.path}/$pendingName');
  Directory get sent => Directory('${root.path}/$sentName');

  /// Respaldo PNG de las capturas. Sin perfil activo convive con las
  /// fichas en [pending] (comportamiento histórico); con perfil activo
  /// vive en `imagenes/` dentro de la carpeta del perfil.
  Directory get images =>
      hasActiveProfile ? Directory('${root.path}/$imagesName') : pending;

  /// Dónde van los respaldos Excel por puerto. Sin perfil activo se
  /// conserva el destino histórico (fuera de la raíz operativa); con
  /// perfil activo quedan en `respaldos/` dentro de la carpeta del perfil.
  Directory get backupsDirectory =>
      hasActiveProfile ? Directory('${root.path}/$backupsName') : root.parent;

  /// Acuses por puerto (`acuses/` dentro de la raíz operativa).
  Directory get acksDirectory => Directory('${root.path}/$acksName');

  File ackFile(String portId) =>
      File('${acksDirectory.path}/${internalIdForIdentifier(portId)}.json');

  /// Raíz protegida para el respaldo Excel: el respaldo debe salir fuera
  /// de ella. Con perfil activo los respaldos tienen su carpeta propia
  /// dentro del perfil, así que no aplica protección.
  Directory? get excelProtectedRoot => hasActiveProfile ? null : root;

  /// Archivo del respaldo Excel de un puerto en el destino que toca:
  /// histórico fuera de la raíz sin perfil; `respaldos/` del perfil con
  /// perfil activo. Sin puerto ([portId] null) es el respaldo local.
  File excelBackupFile(String? portId) {
    if (!hasActiveProfile) {
      final name =
          portId == null ? 'respaldo_local.xlsx' : 'respaldo_$portId.xlsx';
      return File('${root.parent.path}/$name');
    }
    final name = portId == null
        ? 'respaldo_local.xlsx'
        : 'respaldo_${internalIdForIdentifier(portId)}.xlsx';
    return File('${backupsDirectory.path}/$name');
  }

  File get configFile => File('${root.path}/config.json');

  /// Base SQLite del perfil activo (`base.sqlite` en su carpeta). Sin
  /// perfil activo no se usa: la ruta histórica la resuelve
  /// `LocalDatabase`.
  File get databaseFile => File('${root.path}/base.sqlite');

  /// Directorio con la carpeta de cada perfil: `profiles/`.
  Directory get profilesRoot => Directory('${globalRoot.path}/profiles');

  /// Registro local de perfiles (identificador, tipo local/gubernet, fechas).
  File get profilesFile => File('${globalRoot.path}/profiles.json');

  /// Sesión persistida del perfil activo.
  File get sessionFile => File('${globalRoot.path}/session.json');

  /// Id-interno de un identificador visible (ver
  /// [internalIdForIdentifier]).
  String internalIdFor(String identifier) =>
      internalIdForIdentifier(identifier);

  /// Carpeta del perfil: `profiles/<id-interno>/`. Nunca lleva el
  /// identificador tal cual.
  Directory profileDirectory(String identifier) =>
      Directory('${profilesRoot.path}/${internalIdForIdentifier(identifier)}');

  /// Pendientes del perfil: `profiles/<id-interno>/01_PENDIENTES/`.
  Directory profilePendingDirectory(String identifier) =>
      Directory('${profileDirectory(identifier).path}/$pendingName');

  /// Cortes enviados del perfil:
  /// `profiles/<id-interno>/02_CORTES_ENVIADOS/`.
  Directory profileSentDirectory(String identifier) =>
      Directory('${profileDirectory(identifier).path}/$sentName');

  /// Imágenes del perfil: `profiles/<id-interno>/imagenes/`.
  Directory profileImagesDirectory(String identifier) =>
      Directory('${profileDirectory(identifier).path}/$imagesName');

  /// Respaldos por puerto del perfil:
  /// `profiles/<id-interno>/respaldos/`.
  Directory profileBackupsDirectory(String identifier) =>
      Directory('${profileDirectory(identifier).path}/$backupsName');

  /// Acuses del perfil: `profiles/<id-interno>/acuses/`.
  Directory profileAcksDirectory(String identifier) =>
      Directory('${profileDirectory(identifier).path}/$acksName');

  /// Layout operativo del perfil [identifier]: la misma estructura para
  /// un identificador local y para un futuro usuario Gubernet. Crea la
  /// carpeta completa si falta.
  Future<StorageLayout> withProfile(String identifier) async {
    final layout = StorageLayout._(
      globalRoot,
      operationalRoot: profileDirectory(identifier),
      profileIdentifier: identifier,
    );
    await _createProfileDirectories(layout);
    return layout;
  }

  /// Deriva el id-interno de carpeta desde el identificador visible, de
  /// forma segura y determinista: `<slug>-<hash8>`.
  ///
  /// El slug conserva solo letras minúsculas y dígitos del identificador
  /// en minúsculas (todo lo demás —espacios, acentos, signos— se vuelve
  /// `-` y se recorta), así que nunca contiene separadores de ruta ni
  /// «..». El sufijo es un FNV-1a de 32 bits sobre el identificador
  /// exacto: dos identificadores que solo difieran en mayúsculas,
  /// acentos o espacios producen slugs parecidos pero hashes distintos,
  /// y nunca colisionan ni coinciden con el identificador tal cual.
  static String internalIdForIdentifier(String identifier) {
    final slug = _slugBase(identifier);
    final hash = _fnv1aHex(identifier);
    return slug.isEmpty ? 'perfil-$hash' : '$slug-$hash';
  }

  static String _slugBase(String identifier) {
    final buffer = StringBuffer();
    var lastWasDash = true; // recorta también el guion inicial
    for (final unit in identifier.toLowerCase().codeUnits) {
      final isLowerAlpha = unit >= 0x61 && unit <= 0x7A;
      final isDigit = unit >= 0x30 && unit <= 0x39;
      if (isLowerAlpha || isDigit) {
        buffer.writeCharCode(unit);
        lastWasDash = false;
      } else if (!lastWasDash) {
        buffer.write('-');
        lastWasDash = true;
      }
    }
    var slug = buffer.toString();
    while (slug.endsWith('-')) {
      slug = slug.substring(0, slug.length - 1);
    }
    if (slug.length > 24) {
      slug = slug.substring(0, 24);
      while (slug.endsWith('-')) {
        slug = slug.substring(0, slug.length - 1);
      }
    }
    return slug;
  }

  static String _fnv1aHex(String value) {
    var hash = 0x811C9DC5;
    for (final byte in utf8.encode(value)) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  static Future<StorageLayout> initialize() async {
    final base = await getApplicationSupportDirectory();
    final layout = StorageLayout._(Directory('${base.path}/IDC'));
    await _createOperationalDirectories(layout);
    return layout;
  }

  /// Creates an isolated layout below a caller-owned temporary directory.
  /// Preview data never reuses or reads the production application store.
  static Future<StorageLayout> initializePreview(
      Directory temporaryRoot) async {
    final layout = StorageLayout._(Directory('${temporaryRoot.path}/IDC'));
    await _createOperationalDirectories(layout);
    return layout;
  }

  static Future<void> _createOperationalDirectories(
    StorageLayout layout,
  ) async {
    await layout.root.create(recursive: true);
    await layout.pending.create(recursive: true);
    await layout.sent.create(recursive: true);
    await layout.profilesRoot.create(recursive: true);
  }

  /// Estructura completa de un perfil: pendientes, enviados, imágenes,
  /// respaldos por puerto y acuses dentro de su carpeta. La base y la
  /// configuración viven como archivos en la misma carpeta.
  static Future<void> _createProfileDirectories(
    StorageLayout layout,
  ) async {
    await layout.root.create(recursive: true);
    await layout.pending.create(recursive: true);
    await layout.sent.create(recursive: true);
    await layout.images.create(recursive: true);
    await layout.backupsDirectory.create(recursive: true);
    await layout.acksDirectory.create(recursive: true);
  }

  Directory sentCut(String name) => Directory('${sent.path}/$name');
}
