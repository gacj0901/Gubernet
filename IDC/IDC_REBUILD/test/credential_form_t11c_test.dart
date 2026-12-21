import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/features/form/credential_form_page.dart';
import 'package:idc_rebuild/features/form/form_save_plan.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';

IdcRecord _record() {
  return IdcRecord(
    id: 't11c-id',
    jornadaId: 'jornada-t11c',
    nombre: 'Juan',
    paterno: 'Pérez',
    materno: 'López',
    fechaNacimiento: DateTime(1990, 5, 17),
    municipioInegi: '09001',
    filenameStem: 't11c-stem',
    filename: 't11c-stem.json',
    dedupeKey: 't11c-dedupe',
    createdAt: DateTime(2026, 12, 20, 10),
    estado: EstadoRegistro.revisar,
    motivosRevision: const <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
    curp: 'ABCD900517HDFXXXXX',
    claveElector: 'ABCDEFGHIJ1',
    numeroTelefonico: '5512345678',
    calle: 'Av. Siempre Viva',
    numeroDomicilio: '742',
    colonia: 'Centro',
    cp: '06000',
    seccion: '1234',
    municipio: 'Ciudad de México',
    referente: 'María Ejemplo',
    estadoNacimiento: 'Ciudad de México',
  );
}

FormSaveDecision _draftPlan() {
  return FormSavePlan.fromDraft(
    values: const <String, String>{
      'nombre': 'Juan',
      'paterno': 'Pérez',
      'materno': 'López',
      'curp': 'ABCD900517HDFXXXXX',
      'fechaNacimiento': '1990-05-17',
      'estadoNacimiento': 'Ciudad de México',
      'calle': 'Av. Siempre Viva',
      'numeroDomicilio': '742',
      'colonia': 'Centro',
      'cp': '06000',
      'municipio': 'Ciudad de México',
      'claveElector': 'ABCDEFGHIJ1',
      'seccion': '1234',
      'telefono': '5512345678',
      'referente': 'María Ejemplo',
    },
    confidenceByField: const <String, double>{
      'nombre': 0.99,
      'paterno': 0.40,
    },
    validationEstado: EstadoRegistro.revisar,
    validationMotivos: const <MotivoRevision>[
      MotivoRevision.ocrBajaConfianza,
    ],
  );
}

Future<void> _pump(
  WidgetTester tester, {
  required FormSaveDecision plan,
  IdcRecord? record,
  String? frente,
  String? reverso,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? IdcTheme.oscuro(),
      home: CredentialFormPage(
        plan: plan,
        existingRecord: record,
        originalImagePath: frente,
        digitalizedImagePath: reverso,
        onSaveEdited: (_) async {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void _superficieAlta(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('lectura: sin Guardar y sin tecla naranja, solo Editar',
      (tester) async {
    _superficieAlta(tester);
    await _pump(
      tester,
      plan: FormSavePlan.fromRecord(_record()),
      record: _record(),
    );

    expect(find.text('Guardar local'), findsNothing);
    expect(find.byType(IdcPrimaryButton), findsNothing);
    expect(find.text('Editar'), findsOneWidget);
    expect(find.byType(IdcKeyButton), findsOneWidget);
    final nombre = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombre.enabled, isFalse);
  });

  testWidgets(
      'Editar habilita campos y muestra Guardar/Cancelar (una sola naranja)',
      (tester) async {
    _superficieAlta(tester);
    await _pump(
      tester,
      plan: FormSavePlan.fromRecord(_record()),
      record: _record(),
    );

    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();

    expect(find.text('Guardar local'), findsOneWidget);
    expect(find.text('Cancelar'), findsOneWidget);
    expect(find.byType(IdcPrimaryButton), findsOneWidget);
    final nombre = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombre.enabled, isTrue);
  });

  testWidgets('imagen grande: abre, cambia de lado y cierra conservando estado',
      (tester) async {
    _superficieAlta(tester);
    final dir = Directory.systemTemp.createTempSync('t11c_img_');
    addTearDown(() {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {
        // Limpieza best-effort del temporal de la prueba.
      }
    });
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
    );
    final frente = File('${dir.path}/frente.png')..writeAsBytesSync(bytes);
    final reverso = File('${dir.path}/reverso.png')..writeAsBytesSync(bytes);

    await _pump(
      tester,
      plan: FormSavePlan.fromRecord(_record()),
      record: _record(),
      frente: frente.path,
      reverso: reverso.path,
    );

    // Entrar en edición y modificar un campo antes de abrir el visor.
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('field-nombre')),
      'Juan Carlos',
    );

    await tester.tap(find.byKey(const Key('thumb-frente')));
    await tester.pumpAndSettle();

    final scaffold = tester.widget<Scaffold>(
      find.byKey(const Key('visor-scaffold')),
    );
    expect(scaffold.backgroundColor, IdcTokens.pantalla);
    expect(find.byKey(const Key('visor-foto')), findsOneWidget);

    await tester.tap(find.byKey(const Key('visor-reverso')));
    await tester.pumpAndSettle();
    final imagen = tester.widget<Image>(
      find.byKey(const Key('visor-foto')),
    );
    expect((imagen.image as FileImage).file.path, reverso.path);

    await tester.tap(find.byKey(const Key('visor-cerrar')));
    await tester.pumpAndSettle();

    // El formulario regresa con su estado intacto: sigue en edición y el
    // texto modificado se conserva.
    expect(find.text('Guardar local'), findsOneWidget);
    final nombre = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombre.controller!.text, 'Juan Carlos');
  });

  testWidgets(
      'señales: filo ámbar en dudoso, punto naranja manual y derivado no capturable',
      (tester) async {
    _superficieAlta(tester);
    await _pump(tester, plan: _draftPlan(), record: _record());

    // Ámbar en el campo dudoso (paterno, confianza baja).
    expect(find.byIcon(Icons.help_outline), findsWidgets);
    final paterno = tester.widget<TextField>(
      find.byKey(const Key('field-paterno')),
    );
    final borde = paterno.decoration?.enabledBorder;
    expect(borde, isA<OutlineInputBorder>());
    expect(
      (borde! as OutlineInputBorder).borderSide.color,
      IdcTokens.revisarOscuro,
    );

    // Punto naranja en campos manuales (teléfono/referente).
    expect(find.byKey(const Key('attention-dot')), findsWidgets);

    // Derivado no capturable: ni tras Editar habilita fechaNacimiento.
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    final fecha = tester.widget<TextField>(
      find.byKey(const Key('field-fechaNacimiento')),
    );
    expect(fecha.enabled, isFalse);
    expect(fecha.readOnly, isTrue);

    // CURP en IBM Plex Mono.
    final curp = tester.widget<TextField>(
      find.byKey(const Key('field-curp')),
    );
    expect(curp.style?.fontFamily, contains('Mono'));
  });

  testWidgets('sin desborde en 392x871 y 360x640, oscuro y claro',
      (tester) async {
    addTearDown(tester.view.reset);
    for (final size in <Size>[const Size(392, 871), const Size(360, 640)]) {
      for (final theme in <ThemeData>[IdcTheme.oscuro(), IdcTheme.claro()]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        await _pump(
          tester,
          plan: FormSavePlan.fromRecord(_record()),
          record: _record(),
          theme: theme,
        );
        await tester.scrollUntilVisible(
          find.byKey(const Key('field-referente')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'desborde en $size');
      }
    }
  });
}
