import '../pipeline/capture_pipeline.dart';
import 'ocr_field_parser.dart';

/// Anclas negativas del contrato: textos fijos del documento que jamás se
/// guardan como valor de un campo.
const List<String> negativeAnchors = <String>[
  'INSTITUTO NACIONAL ELECTORAL',
  'CREDENCIAL PARA VOTAR',
];

/// Etiquetas de campo: jamás se guardan como valor de un campo.
final RegExp _fieldLabelRegExp = RegExp(
  r'^(NOMBRE(?:S)?|APELLIDO(?:\s+(?:PATERNO|MATERNO))?|DOMICILIO|CLAVE\s+DE\s+ELECTOR|CURP|FECHA(?:\s+DE)?\s+NACIMIENTO|SECCION|CODIGO\s+POSTAL|C\.?\s*P\.?|COL(?:ONIA)?\.?|MUNICIPIO|ESTADO|TELEFONO|CALLE|NUMERO(?:\s+EXTERIOR)?|COLONIA)$',
);

String _normalizeAnchorText(String value) => value
    .toUpperCase()
    .replaceAll('Á', 'A')
    .replaceAll('É', 'E')
    .replaceAll('Í', 'I')
    .replaceAll('Ó', 'O')
    .replaceAll('Ú', 'U')
    .replaceAll('Ü', 'U')
    .replaceAll(RegExp(r'[^A-Z\s]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Zonas relativas de la credencial digitalizada (fracciones 0-1 del lienzo
/// 85.6 x 53.98 mm). El encabezado (y < 0.18) nunca aporta valores.
class _ZoneField {
  const _ZoneField(
    this.key,
    this.zone, {
    this.label,
    this.valuePattern,
  });

  final String key;
  final OcrBlockRect zone;
  final RegExp? label;
  final RegExp? valuePattern;
}

class ZoneOcrFieldParser implements IParserCampos {
  const ZoneOcrFieldParser();

  static final RegExp _namesZoneLabelNombre = RegExp(r'\bNOMBRE(?:S)?\b');
  static final RegExp _labelPaterno = RegExp(r'\bAPELLIDO\s+PATERNO\b');
  static final RegExp _labelMaterno = RegExp(r'\bAPELLIDO\s+MATERNO\b');
  static final RegExp _labelCurp = RegExp(r'\bCURP\b');
  static final RegExp _labelElector = RegExp(r'\bCLAVE\s+DE\s+ELECTOR\b');
  static final RegExp _labelFecha =
      RegExp(r'\bFECHA(?:\s+DE)?\s+NACIMIENTO\b');
  static final RegExp _labelSeccion = RegExp(r'\bSECCION\b');
  static final RegExp _labelCp =
      RegExp(r'\b(?:CODIGO\s+POSTAL|C\.?\s*P\.?)\b');
  static final RegExp _labelTelefono = RegExp(r'\bTELEFONO\b');

  static final RegExp _curpValuePattern =
      RegExp(r'[A-Z]{4}[0-9]{6}[A-Z]{6}[A-Z0-9][0-9]');
  static final RegExp _electorValuePattern =
      RegExp(r'[A-Z]{6}[0-9]{8}[A-Z][0-9]{3}');
  static final RegExp _dateValuePattern = RegExp(
    r'(?<![0-9])([0-3]?[0-9])[/-]([0-1]?[0-9])[/-]((?:19|20)[0-9]{2})(?![0-9])',
  );

  static const OcrBlockRect _namesZone = OcrBlockRect(
    left: 0.0,
    top: 0.18,
    width: 0.58,
    height: 0.42,
  );
  static const OcrBlockRect _idZone = OcrBlockRect(
    left: 0.58,
    top: 0.18,
    width: 0.42,
    height: 0.77,
  );
  static const OcrBlockRect _addressZone = OcrBlockRect(
    left: 0.0,
    top: 0.52,
    width: 0.60,
    height: 0.48,
  );
  static const OcrBlockRect _fullZone = OcrBlockRect(
    left: 0.0,
    top: 0.0,
    width: 1.0,
    height: 1.0,
  );

  static final List<_ZoneField> _fields = <_ZoneField>[
    _ZoneField('nombre', _namesZone, label: _namesZoneLabelNombre),
    _ZoneField('paterno', _namesZone, label: _labelPaterno),
    _ZoneField('materno', _namesZone, label: _labelMaterno),
    _ZoneField(
      'curp',
      _idZone,
      label: _labelCurp,
      valuePattern: _curpValuePattern,
    ),
    _ZoneField(
      'claveElector',
      _idZone,
      label: _labelElector,
      valuePattern: _electorValuePattern,
    ),
    _ZoneField('fechaNacimiento', _idZone, label: _labelFecha),
    _ZoneField(
      'seccion',
      _idZone,
      label: _labelSeccion,
    ),
    _ZoneField(
      'cp',
      _addressZone,
      label: _labelCp,
    ),
    // Telefono: solo por etiqueta; un respaldo por patron de digitos
    // inventaria telefonos desde fechas o CURP.
    _ZoneField('telefono', _fullZone, label: _labelTelefono),
  ];

  @override
  ParsedCaptureFields parse(OcrRecognition recognition) {
    final blocks = recognition.blocks
        .where((block) => block.text.trim().isNotEmpty)
        .toList();
    final hasGeometry = blocks.any((block) => block.rect != null);
    if (!hasGeometry) {
      return _parseWithoutGeometry(recognition, blocks);
    }

    final ordered = blocks.toList()
      ..sort((a, b) {
        final topDelta = a.rect!.top - b.rect!.top;
        if (topDelta.abs() > 0.02) return topDelta.compareTo(0);
        return a.rect!.left.compareTo(b.rect!.left);
      });

    String? nombre;
    String? paterno;
    String? materno;
    String? curp;
    String? claveElector;
    DateTime? birthDate;
    String? cp;
    String? seccion;
    String? telefono;
    final confidenceByField = <String, double>{};
    final assignmentByField = <String, FieldAssignment>{};
    final derived = <String>{};

    for (final field in _fields) {
      final readout = _readZoneField(field, ordered);
      assignmentByField[field.key] =
          readout == null ? FieldAssignment.sinValor : readout.status;
      if (readout == null) continue;
      if (readout.status == FieldAssignment.anclaNegativa) continue;

      switch (field.key) {
        case 'nombre':
          nombre = readout.value;
        case 'paterno':
          paterno = readout.value;
        case 'materno':
          materno = readout.value;
        case 'curp':
          curp = readout.value;
        case 'claveElector':
          claveElector = readout.value;
        case 'fechaNacimiento':
          birthDate = _parseDate(readout.value!);
        case 'seccion':
          seccion = readout.value;
        case 'cp':
          cp = readout.value;
        case 'telefono':
          telefono = readout.value;
      }
      if (readout.confidence != null) {
        confidenceByField[field.key] = readout.confidence!;
      }
    }

    // Dirección por bloque de zona (no por orden suelto de lectura):
    // todos los bloques de la zona de domicilio se leen como un conjunto.
    final addressBlocks = ordered
        .where((block) =>
            _addressZone.containsPoint(
                block.rect!.centerX, block.rect!.centerY) &&
            block.rect!.centerY > 0.52 &&
            // Un bloque de teléfono nunca es domicilio: sus dígitos no se
            // guardan como calle o número exterior.
            !_labelTelefono.hasMatch(block.text.toUpperCase()))
        .map((block) => block.text)
        .join(' ');
    final address = OcrFieldParser.addressFields(addressBlocks);
    if (cp == null && !_isBlank(address.cp)) {
      cp = address.cp;
      final confidence = _confidenceForText(ordered, address.cp);
      if (confidence != null) confidenceByField['cp'] = confidence;
      assignmentByField['cp'] = FieldAssignment.asignado;
    }

    /// Última barrera: ningún valor guardado puede ser una ancla negativa
    /// (encabezado del documento) o una etiqueta de campo.
    String? guard(String key, String? value) {
      if (_isBlank(value)) {
        assignmentByField[key] ??= FieldAssignment.sinValor;
        return null;
      }
      if (_isAnchorText(value) || _isLabelOnlyText(value)) {
        assignmentByField[key] = FieldAssignment.anclaNegativa;
        confidenceByField.remove(key);
        return null;
      }
      assignmentByField[key] = FieldAssignment.asignado;
      return value;
    }

    final calle = guard('calle', address.calle);
    final numeroDomicilio = guard('numeroDomicilio', address.numeroDomicilio);
    final colonia = guard('colonia', address.colonia);
    final municipio = guard('municipio', address.municipio);

    // Respaldo de fecha por CURP (derivado, atenuado): nunca se inventa.
    if (birthDate == null && curp != null) {
      birthDate = OcrFieldParser.birthDateFromCurp(curp);
      if (birthDate != null) {
        derived.add('fechaNacimiento');
        assignmentByField['fechaNacimiento'] ??= FieldAssignment.sinValor;
      }
    }
    String? estadoNacimiento;
    if (curp != null) {
      estadoNacimiento = OcrFieldParser.estadoNacimientoDesdeCurp(curp);
      if (estadoNacimiento != null) derived.add('estadoNacimiento');
    }

    final result = OcrFieldParserResult(
      nombre: nombre,
      paterno: paterno,
      materno: materno,
      curp: curp,
      claveElector: claveElector,
      birthDate: birthDate,
      calle: calle,
      numeroDomicilio: numeroDomicilio,
      colonia: colonia,
      cp: cp,
      seccion: seccion,
      municipio: municipio,
      telefono: telefono,
      estadoNacimiento: estadoNacimiento,
      derivedFields: derived,
    );

    return ParsedCaptureFields(
      values: result,
      confidenceByField: confidenceByField,
      assignmentByField: assignmentByField,
      derivedFields: derived,
    );
  }

  /// Fallback sin geometría (motores que no exponen posición): se respeta
  /// el parser por líneas pero las anclas negativas siguen protegiendo.
  ParsedCaptureFields _parseWithoutGeometry(
    OcrRecognition recognition,
    List<OcrTextBlock> blocks,
  ) {
    // Pre-lavado: una línea cuyo valor sea una ancla negativa o una
    // etiqueta de campo se descarta ANTES del parser por líneas; si no,
    // el reparto por palabras podría guardar fragmentos de la ancla
    // (p. ej. 'VOTAR') como nombre.
    final anchorRejectedKeys = <String>{};
    final sanitizedText = recognition.text
        .split('\n')
        .map((line) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) return line;
          final upper = trimmed.toUpperCase();
          final separator = upper.indexOf(':');
          if (separator < 0) return line;
          final value = trimmed.substring(separator + 1);
          if (_isAnchorText(value) || _isLabelOnlyText(value)) {
            final key = _labelToKey(upper.substring(0, separator));
            if (key != null) anchorRejectedKeys.add(key);
            return '';
          }
          return line;
        })
        .join('\n');
    final values = OcrFieldParser.parse(sanitizedText);
    final confidenceByField = <String, double>{};
    final assignmentByField = <String, FieldAssignment>{};
    void addConfidence(String key, String? value) {
      final confidence = _confidenceForText(blocks, value);
      if (confidence != null) confidenceByField[key] = confidence;
    }

    addConfidence('nombre', values.nombre);
    addConfidence('paterno', values.paterno);
    addConfidence('materno', values.materno);
    addConfidence('curp', values.curp);
    addConfidence('claveElector', values.claveElector);
    addConfidence('fechaNacimiento', _formatBirthDate(values.birthDate));
    addConfidence('calle', values.calle);
    addConfidence('numeroDomicilio', values.numeroDomicilio);
    addConfidence('colonia', values.colonia);
    addConfidence('cp', values.cp);
    addConfidence('seccion', values.seccion);
    addConfidence('municipio', values.municipio);
    addConfidence('telefono', values.telefono);

    void noteAssignment(String key, String? value) {
      if (_isAnchorText(value) || _isLabelOnlyText(value)) {
        assignmentByField[key] = FieldAssignment.anclaNegativa;
      } else if (value == null || value.trim().isEmpty) {
        assignmentByField[key] = FieldAssignment.sinValor;
      } else if (confidenceByField.containsKey(key)) {
        assignmentByField[key] = FieldAssignment.asignado;
      }
    }

    String? stripAnchor(String key, String? value) {
      if (value != null &&
          value.trim().isNotEmpty &&
          (_isAnchorText(value) || _isLabelOnlyText(value))) {
        confidenceByField.remove(key);
        return null;
      }
      return value;
    }

    noteAssignment('nombre', values.nombre);
    noteAssignment('paterno', values.paterno);
    noteAssignment('materno', values.materno);
    noteAssignment('calle', values.calle);
    noteAssignment('numeroDomicilio', values.numeroDomicilio);
    noteAssignment('colonia', values.colonia);
    noteAssignment('cp', values.cp);
    noteAssignment('seccion', values.seccion);
    noteAssignment('municipio', values.municipio);
    noteAssignment('curp', values.curp);
    noteAssignment('claveElector', values.claveElector);
    noteAssignment('telefono', values.telefono);

    // Las líneas descartadas por ancla/etiqueta marcan su campo como
    // anclaNegativa (jamás un valor inventado por el reparto de palabras).
    for (final key in anchorRejectedKeys) {
      assignmentByField[key] = FieldAssignment.anclaNegativa;
      confidenceByField.remove(key);
    }

    final result = OcrFieldParserResult(
      nombre: stripAnchor('nombre', values.nombre),
      paterno: stripAnchor('paterno', values.paterno),
      materno: stripAnchor('materno', values.materno),
      curp: values.curp,
      claveElector: values.claveElector,
      birthDate: values.birthDate,
      calle: stripAnchor('calle', values.calle),
      numeroDomicilio:
          stripAnchor('numeroDomicilio', values.numeroDomicilio),
      colonia: stripAnchor('colonia', values.colonia),
      cp: values.cp,
      seccion: values.seccion,
      municipio: stripAnchor('municipio', values.municipio),
      telefono: values.telefono,
      estadoNacimiento: values.estadoNacimiento,
      derivedFields: values.derivedFields,
    );

    return ParsedCaptureFields(
      values: result,
      confidenceByField: confidenceByField,
      assignmentByField: assignmentByField,
      derivedFields: values.derivedFields,
    );
  }

  _ZoneReadout? _readZoneField(_ZoneField field, List<OcrTextBlock> ordered) {
    final zoneBlocks = ordered
        .where((block) => field.zone
            .containsPoint(block.rect!.centerX, block.rect!.centerY))
        .toList();

    // 1) Lectura por etiqueta dentro de la zona.
    for (var i = 0; i < zoneBlocks.length; i++) {
      final block = zoneBlocks[i];
      final match = field.label!.firstMatch(block.text.toUpperCase());
      if (match == null) continue;
      final sameLine = _trimLabelPunctuation(block.text.substring(match.end));
      if (sameLine.isNotEmpty) {
        return _classify(field, sameLine, block.confidence);
      }
      final nextIndex = i + 1;
      if (nextIndex < zoneBlocks.length) {
        final next = zoneBlocks[nextIndex];
        if (!field.label!.hasMatch(next.text.toUpperCase())) {
          return _classify(field, next.text, next.confidence);
        }
      }
    }

    // 2) Respaldo por patrón dentro de la zona (nunca por orden suelto).
    if (field.valuePattern != null) {
      for (final block in zoneBlocks) {
        final compact =
            block.text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
        final match = field.valuePattern!.firstMatch(compact);
        if (match != null) {
          return _ZoneReadout(
            match.group(0),
            block.confidence,
            FieldAssignment.asignado,
          );
        }
      }
    }

    return null;
  }

  _ZoneReadout _classify(_ZoneField field, String rawText, double confidence) {
    final value = _cleanValue(field.key, rawText);
    if (value == null || value.isEmpty) {
      return _ZoneReadout(null, confidence, FieldAssignment.sinValor);
    }
    if (_isAnchorText(value) || _isLabelOnlyText(value)) {
      return _ZoneReadout(null, confidence, FieldAssignment.anclaNegativa);
    }
    if (field.valuePattern != null) {
      final match = field.valuePattern!.firstMatch(
        field.key == 'telefono'
            ? value
            : value.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), ''),
      );
      if (match == null) {
        return _ZoneReadout(value, confidence, FieldAssignment.sinValor);
      }
      return _ZoneReadout(match.group(0), confidence, FieldAssignment.asignado);
    }
    return _ZoneReadout(value, confidence, FieldAssignment.asignado);
  }

  String? _cleanValue(String key, String raw) {
    if (key == 'nombre' || key == 'paterno' || key == 'materno') {
      return raw
          .replaceAll(RegExp(r"[^A-ZÑa-zñ\s\-']"), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    }
    final compact = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.isEmpty ? null : compact;
  }

  double? _confidenceForText(List<OcrTextBlock> ordered, String? value) {
    if (value == null || value.trim().isEmpty) return null;
    final normalizedValue = value
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (normalizedValue.isEmpty) return null;
    final confidences = ordered
        .where((block) => block.text
            .toUpperCase()
            .replaceAll(RegExp(r'[^A-Z0-9]'), '')
            .contains(normalizedValue))
        .map((block) => block.confidence)
        .toList();
    if (confidences.isEmpty) return null;
    return confidences.reduce((a, b) => a > b ? a : b);
  }

  DateTime? _parseDate(String text) {
    final match = _dateValuePattern.firstMatch(text);
    if (match == null) return null;
    final day = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final year = int.tryParse(match.group(3)!);
    if (day == null || month == null || year == null) return null;
    final candidate = DateTime(year, month, day);
    if (candidate.year != year || candidate.month != month) return null;
    return candidate;
  }

  static String? _formatBirthDate(DateTime? date) {
    if (date == null) return null;
    return '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }
}

class _ZoneReadout {
  const _ZoneReadout(this.value, this.confidence, this.status);

  final String? value;
  final double? confidence;
  final FieldAssignment status;
}

bool _isBlank(String? value) => value == null || value.trim().isEmpty;

bool _isAnchorText(String? value) {
  if (value == null) return false;
  final normalized = _normalizeAnchorText(value);
  return negativeAnchors.any((anchor) => _normalizeAnchorText(anchor) == normalized);
}

bool _isLabelOnlyText(String? value) {
  if (value == null) return false;
  return _fieldLabelRegExp
      .hasMatch(_normalizeAnchorText(value).replaceAll('.', ' '));
}

String _trimLabelPunctuation(String value) =>
    value.replaceFirst(RegExp(r'^[\s:;,.#-]+'), '').trim();

/// Etiqueta de campo -> clave del campo (para marcar anclaNegativa cuando
/// el pre-lavado descarta la línea completa).
String? _labelToKey(String rawLabel) {
  final label = rawLabel
      .replaceAll(RegExp(r'[^A-Z\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (RegExp(r'^NOMBRE(?:S)?$').hasMatch(label)) return 'nombre';
  if (label == 'APELLIDO PATERNO' || label == 'PATERNO') return 'paterno';
  if (label == 'APELLIDO MATERNO' || label == 'MATERNO') return 'materno';
  if (label == 'CURP') return 'curp';
  if (label == 'CLAVE DE ELECTOR') return 'claveElector';
  if (RegExp(r'^FECHA(?: DE)? NACIMIENTO$').hasMatch(label)) {
    return 'fechaNacimiento';
  }
  if (label == 'SECCION') return 'seccion';
  if (label == 'CODIGO POSTAL' || label == 'C P' || label == 'CP') {
    return 'cp';
  }
  if (label == 'TELEFONO') return 'telefono';
  if (label == 'CALLE') return 'calle';
  if (label == 'COLONIA' || label == 'COL') return 'colonia';
  if (label == 'NUMERO' || label == 'NUMERO EXTERIOR') {
    return 'numeroDomicilio';
  }
  if (label == 'MUNICIPIO') return 'municipio';
  if (label == 'DOMICILIO') return 'calle';
  return null;
}
