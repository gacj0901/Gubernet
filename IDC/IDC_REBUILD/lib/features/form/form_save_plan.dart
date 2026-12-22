import '../../core/models/idc_record.dart';
import '../../core/ocr/ocr_field_parser.dart';

/// T09a — Plan puro de guardado del formulario de credencial.
///
/// Este archivo es PURO: sin Flutter, sin widgets, sin I/O. Decide, a partir
/// de los campos tal como llegan del OCR (o de un registro existente),
/// exactamente qué texto se prellena y con qué señal visual se marca cada
/// campo al abrir el formulario:
///
/// - [FormFieldSignal.neutral] → sin marca; el valor es confiable o editable
///   sin revisión especial.
/// - [FormFieldSignal.amber] → dudoso: confianza OCR por debajo del umbral.
/// - [FormFieldSignal.orange] → punto de atención: teléfono/referente
///   manuscritos (nunca se tratan como texto impreso confiable).
/// - [FormFieldSignal.derived] → derivado de la CURP (fecha/estado de
///   nacimiento); se muestra atenuado y NO editable.
///
/// Reglas de estado/motivos (sin inventar códigos):
/// - LISTO conserva LISTO: un borrador ya válido, sin motivos, se guarda
///   tal cual; las señales visuales no alteran el estado.
/// - REVISAR conserva los motivos de captura que siguen aplicando, salvo
///   CURP_INVALIDA / TELEFONO_INVALIDO, que se recalculan al guardar con
///   la MISMA regla del pipeline (dígito verificador; 10 dígitos): una
///   corrección manual puede retirarlos y un valor inválido pegado los
///   agrega. La revalidación nunca bloquea ni inventa otros códigos.
///   Especificación del expediente §4: validación en origen — CURP con
///   dígito verificador y teléfono a 10 dígitos se detectan al capturar
///   y guardan REVISAR con motivo, sin bloquear.
///
/// Un campo «presente» significa texto no vacío tras recortar espacios.
/// Los valores se conservan tal cual llegan (sin normalizar/transformar),
/// salvo `trim()` de bordes, para no inventar datos.
///
/// Campos conocidos del draft (claves de `ParsedCaptureFields.values`):
/// nombre, paterno, materno, fechaNacimiento, estadoNacimiento, curp,
/// claveElector, calle, numeroDomicilio, colonia, cp, municipio, seccion,
/// telefono, referente. Cualquier otra clave presente también produce una
/// decisión (neutral por defecto), sin descartarla en silencio.
abstract final class FormSavePlan {
  /// Claves derivadas de la CURP: atenuadas y no editables.
  static const Set<String> derivedFieldKeys = <String>{
    'fechaNacimiento',
    'estadoNacimiento',
  };

  /// Campos con punto naranja de atención (manuscritos).
  static const Set<String> attentionFieldKeys = <String>{
    'telefono',
    'referente',
  };

  /// Umbral de duda por defecto; debe coincidir con el del pipeline OCR
  /// (`defaultOcrConfidenceThreshold` en capture_pipeline.dart).
  static const double defaultUncertainBelow = 0.70;

  /// Construye el plan desde un borrador de captura.
  ///
  /// [values] y [confidenceByField] son los mapas del draft; [derivedFields]
  /// marca los campos derivados (si viene vacío, se usa [derivedFieldKeys]).
  /// [validationEstado] y [validationMotivos] son la validación del draft:
  /// se conservan sin modificar.
  static FormSaveDecision fromDraft({
    required Map<String, String> values,
    required Map<String, double> confidenceByField,
    Set<String> derivedFields = const <String>{},
    required EstadoRegistro validationEstado,
    required List<MotivoRevision> validationMotivos,
    double uncertainBelow = defaultUncertainBelow,
  }) {
    final derived = derivedFields.isEmpty ? derivedFieldKeys : derivedFields;
    final decisions = <String, FormFieldDecision>{};
    for (final entry in values.entries) {
      decisions[entry.key] = _decide(
        key: entry.key,
        value: entry.value,
        confidence: confidenceByField[entry.key],
        derivedKeys: derived,
        uncertainBelow: uncertainBelow,
      );
    }
    return FormSaveDecision(
      fields: decisions,
      estado: validationEstado,
      motivosRevision: List<MotivoRevision>.unmodifiable(validationMotivos),
    );
  }

