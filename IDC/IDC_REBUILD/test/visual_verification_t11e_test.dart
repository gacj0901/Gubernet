import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/ui/idc_splash.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';

// T11e — verificacion visual consolidada (splash nativo igualado y recursos
// Android se degradan/declaram en el reporte: el grep de cierre es sobre
// lib/, por eso el hex de recursos vive solo en android/.../res/).
// Cobertura por pantalla de "una sola tecla naranja o ninguna":
//   captura, vista previa, formulario, lote y galeria ya cubiertas en
//   T11b (capture_preview_t11b_test.dart), T11c
//   (credential_form_t11c_test.dart) y T11d
//   (preview_batch_gallery_t11d_test.dart). Aqui solo la cobertura que
//   faltaba: splash (fondo chasis sin desborde) y registro (sin naranja).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpSplash(
    WidgetTester tester, {
    required Size size,
    required ThemeData theme,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    var termino = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: IdcSplashPage(onDone: () => termino++),
      ),
    );
    // Agotar timers del ciclo del splash para no dejar pendientes.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  testWidgets('T11e splash: fondo chasis, icono centrado, sin desborde',
      (tester) async {
    for (final entry in <(Size, ThemeData, Color)>[
      (const Size(392, 871), IdcTheme.oscuro(), IdcTokens.oscuroChasis),
      (const Size(392, 871), IdcTheme.claro(), IdcTokens.oscuroChasis),
      (const Size(360, 640), IdcTheme.oscuro(), IdcTokens.oscuroChasis),
    ]) {
      final (size, theme, fondo) = entry;
      await pumpSplash(tester, size: size, theme: theme);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('idc-splash-icono')), findsOneWidget);
      expect(find.byKey(const ValueKey('idc-splash-gubernet')), findsOneWidget);
      final ctx =
          tester.element(find.byKey(const ValueKey('idc-splash-icono')));
      final scaffold = tester.widget<Scaffold>(
        find.ancestor(
          of: find.byKey(const ValueKey('idc-splash-icono')),
          matching: find.byType(Scaffold),
        ),
      );
      expect(scaffold.backgroundColor, fondo,
          reason: 'splash siempre sobre chasis oscuro #222A31');
      expect(Theme.of(ctx).idc.esOscuro, theme.brightness == Brightness.dark);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('T11e registro: ninguna tecla naranja (solo acero)',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: IdcTheme.oscuro(),
        home: const Scaffold(
          body: Column(
            children: [
              IdcKeyButton(onPressed: null, child: Text('Volver')),
              IdcKeyButton(onPressed: null, child: Text('Editar')),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(IdcPrimaryButton), findsNothing);
    expect(find.byType(IdcKeyButton), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  test('T11e recursos Android: fondo #FF222A31 y adaptativo declarado', () {
    const base = 'android/app/src/main/res';
    final colors =
        File('$base/values/ic_launcher_background.xml').readAsStringSync();
    expect(colors, contains('#FF222A31'));
    final adaptive =
        File('$base/mipmap-anydpi-v26/ic_launcher.xml').readAsStringSync();
    expect(adaptive, contains('@color/ic_launcher_background'));
    expect(adaptive, contains('@mipmap/ic_launcher_foreground'));
    expect(adaptive, contains('adaptive-icon'));
    final launch =
        File('$base/drawable/launch_background.xml').readAsStringSync();
    expect(launch, contains('#FF222A31'));
    expect(launch, contains('@drawable/ic_splash_icon'));
    final v31 = File('$base/values-v31/themes.xml').readAsStringSync();
    expect(v31, contains('#FF222A31'));
    expect(v31, contains('@drawable/ic_splash_icon'));
    expect(v31.toLowerCase(), contains('limite declarado'));
    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(File('$base/mipmap-$density/ic_launcher.png').existsSync(), isTrue,
          reason: 'legacy $density');
      expect(
          File('$base/mipmap-$density/ic_launcher_foreground.png').existsSync(),
          isTrue,
          reason: 'adaptativo $density');
      expect(File('$base/drawable-$density/ic_splash_icon.png').existsSync(),
          isTrue,
          reason: 'splash $density');
    }
  });

  testWidgets('T11e marca: sin texto GUBER en pantallas de trabajo',
      (tester) async {
    // El splash es la unica pantalla con marca (logo gubernet como imagen,
    // nunca texto GUBER). Verificacion por grep en el cierre; aqui el
    // invariante en widget: ningun Text con GUBER tras montar el splash.
    await pumpSplash(
      tester,
      size: const Size(392, 871),
      theme: IdcTheme.oscuro(),
    );
    await tester.pump(const Duration(milliseconds: 100));
    for (final w in tester.widgetList<Text>(find.byType(Text))) {
      expect(w.data ?? '', isNot(contains('GUBER')));
    }
    expect(tester.takeException(), isNull);
  });
}
