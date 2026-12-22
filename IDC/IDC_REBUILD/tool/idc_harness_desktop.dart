import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:idc_rebuild/core/pipeline/luminance_margin_detector.dart';
import 'package:idc_rebuild/core/pipeline/perspective_rectifier.dart';
import 'package:idc_rebuild/core/ocr/zone_field_parser.dart';
import 'package:path/path.dart' as p;

import 'desktop_ocr_adapter.dart';
import 'harness_aggregate.dart';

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

/// Esquinas manuales por defecto para imágenes sin detección automática.
/// El contrato T07 exige ajuste explícito antes del OCR; sin él la imagen
/// queda en REVISAR con SIN_DETECCION/ESQUINAS_MANUALES, nunca LISTO.
final _defaultManualCorners = NormalizedQuadrilateral(
  topLeft: NormalizedPoint(0.05, 0.05),
  topRight: NormalizedPoint(0.95, 0.05),
  bottomRight: NormalizedPoint(0.95, 0.95),
  bottomLeft: NormalizedPoint(0.05, 0.95),
);

/// Corre el pipeline completo de escritorio sobre una carpeta local indicada
/// por ruta. Devuelve SOLO el reporte agregado (conteos y porcentajes).
/// El detalle por registro se escribe en [detailsFile] (marcado sensible:
/// debe vivir fuera de la carpeta de entrada, idealmente ignorado por Git)
/// y nunca se lee de vuelta desde aquí.
Future<Map<String, Object?>> runDesktopHarness({
  required Directory inputDirectory,
  required File detailsFile,
  required IOcrEngine ocr,
  String jornadaId = 'harness-escritorio',
  String municipioInegi = '00000',
  IDetectorMargenes detector = const LuminanceMarginDetector(),
  IRectificador rectifier = const PerspectiveRectifier(),
}) async {
  if (!await inputDirectory.exists()) {
    throw ArgumentError('La carpeta de entrada no existe.');
  }
  final inputPath = p.normalize(p.absolute(inputDirectory.path));
  final detailsPath = p.normalize(p.absolute(detailsFile.path));
  if (p.isWithin(inputPath, detailsPath) || p.equals(inputPath, detailsPath)) {
    throw ArgumentError(
        'El detalle debe guardarse fuera de la carpeta de entrada.');
  }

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
  files.sort((a, b) => a.path.compareTo(b.path));

  await detailsFile.parent.create(recursive: true);
  await detailsFile.create(exclusive: true);
  final sink = detailsFile.openWrite(mode: FileMode.writeOnly);
  final repository = _DesktopHarnessRepository();
  final pipeline = CapturePipeline(
    detector: detector,
    rectifier: rectifier,
    ocr: ocr,
    parser: const ZoneOcrFieldParser(),
    validator: const ContractCaptureValidator(),
    repository: repository,
  );
  final aggregate = HarnessAggregate();
  final context = CaptureContext(
    jornadaId: jornadaId,
    municipioInegi: municipioInegi,
  );

  try {
    for (final file in files) {
      Uint8List bytes;
      try {
        bytes = await file.readAsBytes();
      } catch (_) {
        aggregate.add(const HarnessImageOutcome(
          detected: false,
          rectified: false,
          estado: EstadoRegistro.pendiente,
          failed: true,
        ));
        sink.writeln(jsonEncode({'resultado': 'ERROR_LECTURA'}));
        continue;
      }
      final caseHash = sha256.convert(bytes).toString();
      try {
        var preview = await pipeline.preparePreview(bytes);
        if (!preview.hasDigitalization) {
          preview = await preview.rectifyFromOriginal(
            rectifier,
            _defaultManualCorners,
          );
        }
        final record = await pipeline.acceptPreview(
          preview,
          accepted: true,
          context: context,
        );
        final draft = repository.lastDraft;
        if (draft == null) throw StateError('Falta el borrador procesado.');

        aggregate.add(
          HarnessImageOutcome(
            detected: preview.detected,
            rectified: preview.corners != null,
            estado: record.estado,
            motivosRevision: record.motivosRevision,
          ),
          lowConfidenceAccepted: harnessLowConfidenceAccepted(draft),
        );

        // Detalle local sensible: solo en este archivo, nunca en consola.
        sink.writeln(jsonEncode({
          'sha256': caseHash,
          'detectado': preview.detected,
          'rectificado': preview.corners != null,
          'confianzaOcr': draft.recognition.confidence,
          'campos': _fieldValues(draft),
          'asignacionPorCampo': {
            for (final a in draft.fields.assignmentByField.entries)
              a.key: a.value.name,
          },
          'estado': record.estado.code,
          'motivosRevision': record.motivosRevision.map((r) => r.code).toList(),
        }));
      } catch (_) {
        aggregate.add(const HarnessImageOutcome(
          detected: false,
          rectified: false,
          estado: EstadoRegistro.pendiente,
          failed: true,
        ));
        sink.writeln(jsonEncode({
          'sha256': caseHash,
          'resultado': 'ERROR_PROCESAMIENTO',
        }));
      }
    }
  } finally {
    await sink.flush();
    await sink.close();
  }
  return aggregate.toReport();
}