  /// Construye el plan desde un registro existente (edición).
  ///
  /// No hay confianza OCR en un registro ya guardado: todo campo presente es
  /// neutral, salvo teléfono/referente (punto naranja, por ser manuscritos)
  /// y los derivados de nacimiento (atenuados, no editables). Estado y
  /// motivos se conservan tal cual vienen del registro (salvo la
  /// revalidación de CURP/teléfono al guardar, ver [applyToRecord]).
  static FormSaveDecision fromRecord(IdcRecord record) {
    final values = <String, String>{
      'nombre': record.nombre,
      'paterno': record.paterno,
      'materno': record.materno,
      'fechaNacimiento': _formatDate(record.fechaNacimiento),
      'curp': record.curp ?? '',
      'claveElector': record.claveElector ?? '',
      'calle': record.calle ?? '',
      'numeroDomicilio': record.numeroDomicilio ?? '',
      'colonia': record.colonia ?? '',
      'cp': record.cp ?? '',
      'municipio': record.municipio ?? '',
      'seccion': record.seccion ?? '',
      'telefono': record.numeroTelefonico ?? '',
      'referente': record.referente ?? '',
      'estadoNacimiento': record.estadoNacimiento ?? '',
    };
    final decisions = <String, FormFieldDecision>{};
    for (final entry in values.entries) {
      decisions[entry.key] = _decide(
        key: entry.key,
        value: entry.value,
        confidence: null,
        derivedKeys: derivedFieldKeys,
        uncertainBelow: defaultUncertainBelow,
      );
    }
    return FormSaveDecision(
      fields: decisions,
      estado: record.estado,
      motivosRevision:
          List<MotivoRevision>.unmodifiable(record.motivosRevision),
    );
  }

  /// Aplica [decisions] sobre el texto actual de un registro, produciendo
  /// el registro editado a persistir.
  ///
  /// Conserva id, jornada, stem, filename, dedupeKey, createdAt, status,
  /// origenCaptura e imagenReverso: la edición de texto no reescribe la
  /// identidad física del registro. `fechaNacimiento` y `estadoNacimiento`
  /// son derivados y no editables: se toman del registro base, nunca del
  /// texto del formulario. Estado y motivos vienen del plan, con la
  /// revalidación cerrada de CURP/teléfono al guardar ([_revalidateOnSave]):
  /// una corrección retira el motivo y un valor inválido lo agrega
  /// (LISTO→REVISAR), sin bloquear nunca el guardado.
  static IdcRecord applyToRecord(
    IdcRecord base,
    Map<String, String> editedValues,
    FormSaveDecision plan,
  ) {
    String text(String key, String? fallback) =>
        (editedValues[key] ?? fallback ?? '').trim();
    String? nullableText(String key, String? fallback) {
      final value = (editedValues[key] ?? fallback ?? '').trim();
      return value.isEmpty ? null : value;
    }

    final fecha = plan.fields['fechaNacimiento'];
    final derivedFecha = fecha != null && fecha.isDerived
        ? base.fechaNacimiento
        : _parseDateOr(text('fechaNacimiento', null), base.fechaNacimiento);

    final editedCurp = nullableText('curp', base.curp);
    final editedTelefono = nullableText('telefono', base.numeroTelefonico) ??
        nullableText('numeroTelefonico', base.numeroTelefonico);
    final (estado, motivos) = _revalidateOnSave(
      plan.estado,
      plan.motivosRevision,
      editedCurp,
      editedTelefono,
    );

    return IdcRecord(
      id: base.id,
      jornadaId: base.jornadaId,
      nombre: text('nombre', base.nombre),
      paterno: text('paterno', base.paterno),
      materno: text('materno', base.materno),
      fechaNacimiento: derivedFecha,
      municipioInegi: base.municipioInegi,
      filenameStem: base.filenameStem,
      filename: base.filename,
      dedupeKey: base.dedupeKey,
      createdAt: base.createdAt,
      status: base.status,
      vinculo: _vinculoFrom(plan, editedValues, base),
      origenCaptura: base.origenCaptura,
      estado: estado,
      motivosRevision: motivos,
      curp: editedCurp,
      claveElector: nullableText('claveElector', base.claveElector),
      sourceImageFilename: base.sourceImageFilename,
      numeroTelefonico: editedTelefono,
      calle: nullableText('calle', base.calle),
      numeroDomicilio: nullableText('numeroDomicilio', base.numeroDomicilio),
      colonia: nullableText('colonia', base.colonia),
      cp: nullableText('cp', base.cp),
      seccion: nullableText('seccion', base.seccion),
      municipio: nullableText('municipio', base.municipio),
      referente: nullableText('referente', base.referente),
      estadoNacimiento: base.estadoNacimiento,
      imagenReverso: base.imagenReverso,
      zonaTelefono: base.zonaTelefono,
    );
  }

