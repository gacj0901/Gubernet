import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/storage/profile_registry.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:idc_rebuild/features/access/delete_profile_confirmation.dart';

void main() {
  testWidgets(
    'T11f1 f2: la confirmación muestra identificador y conteo, sin contraseña',
    (tester) async {
      final layout = StorageLayout.forTesting(Directory('profiles-f2'));
      final profile = LocalProfile(
        identifier: 'espacio-uno',
        type: LocalProfileType.local,
        createdAt: DateTime.utc(2026, 12, 20, 8),
        lastUsedAt: DateTime.utc(2026, 12, 20, 8),
      );

      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDeleteProfileConfirmation(
                    context,
                    layout: layout,
                    profile: profile,
                    fileCount: 3,
                  );
                },
                child: const Text('Abrir'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir'));
      await tester.pumpAndSettle();

      expect(find.text('Borrar espacio local'), findsOneWidget);
      expect(find.textContaining('espacio-uno'), findsWidgets);
      expect(find.textContaining('3'), findsWidgets);
      expect(find.text('Cancelar'), findsOneWidget);
      expect(find.text('Borrar'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.text('Contraseña'), findsNothing);

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    },
  );
}
