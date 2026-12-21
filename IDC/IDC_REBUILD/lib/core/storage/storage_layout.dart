import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class StorageLayout {
  StorageLayout._(this.root);

  @visibleForTesting
  StorageLayout.forTesting(this.root);

  final Directory root;

  static const pendingName = '01_PENDIENTES';
  static const sentName = '02_CORTES_ENVIADOS';

  Directory get pending => Directory('${root.path}/$pendingName');
  Directory get sent => Directory('${root.path}/$sentName');
  File get configFile => File('${root.path}/config.json');

  /// Directorio con la carpeta de cada perfil: `profiles/<id>/`.
  ///
  /// Mismo layout para el identificador local de hoy y para un futuro
  /// usuario Gubernet: la ruta no depende del tipo. Cada perfil cae en
  /// su propio almacenamiento en el dispositivo, además del de la
  /// plataforma, sin migración nueva de layout cuando ésta exista.
  Directory get profilesRoot => Directory('${root.path}/profiles');

  /// Registro local de perfiles (identificador, tipo local/gubernet, fechas).
  File get profilesFile => File('${root.path}/profiles.json');

  /// Sesión persistida del perfil activo.
  File get sessionFile => File('${root.path}/session.json');

  Directory profileDirectory(String identifier) =>
      Directory('${profilesRoot.path}/$identifier');

  /// Pendientes del perfil: `profiles/<id>/01_PENDIENTES/`.
  Directory profilePendingDirectory(String identifier) =>
      Directory('${profileDirectory(identifier).path}/$pendingName');

  /// Cortes enviados del perfil: `profiles/<id>/02_CORTES_ENVIADOS/`.
  Directory profileSentDirectory(String identifier) =>
      Directory('${profileDirectory(identifier).path}/$sentName');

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

  Directory sentCut(String name) => Directory('${sent.path}/$name');
}
