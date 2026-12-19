import 'dart:typed_data';

import '../models/idc_record.dart';
import '../ocr/ocr_field_parser.dart';

const int captureCanvasWidth = 1600;
const int captureCanvasHeight = 1009;
const double defaultOcrConfidenceThreshold = 0.70;

class NormalizedPoint {
  NormalizedPoint(this.x, this.y) {
    if (x < 0 || x > 1 || y < 0 || y > 1) {
      throw ArgumentError('Las coordenadas deben estar entre 0 y 1.');
    }
  }

  final double x;
  final double y;
}

/// Corners are ordered top-left, top-right, bottom-right, bottom-left.
class NormalizedQuadrilateral {
  NormalizedQuadrilateral({
    required this.topLeft,
    required this.topRight,
    required this.bottomRight,
    required this.bottomLeft,
  }) {
    final points = [topLeft, topRight, bottomRight, bottomLeft];
    final crosses = <double>[];
    for (var index = 0; index < points.length; index++) {
      final a = points[index];
      final b = points[(index + 1) % points.length];
      final c = points[(index + 2) % points.length];
      crosses.add((b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x));
    }
    if (crosses.any((value) => value.abs() < 1e-9) ||
        crosses.any((value) => value.isNegative) &&
            crosses.any((value) => !value.isNegative)) {
      throw ArgumentError('Las esquinas deben formar un cuadrilátero convexo.');
    }
  }

  final NormalizedPoint topLeft;
  final NormalizedPoint topRight;
  final NormalizedPoint bottomRight;
  final NormalizedPoint bottomLeft;

  List<NormalizedPoint> get points => [
        topLeft,
        topRight,
        bottomRight,
        bottomLeft,
      ];
}

class DetectedQuadrilateral {
  DetectedQuadrilateral({
    required this.corners,
    required this.confidence,
  }) {
    if (confidence < 0 || confidence > 1) {
      throw ArgumentError.value(confidence, 'confidence');
    }
  }

  final NormalizedQuadrilateral corners;
  final double confidence;
}

class OcrTextBlock {
  OcrTextBlock({required this.text, required this.confidence}) {
    if (confidence < 0 || confidence > 1) {
      throw ArgumentError.value(confidence, 'confidence');
    }
  }

  final String text;
  final double confidence;
}

class OcrRecognition {
  OcrRecognition({required List<OcrTextBlock> blocks, required this.confidence})
      : blocks = List.unmodifiable(blocks) {
    if (confidence < 0 || confidence > 1) {
      throw ArgumentError.value(confidence, 'confidence');
    }
  }

  factory OcrRecognition.unscoredText(String text) => OcrRecognition(
        blocks: text.trim().isEmpty
            ? const []
            : [OcrTextBlock(text: text, confidence: 0)],
        confidence: 0,
      );

  final List<OcrTextBlock> blocks;
  final double confidence;

  String get text => blocks.map((block) => block.text).join('\n');
}

class ParsedCaptureFields {
  ParsedCaptureFields({
    required this.values,
    required Map<String, double> confidenceByField,
  }) : confidenceByField = Map.unmodifiable(confidenceByField);

  final OcrFieldParserResult values;
  final Map<String, double> confidenceByField;
}

class CaptureContext {
  CaptureContext({
    required this.jornadaId,
    required this.municipioInegi,
    this.origenCaptura = OrigenCaptura.credencial,
  }) {
    if (jornadaId.trim().isEmpty) {
      throw ArgumentError.value(jornadaId, 'jornadaId');
    }
    if (municipioInegi.trim().isEmpty) {
      throw ArgumentError.value(municipioInegi, 'municipioInegi');
    }
  }

  final String jornadaId;
  final String municipioInegi;
  final OrigenCaptura origenCaptura;
}

class CapturePreview {
  CapturePreview._({
    required Uint8List originalImage,
    required Uint8List previewImage,
    required this.corners,
    required this.automaticDetection,
    required this.usedManualCorners,
  })  : _originalImage = Uint8List.fromList(originalImage),
        _previewImage = Uint8List.fromList(previewImage);

  final Uint8List _originalImage;
  final Uint8List _previewImage;
  final NormalizedQuadrilateral? corners;
  final DetectedQuadrilateral? automaticDetection;
  final bool usedManualCorners;

  Uint8List get originalImage => Uint8List.fromList(_originalImage);
  Uint8List get previewImage => Uint8List.fromList(_previewImage);
  bool get detected => automaticDetection != null;
}

class CaptureValidation {
  CaptureValidation({
    required this.estado,
    required List<MotivoRevision> motivosRevision,
  }) : motivosRevision = List.unmodifiable(motivosRevision) {
    if (estado == EstadoRegistro.listo && this.motivosRevision.isNotEmpty) {
      throw ArgumentError('LISTO no puede incluir motivos de revisión.');
    }
    if (estado == EstadoRegistro.revisar && this.motivosRevision.isEmpty) {
      throw ArgumentError('REVISAR requiere un motivo de revisión.');
    }
  }

