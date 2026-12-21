import 'package:flutter/material.dart';

import '../../core/storage/profile_registry.dart';
import '../../core/storage/storage_layout.dart';
import '../../ui/idc_tokens.dart';

/// Confirmación del borrado de un espacio local (UI de f2).
///
/// Sin contraseña: muestra el identificador y el conteo de archivos y
/// pide confirmar. El borrado en sí lo hace [ProfileRegistry.deleteProfile].
Future<bool> showDeleteProfileConfirmation(
  BuildContext context, {
  required StorageLayout layout,
  required LocalProfile profile,
  required int fileCount,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Borrar espacio local'),
      content: Text(
        'Se borrará ${profile.identifier} y su carpeta completa '
        'con $fileCount archivo(s). Los demás espacios no se tocan. '
        'Esta acción no se puede deshacer.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        IdcKeyButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Borrar'),
        ),
      ],
    ),
  );
  return result ?? false;
}
