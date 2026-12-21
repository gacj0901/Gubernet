import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:idc_rebuild/features/capture/digitalization_preview.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';
import 'package:image/image.dart' as img;

void main() {
  final original = _png(640, 400, 210, 70, 60);
  final backOriginal = _png(640, 400, 180, 120, 40);
  final frontDigital = _png(1600, 1009, 40, 180, 80);
  final backDigital = _png(1600, 1009, 50, 90, 200);

  testWidgets('muestra digitalizada de frente y reverso con miniaturas',
      (tester) async {
    final frontRectifier = _RecordingRectifier([frontDigital]);
    final backRectifier = _RecordingRectifier([backDigital]);
    final front = await _prepare(original, frontRectifier);
    final back = await _prepare(backOriginal, backRectifier);
    var accepted = 0;

    await _pump(
      tester,
      DigitalizationPreview(
        front: front,
        back: back,
        rectifier: frontRectifier,
        onAccept: (_) => accepted++,
        onRepeat: (_) {},
      ),
    );

    expect(_displayedImage(tester), orderedEquals(frontDigital));
    expect(_displayedImage(tester), isNot(orderedEquals(original)));
    expect(
      find.byKey(const Key('digitalization-thumbnail-front')),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('digitalization-thumbnail-back')),
      findsOneWidget,
    );
    expect(find.byType(DropdownButton), findsNothing);

    await tester.tap(find.byKey(const Key('digitalization-thumbnail-back')));
    await tester.pumpAndSettle();
    expect(_displayedImage(tester), orderedEquals(backDigital));
    await tester.tap(find.byKey(const Key('digitalization-thumbnail-front')));
    await tester.pumpAndSettle();
    expect(_displayedImage(tester), orderedEquals(frontDigital));
    expect(accepted, 0);
  });

  testWidgets('las esquinas solo son visibles durante Ajustar', (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await _prepare(original, rectifier);
    await _pump(tester, _previewWidget(preview, rectifier));

    expect(find.byKey(const Key('digitalization-corner-0')), findsNothing);
    await tester.tap(find.byKey(const Key('digitalization-adjust')));
    await tester.pump();
    for (var index = 0; index < 4; index++) {
      expect(
        find.byKey(Key('digitalization-corner-$index')),
        findsOneWidget,
      );
    }
    expect(_displayedImage(tester), orderedEquals(original));

    await tester.tap(find.byKey(const Key('digitalization-cancel-adjustment')));
    await tester.pump();
    expect(find.byKey(const Key('digitalization-corner-0')), findsNothing);
    expect(_displayedImage(tester), orderedEquals(frontDigital));
  });

  testWidgets('Aceptar es lo único que habilita el paso siguiente y extrae',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await _prepare(original, rectifier);
    var extractionCalls = 0;
    var canContinue = false;
    late StateSetter updateHost;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              updateHost = setState;
              return Column(
                children: [
                  Expanded(
                    child: DigitalizationPreview(
                      front: preview,
                      rectifier: rectifier,
                      onAccept: (_) => updateHost(() {
                        extractionCalls++;
                        canContinue = true;
                      }),
                      onRepeat: (_) {},
                    ),
                  ),
                  FilledButton(
                    key: const Key('test-next-step'),
                    onPressed: canContinue ? () {} : null,
                    child: const Text('Paso siguiente'),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(extractionCalls, 0);
    expect(_nextButton(tester).onPressed, isNull);
    await tester.tap(find.byKey(const Key('digitalization-adjust')));
    await tester.pump();
    expect(extractionCalls, 0);
    await tester.tap(find.byKey(const Key('digitalization-cancel-adjustment')));
    await tester.pump();
    expect(extractionCalls, 0);

    await tester.tap(find.byKey(const Key('digitalization-accept')));
    await tester.pump();
    expect(extractionCalls, 1);
    expect(_nextButton(tester).onPressed, isNotNull);
  });

  testWidgets('Repetir descarta la digitalizada y devuelve ambos originales',
      (tester) async {
    final frontRectifier = _RecordingRectifier([frontDigital]);
    final backRectifier = _RecordingRectifier([backDigital]);
    final front = await _prepare(original, frontRectifier);
    final back = await _prepare(backOriginal, backRectifier);
    DigitalizationRepeat? repeated;
    var atEntry = false;
    late StateSetter updateHost;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              updateHost = setState;
              if (atEntry) {
                return const Text(
                  'Entrada de captura',
                  key: Key('test-capture-entry'),
                );
              }
              return DigitalizationPreview(
                front: front,
                back: back,
                rectifier: frontRectifier,
                onAccept: (_) => fail('Repetir no debe aceptar.'),
                onRepeat: (value) => updateHost(() {
                  repeated = value;
                  atEntry = true;
                }),
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('digitalization-repeat')));
    await tester.pump();
    expect(find.byKey(const Key('test-capture-entry')), findsOneWidget);
    expect(find.byType(DigitalizationPreview), findsNothing);
    expect(repeated, isNotNull);
    expect(repeated!.frontOriginal, orderedEquals(original));
    expect(repeated!.backOriginal, orderedEquals(backOriginal));
    expect(front.originalImage, orderedEquals(original));
  });

  testWidgets('Ajustar re-rectifica desde el original y no desde la salida',
      (tester) async {
    final adjustedDigital = _png(1600, 1009, 190, 80, 170);
    final rectifier = _RecordingRectifier([frontDigital, adjustedDigital]);
    final preview = await _prepare(original, rectifier);
    await _pump(tester, _previewWidget(preview, rectifier));

    await tester.tap(find.byKey(const Key('digitalization-adjust')));
    await tester.pump();
    await _moveCorner(tester, 0, const Offset(.16, .14));
    await tester.tap(find.byKey(const Key('digitalization-apply-adjustment')));
    await tester.pumpAndSettle();

    expect(rectifier.receivedImages, hasLength(2));
    expect(rectifier.receivedImages[0], orderedEquals(original));
    expect(rectifier.receivedImages[1], orderedEquals(original));
    expect(
      rectifier.receivedImages[1],
      isNot(orderedEquals(frontDigital)),
    );
    expect(_displayedImage(tester), orderedEquals(adjustedDigital));
    expect(preview.originalImage, orderedEquals(original));
  });

  testWidgets('un cuadrilátero cruzado se rechaza sin romper el flujo',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await _prepare(original, rectifier);
    await _pump(tester, _previewWidget(preview, rectifier));
    await tester.tap(find.byKey(const Key('digitalization-adjust')));
    await tester.pump();

    await _moveCorner(tester, 1, const Offset(.85, .85));
    await _moveCorner(tester, 2, const Offset(.9, .15));

    expect(find.byKey(const Key('digitalization-error')), findsOneWidget);
    expect(_applyButton(tester).onPressed, isNull);
    expect(rectifier.receivedImages, hasLength(1));
    await tester.tap(find.byKey(const Key('digitalization-cancel-adjustment')));
    await tester.pump();
    expect(_displayedImage(tester), orderedEquals(frontDigital));
    expect(_acceptButton(tester).onPressed, isNotNull);
  });

  testWidgets('un cuadrilátero degenerado se rechaza sin romper el flujo',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await _prepare(original, rectifier);
    await _pump(tester, _previewWidget(preview, rectifier));
    await tester.tap(find.byKey(const Key('digitalization-adjust')));
    await tester.pump();

    await _moveCorner(tester, 1, const Offset(.1, .1));

    expect(find.byKey(const Key('digitalization-error')), findsOneWidget);
    expect(_applyButton(tester).onPressed, isNull);
    expect(rectifier.receivedImages, hasLength(1));
    await tester.tap(find.byKey(const Key('digitalization-cancel-adjustment')));
    await tester.pump();
    expect(_displayedImage(tester), orderedEquals(frontDigital));
    expect(_acceptButton(tester).onPressed, isNotNull);
  });

  testWidgets('sin detección cae a ajuste manual y conserva el original',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await _prepare(
      original,
      rectifier,
      detected: false,
    );
    DigitalizationAcceptance? accepted;
    var extractionCalls = 0;
    expect(preview.hasDigitalization, isFalse);
    expect(_previewBytes(preview), orderedEquals(original));

    await _pump(
      tester,
      DigitalizationPreview(
        front: preview,
        rectifier: rectifier,
        onAccept: (value) {
          extractionCalls++;
          accepted = value;
        },
        onRepeat: (_) {},
      ),
    );

    expect(find.byKey(const Key('digitalization-corner-0')), findsOneWidget);
    expect(find.byKey(const Key('digitalization-corner-3')), findsOneWidget);
    expect(find.byKey(const Key('digitalization-accept')), findsNothing);
    expect(extractionCalls, 0);
    await tester.tap(find.byKey(const Key('digitalization-apply-adjustment')));
    await tester.pumpAndSettle();

    expect(rectifier.receivedImages.single, orderedEquals(original));
    expect(_displayedImage(tester), orderedEquals(frontDigital));
    expect(_acceptButton(tester).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('digitalization-accept')));
    expect(extractionCalls, 1);
    expect(accepted!.front.originalImage, orderedEquals(original));
    expect(accepted!.front.previewImage, orderedEquals(frontDigital));
  });

  testWidgets('el módulo inferior se conserva en compacto y horizontal',
      (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await _prepare(original, rectifier);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    for (final size in const [
      Size(360, 640),
      Size(360, 740),
      Size(640, 360),
    ]) {
      tester.view.physicalSize = size;
      await _pump(tester, _previewWidget(preview, rectifier));
      final screen = Offset.zero & size;
      final imageArea = tester.getRect(
        find.byKey(const Key('digitalization-image-area')),
      );
      final controls = tester.getRect(
        find.byKey(const Key('digitalization-controls')),
      );
      expect(controls.top, greaterThanOrEqualTo(imageArea.bottom));
      expect(controls.bottom, lessThanOrEqualTo(screen.bottom));
      expect(find.byKey(const Key('digitalization-repeat')), findsOneWidget);
      expect(find.byKey(const Key('digitalization-adjust')), findsOneWidget);
      expect(find.byKey(const Key('digitalization-accept')), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Tamaño $size');
    }
  });

  testWidgets('los controles quedan fuera del área de imagen', (tester) async {
    final rectifier = _RecordingRectifier([frontDigital]);
    final preview = await _prepare(original, rectifier);
    await _pump(tester, _previewWidget(preview, rectifier));

    final imageArea = tester.getRect(
      find.byKey(const Key('digitalization-image-area')),
    );
    final controls = tester.getRect(
      find.byKey(const Key('digitalization-controls')),
    );
    expect(controls.top, greaterThanOrEqualTo(imageArea.bottom));
    expect(
      find.descendant(
        of: find.byKey(const Key('digitalization-image-area')),
        matching: find.byKey(const Key('digitalization-accept')),
      ),
      findsNothing,
    );
  });
}

