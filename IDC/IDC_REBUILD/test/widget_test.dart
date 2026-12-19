import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/preview_web.dart';

void main() {
  testWidgets('el fixture sintético completa preview, formulario y lote local',
      (tester) async {
    await tester.pumpWidget(const PreviewWebApp());
    await tester.pumpAndSettle();

    expect(find.text('Seleccionar archivo'), findsOneWidget);
    expect(find.text('Cámara simulada'), findsOneWidget);
    expect(find.text('ENVÍO DESACTIVADO'), findsOneWidget);

    final scrollable = find.byType(Scrollable).first;
    final galleryButton = find.text('Galería (selección múltiple)');
    await tester.scrollUntilVisible(galleryButton, 220, scrollable: scrollable);
    expect(galleryButton, findsOneWidget);

    final synthetic = find.text('Usar archivo de imagen sintético');
    await tester.scrollUntilVisible(synthetic, 220, scrollable: scrollable);
    await tester.tap(synthetic);
    await tester.pumpAndSettle();
    expect(find.text('Vista previa digitalizada'), findsOneWidget);
    expect(find.text('Imagen ficticia de prueba'), findsOneWidget);

    await tester.tap(find.text('Ajustar esquinas'));
    await tester.pumpAndSettle();
    expect(find.text('Listo ajuste'), findsOneWidget);
    await tester.tap(find.text('Listo ajuste'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aceptar y continuar'));
    await tester.pumpAndSettle();

    expect(find.text('Formulario de revisión'), findsOneWidget);
    expect(find.text('PRUEBA'), findsOneWidget);
    final saveButton = find.text('Guardar localmente');
    await tester.scrollUntilVisible(
      saveButton,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(find.text('Lote temporal · 1 registro(s)'), findsOneWidget);
    expect(find.textContaining('PENDIENTE'), findsWidgets);
    expect(find.text('Envío desactivado'), findsOneWidget);
  });
}
