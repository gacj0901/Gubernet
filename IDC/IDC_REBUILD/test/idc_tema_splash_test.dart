import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/ui/idc_splash.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('splash T11a: 2 s exactos sin toque para saltar', (tester) async {
    var termino = 0;
    await tester.pumpWidget(MaterialApp(
      home: IdcSplashPage(onDone: () => termino++),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('idc-splash-icono')), findsOneWidget);
    expect(find.byKey(const ValueKey('idc-splash-gubernet')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1900));
    expect(termino, 0);
    await tester.tap(find.byKey(const ValueKey('idc-splash-icono')));
    await tester.pump();
    expect(termino, 0, reason: 'el splash no se salta al tocar');
    await tester.pump(const Duration(milliseconds: 100));
    expect(termino, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(termino, 1, reason: 'onDone una sola vez');
  });

  test('tema T11a: oscuro por defecto y claro recordado', () async {
    SharedPreferences.setMockInitialValues({});
    expect(await IdcThemePill.leerOscuroGuardado(), isTrue);
    SharedPreferences.setMockInitialValues({IdcThemePill.prefKey: false});
    expect(await IdcThemePill.leerOscuroGuardado(), isFalse);
    await IdcThemePill.guardarOscuro(true);
    expect(await IdcThemePill.leerOscuroGuardado(), isTrue);
  });

  testWidgets('puerta T11a: splash y luego contenido, oscuro por defecto',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(IdcAppGate(
      leerOscuro: () async => true,
      home: (_) => const Text('captura'),
    ));
    await tester.pump();
    expect(find.text('captura'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('captura'), findsOneWidget);
    final ctx = tester.element(find.text('captura'));
    expect(Theme.of(ctx).idc.esOscuro, isTrue);
  });

  testWidgets('puerta T11a: claro recordado llega antes del contenido',
      (tester) async {
    await tester.pumpWidget(IdcAppGate(
      leerOscuro: () async => false,
      home: (_) => const Text('captura'),
    ));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.text('captura'));
    expect(Theme.of(ctx).idc.esOscuro, isFalse);
    expect(Theme.of(ctx).idc.chasis, IdcTokens.claroChasis);
    // Invariante (a): sobre_imagen igual en ambos temas, nunca texto claro.
    expect(IdcTema.claro.sobreImagen, IdcTokens.sobreImagen);
    expect(IdcTema.oscuro.sobreImagen, IdcTokens.sobreImagen);
    expect(IdcTema.claro.sobreImagen, isNot(IdcTokens.claroTexto));
  });

  test('tokens T11a (d): gradiente, canto y sombra son roles distintos', () {
    expect(IdcTokens.accionAlto, const Color(0xFFFF5C14));
    expect(IdcTokens.accionBajo, const Color(0xFFF24400));
    expect(IdcTokens.accionCanto, const Color(0xFFB23400));
    expect(IdcTokens.sombraAccion, const Color(0xFFC23A00));
    expect(IdcTokens.sombraAccion, isNot(IdcTokens.accionCanto));
    expect(IdcTokens.pantalla, const Color(0xFF050505));
  });
}
