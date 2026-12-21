import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/ocr/zone_field_parser.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';

void main() {
  final context = CaptureContext(
    jornadaId: 'jornada-sintetica',
    municipioInegi: '00000',
  );
  final corners = NormalizedQuadrilateral(
    topLeft: NormalizedPoint(0.1, 0.1),
    topRight: NormalizedPoint(0.9, 0.1),
    bottomRight: NormalizedPoint(0.9, 0.8),
    bottomLeft: NormalizedPoint(0.1, 0.8),
  );

  test('flujo sintético de imagen a registro, con vista previa y OCR fallback',
      () async {
    final detector = _FakeDetector([
      DetectedQuadrilateral(corners: corners, confidence: 0.94),
    ]);
    final rectifier = _FakeRectifier(Uint8List.fromList([9, 8, 7]));
    final ocr = _FakeOcr({
      9: _recognition(0.40),
      1: _recognition(0.98),
    });
    final repository = _FakeRepository();
    final pipeline = _pipeline(detector, rectifier, ocr, repository);
    final source = Uint8List.fromList([1, 2, 3]);

    final preview = await pipeline.preparePreview(source);
    expect(preview.detected, isTrue);
    expect(preview.previewImage, [9, 8, 7]);
    expect(rectifier.outputWidth, captureCanvasWidth);
    expect(rectifier.outputHeight, captureCanvasHeight);
    expect(ocr.seenImages, isEmpty, reason: 'OCR espera la aceptación.');

    await expectLater(
      pipeline.acceptPreview(preview, accepted: false, context: context),
      throwsStateError,
    );
    expect(ocr.seenImages, isEmpty);
    expect(repository.savedDrafts, isEmpty);

    final record = await pipeline.acceptPreview(
      preview,
      accepted: true,
      context: context,
    );

    expect(ocr.seenImages.map((bytes) => bytes.toList()).toList(), [
      [9, 8, 7],
      [1, 2, 3],
    ]);
    expect(record.nombre, 'PRUEBA');
    expect(record.paterno, 'SINTETICO');
    expect(record.materno, 'FICTICIO');
    expect(record.fechaNacimiento, DateTime(1990, 4, 10));
    expect(record.estado, EstadoRegistro.listo);
    expect(record.motivosRevision, isEmpty);
    expect(repository.savedDrafts, hasLength(1));
    expect(repository.savedDrafts.single.originalImage, [1, 2, 3]);
    expect(repository.savedDrafts.single.digitalizedImage, [9, 8, 7]);
    expect(repository.savedDrafts.single.recognition.confidence, 0.98);
  });

  test('sin detección conserva la imagen y permite ajuste manual con REVISAR',
      () async {
    final detector = _FakeDetector(const []);
    final rectifier = _FakeRectifier(Uint8List.fromList([6, 5, 4]));
    final ocr = _FakeOcr({6: _recognition(0.96)});
    final repository = _FakeRepository();
    final pipeline = _pipeline(detector, rectifier, ocr, repository);
    final source = Uint8List.fromList([5, 4, 3]);

    final preview = await pipeline.preparePreview(
      source,
      manualCorners: corners,
    );
    expect(preview.detected, isFalse);
    expect(preview.usedManualCorners, isTrue);
    expect(preview.previewImage, [6, 5, 4]);

    final record = await pipeline.acceptPreview(
      preview,
      accepted: true,
      context: context,
    );

    expect(record.estado, EstadoRegistro.revisar);
    expect(
      record.motivosRevision.map((reason) => reason.code),
      containsAll(['SIN_DETECCION', 'ESQUINAS_MANUALES']),
    );
    expect(repository.savedDrafts.single.originalImage, [5, 4, 3]);
  });

  test('geometría cruzada, degenerada o no finita se rechaza', () {
    final crossed = NormalizedQuadrilateral.tryFromPoints([
      NormalizedPoint(.1, .1),
      NormalizedPoint(.9, .9),
      NormalizedPoint(.9, .1),
      NormalizedPoint(.1, .9),
    ]);
    final degenerate = NormalizedQuadrilateral.tryFromPoints([
      NormalizedPoint(.1, .1),
      NormalizedPoint(.1, .1),
      NormalizedPoint(.9, .9),
      NormalizedPoint(.1, .9),
    ]);
    expect(crossed, isNull);
    expect(degenerate, isNull);
    expect(
      () => NormalizedPoint(double.nan, .5),
      throwsArgumentError,
    );
    expect(
      () => NormalizedPoint(double.infinity, .5),
      throwsArgumentError,
    );
    expect(
      NormalizedQuadrilateral.tryFromPoints(corners.points),
      isNotNull,
    );
  });

  test('sin digitalización aceptable no se ejecuta OCR ni se guarda', () async {
    final detector = _FakeDetector(const []);
    final rectifier = _FakeRectifier(Uint8List.fromList([6, 5, 4]));
    final ocr = _FakeOcr({5: _recognition(.99)});
    final repository = _FakeRepository();
    final pipeline = _pipeline(detector, rectifier, ocr, repository);
    final preview = await pipeline.preparePreview(
      Uint8List.fromList([5, 4, 3]),
    );

    expect(preview.hasDigitalization, isFalse);
    expect(preview.previewImage, [5, 4, 3]);
    await expectLater(
      pipeline.acceptPreview(preview, accepted: true, context: context),
      throwsStateError,
    );
    expect(ocr.seenImages, isEmpty);
    expect(repository.savedDrafts, isEmpty);
  });

  test(
      'respaldo por campo: lectura débil en la digitalizada se relee del original',
      () async {
    // La digitalizada lee el CP con confianza 0.30; el ORIGINAL lo lee con
    // 0.95. El respaldo por campo sustituye SOLO ese campo.
    OcrRecognition buildRecognition(double cpConfidence) => OcrRecognition(
          blocks: [
            OcrTextBlock(
              text: 'NOMBRE: PRUEBA',
              confidence: 0.95,
              rect: OcrBlockRect(
                  left: 0.05, top: 0.20, width: 0.40, height: 0.04),
            ),
            OcrTextBlock(
              text: 'APELLIDO PATERNO: SINTETICO',
              confidence: 0.95,
              rect: OcrBlockRect(
                  left: 0.05, top: 0.26, width: 0.45, height: 0.04),
            ),
            OcrTextBlock(
              text: 'APELLIDO MATERNO: FICTICIO',
              confidence: 0.95,
              rect: OcrBlockRect(
                  left: 0.05, top: 0.32, width: 0.45, height: 0.04),
            ),
            OcrTextBlock(
              text: 'C.P.: 06700',
              confidence: cpConfidence,
              rect: OcrBlockRect(
                  left: 0.05, top: 0.60, width: 0.30, height: 0.04),
            ),
            OcrTextBlock(
              text: 'FECHA DE NACIMIENTO: 10/04/1990',
              confidence: 0.95,
              rect: OcrBlockRect(
                  left: 0.60, top: 0.20, width: 0.35, height: 0.04),
            ),
          ],
          confidence: 0.90,
        );
    final detector = _FakeDetector([
      DetectedQuadrilateral(corners: corners, confidence: 0.94),
    ]);
    final rectifier = _FakeRectifier(Uint8List.fromList([9, 8, 7]));
    final ocr = _FakeOcr({
      9: buildRecognition(0.30),
      1: buildRecognition(0.95),
    });
    final repository = _FakeRepository();
    // El fixture usa el parser por zonas (el de producción): el adaptador
    // legacy no extrae el CP de una línea suelta 'C.P.: 06700' fuera de un
    // bloque DOMICILIO, y por eso el respaldo por campo nunca se dispararía.
    final pipeline = _pipeline(
      detector,
      rectifier,
      ocr,
      repository,
      parser: const ZoneOcrFieldParser(),
    );
    final preview =
        await pipeline.preparePreview(Uint8List.fromList([1, 2, 3]));

    final record = await pipeline.acceptPreview(
      preview,
      accepted: true,
      context: context,
    );

    // OCR corrió sobre la digitalizada y sobre el original (respaldo).
    expect(ocr.seenImages.map((bytes) => bytes.toList()).toList(), [
      [9, 8, 7],
      [1, 2, 3],
    ]);
    final savedFields = repository.savedDrafts.single.fields;
    // El CP débil se rescata del original con sus ceros a la izquierda.
    expect(savedFields.values.cp, '06700');
    expect(savedFields.confidenceByField['cp'], 0.95);
    // Los campos sólidos de la digitalizada no se tocan.
    expect(savedFields.values.nombre, 'PRUEBA');
    expect(record.estado, EstadoRegistro.listo);
    expect(record.motivosRevision, isEmpty);
  });

  test('duplicado posible queda REVISAR/DUPLICADO_POSIBLE', () async {
    final repository = _FakeRepository(
      duplicateMatch: PipelineDuplicateMatch.possible,
    );
    final pipeline = _pipeline(
      _FakeDetector([
        DetectedQuadrilateral(corners: corners, confidence: 0.94),
      ]),
      _FakeRectifier(Uint8List.fromList([9, 8, 7])),
      _FakeOcr({9: _recognition(0.98)}),
      repository,
    );
    final preview =
        await pipeline.preparePreview(Uint8List.fromList([1, 2, 3]));

    final record = await pipeline.acceptPreview(
      preview,
      accepted: true,
      context: context,
    );

    expect(record.estado, EstadoRegistro.revisar);
    expect(
      record.motivosRevision.map((reason) => reason.code),
      contains('DUPLICADO_POSIBLE'),
    );
  });

  test('duplicado exacto no se guarda', () async {
    final repository = _FakeRepository(
      duplicateMatch: PipelineDuplicateMatch.exact,
    );
    final pipeline = _pipeline(
      _FakeDetector([
        DetectedQuadrilateral(corners: corners, confidence: 0.94),
      ]),
      _FakeRectifier(Uint8List.fromList([9, 8, 7])),
      _FakeOcr({9: _recognition(0.98)}),
      repository,
    );
    final preview =
        await pipeline.preparePreview(Uint8List.fromList([1, 2, 3]));

    await expectLater(
      pipeline.acceptPreview(preview, accepted: true, context: context),
      throwsStateError,
    );
    expect(repository.savedDrafts, isEmpty);
  });
}