/// Detalle sensible local: se invoca desde el harness y no desde el reporte.
Map<String, String?> _fieldValues(CaptureRecordDraft draft) {
  final fields = draft.fields.values;
  return {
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
    'telefono': fields.telefono,
  };
}

/// Repositorio en memoria para el harness de escritorio. No persiste en
/// disco: el detalle sensible ya va al archivo JSONL local dedicado.
class _DesktopHarnessRepository implements IRepositorioLocal {
  final List<IdcRecord> records = [];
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
    // El harness nunca aborta por extracción incompleta: un campo ausente
    // no es un fallo de procesamiento. Si falta la fecha de nacimiento
    // (el modelo de producción la exige no nula), el caso se registra con
    // el estado y los motivos del pipeline, ajustados solo para no marcar
    // LISTO un caso al que le falta ese dato: queda REVISAR con
    // OCR_BAJA_CONFIANZA como motivo de extracción dudosa. El detalle
    // sensible se escribe desde el draft, así que el marcador temporal
    // de fecha jamás llega al JSONL ni a la consola.
    var estado = draft.validation.estado;
    var motivos = draft.validation.motivosRevision;
    if (birthDate == null) {
      if (!motivos.contains(MotivoRevision.ocrBajaConfianza)) {
        motivos = [...motivos, MotivoRevision.ocrBajaConfianza];
      }
      if (estado == EstadoRegistro.listo) estado = EstadoRegistro.revisar;
    }
    final recordId = sha256.convert(draft.originalImage).toString();
    final record = IdcRecord(
      id: recordId,
      jornadaId: draft.context.jornadaId,
      nombre: fields.nombre ?? '',
      paterno: fields.paterno ?? '',
      materno: fields.materno ?? '',
      fechaNacimiento: birthDate ?? DateTime.utc(1970, 1, 1),
      municipioInegi: draft.context.municipioInegi,
      filenameStem: recordId,
      filename: '$recordId.json',
      dedupeKey: recordId,
      createdAt: DateTime.utc(2026, 1, 1),
      origenCaptura: draft.context.origenCaptura,
      estado: estado,
      motivosRevision: motivos,
      curp: fields.curp,
      claveElector: fields.claveElector,
      numeroTelefonico: fields.telefono,
      calle: fields.calle,
      numeroDomicilio: fields.numeroDomicilio,
      colonia: fields.colonia,
      cp: fields.cp,
      seccion: fields.seccion,
      municipio: fields.municipio,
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

/// Entrada de escritorio: corre el pipeline sobre `--input-dir` con el
/// adaptador OCR local y imprime solo agregados. El detalle va a
/// `--details-file` (fuera de la carpeta de entrada) y no se lee ni se pega.
///
/// Uso:
///   dart run tool/idc_harness.dart --desktop --input-dir DIR --details-file ARCHIVO [--tesseract PATH] [--lang spa+eng]
Future<void> runDesktopMain(List<String> args) async {
  final options = _DesktopOptions.parse(args);
  final report = await runDesktopHarness(
    inputDirectory: Directory(options.inputDirectory),
    detailsFile: File(options.detailsFile),
    ocr: DesktopTesseractOcrAdapter(
      executable: options.tesseractExecutable,
      language: options.language,
    ),
  );
  stdout.writeln(jsonEncode(report));
}

class _DesktopOptions {
  const _DesktopOptions({
    required this.inputDirectory,
    required this.detailsFile,
    this.tesseractExecutable = 'tesseract',
    this.language = 'spa+eng',
  });

  final String inputDirectory;
  final String detailsFile;
  final String tesseractExecutable;
  final String language;

  static _DesktopOptions parse(List<String> args) {
    String? inputDirectory;
    String? detailsFile;
    var executable = 'tesseract';
    var language = 'spa+eng';
    for (var index = 0; index < args.length; index++) {
      final argument = args[index];
      if (argument == '--desktop') continue;
      if (argument == '--input-dir' ||
          argument == '--details-file' ||
          argument == '--tesseract' ||
          argument == '--lang') {
        if (index + 1 >= args.length || args[index + 1].startsWith('--')) {
          throw const FormatException('Falta un valor de argumento.');
        }
        final value = args[++index];
        switch (argument) {
          case '--input-dir':
            inputDirectory = value;
          case '--details-file':
            detailsFile = value;
          case '--tesseract':
            executable = value;
          case '--lang':
            language = value;
        }
        continue;
      }
      throw const FormatException('Argumento no reconocido.');
    }
    if (inputDirectory == null || detailsFile == null) {
      throw const FormatException('Faltan argumentos requeridos.');
    }
    return _DesktopOptions(
      inputDirectory: inputDirectory,
      detailsFile: detailsFile,
      tesseractExecutable: executable,
      language: language,
    );
  }
}