Future<CapturePreview> _prepare(
  Uint8List original,
  _RecordingRectifier rectifier, {
  bool detected = true,
}) =>
    CapturePreviewBuilder(
      detector: _StaticDetector(detected ? _corners : null),
      rectifier: rectifier,
    ).prepare(original);

Future<void> _pump(WidgetTester tester, Widget widget) async {
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: widget)));
  await tester.pumpAndSettle();
}

Widget _previewWidget(
  CapturePreview preview,
  _RecordingRectifier rectifier,
) =>
    DigitalizationPreview(
      front: preview,
      rectifier: rectifier,
      onAccept: (_) {},
      onRepeat: (_) {},
    );

Uint8List _displayedImage(WidgetTester tester) {
  final image = tester.widget<Image>(
    find.byKey(const Key('digitalization-image')),
  );
  return (image.image as MemoryImage).bytes;
}

Uint8List _previewBytes(CapturePreview preview) => preview.previewImage;

IdcPrimaryButton _applyButton(WidgetTester tester) =>
    tester.widget<IdcPrimaryButton>(
      find.byKey(const Key('digitalization-apply-adjustment')),
    );

IdcPrimaryButton _acceptButton(WidgetTester tester) =>
    tester.widget<IdcPrimaryButton>(
      find.byKey(const Key('digitalization-accept')),
    );

