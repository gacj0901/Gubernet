import 'dart:typed_data';

import '../models/idc_record.dart';
import '../ocr/ocr_field_parser.dart';

const int captureCanvasWidth = 1600;
const int captureCanvasHeight = 1009;
const double defaultOcrConfidenceThreshold = 0.70;

class NormalizedPoint {
  NormalizedPoint(this.x, this.y) {
    if (!x.isFinite || !y.isFinite || x < 0 || x > 1 || y < 0 || y > 1) {
      throw ArgumentError(
          'Las coordenadas deben ser finitas y estar entre 0 y 1.');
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
    var twiceArea = 0.0;
    for (var index = 0; index < points.length; index++) {
      final a = points[index];
      final b = points[(index + 1) % points.length];
      final c = points[(index + 2) % points.length];
      final edgeX = b.x - a.x;
      final edgeY = b.y - a.y;
      if (edgeX * edgeX + edgeY * edgeY < 1e-12) {
        throw ArgumentError('Las esquinas no pueden coincidir.');
      }
      crosses.add(edgeX * (c.y - b.y) - edgeY * (c.x - b.x));
      twiceArea += a.x * b.y - a.y * b.x;
    }
    if (twiceArea.abs() < 1e-8 ||
        crosses.any((value) => value.abs() < 1e-9) ||
        crosses.any((value) => value.isNegative) &&
            crosses.any((value) => !value.isNegative)) {
      throw ArgumentError(
        'Las esquinas deben formar un cuadrilátero convexo no degenerado.',
      );
    }
  }

  factory NormalizedQuadrilateral.fromPoints(List<NormalizedPoint> points) {
    if (points.length != 4) {
      throw ArgumentError.value(points.length, 'points', 'Deben ser cuatro.');
    }
    return NormalizedQuadrilateral(
      topLeft: points[0],
      topRight: points[1],
      bottomRight: points[2],
      bottomLeft: points[3],
    );
  }

  static NormalizedQuadrilateral? tryFromPoints(
    List<NormalizedPoint> points,
  ) {
    try {
      return NormalizedQuadrilateral.fromPoints(points);
    } on ArgumentError {
      return null;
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

class OcrBlockRect {
  const OcrBlockRect({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  })  : assert(
          left >= 0 &&
              left <= 1 &&
              top >= 0 &&
              top <= 1 &&
              width >= 0 &&
              width <= 1 &&
              height >= 0 &&
              height <= 1,
          'La geometría del bloque debe estar entre 0 y 1.',
        );

  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;
  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  bool containsPoint(double x, double y) =>
      x >= left && x <= right && y >= top && y <= bottom;
}

class OcrTextBlock {
  OcrTextBlock({
    required this.text,
    required this.confidence,
    this.rect,
  }) {
    if (confidence < 0 || confidence > 1) {
      throw ArgumentError.value(confidence, 'confidence');
    }
    final geometry = rect;
    if (geometry != null) {
      for (final value in [
        geometry.left,
        geometry.top,
        geometry.width,
        geometry.height,
      ]) {
        if (value.isNaN || value < 0 || value > 1) {
          throw ArgumentError.value(
            value,
            null,
            'La geometría del bloque debe estar entre 0 y 1.',
          );
        }
      }
    }
  }

  final String text;
  final double confidence;

  /// Geometría normalizada del bloque sobre la credencial digitalizada
  /// (0-1). Nula cuando el motor OCR no expone posición.
  final OcrBlockRect? rect;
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

/// Estado de asignación de un campo por el parser por zonas relativas.
enum FieldAssignment { asignado, sinValor, anclaNegativa }

class ParsedCaptureFields {
  ParsedCaptureFields({
    required this.values,
    required Map<String, double> confidenceByField,
    Map<String, FieldAssignment> assignmentByField = const {},
    Set<String> derivedFields = const {},
  })  : confidenceByField = Map.unmodifiable(confidenceByField),
        assignmentByField = Map.unmodifiable(assignmentByField),
        derivedFields = Set.unmodifiable(derivedFields);

  final OcrFieldParserResult values;
  final Map<String, double> confidenceByField;

  /// Lectura (confianza) y asignación se miden por separado: esta mapa
  /// registra el estado de asignación por zona de cada campo.
  final Map<String, FieldAssignment> assignmentByField;

  /// Campos atenuados (derivados de CURP o de catálogo): nunca se cuentan
  /// como valores capturados.
  final Set<String> derivedFields;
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
  bool get hasDigitalization => corners != null;

  /// Re-rectifica siempre desde la captura original, nunca desde la salida
  /// digitalizada anterior. No ejecuta OCR ni modifica los bytes originales.
  Future<CapturePreview> rectifyFromOriginal(
    IRectificador rectifier,
    NormalizedQuadrilateral corners,
  ) async {
    final rectified = await rectifier.rectify(
      Uint8List.fromList(_originalImage),
      corners,
      outputWidth: captureCanvasWidth,
      outputHeight: captureCanvasHeight,
    );
    if (rectified.isEmpty) {
      throw StateError('El rectificador devolvió una imagen vacía.');
    }
    return CapturePreview._(
      originalImage: _originalImage,
      previewImage: rectified,
      corners: corners,
      automaticDetection: automaticDetection,
      usedManualCorners: true,
    );
  }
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
    addConfidence('telefono', values.telefono);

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

    _validateFieldValues(fields.values, reasons);

    // Anclas negativas (encabezados del documento o etiquetas de campo)
    // leídas como valor: el campo queda sin valor y dudoso.
    final anchorRejected = fields.assignmentByField.values
        .any((assignment) => assignment == FieldAssignment.anclaNegativa);

    final capturedKeys = _capturedFieldKeys(fields);
    final missingConfidence = capturedKeys.any(
      (key) =>
          !fields.confidenceByField.containsKey(key) ||
          fields.confidenceByField[key]! < minimumOcrConfidence,
    );
    final identityIncomplete = _isBlank(fields.values.nombre) ||
        _isBlank(fields.values.paterno) ||
        _isBlank(fields.values.materno);
    if (recognitionConfidence < minimumOcrConfidence ||
        capturedKeys.isEmpty ||
        missingConfidence ||
        identityIncomplete ||
        anchorRejected) {
      reasons.add(MotivoRevision.ocrBajaConfianza);
    }

    return CaptureValidation(
      estado: reasons.isEmpty ? EstadoRegistro.listo : EstadoRegistro.revisar,
      motivosRevision: reasons.toList(),
    );
  }

  static bool _isBlank(String? value) => value == null || value.trim().isEmpty;

  static final RegExp _curpStructure =
      RegExp(r'^[A-Z]{4}[0-9]{6}[A-Z]{6}[A-Z0-9][0-9]$');
  static final RegExp _electorStructure = RegExp(r'^[A-Z0-9]{18}$');
  static final RegExp _seccionStructure = RegExp(r'^[0-9]{1,4}$');
  static final RegExp _cpStructure = RegExp(r'^[0-9]{5}$');
  static final RegExp _telefonoStructure = RegExp(r'^[0-9]{10}$');

  /// Validaciones con motivos cerrados. Se aplican solo cuando el campo
  /// existe: la ausencia no invalida (los campos opcionales no inventan
  /// datos), pero la falta de identidad dudosa se marca aparte abajo.
  void _validateFieldValues(
    OcrFieldParserResult values,
    Set<MotivoRevision> reasons,
  ) {
    final curp = values.curp?.trim().toUpperCase();
    if (curp != null &&
        curp.isNotEmpty &&
        (curp.length != 18 ||
            !_curpStructure.hasMatch(curp) ||
            !curpCheckDigitValid(curp))) {
      reasons.add(MotivoRevision.curpInvalida);
    }
    final elector = values.claveElector?.trim().toUpperCase();
    if (elector != null &&
        elector.isNotEmpty &&
        !_electorStructure.hasMatch(elector)) {
      reasons.add(MotivoRevision.claveElectorInvalida);
    }
    final seccion = values.seccion?.trim();
    if (seccion != null &&
        seccion.isNotEmpty &&
        !_seccionStructure.hasMatch(seccion)) {
      reasons.add(MotivoRevision.seccionInvalida);
    }
    final cp = values.cp?.trim();
    if (cp != null && cp.isNotEmpty && !_cpStructure.hasMatch(cp)) {
      reasons.add(MotivoRevision.cpInvalido);
    }
    final telefono = values.telefono?.trim();
    if (telefono != null &&
        telefono.isNotEmpty &&
        !_telefonoStructure.hasMatch(telefono)) {
      reasons.add(MotivoRevision.telefonoInvalido);
    }
  }

  /// Claves de campos capturados del documento, excluyendo los derivados
  /// de CURP o de catálogo (atenuados, no capturados).
  Set<String> _capturedFieldKeys(ParsedCaptureFields fields) {
    final values = fields.values;
    final candidates = <String, String?>{
      'nombre': values.nombre,
      'paterno': values.paterno,
      'materno': values.materno,
      'curp': values.curp,
      'claveElector': values.claveElector,
      'calle': values.calle,
      'numeroDomicilio': values.numeroDomicilio,
      'colonia': values.colonia,
      'cp': values.cp,
      'seccion': values.seccion,
      'municipio': values.municipio,
      'telefono': values.telefono,
      'fechaNacimiento': null,
    };
    if (values.birthDate != null) candidates['fechaNacimiento'] = '1';
    return candidates.entries
        .where((entry) =>
            entry.key == 'fechaNacimiento'
                ? entry.value != null
                : !_isBlank(entry.value))
        .where((entry) => !fields.derivedFields.contains(entry.key))
        .map((entry) => entry.key)
        .toSet();
  }
}

/// Prepara digitalizaciones sin requerir OCR, parser ni almacenamiento.
class CapturePreviewBuilder {
  const CapturePreviewBuilder({
    required IDetectorMargenes detector,
    required IRectificador rectifier,
  })  : _detector = detector,
        _rectifier = rectifier;

  final IDetectorMargenes _detector;
  final IRectificador _rectifier;

  Future<CapturePreview> prepare(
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

  static bool _isBlank(String? value) =>
      value == null || value.trim().isEmpty;

  /// Detects/rectifies for preview only; OCR is deliberately not run here.
  Future<CapturePreview> preparePreview(
    Uint8List originalImage, {
    NormalizedQuadrilateral? manualCorners,
  }) =>
      CapturePreviewBuilder(
        detector: _detector,
        rectifier: _rectifier,
      ).prepare(originalImage, manualCorners: manualCorners);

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
    final draft = await prepareDraft(preview, context: context);
    return _repository.savePending(draft);
  }

  /// T09a: extracción sin guardar. Ejecuta OCR, respaldo por campo,
  /// chequeo de duplicados, validación y armado del borrador
  /// [CaptureRecordDraft]. No persiste nada: `acceptPreview` la usa y
  /// guarda el resultado, y el formulario consume el mismo draft.
  Future<CaptureRecordDraft> prepareDraft(
    CapturePreview preview, {
    required CaptureContext context,
  }) async {
    if (!preview.hasDigitalization) {
      throw StateError(
        'Ajusta y aplica las esquinas antes de aceptar la vista previa.',
      );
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

    var fields = _parser.parse(recognition);

    // Respaldo por campo (contrato 03, paso 5): si un campo textual quedó
    // sin asignar, con ancla negativa o con confianza bajo el umbral, se
    // relee del ORIGINAL y se sustituye solo ese campo si mejora la
    // lectura. Nunca se inventa: sin respaldo, el campo queda dudoso.
    if (!previewIsOriginal) {
      final weakKeys = _weakFieldKeys(fields);
      if (weakKeys.isNotEmpty) {
        final originalRecognition =
            await _ocr.recognize(preview._originalImage);
        if (originalRecognition.blocks.isNotEmpty) {
          final originalFields = _parser.parse(originalRecognition);
          fields = _mergeFieldRescue(fields, originalFields, weakKeys);
        }
      }
    }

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
    return CaptureRecordDraft(
      context: context,
      fields: fields,
      validation: validation,
      originalImage: preview._originalImage,
      digitalizedImage: preview._previewImage,
      recognition: recognition,
      detected: preview.detected,
      usedManualCorners: preview.usedManualCorners,
    );
  }

  bool _sameBytes(Uint8List left, Uint8List right) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (left[index] != right[index]) return false;
    }
    return true;
  }

  static const Set<String> _rescuableKeys = <String>{
    'nombre',
    'paterno',
    'materno',
    'curp',
    'claveElector',
    'calle',
    'numeroDomicilio',
    'colonia',
    'cp',
    'seccion',
    'municipio',
    'telefono',
  };

  Set<String> _weakFieldKeys(ParsedCaptureFields fields) {
    final weak = <String>{};
    for (final key in _rescuableKeys) {
      final assignment = fields.assignmentByField[key];
      final confidence = fields.confidenceByField[key];
      final hasValue = switch (key) {
        'nombre' => !_isBlank(fields.values.nombre),
        'paterno' => !_isBlank(fields.values.paterno),
        'materno' => !_isBlank(fields.values.materno),
        'curp' => !_isBlank(fields.values.curp),
        'claveElector' => !_isBlank(fields.values.claveElector),
        'calle' => !_isBlank(fields.values.calle),
        'numeroDomicilio' => !_isBlank(fields.values.numeroDomicilio),
        'colonia' => !_isBlank(fields.values.colonia),
        'cp' => !_isBlank(fields.values.cp),
        'seccion' => !_isBlank(fields.values.seccion),
        'municipio' => !_isBlank(fields.values.municipio),
        'telefono' => !_isBlank(fields.values.telefono),
        _ => false,
      };
      if (assignment != null &&
          (assignment == FieldAssignment.anclaNegativa ||
              (assignment == FieldAssignment.sinValor && hasValue))) {
        weak.add(key);
      } else if (hasValue && (confidence == null || confidence < ocrFallbackThreshold)) {
        weak.add(key);
      }
    }
    return weak;
  }

  static String? _valueOf(ParsedCaptureFields fields, String key) {
    switch (key) {
      case 'nombre':
        return fields.values.nombre;
      case 'paterno':
        return fields.values.paterno;
      case 'materno':
        return fields.values.materno;
      case 'curp':
        return fields.values.curp;
      case 'claveElector':
        return fields.values.claveElector;
      case 'calle':
        return fields.values.calle;
      case 'numeroDomicilio':
        return fields.values.numeroDomicilio;
      case 'colonia':
        return fields.values.colonia;
      case 'cp':
        return fields.values.cp;
      case 'seccion':
        return fields.values.seccion;
      case 'municipio':
        return fields.values.municipio;
      case 'telefono':
        return fields.values.telefono;
    }
    return null;
  }

  ParsedCaptureFields _mergeFieldRescue(
    ParsedCaptureFields digitalized,
    ParsedCaptureFields original,
    Set<String> weakKeys,
  ) {
    final replaced = <String, String?>{};
    final confidence = Map<String, double>.of(digitalized.confidenceByField);
    final assignment =
        Map<String, FieldAssignment>.of(digitalized.assignmentByField);

    for (final key in weakKeys) {
      final originalValue = _valueOf(original, key);
      final originalUsable =
          original.assignmentByField[key] == FieldAssignment.asignado &&
              originalValue != null &&
              originalValue.trim().isNotEmpty;
      if (!originalUsable) continue; // sin respaldo: el campo queda dudoso
      final digitalValue = _valueOf(digitalized, key);
      final digitalConfidence = digitalized.confidenceByField[key];
      final originalConfidence = original.confidenceByField[key];
      final digitalBetter = digitalValue != null &&
          digitalValue.trim().isNotEmpty &&
          digitalConfidence != null &&
          (originalConfidence == null ||
              digitalConfidence >= originalConfidence);
      if (digitalBetter) continue;
      replaced[key] = originalValue;
      if (originalConfidence != null) confidence[key] = originalConfidence;
      assignment[key] = FieldAssignment.asignado;
    }

    String? pick(String key, String? digitalValue) =>
        replaced.containsKey(key) ? replaced[key] : digitalValue;

    final curp = pick('curp', digitalized.values.curp);
    final derived = <String>{};
    DateTime? birthDate = digitalized.values.birthDate;
    if (birthDate == null && curp != null) {
      birthDate = OcrFieldParser.birthDateFromCurp(curp);
      if (birthDate != null) derived.add('fechaNacimiento');
    }
    final estadoNacimiento = curp == null
        ? null
        : OcrFieldParser.estadoNacimientoDesdeCurp(curp);
    if (estadoNacimiento != null) derived.add('estadoNacimiento');

    final values = OcrFieldParserResult(
      nombre: pick('nombre', digitalized.values.nombre),
      paterno: pick('paterno', digitalized.values.paterno),
      materno: pick('materno', digitalized.values.materno),
      curp: curp,
      claveElector: pick('claveElector', digitalized.values.claveElector),
      birthDate: birthDate,
      calle: pick('calle', digitalized.values.calle),
      numeroDomicilio:
          pick('numeroDomicilio', digitalized.values.numeroDomicilio),
      colonia: pick('colonia', digitalized.values.colonia),
      cp: pick('cp', digitalized.values.cp),
      seccion: pick('seccion', digitalized.values.seccion),
      municipio: pick('municipio', digitalized.values.municipio),
      telefono: pick('telefono', digitalized.values.telefono),
      estadoNacimiento: estadoNacimiento,
      derivedFields: derived,
    );

    return ParsedCaptureFields(
      values: values,
      confidenceByField: confidence,
      assignmentByField: assignment,
      derivedFields: derived,
    );
  }
}
