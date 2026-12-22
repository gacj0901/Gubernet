import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/storage/profile_registry.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';

void main() {
  group('T11f1 Corrección 3: registro local sin cuenta ni contraseña', () {
    late Directory tempRoot;
    late StorageLayout layout;
    const registry = ProfileRegistry();

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('idc-profiles-');
      layout = StorageLayout.forTesting(Directory('${tempRoot.path}/IDC'));
      await layout.profilesRoot.create(recursive: true);
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
      'borrar elimina entrada del registro y carpeta completa; '
      'el otro espacio queda intacto',
      () async {
        final created = DateTime.utc(2026, 12, 20, 8);
        await registry.register(layout, 'espacio-uno', now: created);
        await registry.register(layout, 'espacio-dos', now: created);

        final oneDir = layout.profileDirectory('espacio-uno');
        final twoDir = layout.profileDirectory('espacio-dos');
        await File('${oneDir.path}${Platform.pathSeparator}nota.txt')
            .writeAsString('uno');
        await File('${twoDir.path}${Platform.pathSeparator}dato.txt')
            .writeAsString('dos-intacto');

        await registry.deleteProfile(layout, 'espacio-uno');

        final remaining = await registry.list(layout);
        expect(
          remaining.map((profile) => profile.identifier),
          ['espacio-dos'],
        );
        expect(await oneDir.exists(), isFalse);
        expect(await twoDir.exists(), isTrue);
        expect(
          await File('${twoDir.path}${Platform.pathSeparator}dato.txt')
              .readAsString(),
          'dos-intacto',
        );
      },
    );

    test('borrar el activo limpia la sesión persistida', () async {
      final created = DateTime.utc(2026, 12, 20, 8);
      await registry.register(layout, 'espacio-uno', now: created);
      await registry.register(layout, 'espacio-dos', now: created);
      await registry.setActive(layout, 'espacio-uno', now: created);
      expect(await layout.sessionFile.exists(), isTrue);
      expect(await registry.activeIdentifier(layout), 'espacio-uno');

      await registry.deleteProfile(layout, 'espacio-uno');

      expect(await layout.sessionFile.exists(), isFalse);
      expect(await registry.activeIdentifier(layout), isNull);
      final remaining = await registry.list(layout);
      expect(
        remaining.map((profile) => profile.identifier),
        ['espacio-dos'],
      );
    });

    test(
      'perfil gubernet simulado obtiene su carpeta propia con la misma '
      'estructura y cero mezcla con un perfil local',
      () async {
        final created = DateTime.utc(2026, 12, 21, 10);
        final local =
            await registry.register(layout, 'espacio-local', now: created);
        // Simulado, sin red ni contraseña: solo el tipo en el registro.
        final gubernet = await registry.register(
          layout,
          'usuario-gubernet',
          type: LocalProfileType.gubernet,
          now: created,
        );
        expect(local.type, LocalProfileType.local);
        expect(gubernet.type, LocalProfileType.gubernet);

        final profiles = await registry.list(layout);
        expect(profiles.map((p) => p.identifier), [
          'espacio-local',
          'usuario-gubernet',
        ]);
        expect(profiles[0].type, LocalProfileType.local);
        expect(profiles[1].type, LocalProfileType.gubernet);

        final localDir = layout.profileDirectory('espacio-local');
        final govDir = layout.profileDirectory('usuario-gubernet');
        expect(localDir.path, isNot(govDir.path));
        expect(await localDir.exists(), isTrue);
        expect(await govDir.exists(), isTrue);

        // Misma estructura canónica dentro de cada carpeta, sin importar
        // el tipo: 01_PENDIENTES/ y 02_CORTES_ENVIADOS/.
        expect(StorageLayout.pendingName, '01_PENDIENTES');
        expect(StorageLayout.sentName, '02_CORTES_ENVIADOS');
        for (final id in ['espacio-local', 'usuario-gubernet']) {
          expect(await layout.profilePendingDirectory(id).exists(), isTrue,
              reason: '$id debe tener sus pendientes propios');
          expect(await layout.profileSentDirectory(id).exists(), isTrue,
              reason: '$id debe tener sus enviados propios');
          expect(
            layout.profilePendingDirectory(id).path.replaceAll(r'\', '/'),
            contains(
                'profiles/${StorageLayout.internalIdForIdentifier(id)}/${StorageLayout.pendingName}'),
          );
          expect(
            layout.profileSentDirectory(id).path.replaceAll(r'\', '/'),
            contains(
                'profiles/${StorageLayout.internalIdForIdentifier(id)}/${StorageLayout.sentName}'),
          );
        }

        // Cero mezcla: un archivo en un perfil no aparece en el otro.
        await File('${layout.profilePendingDirectory('espacio-local').path}'
                '${Platform.pathSeparator}local.json')
            .writeAsString('local');
        await File('${layout.profilePendingDirectory('usuario-gubernet').path}'
                '${Platform.pathSeparator}gov.json')
            .writeAsString('gubernet');
        await File('${layout.profileSentDirectory('usuario-gubernet').path}'
                '${Platform.pathSeparator}gov-corte.json')
            .writeAsString('gubernet');

        expect(await registry.countEntries(layout, 'espacio-local'), 1);
        expect(await registry.countEntries(layout, 'usuario-gubernet'), 2);
        expect(
          await File('${layout.profilePendingDirectory('espacio-local').path}'
                  '${Platform.pathSeparator}local.json')
              .readAsString(),
          'local',
        );
        expect(
          await File(
                  '${layout.profilePendingDirectory('usuario-gubernet').path}'
                  '${Platform.pathSeparator}local.json')
              .exists(),
          isFalse,
        );
        expect(
          await File('${layout.profilePendingDirectory('espacio-local').path}'
                  '${Platform.pathSeparator}gov.json')
              .exists(),
          isFalse,
        );

        final children = await layout.profilesRoot.list().toList();
        expect(
          children.map((e) => e.path.split(Platform.pathSeparator).last),
          containsAll([
            StorageLayout.internalIdForIdentifier('espacio-local'),
            StorageLayout.internalIdForIdentifier('usuario-gubernet'),
          ]),
        );
      },
    );

    test('registrar conserva tipo local, fechas y último uso', () async {
      final created = DateTime.utc(2026, 12, 20, 8);
      final later = DateTime.utc(2026, 12, 21, 9, 30);

      final profile = await registry.register(
        layout,
        'espacio-uno',
        now: created,
      );
      expect(profile.type, LocalProfileType.local);
      expect(profile.createdAt, created);
      expect(profile.lastUsedAt, created);

      await registry.touch(layout, 'espacio-uno', now: later);
      final profiles = await registry.list(layout);
      expect(profiles, hasLength(1));
      expect(profiles.single.type, LocalProfileType.local);
      expect(profiles.single.createdAt, created);
      expect(profiles.single.lastUsedAt, later);

      // El campo de tipo ya acepta gubernet para cuando exista la plataforma.
      expect(LocalProfileType.fromWireValue('gubernet'),
          LocalProfileType.gubernet);
      expect(LocalProfileType.fromWireValue(null), LocalProfileType.local);
    });
  });
}
