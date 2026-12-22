import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/ocr/ocr_field_parser.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:idc_rebuild/core/ocr/zone_field_parser.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'idc_harness_desktop.dart';

const _minimumReadyPercent = 90.0;
const _minimumOcrConfidence = defaultOcrConfidenceThreshold;
const _imageExtensions = {
  '.bmp',
  '.gif',
  '.jpeg',
  '.jpg',
  '.png',
  '.tif',
  '.tiff',
  '.webp',
};

/// These one-pixel PNG fixtures exercise the CLI without any real records.
enum SyntheticFixtureKind { listo, sinDeteccion, ocrBaja, encabezadoEnNombre }

Uint8List encodeSyntheticFixture(SyntheticFixtureKind kind) {
  final pixel = switch (kind) {
    SyntheticFixtureKind.listo => const [17, 34, 51],
    SyntheticFixtureKind.sinDeteccion => const [68, 85, 102],
    SyntheticFixtureKind.ocrBaja => const [119, 136, 153],
    SyntheticFixtureKind.encabezadoEnNombre => const [34, 51, 17],
  };
  final fixture = img.Image(width: 1, height: 1)
    ..setPixelRgb(0, 0, pixel[0], pixel[1], pixel[2]);
  return Uint8List.fromList(img.encodePng(fixture));
}