  static final RegExp _curpStructure =
      RegExp(r'^[A-Z]{4}[0-9]{6}[A-Z]{6}[A-Z0-9][0-9]$');
  static final RegExp _telefonoStructure = RegExp(r'^[0-9]{10}$');

  /// Revalidación cerrada al guardar (spec del expediente §4): recalcula
  /// solo CURP_INVALIDA y TELEFONO_INVALIDO sobre los valores ya editados,
  /// con la misma regla del pipeline — estructura + dígito verificador
  /// ([curpCheckDigitValid]) para la CURP y 10 dígitos para el teléfono.
  /// Un campo vacío o ausente no invalida (no se inventan datos); los
  /// demás motivos de captura se conservan intactos. Si el recálculo deja
  /// la lista vacía, el registro pasa a LISTO; si agrega un motivo a un
  /// LISTO, pasa a REVISAR. Nunca bloquea el guardado.
  static (EstadoRegistro, List<MotivoRevision>) _revalidateOnSave(
    EstadoRegistro estadoOriginal,
    List<MotivoRevision> motivosOriginales,
    String? curp,
    String? telefono,
  ) {
    final motivos = motivosOriginales
        .where((motivo) =>
            motivo != MotivoRevision.curpInvalida &&
            motivo != MotivoRevision.telefonoInvalido)
        .toList();

    final normalizedCurp = curp?.trim().toUpperCase();
    if (normalizedCurp != null &&
        normalizedCurp.isNotEmpty &&
        (normalizedCurp.length != 18 ||
            !_curpStructure.hasMatch(normalizedCurp) ||
            !curpCheckDigitValid(normalizedCurp))) {
      motivos.add(MotivoRevision.curpInvalida);
    }

    final normalizedTelefono = telefono?.trim();
    if (normalizedTelefono != null &&
        normalizedTelefono.isNotEmpty &&
        !_telefonoStructure.hasMatch(normalizedTelefono)) {
      motivos.add(MotivoRevision.telefonoInvalido);
    }

    if (motivos.isEmpty) {
      return (EstadoRegistro.listo, const <MotivoRevision>[]);
    }
    return (EstadoRegistro.revisar, motivos);
  }