  final EstadoRegistro estado;
  final List<MotivoRevision> motivosRevision;
}

enum PipelineDuplicateMatch { none, possible, exact }

class CaptureRecordDraft {
  CaptureRecordDraft({
    required this.context,
    required this.fields,
    required this.validation,
    required Uint8List originalImage,
    required Uint8List digitalizedImage,
    required this.recognition,
    required this.detected,
    required this.usedManualCorners,
  })  : _originalImage = Uint8List.fromList(originalImage),
        _digitalizedImage = Uint8List.fromList(digitalizedImage);

  final CaptureContext context;
  final ParsedCaptureFields fields;
  final CaptureValidation validation;
  final Uint8List _originalImage;
  final Uint8List _digitalizedImage;
  final OcrRecognition recognition;
  final bool detected;
  final bool usedManualCorners;

  Uint8List get originalImage => Uint8List.fromList(_originalImage);
  Uint8List get digitalizedImage => Uint8List.fromList(_digitalizedImage);
}

abstract interface class IDetectorMargenes {
  Future<List<DetectedQuadrilateral>> detect(Uint8List originalImage);
}

abstract interface class IRectificador {
  Future<Uint8List> rectify(
    Uint8List originalImage,
    NormalizedQuadrilateral corners, {
    required int outputWidth,
    required int outputHeight,
  });
}

abstract interface class IOcrEngine {
  Future<OcrRecognition> recognize(Uint8List image);
}

abstract interface class IParserCampos {
  ParsedCaptureFields parse(OcrRecognition recognition);
}

abstract interface class IValidador {
  CaptureValidation validate(
    ParsedCaptureFields fields, {
    required double recognitionConfidence,
    required bool detected,
    required bool usedManualCorners,
    required PipelineDuplicateMatch duplicateMatch,
  });
}

abstract interface class IRepositorioLocal {
  Future<PipelineDuplicateMatch> checkDuplicate(
    CaptureContext context,
    ParsedCaptureFields fields,
  );

  Future<IdcRecord> savePending(CaptureRecordDraft draft);

  Future<List<IdcRecord>> listPending();

  Future<void> createBackup(String destinationPath);
}

class OcrFieldParserAdapter implements IParserCampos {
  const OcrFieldParserAdapter();

  @override
  ParsedCaptureFields parse(OcrRecognition recognition) {
    final values = OcrFieldParser.parse(recognition.text);
    final confidenceByField = <String, double>{};

    void addConfidence(String key, String? value) {
      if (value == null || value.trim().isEmpty) return;
      final normalizedValue = _normalizeForConfidence(value);
      if (normalizedValue.isEmpty) return;
      final confidences = recognition.blocks
          .where((block) =>
              _normalizeForConfidence(block.text).contains(normalizedValue))
          .map((block) => block.confidence)
          .toList();
      if (confidences.isNotEmpty) {
        confidenceByField[key] = confidences.reduce(
          (left, right) => left > right ? left : right,
        );
      }
    }

    addConfidence('nombre', values.nombre);
    addConfidence('paterno', values.paterno);
    addConfidence('materno', values.materno);
    addConfidence('curp', values.curp);
    addConfidence('claveElector', values.claveElector);
    addConfidence('fechaNacimiento', _formatDate(values.birthDate));
    addConfidence('calle', values.calle);
    addConfidence('numeroDomicilio', values.numeroDomicilio);
    addConfidence('colonia', values.colonia);
    addConfidence('cp', values.cp);
    addConfidence('seccion', values.seccion);
    addConfidence('municipio', values.municipio);

    return ParsedCaptureFields(
      values: values,
      confidenceByField: confidenceByField,
    );
  }

  static String _normalizeForConfidence(String value) => value
      .toUpperCase()
      .replaceAll('Á', 'A')
      .replaceAll('É', 'E')
      .replaceAll('Í', 'I')
      .replaceAll('Ó', 'O')
      .replaceAll('Ú', 'U')
      .replaceAll('Ü', 'U')
      .replaceAll('Ñ', 'N')
      .replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static String? _formatDate(DateTime? date) {
    if (date == null) return null;
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }
}

/// Applies only closed contract review codes; it does not infer missing data.
class ContractCaptureValidator implements IValidador {
  const ContractCaptureValidator({
    this.minimumOcrConfidence = defaultOcrConfidenceThreshold,
  });

  final double minimumOcrConfidence;