CapturePipeline _pipeline(
  _FakeDetector detector,
  _FakeRectifier rectifier,
  _FakeOcr ocr,
  _FakeRepository repository, {
  IParserCampos parser = const OcrFieldParserAdapter(),
}) =>
    CapturePipeline(
      detector: detector,
      rectifier: rectifier,
      ocr: ocr,
      parser: parser,
      validator: const ContractCaptureValidator(),
      repository: repository,
    );

OcrRecognition _recognition(double confidence) => OcrRecognition(
      blocks: [
        OcrTextBlock(
          text: '''
APELLIDO PATERNO: SINTETICO
APELLIDO MATERNO: FICTICIO
NOMBRE: PRUEBA
FECHA DE NACIMIENTO: 10/04/1990
''',
          confidence: confidence,
        ),
      ],
      confidence: confidence,
    );

class _FakeDetector implements IDetectorMargenes {
  const _FakeDetector(this.detections);

  final List<DetectedQuadrilateral> detections;

  @override
  Future<List<DetectedQuadrilateral>> detect(Uint8List originalImage) async =>
      detections;
}

class _FakeRectifier implements IRectificador {
  _FakeRectifier(this.output);

  final Uint8List output;
  int? outputWidth;
  int? outputHeight;

  @override
  Future<Uint8List> rectify(
    Uint8List originalImage,
    NormalizedQuadrilateral corners, {
    required int outputWidth,
    required int outputHeight,
  }) async {
    this.outputWidth = outputWidth;
    this.outputHeight = outputHeight;
    return Uint8List.fromList(output);
  }
}

