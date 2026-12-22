import 'dart:io';

import 'file_store.dart';
import 'local_database.dart';
import 'profile_registry.dart';
import 'storage_layout.dart';

/// Abre la base SQLite de un perfil dentro de su carpeta (`base.sqlite`).
///
/// En la app real no lleva factory (sqflite del dispositivo); en pruebas
/// se inyecta la factory FFI.
class ProfileStoreOpener {
  const ProfileStoreOpener({this.factory});

  final dynamic factory;

  Future<LocalDatabase> open(StorageLayout profileLayout) => LocalDatabase.open(
        databasePath: profileLayout.databaseFile.path,
        factory: factory,
      );

  /// Registros JSON guardados en `01_PENDIENTES/` del perfil (sin el
  /// manifiesto): el conteo visible en el acceso y en Opciones.
  Future<int> countRecords(StorageLayout profileLayout) async {
    final pending = profileLayout.pending;
    if (!await pending.exists()) return 0;
    var count = 0;
    await for (final entity in pending.list(followLinks: false)) {
      if (entity is File &&
          entity.path.endsWith('.json') &&
          !entity.path.endsWith('manifest.json')) {
        count++;
      }
    }
    return count;
  }
}

/// Sesión persistente de perfil (T11f2): resuelve el perfil activo,
/// entra a un espacio abriendo sus stores con su layout, crea el primer
/// perfil migrando los datos sin perfil, sale limpiando la sesión y
/// borra el espacio activo cerrando sus stores.
class ProfileSessionController {
  ProfileSessionController({
    required this.globalLayout,
    required this.registry,
    required this.opener,
    this.legacyDatabaseFile,
  });

  final StorageLayout globalLayout;
  final ProfileRegistry registry;
  final ProfileStoreOpener opener;

  /// Base histórica sin perfil; solo se copia al crear el primer perfil.
  final File? legacyDatabaseFile;

  StorageLayout? currentLayout;
  LocalProfile? currentProfile;
  LocalDatabase? currentDatabase;
  FileStore? currentStore;

  LocalDatabase? _legacyDatabase;

  /// Adopta un store ya abierto por `main()` para el perfil activo.
  void adoptExisting({
    required StorageLayout layout,
    required LocalProfile profile,
    required LocalDatabase database,
    required FileStore store,
  }) {
    currentLayout = layout;
    currentProfile = profile;
    currentDatabase = database;
    currentStore = store;
  }

  /// Adopta la base histórica abierta sin sesión (primera vez): el gate
  /// muestra el acceso y esta base se cierra al entrar a un espacio.
  void adoptLegacy({
    required LocalDatabase database,
    required FileStore store,
  }) {
    _legacyDatabase = database;
  }

  bool get hasSession => currentProfile != null && currentStore != null;

  /// Perfil activo persistido con sus stores abiertos, o null si no hay
  /// sesión (el gate muestra entonces la pantalla de acceso).
  Future<LocalProfile?> resolve() async {
    if (hasSession) return currentProfile;
    final identifier = await registry.activeIdentifier(globalLayout);
    if (identifier == null) return null;
    return enterProfile(identifier);
  }

  /// Entra a [identifier]: fija la sesión (`setActive`, que además toca
  /// el último uso) y abre los stores con el layout de su carpeta.
  Future<LocalProfile> enterProfile(String identifier) async {
    final profileLayout = await registry.layoutFor(globalLayout, identifier);
    await _closeCurrent();
    final database = await opener.open(profileLayout);
    currentLayout = profileLayout;
    currentDatabase = database;
    currentStore = FileStore(profileLayout, database);
    await registry.setActive(globalLayout, identifier);
    final profiles = await registry.list(globalLayout);
    currentProfile = profiles.firstWhere(
      (profile) => profile.identifier == identifier,
      orElse: () => LocalProfile(
        identifier: identifier,
        type: LocalProfileType.local,
        createdAt: DateTime.now(),
        lastUsedAt: DateTime.now(),
      ),
    );
    return currentProfile!;
  }

  /// Crea un perfil y entra a él. Si es el primero y hay datos legados
  /// sin perfil, corre la migración con conteos verificados y reescribe
  /// las rutas absolutas de las filas sobre la base del perfil.
  Future<LocalProfile> createFirst(String identifier) async {
    final profiles = await registry.list(globalLayout);
    final isFirst = profiles.isEmpty;
    final LocalProfile profile;
    if (isFirst) {
      // La existencia se captura ANTES de migrar: migrateLegacyData
      // borra el archivo legado tras copiarlo y verificar tamanos, asi
      // que comprobarlo despues dejaria la reescritura sin ejecutar y
      // las filas apuntarian a la raiz sin perfil.
      final legacyFile = legacyDatabaseFile;
      final hadLegacyDatabase = legacyFile != null && await legacyFile.exists();
      await _closeCurrent();
      profile = await registry.registerAndMigrateFirst(
        globalLayout,
        identifier,
        legacyDatabaseFile: legacyDatabaseFile,
      );
      if (hadLegacyDatabase) {
        final profileLayout =
            await registry.layoutFor(globalLayout, profile.identifier);
        if (await profileLayout.databaseFile.exists()) {
          final database = await opener.open(profileLayout);
          try {
            await database.rewriteRecordPaths(
              oldRoot: globalLayout.root.path,
              newRoot: profileLayout.root.path,
            );
          } finally {
            await database.close();
          }
        }
      }
    } else {
      profile = await registry.register(globalLayout, identifier);
    }
    await registry.setActive(globalLayout, profile.identifier);
    // enterProfile vuelve a fijar la sesión (y el último uso), sin
    // duplicar la creación ya hecha.
    return enterProfile(profile.identifier);
  }

  /// Sale: cierra los stores y borra la sesión persistida. Los perfiles
  /// guardados quedan visibles al volver al acceso.
  Future<void> signOut() async {
    await _closeCurrent();
    final session = globalLayout.sessionFile;
    if (await session.exists()) {
      await session.delete();
    }
  }

  /// Borra el perfil activo (registro y carpeta vía [deleteProfile],
  /// que ya limpia la sesión si era el activo) y cierra sus stores.
  Future<void> deleteActive() async {
    final identifier = currentProfile?.identifier;
    if (identifier == null) return;
    await deleteProfileById(identifier);
  }

  Future<void> deleteProfileById(String identifier) async {
    if (currentProfile?.identifier == identifier) {
      await _closeCurrent();
    }
    await registry.deleteProfile(globalLayout, identifier);
  }

  Future<List<LocalProfile>> listProfiles() => registry.list(globalLayout);

  Future<int> countRecordsFor(String identifier) async {
    final profileLayout = await registry.layoutFor(globalLayout, identifier);
    return opener.countRecords(profileLayout);
  }

  /// Archivos de la carpeta completa (lo que muestra la confirmación).
  Future<int> countFilesFor(String identifier) =>
      registry.countEntries(globalLayout, identifier);

  Future<void> _closeCurrent() async {
    final database = currentDatabase ?? _legacyDatabase;
    currentLayout = null;
    currentProfile = null;
    currentDatabase = null;
    currentStore = null;
    _legacyDatabase = null;
    if (database != null) {
      await database.close();
    }
  }

  Future<void> close() => _closeCurrent();
}