  @override
  CaptureValidation validate(
    ParsedCaptureFields fields, {
    required double recognitionConfidence,
    required bool detected,
    required bool usedManualCorners,
    required PipelineDuplicateMatch duplicateMatch,
  }) {
    final reasons = <MotivoRevision>{};
    if (!detected) reasons.add(MotivoRevision.sinDeteccion);
    if (usedManualCorners) reasons.add(MotivoRevision.esquinasManuales);
    if (duplicateMatch == PipelineDuplicateMatch.possible) {
      reasons.add(MotivoRevision.duplicadoPosible);
    }

    final extractedCount = _extractedFieldCount(fields.values);
    final fieldConfidenceIncomplete =
        fields.confidenceByField.length < extractedCount;
    final anyFieldBelowThreshold = fields.confidenceByField.values
        .any((confidence) => confidence < minimumOcrConfidence);
    if (recognitionConfidence < minimumOcrConfidence ||
        extractedCount == 0 ||
        fieldConfidenceIncomplete ||
        anyFieldBelowThreshold) {
      reasons.add(MotivoRevision.ocrBajaConfianza);
    }

    return CaptureValidation(
      estado: reasons.isEmpty ? EstadoRegistro.listo : EstadoRegistro.revisar,
      motivosRevision: reasons.toList(),
    );
  }

  int _extractedFieldCount(OcrFieldParserResult values) {
    final textValues = [
      values.nombre,
      values.paterno,
      values.materno,
      values.curp,
      values.claveElector,
      values.calle,
      values.numeroDomicilio,
      values.colonia,
      values.cp,
      values.seccion,
      values.municipio,
    ];
    return textValues
            .where((value) => value != null && value.trim().isNotEmpty)
            .length +
        (values.birthDate == null ? 0 : 1);
  }
}

class CapturePipeline {
  const CapturePipeline({
    required IDetectorMargenes detector,
    required IRectificador rectifier,
    required IOcrEngine ocr,
    required IParserCampos parser,
    required IValidador validator,
    required IRepositorioLocal repository,
    this.ocrFallbackThreshold = defaultOcrConfidenceThreshold,
  })  : _detector = detector,
        _rectifier = rectifier,
        _ocr = ocr,
        _parser = parser,
        _validator = validator,
        _repository = repository;

  final IDetectorMargenes _detector;
  final IRectificador _rectifier;
  final IOcrEngine _ocr;
  final IParserCampos _parser;
  final IValidador _validator;
  final IRepositorioLocal _repository;
  final double ocrFallbackThreshold;

  /// Detects/rectifies for preview only; OCR is deliberately not run here.
  Future<CapturePreview> preparePreview(
    Uint8List originalImage, {
    NormalizedQuadrilateral? manualCorners,
  }) async {
    if (originalImage.isEmpty) {
      throw ArgumentError.value(originalImage, 'originalImage');
    }
    final original = Uint8List.fromList(originalImage);
    final detections = await _detector.detect(Uint8List.fromList(original));
    final automaticDetection = detections.isEmpty
        ? null
        : (List<DetectedQuadrilateral>.from(detections)
              ..sort(
                  (left, right) => right.confidence.compareTo(left.confidence)))
            .first;
    final corners = manualCorners ?? automaticDetection?.corners;
    final previewImage = corners == null
        ? Uint8List.fromList(original)
        : await _rectifier.rectify(
            Uint8List.fromList(original),
            corners,
            outputWidth: captureCanvasWidth,
            outputHeight: captureCanvasHeight,
          );
    if (previewImage.isEmpty) {
      throw StateError('El rectificador devolvió una imagen vacía.');
    }
    return CapturePreview._(
      originalImage: original,
      previewImage: previewImage,
      corners: corners,
      automaticDetection: automaticDetection,
      usedManualCorners: manualCorners != null,
    );
  }

  /// OCR and saving happen only after the operator accepts the preview.
  Future<IdcRecord> acceptPreview(
    CapturePreview preview, {
    required bool accepted,
    required CaptureContext context,
  }) async {
    if (!accepted) {
      throw StateError(
          'La vista previa debe aceptarse antes de extraer datos.');
    }

    var recognition = await _ocr.recognize(preview._previewImage);
    final previewIsOriginal = _sameBytes(
      preview._previewImage,
      preview._originalImage,
    );
    if (recognition.confidence < ocrFallbackThreshold && !previewIsOriginal) {
      final originalRecognition = await _ocr.recognize(preview._originalImage);
      if (originalRecognition.confidence > recognition.confidence) {
        recognition = originalRecognition;
      }
    }

    final fields = _parser.parse(recognition);
    final duplicateMatch = await _repository.checkDuplicate(context, fields);
    if (duplicateMatch == PipelineDuplicateMatch.exact) {
      throw StateError(
          'Registro duplicado exacto; no se guardó otro registro.');
    }
    final validation = _validator.validate(
      fields,
      recognitionConfidence: recognition.confidence,
      detected: preview.detected,
      usedManualCorners: preview.usedManualCorners,
      duplicateMatch: duplicateMatch,
    );
    final draft = CaptureRecordDraft(
      context: context,
      fields: fields,
      validation: validation,
      originalImage: preview._originalImage,
      digitalizedImage: preview._previewImage,
      recognition: recognition,
      detected: preview.detected,
      usedManualCorners: preview.usedManualCorners,
    );
    return _repository.savePending(draft);
  }

  bool _sameBytes(Uint8List left, Uint8List right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }
}