/// Runs the pure-Dart pipeline with opt-in deterministic synthetic adapters.
/// The JSONL details file is written locally and is never read back here.
Future<Map<String, Object?>> runSyntheticHarness({
  required Directory inputDirectory,
  required File detailsFile,
  File? truthFile,
}) async {
  if (!await inputDirectory.exists()) {
    throw ArgumentError('La carpeta de entrada no existe.');
  }
  final inputPath = p.normalize(p.absolute(inputDirectory.path));
  final detailsPath = p.normalize(p.absolute(detailsFile.path));
  if (p.isWithin(inputPath, detailsPath) || inputPath == detailsPath) {
    throw ArgumentError(
        'El detalle debe guardarse fuera de la carpeta de entrada.');
  }
  if (truthFile != null &&
      p.equals(p.normalize(p.absolute(truthFile.path)), detailsPath)) {
    throw ArgumentError(
        'La verdad de referencia y el detalle deben ser archivos distintos.');
  }

  final truth = truthFile == null ? null : await _loadTruth(truthFile);
  final files = <File>[];
  await for (final entity in inputDirectory.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File &&
        _imageExtensions.contains(p.extension(entity.path).toLowerCase())) {
      files.add(entity);
    }
  }
  files.sort((left, right) => left.path.compareTo(right.path));

  await detailsFile.parent.create(recursive: true);
  await detailsFile.create(exclusive: true);
  final detailSink = detailsFile.openWrite(mode: FileMode.writeOnly);
  final repository = _HarnessRepository();
  final ocr = _SyntheticOcrEngine();
  final pipeline = CapturePipeline(
    detector: const _SyntheticDetector(),
    rectifier: const _SyntheticRectifier(),
    ocr: ocr,
    parser: const ZoneOcrFieldParser(),
    validator: const ContractCaptureValidator(),
    repository: repository,
  );

  var processed = 0;
  var errors = 0;
  var detected = 0;
  var rectified = 0;
  var ready = 0;
  var review = 0;
  var pending = 0;
  var redAccepted = 0;
  final reasons = <String, int>{};
  final fieldAccuracy = <String, _FieldAccuracy>{};

  try {
    for (final file in files) {
      Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (_) {
        errors++;
        detailSink.writeln(jsonEncode({'resultado': 'ERROR_LECTURA'}));
        continue;
      }
      final caseHash = sha256.convert(bytes).toString();
      try {
        var preview = await pipeline.preparePreview(bytes);
        if (!preview.hasDigitalization) {
          // Simula el ajuste manual obligatorio de T07 antes de aceptar; no se
          // permite extraer OCR directamente de una captura sin digitalizar.
          preview = await preview.rectifyFromOriginal(
            const _SyntheticRectifier(),
            _SyntheticDetector._corners,
          );
        }
        final record = await pipeline.acceptPreview(
          preview,
          accepted: true,
          context: CaptureContext(
            jornadaId: 'harness-sintetico',
            municipioInegi: '00000',
          ),
        );
        final draft = repository.lastDraft;
        if (draft == null) throw StateError('Falta el borrador procesado.');

        processed++;
        if (preview.detected) detected++;
        if (preview.corners != null) rectified++;
        switch (record.estado) {
          case EstadoRegistro.listo:
            ready++;
          case EstadoRegistro.revisar:
            review++;
          case EstadoRegistro.pendiente:
            pending++;
        }
        for (final reason in record.motivosRevision) {
          reasons.update(reason.code, (count) => count + 1, ifAbsent: () => 1);
        }
        if (record.estado == EstadoRegistro.listo &&
            _hasLowConfidence(draft.fields, draft.recognition.confidence)) {
          redAccepted++;
        }

        final fieldValues = _fieldValues(draft.fields.values);
        final expected = truth?[caseHash];
        if (expected != null) {
          for (final entry in expected.entries) {
            final metric = fieldAccuracy.putIfAbsent(
              entry.key,
              _FieldAccuracy.new,
            );
            metric.evaluated++;
            if (_normalizeValue(fieldValues[entry.key]) ==
                _normalizeValue(entry.value)) {
              metric.correct++;
            }
          }
        }

        // Asignación por campo, medida aparte de la lectura.
        for (final assignment in draft.fields.assignmentByField.entries) {
          final metric = fieldAccuracy.putIfAbsent(
            assignment.key,
            _FieldAccuracy.new,
          );
          metric.assignments.update(
            assignment.value.name,
            (count) => count + 1,
            ifAbsent: () => 1,
          );
        }

        detailSink.writeln(jsonEncode({
          'sha256': caseHash,
          'detectado': preview.detected,
          'rectificado': preview.corners != null,
          'confianzaOcr': draft.recognition.confidence,
          'campos': fieldValues,
          'asignacionPorCampo': {
            for (final assignment in draft.fields.assignmentByField.entries)
              assignment.key: assignment.value.name,
          },
          'estado': record.estado.code,
          'motivosRevision':
              record.motivosRevision.map((reason) => reason.code).toList(),
        }));
      } catch (_) {
        errors++;
        detailSink.writeln(jsonEncode({
          'sha256': caseHash,
          'resultado': 'ERROR_PROCESAMIENTO',
        }));
      }
    }
  } finally {
    await detailSink.flush();
    await detailSink.close();
  }

  final readyPercent = _percent(ready, processed);
  final report = <String, Object?>{
    'imagenes': {
      'total': files.length,
      'procesadas': processed,
      'errores': errors,
    },
    'deteccion': {
      'conMargenes': detected,
      'porcentaje': _percent(detected, processed),
    },
    'rectificacion': {
      'rectificadas': rectified,
      'porcentajeDelTotalProcesado': _percent(rectified, processed),
      'porcentajeDeDetectadas': _percent(rectified, detected),
    },
    'estados': {
      EstadoRegistro.listo.code: ready,
      EstadoRegistro.revisar.code: review,
      EstadoRegistro.pendiente.code: pending,
    },
    'motivosRevision': Map.fromEntries(
      reasons.entries.toList()..sort((a, b) => a.key.compareTo(b.key)),
    ),
    'compuertas': {
      'porcentajeListo': readyPercent,
      'minimoListoPorcentaje': _minimumReadyPercent,
      'rojosAceptadosComoValidos': redAccepted,
      'verde': readyPercent >= _minimumReadyPercent && redAccepted == 0,
    },
  };
  if (truth != null) {
    report['exactitudPorCampo'] = {
      for (final entry
          in fieldAccuracy.entries.toList()
            ..sort((a, b) => a.key.compareTo(b.key)))
        entry.key: {
          'lectura': {
            'evaluados': entry.value.evaluated,
            'correctos': entry.value.correct,
            'porcentaje': _percent(entry.value.correct, entry.value.evaluated),
          },
          'asignacion': Map.of(entry.value.assignments),
        },
    };
  }
  return report;
}

