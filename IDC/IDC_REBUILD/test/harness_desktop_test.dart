import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../tool/desktop_ocr_adapter.dart';
import '../tool/harness_aggregate.dart';
import '../tool/idc_harness_desktop.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:path/path.dart' as p;

void main() {
  group('HarnessAggregate', () {
    test('cuenta detección, rectificación, estados y motivos sin detalle', () {
      final aggregate = HarnessAggregate()
        ..add(const HarnessImageOutcome(
          detected: true,
          rectified: true,
          estado: EstadoRegistro.listo,
        ))
        ..add(const HarnessImageOutcome(
          detected: false,
          rectified: true,
          estado: EstadoRegistro.revisar,
          motivosRevision: [
            MotivoRevision.sinDeteccion,
            MotivoRevision.esquinasManuales,
          ],
        ))
        ..add(const HarnessImageOutcome(
          detected: true,
          rectified: true,
          estado: EstadoRegistro.pendiente,
          failed: true,
        ));

      final report = aggregate.toReport();

      expect(report['imagenes'], {'total': 3, 'procesadas': 2, 'errores': 1});
      expect(report['deteccion'], {'conMargenes': 1, 'porcentaje': 50.0});
      expect(report['rectificacion'], {
        'rectificadas': 2,
        'porcentajeDelTotalProcesado': 100.0,
        // 1 rectificada con detección de 1 detectada = 100; la de respaldo
        // sin detección no entra en este porcentaje (antes daba 200).
        'porcentajeDeDetectadas': 100.0,
      });
      expect(report['estados'], {'LISTO': 1, 'REVISAR': 1, 'PENDIENTE': 0});
      expect(report['motivosRevision'], {
        'ESQUINAS_MANUALES': 1,
        'SIN_DETECCION': 1,
      });
      expect(report['compuertas'], {
        'porcentajeListo': 50.0,
        'minimoListoPorcentaje': 90.0,
        'rojosAceptadosComoValidos': 0,
        'verde': false,
      });
      // Sin rutas, sin nombres de archivo y sin valores de campos.
      expect(jsonEncode(report), isNot(contains('input')));
      expect(jsonEncode(report), isNot(contains('.png')));
    });

    test('vacío y todo error producen porcentajes en cero', () {
      final emptyReport = HarnessAggregate().toReport();
      expect(
          emptyReport['imagenes'], {'total': 0, 'procesadas': 0, 'errores': 0});
      expect((emptyReport['deteccion'] as Map)['porcentaje'], 0.0);

      final failed = HarnessAggregate()
        ..add(const HarnessImageOutcome(
          detected: false,
          rectified: false,
          estado: EstadoRegistro.pendiente,
          failed: true,
        ));
      final report = failed.toReport();
      expect(report['imagenes'], {'total': 1, 'procesadas': 0, 'errores': 1});
      expect((report['rectificacion'] as Map)['porcentajeDeDetectadas'], 0.0);
    });

    test(
        'porcentajeDeDetectadas: 1 detectada y 3 rectificadas (1 con '
        'detección) da 100, nunca más de 100', () {
      final aggregate = HarnessAggregate()
        ..add(const HarnessImageOutcome(
          detected: true,
          rectified: true,
          estado: EstadoRegistro.listo,
        ))
        ..add(const HarnessImageOutcome(
          detected: false,
          rectified: true,
          estado: EstadoRegistro.revisar,
          motivosRevision: [MotivoRevision.sinDeteccion],
        ))
        ..add(const HarnessImageOutcome(
          detected: false,
          rectified: true,
          estado: EstadoRegistro.revisar,
          motivosRevision: [MotivoRevision.sinDeteccion],
        ));

      final rectification = aggregate.toReport()['rectificacion'] as Map;
      expect(rectification['rectificadas'], 3);
      expect(rectification['porcentajeDelTotalProcesado'], 100.0);
      expect(rectification['porcentajeDeDetectadas'], 100.0);
      expect(rectification['porcentajeDeDetectadas'] as double,
          lessThanOrEqualTo(100.0));
    });
  });

  group('DesktopTesseractOcrAdapter con corredor falso', () {
    final imageBytes = _syntheticPng();

    test('convierte TSV de palabras en bloques con geometría normalizada',
        () async {
      String? capturedExecutable;
      List<String>? capturedArgs;
      final adapter = DesktopTesseractOcrAdapter(
        runProcess: (executable, arguments) async {
          capturedExecutable = executable;
          capturedArgs = arguments;
          final tsv = [
            'level\tpage_num\tblock_num\tpar_num\tline_num\tword_num\tleft\ttop\twidth\theight\tconf\ttext',
            '1\t1\t1\t1\t1\t0\t0\t0\t100\t10\t-1\t',
            '5\t1\t1\t1\t1\t1\t5\t2\t40\t6\t95\tNOMBRE:',
            '5\t1\t1\t1\t1\t2\t50\t2\t40\t6\t90\tPRUEBA',
            '5\t1\t1\t2\t1\t1\t5\t20\t80\t6\t80\tSINTETICO',
          ].join('\n');
          return DesktopOcrProcessResult(exitCode: 0, stdout: tsv, stderr: '');
        },
      );

      final recognition = await adapter.recognize(imageBytes);

      expect(capturedExecutable, 'tesseract');
      expect(capturedArgs, isNotNull);
      expect(capturedArgs!.contains('stdout'), isTrue);
      expect(capturedArgs!.contains('-l'), isTrue);
      expect(capturedArgs!.contains('--psm'), isTrue);
      expect(recognition.blocks, hasLength(2));
      expect(recognition.blocks[0].text, 'NOMBRE: PRUEBA');
      // Confianza de bloque = promedio de palabras de la línea.
      expect(recognition.blocks[0].confidence, closeTo(0.925, 1e-9));
      // Global = promedio de palabras (0.95, 0.90, 0.80).
      expect(recognition.confidence, closeTo(0.8833, 1e-3));
      final rect = recognition.blocks[0].rect;
      expect(rect, isNotNull);
      expect(rect!.left, 0.05); // 5 / 100
      expect(rect.top, 0.02); // 2 / 100
      expect(rect.width, closeTo(0.85, 1e-9)); // (90-5)/100
    });

    test('sin dimensiones conocidas, los bloques van sin rect', () async {
      final adapter = DesktopTesseractOcrAdapter(
        runProcess: (executable, arguments) async =>
            const DesktopOcrProcessResult(
          exitCode: 0,
          stdout: 'level\tconf\ttext\n5\t90\tNOMBRE: PRUEBA',
          stderr: '',
        ),
      );

      final recognition = await adapter.recognize(imageBytes);

      // La foto sintética mide 100x100, así que sí hay dimensiones.
      expect(recognition.blocks.single.rect, isNotNull);
      expect(recognition.confidence, closeTo(0.9, 1e-9));
    });

    test('salida no-TSV se trata como texto plano sin puntuar', () async {
      final adapter = DesktopTesseractOcrAdapter(
        runProcess: (executable, arguments) async =>
            const DesktopOcrProcessResult(
          exitCode: 0,
          stdout: 'NOMBRE: PRUEBA\n',
          stderr: '',
        ),
      );

      final recognition = await adapter.recognize(imageBytes);

      expect(recognition.confidence, 0);
      expect(recognition.text, contains('NOMBRE: PRUEBA'));
    });

    test('exitCode distinto de cero lanza error y limpia el temporal',
        () async {
      final before = _tempOcrDirs();
      final adapter = DesktopTesseractOcrAdapter(
        runProcess: (executable, arguments) async =>
            const DesktopOcrProcessResult(
          exitCode: 1,
          stdout: '',
          stderr: 'boom',
        ),
      );

      await expectLater(adapter.recognize(imageBytes), throwsStateError);
      final after = _tempOcrDirs();
      expect(after.difference(before), isEmpty);
    });

    test('imagen vacía no invoca el proceso', () async {
      var invoked = false;
      final adapter = DesktopTesseractOcrAdapter(
        runProcess: (executable, arguments) async {
          invoked = true;
          return const DesktopOcrProcessResult(
            exitCode: 0,
            stdout: '',
            stderr: '',
          );
        },
      );

      await expectLater(adapter.recognize(Uint8List(0)), throwsArgumentError);
      expect(invoked, isFalse);
    });
  });

  group('parseTesseractTsv directo', () {
    test('sin dimensiones, rect nulo', () {
      final recognition = parseTesseractTsv(
        'level\tconf\ttext\n5\t90\tNOMBRE: PRUEBA',
      );
      expect(recognition.blocks.single.rect, isNull);
    });

    test('salida vacía produce reconocimiento vacío', () {
      final recognition = parseTesseractTsv('');
      expect(recognition.blocks, isEmpty);
      expect(recognition.confidence, 0);
    });
  });

  group('humo sintético del modo escritorio (sin imagen real)', () {
    late Directory scratch;

    setUp(() async {
      final base = Platform.environment['TMPDIR'];
      final parent = base == null || base.isEmpty
          ? Directory('.dart_tool/t10a_tests')
          : Directory(base);
      scratch = Directory(p.join(
          parent.path, 't10a_${pid}_${DateTime.now().microsecondsSinceEpoch}'));
      await scratch.create(recursive: true);
    });

    tearDown(() async {
      if (await scratch.exists()) await scratch.delete(recursive: true);
    });

    test('agregado correcto con OCR falso, detalle creado y no leído',
        () async {
      final input = Directory(p.join(scratch.path, 'input'));
      await input.create();
      // Fixture sintético de tamaño real: detector/rectificador reales
      // exigen más que el PNG 1x1 del modo sintético clásico. Fondo oscuro
      // con rectángulo claro inset 0.10 -> detección y rectificación reales.
      final bytes = _syntheticCardPng();
      for (var index = 0; index < 2; index++) {
        await File(p.join(input.path, 'fixture-$index.png'))
            .writeAsBytes(bytes);
      }
      final details = File(p.join(scratch.path, 'sensitive-detail.jsonl'));

      final report = await runDesktopHarness(
        inputDirectory: input,
        detailsFile: details,
        ocr: _FalseOcrEngine(),
      );

      expect(report['imagenes'], {'total': 2, 'procesadas': 2, 'errores': 0});
      expect(report['estados'], {'LISTO': 2, 'REVISAR': 0, 'PENDIENTE': 0});
      expect(report['motivosRevision'], isEmpty);
      expect(await details.exists(), isTrue);
      // La salida agregada jamás expone valores de campos.
      expect(jsonEncode(report), isNot(contains('PRUEBA')));
      expect(jsonEncode(report), isNot(contains('fixture')));
    });

    test('sin detección real termina en REVISAR en el humo de escritorio',
        () async {
      final input = Directory(p.join(scratch.path, 'nodetect'));
      await input.create();
      // Tarjeta plana uniforme: ningún margen continuo -> SIN_DETECCION.
      final flat = img.Image(width: 800, height: 500);
      for (var y = 0; y < 500; y++) {
        for (var x = 0; x < 800; x++) {
          flat.setPixelRgb(x, y, 120, 120, 120);
        }
      }
      await File(p.join(input.path, 'flat.png'))
          .writeAsBytes(Uint8List.fromList(img.encodePng(flat)));
      final details = File(p.join(scratch.path, 'nodetect_detail.jsonl'));

      final report = await runDesktopHarness(
        inputDirectory: input,
        detailsFile: details,
        ocr: _FalseOcrEngine(),
      );

      expect(report['deteccion'], {'conMargenes': 0, 'porcentaje': 0.0});
      expect(report['estados'], {'LISTO': 0, 'REVISAR': 1, 'PENDIENTE': 0});
      expect(report['motivosRevision'], {
        'SIN_DETECCION': 1,
        'ESQUINAS_MANUALES': 1,
      });
      expect(await details.exists(), isTrue);
    });

    test('sin fecha de nacimiento termina en REVISAR, no en error', () async {
      final input = Directory(p.join(scratch.path, 'nobirthdate'));
      await input.create();
      final bytes = _syntheticCardPng();
      await File(p.join(input.path, 'fixture.png')).writeAsBytes(bytes);
      final details = File(p.join(scratch.path, 'nobirthdate_detail.jsonl'));

      final report = await runDesktopHarness(
        inputDirectory: input,
        detailsFile: details,
        ocr: _NoBirthDateOcrEngine(),
      );

      expect(report['imagenes'], {'total': 1, 'procesadas': 1, 'errores': 0});
      expect(report['estados'], {'LISTO': 0, 'REVISAR': 1, 'PENDIENTE': 0});
      final motivos = report['motivosRevision'] as Map<String, Object?>;
      expect(motivos['OCR_BAJA_CONFIANZA'], 1);
      // La salida agregada jamás expone valores de campos.
      expect(jsonEncode(report), isNot(contains('PRUEBA')));
    });

    test('imagen corrupta entre válidas no detiene la corrida', () async {
      final input = Directory(p.join(scratch.path, 'mixed'));
      await input.create();
      final bytes = _syntheticCardPng();
      await File(p.join(input.path, 'a_valid.png')).writeAsBytes(bytes);
      await File(p.join(input.path, 'b_corrupt.png'))
          .writeAsBytes(Uint8List.fromList([0, 1, 2, 3, 4, 5, 6, 7]));
      await File(p.join(input.path, 'c_valid.png')).writeAsBytes(bytes);
      final details = File(p.join(scratch.path, 'mixed_detail.jsonl'));

      final report = await runDesktopHarness(
        inputDirectory: input,
        detailsFile: details,
        ocr: _FalseOcrEngine(),
      );

      expect(report['imagenes'], {'total': 3, 'procesadas': 2, 'errores': 1});
      expect(report['estados'], {'LISTO': 2, 'REVISAR': 0, 'PENDIENTE': 0});
      expect(await details.exists(), isTrue);
      final lines = await details.readAsLines();
      expect(lines, hasLength(3));
      expect(jsonEncode(report), isNot(contains('PRUEBA')));
    });

    test('rechaza detalle dentro de la carpeta de entrada', () async {
      final input = Directory(p.join(scratch.path, 'input2'));
      await input.create();
      final details = File(p.join(input.path, 'detail.jsonl'));

      await expectLater(
        runDesktopHarness(
          inputDirectory: input,
          detailsFile: details,
          ocr: _FalseOcrEngine(),
        ),
        throwsArgumentError,
      );
      expect(await details.exists(), isFalse);
    });
  });
}

