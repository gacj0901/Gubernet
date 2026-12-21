import 'dart:typed_data';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:idc_rebuild/features/capture/camera_capture_page.dart';
import 'package:idc_rebuild/features/capture/digitalization_preview.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';
import 'package:image/image.dart' as img;

void main() {
  final original = _png(640, 400, 210, 70, 60);
  final frontDigital = _png(1600, 1009, 40, 180, 80);

  setUp(() => CameraCapturePage.cuadroVivo.value = null);
  tearDown(() => CameraCapturePage.cuadroVivo.value = null);

  // ---- Captura: una sola naranja, módulo abajo, sin marca/paso ----

  testWidgets('captura T11b: solo Capturar es naranja (única acción)',
      (tester) async {
    await _pumpCapture(tester);
    final primarias = tester.widgetList<IdcPrimaryButton>(
      find.byType(IdcPrimaryButton),
    );
    expect(primarias.length, 1, reason: 'una sola tecla naranja por pantalla');
    expect(find.byKey(CameraCapturePage.keyCapturar), findsOneWidget);
    expect(find.text('Capturar'), findsOneWidget);
    expect(find.text('ID-CAP'), findsNothing);
    expect(find.text('GUBER'), findsNothing);
    expect(find.text('Paso 1'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('captura T11b: píldora sol/luna arriba y alterna el tema',
      (tester) async {
    await _pumpCapture(tester, conPuerta: true);
    expect(find.byKey(const ValueKey('idc-theme-pill')), findsOneWidget);
    final antes = Theme.of(tester.element(find.text('Capturar')));
    expect(antes.brightness, Brightness.dark);
    await tester.tap(find.byKey(const ValueKey('idc-theme-pill')));
    await tester.pumpAndSettle();
    final despues = Theme.of(tester.element(find.text('Capturar')));
    expect(despues.brightness, Brightness.light);
    // La foto sigue sobre negro y la acción sigue naranja en claro.
    final area = tester.getRect(find.byKey(CameraCapturePage.keyImagen));
    final cont = tester.widget<Container>(
      find.byKey(CameraCapturePage.keyImagen),
    );
    expect(cont.color, IdcTokens.pantalla);
    expect(area.width, greaterThan(0));
    expect(IdcTokens.accion, const Color(0xFFFF4D00));
  });

  testWidgets(
      'captura T11b: interruptor Credencial/Fotocopia sin selector de lado',
      (tester) async {
    await _pumpCapture(tester, detector: _DetectorFalso());
    expect(find.text('Credencial'), findsOneWidget);
    expect(find.text('Fotocopia'), findsOneWidget);
    expect(find.text('Frente'), findsNothing);
    expect(find.text('Reverso'), findsNothing);
    // Sin frame aún no hay cuadro (nunca marco fijo); el detector inyectado
    // fija el cuadro al llegar bytes (ver _detectarCuadro).
    await tester.tap(find.byKey(const Key('capture-mode-fotocopia')));
    await tester.pump();
    expect(CameraCapturePage.cuadroVivo.value, isNull,
        reason: 'Fotocopia: sin guía ni encuadre automático');
    await tester.tap(find.byKey(const Key('capture-mode-credencial')));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'captura T11b: módulo fuera de la imagen (compacto/Zenfone/horizontal)',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final size in const [Size(392, 871), Size(871, 392), Size(360, 640)]) {
      tester.view.physicalSize = size;
      await _pumpCapture(tester);
      final imagen = tester.getRect(find.byKey(CameraCapturePage.keyImagen));
      final modulo = tester.getRect(find.byKey(const Key('capture-module')));
      expect(modulo.top, greaterThanOrEqualTo(imagen.bottom),
          reason: 'tamaño $size');
      expect(modulo.bottom, lessThanOrEqualTo(size.height),
          reason: 'tamaño $size');
      expect(tester.takeException(), isNull, reason: 'tamaño $size');
    }
  });

  testWidgets('captura T11b: miniatura galería, Flash y Lote en el módulo',
      (tester) async {
    var galeria = 0;
    await _pumpCapture(
      tester,
      selector: () async {
        galeria++;
        return _escribirTemporal(original);
      },
    );
    expect(find.byKey(CameraCapturePage.keyMiniatura), findsOneWidget);
    expect(find.byKey(CameraCapturePage.keyFlash), findsOneWidget);
    expect(find.byKey(const Key('capture-lote')), findsOneWidget);
    // Antes de capturar: la miniatura abre la galería.
    await tester.tap(find.byKey(CameraCapturePage.keyMiniatura));
    await tester.pumpAndSettle();
    expect(galeria, 1);
    expect(find.byKey(CameraCapturePage.keyMiniatura), findsOneWidget);
    // Flash alterna su estado (sin cámara no rompe).
    await tester.tap(find.byKey(CameraCapturePage.keyFlash));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  // ---- Vista previa: una sola naranja, esquinas solo al ajustar ----

  testWidgets(
      'vista previa T11b: solo Aceptar es naranja; Repetir/Ajustar acero',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await CapturePreviewBuilder(
      detector: _DetectorFalso(),
      rectifier: rectifier,
    ).prepare(original);
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.oscuro(),
      home: Scaffold(
        body: DigitalizationPreview(
          front: preview,
          rectifier: rectifier,
          onAccept: (_) {},
          onRepeat: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(IdcPrimaryButton), findsOneWidget);
    expect(find.text('Aceptar'), findsOneWidget);
    expect(find.text('Repetir'), findsOneWidget);
    expect(find.text('Ajustar'), findsOneWidget);
    expect(find.text('Aceptar y continuar'), findsNothing);
    expect(find.text('Ajustar esquinas'), findsNothing);
    expect(find.text('Listo ajuste'), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
    expect(find.byType(OutlinedButton), findsNothing);
    // Esquinas invisibles hasta Ajustar.
    expect(find.byKey(const Key('digitalization-corner-0')), findsNothing);
    await tester.tap(find.text('Ajustar'));
    await tester.pump();
    expect(find.byKey(const Key('digitalization-corner-0')), findsOneWidget);
    expect(find.byType(IdcPrimaryButton), findsOneWidget,
        reason: 'al ajustar, Listo es la única naranja');
    expect(find.text('Listo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'vista previa T11b: flujo captura → vista previa intacto (Aceptar)',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await CapturePreviewBuilder(
      detector: _DetectorFalso(),
      rectifier: rectifier,
    ).prepare(original);
    var acepto = 0;
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.claro(),
      home: Scaffold(
        body: DigitalizationPreview(
          front: preview,
          rectifier: rectifier,
          onAccept: (_) => acepto++,
          onRepeat: (_) => acepto = -99,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    // Imagen sobre negro, controles fuera de la imagen.
    final imagen = tester.getRect(
      find.byKey(const Key('digitalization-image-area')),
    );
    final controles = tester.getRect(
      find.byKey(const Key('digitalization-controls')),
    );
    expect(controles.top, greaterThanOrEqualTo(imagen.bottom));
    await tester.tap(find.text('Aceptar'));
    await tester.pump();
    expect(acepto, 1, reason: 'Aceptar conserva el paso siguiente cerrado');
  });

  testWidgets('vista previa T11b: miniatura de teléfono en fotocopia',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital, frontDigital]);
    final front = await CapturePreviewBuilder(
      detector: _DetectorFalso(),
      rectifier: rectifier,
    ).prepare(original);
    final phone = await CapturePreviewBuilder(
      detector: _DetectorFalso(),
      rectifier: rectifier,
    ).prepare(original);
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.oscuro(),
      home: Scaffold(
        body: DigitalizationPreview(
          front: front,
          phoneCrop: phone,
          rectifier: rectifier,
          onAccept: (_) {},
          onRepeat: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('digitalization-thumbnail-phone')),
        findsOneWidget);
    expect(find.text('Teléfono'), findsOneWidget);
    await tester.tap(find.byKey(const Key('digitalization-thumbnail-phone')));
    await tester.pumpAndSettle();
    expect(find.text('Teléfono'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'captura+vista previa T11b: sin desborde compacto Zenfone (oscuro y claro)',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(392, 871); // ~1080×2400 lógicos
    for (final oscuro in [true, false]) {
      await _pumpCapture(tester, oscuro: oscuro);
      expect(tester.takeException(), isNull,
          reason: oscuro ? 'oscuro' : 'claro');
      final rectifier = _RecordingRectifier([frontDigital]);
      final preview = await CapturePreviewBuilder(
        detector: _DetectorFalso(),
        rectifier: rectifier,
      ).prepare(original);
      await tester.pumpWidget(MaterialApp(
        theme: oscuro ? IdcTheme.oscuro() : IdcTheme.claro(),
        home: Scaffold(
          body: DigitalizationPreview(
            front: preview,
            rectifier: rectifier,
            onAccept: (_) {},
            onRepeat: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull,
          reason: oscuro ? 'previa oscuro' : 'previa claro');
    }
  });
}

List<double>? descripCuadro() => CameraCapturePage.cuadroVivo.value;

Future<void> _pumpCapture(
  WidgetTester tester, {
  bool oscuro = true,
  bool conPuerta = false,
  _DetectorFalso? detector,
  SelectorGaleria? selector,
}) async {
  final pagina = CameraCapturePage(
    iniciarCamara: false,
    detector: detector,
    selectorGaleria: selector,
  );
  if (conPuerta) {
    await tester.pumpWidget(IdcAppGate(
      leerOscuro: () async => oscuro,
      mostrarSplash: false,
      home: (_) => pagina,
    ));
  } else {
    await tester.pumpWidget(_conTema(pagina, oscuro: oscuro));
  }
  await tester.pumpAndSettle();
}

Widget _conTema(Widget home, {required bool oscuro}) => MaterialApp(
      theme: oscuro ? IdcTheme.oscuro() : IdcTheme.claro(),
      home: Scaffold(body: home),
    );

Future<String> _escribirTemporal(Uint8List bytes) async {
  final archivo = File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}idc_t11b_thumb.png',
  );
  await archivo.writeAsBytes(bytes, flush: true);
  return archivo.path;
}

final _quad = NormalizedQuadrilateral(
  topLeft: NormalizedPoint(.12, .18),
  topRight: NormalizedPoint(.88, .22),
  bottomRight: NormalizedPoint(.9, .82),
  bottomLeft: NormalizedPoint(.1, .78),
);

class _DetectorFalso implements IDetectorMargenes {
  @override
  Future<List<DetectedQuadrilateral>> detect(Uint8List image) async => [
        DetectedQuadrilateral(corners: _quad, confidence: .95),
      ];
}

class _RecordingRectifier implements IRectificador {
  _RecordingRectifier(this.outputs);
  final List<Uint8List> outputs;
  final received = <Uint8List>[];

  @override
  Future<Uint8List> rectify(
    Uint8List image,
    NormalizedQuadrilateral corners, {
    required int outputWidth,
    required int outputHeight,
  }) async {
    received.add(Uint8List.fromList(image));
    final i = received.length - 1;
    return Uint8List.fromList(
      outputs[i < outputs.length ? i : outputs.length - 1],
    );
  }
}

Uint8List _png(int w, int h, int r, int g, int b) {
  final image = img.Image(width: w, height: h);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodePng(image));
}

/// Host mínimo solo para la primera carga del test de vista previa
/// (la página real se monta justo después con el mismo tema).
class DigitalizationPreviewPageHost extends StatelessWidget {
  const DigitalizationPreviewPageHost({super.key});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
