import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/features/form/credential_form_page.dart';
import 'package:idc_rebuild/features/form/form_save_plan.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';

IdcRecord _record() {
  return IdcRecord(
    id: 'test-id',
    jornadaId: 'jornada-test',
    nombre: 'Juan',
    paterno: 'Pérez',
    materno: 'López',
    fechaNacimiento: DateTime(1990, 5, 17),
    municipioInegi: '09001',
    filenameStem: 'test-stem',
    filename: 'test-stem.json',
    dedupeKey: 'test-dedupe',
    createdAt: DateTime(2026, 12, 20, 10),
    estado: EstadoRegistro.revisar,
    motivosRevision: const <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
    curp: 'ABCD900517HDFXXXX9',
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

void main() {
  testWidgets(
      'abre en lectura, Editar habilita, derivados bloqueados, '
      'ámbar visible, punto naranja y Guardar local anclado sin envío',
      (tester) async {
    // Superficie alta para que el ListView construya todos los bloques.
    tester.view.physicalSize = const Size(1200, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final record = _record();
    final plan = FormSavePlan.fromDraft(
      values: const <String, String>{
        'nombre': 'Juan',
        'paterno': 'Pérez',
        'materno': 'López',
        'curp': 'ABCD900517HDFXXXX9',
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

    IdcRecord? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: CredentialFormPage(
          plan: plan,
          existingRecord: record,
          onSaveEdited: (edited) async {
            saved = edited;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Bloques visibles.
    expect(find.text('Identidad'), findsOneWidget);
    expect(find.text('Domicilio'), findsOneWidget);
    expect(find.text('Electoral'), findsWidgets);
    expect(find.text('Contacto'), findsWidgets);
    expect(find.text('Vínculo'), findsOneWidget);

    // Vínculo por defecto Simpatizante; sin botón de envío.
    expect(find.text('Simpatizante'), findsOneWidget);
    expect(find.text('Afiliado'), findsOneWidget);
    expect(find.text('Comité'), findsOneWidget);
    expect(find.textContaining('Enviar'), findsNothing);

    // T11c: en lectura no hay Guardar local ni tecla naranja; solo Editar.
    expect(find.text('Guardar local'), findsNothing);
    expect(find.byType(IdcPrimaryButton), findsNothing);

    // Apertura en lectura: campos deshabilitados y botón Editar visible.
    final nombreField = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombreField.enabled, isFalse);
    expect(find.text('Editar'), findsOneWidget);

    // Derivados atenuados/no editables incluso tras Editar.
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    final fechaField = tester.widget<TextField>(
      find.byKey(const Key('field-fechaNacimiento')),
    );
    expect(fechaField.enabled, isFalse);
    final nombreAfter = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombreAfter.enabled, isTrue);

    // Ámbar en el dudoso (paterno) y punto naranja en teléfono/referente.
    expect(find.byIcon(Icons.help_outline), findsWidgets);
    expect(find.byKey(const Key('attention-dot')), findsWidgets);

    // Editar y guardar: el callback recibe el registro con el texto nuevo,
    // derivados intactos y motivos originales conservados (salvo la
    // revalidación CURP/teléfono al guardar, spec §4; aquí la CURP del
    // fixture trae dígito verificador válido, por eso no entra motivo).
    await tester.enterText(
      find.byKey(const Key('field-nombre')),
      'Juan Carlos',
    );
    final afiliado = find.text('Afiliado');
    await tester.scrollUntilVisible(
      afiliado,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(afiliado);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Guardar local'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.nombre, 'Juan Carlos');
    expect(saved!.vinculo, Vinculo.afiliado);
    expect(saved!.fechaNacimiento, DateTime(1990, 5, 17));
    expect(saved!.estado, EstadoRegistro.revisar);
    expect(
      saved!.motivosRevision,
      <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
    );
    saved!.validate();

    // Tras guardar vuelve a lectura.
    expect(find.text('Editar'), findsOneWidget);
  });

  // T11c — Puente eliminado: la página consume `IdcTokens` y el rol de tema
  // directamente. Estos dos casos verifican el rol `tema.idc` por brillo
  // (antes expuesto por el puente `FormPalette`).
  testWidgets('tema T11a oscuro: rol oscuro y contrato #FF4D00',
      (tester) async {
    late IdcTema oscuro;
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.oscuro(),
      home: Builder(builder: (context) {
        oscuro = Theme.of(context).idc;
        return const SizedBox.shrink();
      }),
    ));
    await tester.pump();
    expect(oscuro.accion, IdcTokens.accion);
    expect(oscuro.chasis, IdcTokens.oscuroChasis);
    expect(oscuro.revisar, IdcTokens.revisarOscuro);
  });

  testWidgets('tema T11a claro: rol claro y contrato #FF4D00', (tester) async {
    late IdcTema claro;
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.claro(),
      home: Builder(builder: (context) {
        claro = Theme.of(context).idc;
        return const SizedBox.shrink();
      }),
    ));
    await tester.pump();
    expect(claro.accion, IdcTokens.accion);
    expect(claro.chasis, IdcTokens.claroChasis);
    expect(claro.revisar, IdcTokens.revisarClaro);
    // sobre_imagen invariante: nunca el texto del tema claro.
    expect(IdcTokens.sobreImagen, const Color(0xFFF2F5F7));
    expect(IdcTokens.sobreImagen, IdcTema.claro.sobreImagen);
    expect(IdcTema.claro.sobreImagen, isNot(IdcTokens.claroTexto));
  });
}