Future<void> main(List<String> args) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.writeln(_usage);
    return;
  }
  // T10a: modo de escritorio — pipeline completo sobre una carpeta local
  // por ruta, con el adaptador OCR de escritorio (Tesseract local). La
  // consola imprime solo agregados; el detalle va al archivo local
  // marcado sensible (--details-file, fuera de la carpeta de entrada).
  if (args.contains('--desktop')) {
    try {
      await runDesktopMain(args);
    } on Object {
      stderr.writeln(
          'Harness no ejecutado; verifica argumentos y archivos locales.');
      exitCode = 2;
    }
    return;
  }
  try {
    final options = _parseArgs(args);
    final report = await runSyntheticHarness(
      inputDirectory: Directory(options.inputDirectory),
      detailsFile: File(options.detailsFile),
      truthFile: options.truthFile == null ? null : File(options.truthFile!),
    );
    stdout.writeln(jsonEncode(report));
  } on Object {
    stderr.writeln(
        'Harness no ejecutado; verifica argumentos y archivos locales.');
    exitCode = 2;
  }
}

const _usage = '''Uso:
  dart run tool/idc_harness.dart --input-dir DIR --details-file ARCHIVO --synthetic-fixtures [--truth-file JSON]
  dart run tool/idc_harness.dart --desktop --input-dir DIR --details-file ARCHIVO [--tesseract RUTA] [--lang spa+eng]

El modo sintético acepta únicamente fixtures PNG sintéticos de 1x1 píxel creados
con encodeSyntheticFixture(). El modo de escritorio (--desktop) corre el pipeline
completo (detección, rectificación, OCR local con Tesseract, parser por zonas y
validación) sobre una carpeta local de imágenes. En ambos modos la salida
estándar contiene solo agregados; el JSONL por registro se escribe localmente en
--details-file (fuera de la carpeta de entrada, ignorado por Git) y no se vuelve
a leer. El detalle nunca va a la consola.''';

class _HarnessOptions {
  const _HarnessOptions(this.inputDirectory, this.detailsFile, this.truthFile);

  final String inputDirectory;
  final String detailsFile;
  final String? truthFile;
}

_HarnessOptions _parseArgs(List<String> args) {
  String? inputDirectory;
  String? detailsFile;
  String? truthFile;
  var syntheticOptIn = false;
  for (var index = 0; index < args.length; index++) {
    final argument = args[index];
    if (argument == '--synthetic-fixtures') {
      syntheticOptIn = true;
      continue;
    }
    if (argument == '--input-dir' ||
        argument == '--details-file' ||
        argument == '--truth-file') {
      if (index + 1 >= args.length || args[index + 1].startsWith('--')) {
        throw const FormatException('Falta un valor de argumento.');
      }
      final value = args[++index];
      switch (argument) {
        case '--input-dir':
          inputDirectory = value;
        case '--details-file':
          detailsFile = value;
        case '--truth-file':
          truthFile = value;
      }
      continue;
    }
    throw const FormatException('Argumento no reconocido.');
  }
  if (!syntheticOptIn || inputDirectory == null || detailsFile == null) {
    throw const FormatException('Faltan argumentos requeridos.');
  }
  return _HarnessOptions(inputDirectory, detailsFile, truthFile);
}

class _SyntheticDetector implements IDetectorMargenes {
  const _SyntheticDetector();

  static final _corners = NormalizedQuadrilateral(
    topLeft: NormalizedPoint(0.05, 0.05),
    topRight: NormalizedPoint(0.95, 0.05),
    bottomRight: NormalizedPoint(0.95, 0.95),
    bottomLeft: NormalizedPoint(0.05, 0.95),
  );

  @override
  Future<List<DetectedQuadrilateral>> detect(Uint8List originalImage) async {
    final kind = _fixtureKind(originalImage);
    if (kind == SyntheticFixtureKind.sinDeteccion) return const [];
    return [DetectedQuadrilateral(corners: _corners, confidence: 0.99)];
  }
}

