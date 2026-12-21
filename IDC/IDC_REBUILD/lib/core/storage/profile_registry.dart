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

/// Registro local de perfiles y sesión persistida del perfil activo.
///
/// El registro vive en `profiles.json` y la sesión en `session.json`, ambos
/// en la raíz del [StorageLayout]; la carpeta de cada espacio vive en
/// `profiles/<identificador>/`. Borrar un perfil elimina su entrada y su
/// carpeta completa sin tocar los demás; si era el activo, limpia la
/// sesión. La confirmación con identificador y conteo va en la UI (f2),
/// sin contraseña.
class ProfileRegistry {
  const ProfileRegistry();

  static final _identifierPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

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

  /// Registra el identificador si no existe (crea su carpeta) y actualiza
  /// el último uso. No hay cuenta ni contraseña: solo el registro local.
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
    await layout.profileDirectory(id).create(recursive: true);
    await layout.profilePendingDirectory(id).create(recursive: true);
    await layout.profileSentDirectory(id).create(recursive: true);
    await _writeProfiles(layout, profiles);
    return profile;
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

  static String _validateIdentifier(String identifier) {
    final value = identifier.trim();
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        !_identifierPattern.hasMatch(value)) {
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
