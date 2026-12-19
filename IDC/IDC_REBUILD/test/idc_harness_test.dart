import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import '../tool/idc_harness.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory scratch;

  setUp(() async {
    final base = Platform.environment['TMPDIR'];
    final parent = base == null || base.isEmpty
        ? Directory('.dart_tool/idc_harness_tests')
        : Directory(base);
    scratch = Directory(p.join(parent.path, 'idc_harness_test_$pid'));
    if (await scratch.exists()) await scratch.delete(recursive: true);
    await scratch.create(recursive: true);
  });

  tearDown(() async {
    if (await scratch.exists()) await scratch.delete(recursive: true);
  });

  test('CLI harness reports only correct aggregates for synthetic PNGs',
      () async {
    final input = Directory(p.join(scratch.path, 'input'));
    await input.create();
    final readyBytes = encodeSyntheticFixture(SyntheticFixtureKind.listo);
    for (var index = 0; index < 9; index++) {
      await File(p.join(input.path, 'fixture-$index.png'))
          .writeAsBytes(readyBytes);
    }
    await File(p.join(input.path, 'fixture-review.png'))
        .writeAsBytes(encodeSyntheticFixture(SyntheticFixtureKind.ocrBaja));
    final details = File(p.join(scratch.path, 'details.jsonl'));

    final report = await runSyntheticHarness(
      inputDirectory: input,
      detailsFile: details,
    );

    expect(report['imagenes'], {
      'total': 10,
      'procesadas': 10,
      'errores': 0,
    });
    expect(report['deteccion'], {
      'conMargenes': 10,
      'porcentaje': 100.0,
    });
    expect(report['rectificacion'], {
      'rectificadas': 10,
      'porcentajeDelTotalProcesado': 100.0,
      'porcentajeDeDetectadas': 100.0,
    });
    expect(report['estados'], {
      'LISTO': 9,
      'REVISAR': 1,
      'PENDIENTE': 0,
    });
    expect(report['motivosRevision'], {'OCR_BAJA_CONFIANZA': 1});
    expect(report['compuertas'], {
      'porcentajeListo': 90.0,
      'minimoListoPorcentaje': 90.0,
      'rojosAceptadosComoValidos': 0,
      'verde': true,
    });
    expect(report.containsKey('exactitudOcrPorCampo'), isFalse);
    expect(jsonEncode(report), isNot(contains('SINTETICO')));
    // Verify only that a local detail artifact was created; never read it.
    expect(await details.exists(), isTrue);
  });

  test('no-detection case becomes REVISAR with its reason', () async {
    final input = Directory(p.join(scratch.path, 'no_detection'));
    await input.create();
    await File(p.join(input.path, 'fixture.png')).writeAsBytes(
      encodeSyntheticFixture(SyntheticFixtureKind.sinDeteccion),
    );
    final details = File(p.join(scratch.path, 'no_detection_details.jsonl'));

    final report = await runSyntheticHarness(
      inputDirectory: input,
      detailsFile: details,
    );

    expect(report['deteccion'], {'conMargenes': 0, 'porcentaje': 0.0});
    expect(report['estados'], {'LISTO': 0, 'REVISAR': 1, 'PENDIENTE': 0});
    expect(report['motivosRevision'], {'SIN_DETECCION': 1});
    expect(await details.exists(), isTrue);
  });

  test('reference file enables aggregate OCR accuracy without exposing fields',
      () async {
    final input = Directory(p.join(scratch.path, 'input'));
    await input.create();
    final bytes = encodeSyntheticFixture(SyntheticFixtureKind.listo);
    await File(p.join(input.path, 'fixture.png')).writeAsBytes(bytes);
    final caseHash = sha256.convert(bytes).toString();
    final truth = File(p.join(scratch.path, 'truth.json'));
    await truth.writeAsString(jsonEncode({
      caseHash: {
        'nombre': 'PRUEBA',
        'paterno': 'SINTETICO',
        'materno': 'FICTICIO',
        'fechaNacimiento': '1990-04-10',
      },
    }));
    final details = File(p.join(scratch.path, 'details.jsonl'));

    final report = await runSyntheticHarness(
      inputDirectory: input,
      detailsFile: details,
      truthFile: truth,
    );

    expect(report['exactitudOcrPorCampo'], {
      'fechaNacimiento': {'evaluados': 1, 'correctos': 1, 'porcentaje': 100.0},
      'materno': {'evaluados': 1, 'correctos': 1, 'porcentaje': 100.0},
      'nombre': {'evaluados': 1, 'correctos': 1, 'porcentaje': 100.0},
      'paterno': {'evaluados': 1, 'correctos': 1, 'porcentaje': 100.0},
    });
    expect(jsonEncode(report), isNot(contains('PRUEBA')));
    expect(await details.exists(), isTrue);
  });

  test('rejects outputs inside input folder and does not create them',
      () async {
    final input = Directory(p.join(scratch.path, 'input'));
    await input.create();
    final details = File(p.join(input.path, 'details.jsonl'));

    await expectLater(
      runSyntheticHarness(inputDirectory: input, detailsFile: details),
      throwsArgumentError,
    );
    expect(await details.exists(), isFalse);
  });
}