  static FormFieldDecision _decide({
    required String key,
    required String value,
    required double? confidence,
    required Set<String> derivedKeys,
    required double uncertainBelow,
  }) {
    final trimmed = value.trim();
    // Derivado: atenuado y no editable, presente o no.
    if (derivedKeys.contains(key)) {
      return FormFieldDecision(
        key: key,
        value: trimmed,
        signal: FormFieldSignal.derived,
        editable: false,
        present: trimmed.isNotEmpty,
      );
    }
    // Manuscrito: punto naranja de atención.
    if (attentionFieldKeys.contains(key)) {
      return FormFieldDecision(
        key: key,
        value: trimmed,
        signal: FormFieldSignal.orange,
        editable: true,
        present: trimmed.isNotEmpty,
      );
    }
    // Dudoso: confianza OCR por debajo del umbral.
    if (confidence != null && confidence < uncertainBelow) {
      return FormFieldDecision(
        key: key,
        value: trimmed,
        signal: FormFieldSignal.amber,
        editable: true,
        present: trimmed.isNotEmpty,
      );
    }
    return FormFieldDecision(
      key: key,
      value: trimmed,
      signal: FormFieldSignal.neutral,
      editable: true,
      present: trimmed.isNotEmpty,
    );
  }

  static Vinculo _vinculoFrom(
    FormSaveDecision plan,
    Map<String, String> editedValues,
    IdcRecord base,
  ) {
    final raw = editedValues['vinculo']?.trim().toLowerCase();
    if (raw == null || raw.isEmpty) return base.vinculo;
    for (final vinculo in Vinculo.values) {
      if (vinculo.name == raw) return vinculo;
    }
    return base.vinculo;
  }

  static String _formatDate(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static DateTime _parseDateOr(String text, DateTime fallback) {
    if (text.isEmpty) return fallback;
    return DateTime.tryParse(text) ?? fallback;
  }
}

/// Señal visual de un campo en el formulario.
enum FormFieldSignal { neutral, amber, orange, derived }

/// Decisión por campo: texto de prellenado, señal y si es editable.
///
/// [value] es el texto tal cual llega (solo `trim()` de bordes), sin
/// normalizar ni transformar.
class FormFieldDecision {
  const FormFieldDecision({
    required this.key,
    required this.value,
    required this.signal,
    required this.editable,
    required this.present,
  });

  final String key;
  final String value;
  final FormFieldSignal signal;
  final bool editable;

  /// Verdadero si hay texto no vacío tras recortar espacios.
  final bool present;

  bool get isDerived => signal == FormFieldSignal.derived;
  bool get isAmber => signal == FormFieldSignal.amber;
  bool get isOrange => signal == FormFieldSignal.orange;
  bool get isNeutral => signal == FormFieldSignal.neutral;
}

/// Resultado del plan: decisiones por campo + estado/motivos conservados.
///
/// LISTO conserva LISTO y REVISAR conserva los motivos originales —salvo
/// CURP_INVALIDA/TELEFONO_INVALIDO al guardar—, sin inventar otros códigos.
class FormSaveDecision {
  FormSaveDecision({
    required Map<String, FormFieldDecision> fields,
    required this.estado,
    required List<MotivoRevision> motivosRevision,
  })  : fields = Map.unmodifiable(fields),
        motivosRevision = List.unmodifiable(motivosRevision) {
    if (estado == EstadoRegistro.listo && this.motivosRevision.isNotEmpty) {
      throw ArgumentError('LISTO no puede incluir motivos de revisión.');
    }
    if (estado == EstadoRegistro.revisar && this.motivosRevision.isEmpty) {
      throw ArgumentError('REVISAR requiere un motivo de revisión.');
    }
  }

  final Map<String, FormFieldDecision> fields;
  final EstadoRegistro estado;
  final List<MotivoRevision> motivosRevision;

  FormFieldDecision? operator [](String key) => fields[key];

  /// Claves con señal ámbar (dudosas).
  Iterable<String> get amberKeys =>
      fields.values.where((d) => d.isAmber).map((d) => d.key);

  /// Claves con punto naranja de atención (teléfono/referente).
  Iterable<String> get orangeKeys =>
      fields.values.where((d) => d.isOrange).map((d) => d.key);

  /// Claves derivadas (atenuadas, no editables).
  Iterable<String> get derivedKeys =>
      fields.values.where((d) => d.isDerived).map((d) => d.key);
}