class _FakeOcr implements IOcrEngine {
  _FakeOcr(this.recognitions);

  final Map<int, OcrRecognition> recognitions;
  final seenImages = <Uint8List>[];

  @override
  Future<OcrRecognition> recognize(Uint8List image) async {
    final copy = Uint8List.fromList(image);
    seenImages.add(copy);
    final recognition = recognitions[copy.first];
    if (recognition == null) throw StateError('No hay fixture OCR sintético.');
    return recognition;
  }
}

class _FakeRepository implements IRepositorioLocal {
  _FakeRepository({
    this.duplicateMatch = PipelineDuplicateMatch.none,
  });

  final PipelineDuplicateMatch duplicateMatch;
  final savedDrafts = <CaptureRecordDraft>[];
  final records = <IdcRecord>[];
  String? backupDestination;

  @override
  Future<PipelineDuplicateMatch> checkDuplicate(
    CaptureContext context,
    ParsedCaptureFields fields,
  ) async =>
      duplicateMatch;

  @override
  Future<IdcRecord> savePending(CaptureRecordDraft draft) async {
    savedDrafts.add(draft);
    final fields = draft.fields.values;
    final birthDate = fields.birthDate;
    if (birthDate == null) {
      throw StateError(
          'El fixture sintético debe incluir fecha de nacimiento.');
    }
    final record = IdcRecord(
      id: 'synthetic-record',
      jornadaId: draft.context.jornadaId,
      nombre: fields.nombre ?? '',
      paterno: fields.paterno ?? '',
      materno: fields.materno ?? '',
      fechaNacimiento: birthDate,
      municipioInegi: draft.context.municipioInegi,
      filenameStem: 'synthetic-record',
      filename: 'synthetic-record.json',
      dedupeKey: 'synthetic-dedupe-key',
      createdAt: DateTime.utc(2026, 1, 1),
      origenCaptura: draft.context.origenCaptura,
      estado: draft.validation.estado,
      motivosRevision: draft.validation.motivosRevision,
      sourceImageFilename: 'synthetic-record.png',
    );
    record.validate();
    records.add(record);
    return record;
  }

  @override
  Future<List<IdcRecord>> listPending() async => List.unmodifiable(records);

  @override
  Future<void> createBackup(String destinationPath) async {
    backupDestination = destinationPath;
  }
}