FilledButton _nextButton(WidgetTester tester) => tester.widget<FilledButton>(
      find.byKey(const Key('test-next-step')),
    );

Future<void> _moveCorner(
  WidgetTester tester,
  int index,
  Offset normalizedTarget,
) async {
  final frame = tester.getRect(
    find.byKey(const Key('digitalization-image-frame')),
  );
  final start = tester.getCenter(
    find.byKey(Key('digitalization-corner-$index')),
  );
  final target = Offset(
    frame.left + normalizedTarget.dx * frame.width,
    frame.top + normalizedTarget.dy * frame.height,
  );
  final gesture = await tester.startGesture(start);
  await gesture.moveTo(target);
  await gesture.up();
  await tester.pump();
}

final _corners = NormalizedQuadrilateral(
  topLeft: NormalizedPoint(.1, .1),
  topRight: NormalizedPoint(.9, .1),
  bottomRight: NormalizedPoint(.9, .9),
  bottomLeft: NormalizedPoint(.1, .9),
);

class _StaticDetector implements IDetectorMargenes {
  const _StaticDetector(this.corners);

  final NormalizedQuadrilateral? corners;

  @override
  Future<List<DetectedQuadrilateral>> detect(Uint8List originalImage) async {
    final value = corners;
    return value == null
        ? const []
        : [DetectedQuadrilateral(corners: value, confidence: .95)];
  }
}

class _RecordingRectifier implements IRectificador {
  _RecordingRectifier(this.outputs);

  final List<Uint8List> outputs;
  final receivedImages = <Uint8List>[];

  @override
  Future<Uint8List> rectify(
    Uint8List originalImage,
    NormalizedQuadrilateral corners, {
    required int outputWidth,
    required int outputHeight,
  }) async {
    receivedImages.add(Uint8List.fromList(originalImage));
    final index = receivedImages.length - 1;
    final output = outputs[index < outputs.length ? index : outputs.length - 1];
    return Uint8List.fromList(output);
  }
}

Uint8List _png(int width, int height, int red, int green, int blue) {
  final image = img.Image(width: width, height: height);
  img.fill(image, color: img.ColorRgb8(red, green, blue));
  return Uint8List.fromList(img.encodePng(image));
}