class _SyntheticRectifier implements IRectificador {
  const _SyntheticRectifier();

  @override
  Future<Uint8List> rectify(
    Uint8List originalImage,
    NormalizedQuadrilateral corners, {
    required int outputWidth,
    required int outputHeight,
  }) async =>
      Uint8List.fromList(originalImage);
}

class _SyntheticOcrEngine implements IOcrEngine {
  @override
  Future<OcrRecognition> recognize(Uint8List imageBytes) async {
    final kind = _fixtureKind(imageBytes);
    if (kind == SyntheticFixtureKind.encabezadoEnNombre) {
      // Fixture T08: el OCR falso devuelve el encabezado fijo en la zona del
      // nombre (con geometría); el parser por zonas debe marcar ancla
      // negativa -> REVISAR, jamás guardar el encabezado como nombre.
      final blocks = [
        OcrTextBlock(
          text: 'INSTITUTO NACIONAL ELECTORAL',
          confidence: 0.97,
          rect: OcrBlockRect(left: 0.10, top: 0.02, width: 0.70, height: 0.05),
        ),
        OcrTextBlock(
          text: 'NOMBRE: INSTITUTO NACIONAL ELECTORAL',
          confidence: 0.97,
          rect: OcrBlockRect(left: 0.05, top: 0.20, width: 0.45, height: 0.04),
        ),
        OcrTextBlock(
          text: 'APELLIDO PATERNO: SINTETICO',
          confidence: 0.97,
          rect: OcrBlockRect(left: 0.05, top: 0.26, width: 0.45, height: 0.04),
        ),
        OcrTextBlock(
          text: 'APELLIDO MATERNO: FICTICIO',
          confidence: 0.97,
          rect: OcrBlockRect(left: 0.05, top: 0.32, width: 0.45, height: 0.04),
        ),
        OcrTextBlock(
          text: 'CURP: GOMS900410HDFZRS04',
          confidence: 0.97,
          rect: OcrBlockRect(left: 0.60, top: 0.20, width: 0.35, height: 0.04),
        ),
        OcrTextBlock(
          text: 'FECHA DE NACIMIENTO: 10/04/1990',
          confidence: 0.97,
          rect: OcrBlockRect(left: 0.60, top: 0.26, width: 0.35, height: 0.04),
        ),
      ];
      return OcrRecognition(blocks: blocks, confidence: 0.97);
    }
    final confidence = kind == SyntheticFixtureKind.ocrBaja ? 0.35 : 0.98;
    const text = '''
APELLIDO PATERNO: SINTETICO
APELLIDO MATERNO: FICTICIO
NOMBRE: PRUEBA
FECHA DE NACIMIENTO: 10/04/1990
''';
    return OcrRecognition(
      blocks: [OcrTextBlock(text: text, confidence: confidence)],
      confidence: confidence,
    );
  }
}

class _HarnessRepository implements IRepositorioLocal {
  final records = <IdcRecord>[];
  CaptureRecordDraft? lastDraft;

  @override
  Future<PipelineDuplicateMatch> checkDuplicate(
    CaptureContext context,
    ParsedCaptureFields fields,
  ) async =>
      PipelineDuplicateMatch.none;

  @override
  Future<IdcRecord> savePending(CaptureRecordDraft draft) async {
    lastDraft = draft;
    final fields = draft.fields.values;
    final birthDate = fields.birthDate;
    if (birthDate == null) {
      throw StateError('El registro sintético requiere fecha de nacimiento.');
    }
    final recordId = sha256.convert(draft.originalImage).toString();
    final record = IdcRecord(
      id: recordId,
      jornadaId: draft.context.jornadaId,
      nombre: fields.nombre ?? '',
      paterno: fields.paterno ?? '',
      materno: fields.materno ?? '',
      fechaNacimiento: birthDate,
      municipioInegi: draft.context.municipioInegi,
      filenameStem: recordId,
      filename: '$recordId.json',
      dedupeKey: recordId,
      createdAt: DateTime.utc(2026, 1, 1),
      origenCaptura: draft.context.origenCaptura,
      estado: draft.validation.estado,
      motivosRevision: draft.validation.motivosRevision,
    );
    record.validate();
    records.add(record);
    return record;
  }