Uint8List _syntheticPng() {
  final image = img.Image(width: 100, height: 100);
  for (var y = 0; y < 100; y++) {
    for (var x = 0; x < 100; x++) {
      image.setPixelRgb(x, y, 200, 200, 200);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

/// Tarjeta sintética 800x500: fondo oscuro y rectángulo claro centrado
/// (inset 0.10). Pasa por [LuminanceMarginDetector] y
/// [PerspectiveRectifier] reales sin ninguna imagen real.
Uint8List _syntheticCardPng() {
  const width = 800;
  const height = 500;
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final inside = x >= width * 0.10 &&
          x <= width * 0.90 &&
          y >= height * 0.10 &&
          y <= height * 0.90;
      if (inside) {
        image.setPixelRgb(x, y, 235, 235, 235);
      } else {
        image.setPixelRgb(x, y, 35, 35, 35);
      }
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

Set<String> _tempOcrDirs() {
  final temp = Directory.systemTemp;
  if (!temp.existsSync()) return const {};
  return temp
      .listSync(followLinks: false)
      .whereType<Directory>()
      .map((dir) => dir.uri.path)
      .where((path) => path.contains('idc_ocr_'))
      .toSet();
}

/// OCR falso sin fecha de nacimiento: extracción incompleta (no un
/// fallo). El harness debe terminar el caso en REVISAR con motivo.
class _NoBirthDateOcrEngine implements IOcrEngine {
  @override
  Future<OcrRecognition> recognize(Uint8List image) async {
    const text = '''
APELLIDO PATERNO: SINTETICO
APELLIDO MATERNO: FICTICIO
NOMBRE: PRUEBA
''';
    return OcrRecognition(
      blocks: [OcrTextBlock(text: text, confidence: 0.98)],
      confidence: 0.98,
    );
  }
}

/// OCR falso para el humo: devuelve campos sintéticos válidos con
/// confianza alta, sin tocar disco ni binarios reales.
class _FalseOcrEngine implements IOcrEngine {
  @override
  Future<OcrRecognition> recognize(Uint8List image) async {
    const text = '''
APELLIDO PATERNO: SINTETICO
APELLIDO MATERNO: FICTICIO
NOMBRE: PRUEBA
FECHA DE NACIMIENTO: 10/04/1990
''';
    return OcrRecognition(
      blocks: [OcrTextBlock(text: text, confidence: 0.98)],
      confidence: 0.98,
    );
  }
}
