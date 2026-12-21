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

  /// Directorio con la carpeta de cada espacio local: `profiles/<id>/`.
  Directory get profilesRoot => Directory('${root.path}/profiles');

  /// Registro local de perfiles (identificador, tipo local, fechas).
  File get profilesFile => File('${root.path}/profiles.json');

  /// Sesión persistida del perfil activo.
  File get sessionFile => File('${root.path}/session.json');

  Directory profileDirectory(String identifier) =>
      Directory('${profilesRoot.path}/$identifier');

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