  @override
  Future<List<IdcRecord>> listPending() async => List.unmodifiable(records);

  @override
  Future<void> createBackup(String destinationPath) async {}
}

class _FieldAccuracy {
  int evaluated = 0;
  int correct = 0;

  /// Asignación medida por separado de la lectura (contrato T08).
  final Map<String, int> assignments = <String, int>{
    'asignado': 0,
    'sinValor': 0,
    'anclaNegativa': 0,
  };
}

Future<Map<String, Map<String, String>>> _loadTruth(File file) async {
  final decoded = jsonDecode(await file.readAsString());
  if (decoded is! Map<String, dynamic>) {
    throw const FormatException('La referencia debe ser un objeto JSON.');
  }
  final result = <String, Map<String, String>>{};
  for (final entry in decoded.entries) {
    if (!RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(entry.key) ||
        entry.value is! Map<String, dynamic>) {
      throw const FormatException('Formato de referencia incompatible.');
    }
    final fields = <String, String>{};
    for (final field in (entry.value as Map<String, dynamic>).entries) {
      if (!_fieldNames.contains(field.key) || field.value is! String) {
        throw const FormatException('Campo de referencia incompatible.');
      }
      fields[field.key] = field.value as String;
    }
    result[entry.key.toLowerCase()] = fields;
  }
  return result;
}

const _fieldNames = {
  'nombre',
  'paterno',
  'materno',
  'fechaNacimiento',
  'curp',
  'claveElector',
  'calle',
  'numeroDomicilio',
  'colonia',
  'cp',
  'seccion',
  'municipio',
};

Map<String, String?> _fieldValues(OcrFieldParserResult fields) => {
      'nombre': fields.nombre,
      'paterno': fields.paterno,
      'materno': fields.materno,
      'fechaNacimiento': fields.birthDate?.toIso8601String().substring(0, 10),
      'curp': fields.curp,
      'claveElector': fields.claveElector,
      'calle': fields.calle,
      'numeroDomicilio': fields.numeroDomicilio,
      'colonia': fields.colonia,
      'cp': fields.cp,
      'seccion': fields.seccion,
      'municipio': fields.municipio,
    };

bool _hasLowConfidence(ParsedCaptureFields fields, double confidence) =>
    confidence < _minimumOcrConfidence ||
    fields.confidenceByField.values
        .any((value) => value < _minimumOcrConfidence);

double _percent(int numerator, int denominator) =>
    denominator == 0 ? 0 : (numerator * 100 / denominator * 100).round() / 100;

String _normalizeValue(String? value) =>
    (value ?? '').toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

SyntheticFixtureKind _fixtureKind(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null || decoded.width != 1 || decoded.height != 1) {
    throw const FormatException('Fixture sintético no reconocido.');
  }
  final pixel = decoded.getPixel(0, 0);
  final rgb = [pixel.r.toInt(), pixel.g.toInt(), pixel.b.toInt()];
  if (_sameRgb(rgb, const [17, 34, 51])) return SyntheticFixtureKind.listo;
  if (_sameRgb(rgb, const [68, 85, 102])) {
    return SyntheticFixtureKind.sinDeteccion;
  }
  if (_sameRgb(rgb, const [119, 136, 153])) return SyntheticFixtureKind.ocrBaja;
  if (_sameRgb(rgb, const [34, 51, 17])) {
    return SyntheticFixtureKind.encabezadoEnNombre;
  }
  throw const FormatException('Fixture sintético no reconocido.');
}

bool _sameRgb(List<int> left, List<int> right) =>
    left.length == right.length &&
    List.generate(left.length, (index) => left[index] == right[index])
        .every((same) => same);
