import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';

/// Un resultado por imagen para el agregador. No contiene valores de campos
/// ni rutas: solo señales ya calculadas por el pipeline.
class HarnessImageOutcome {
  const HarnessImageOutcome({
    required this.detected,
    required this.rectified,
    required this.estado,
    this.motivosRevision = const [],
    this.failed = false,
  });

  final bool detected;
  final bool rectified;
  final EstadoRegistro estado;
  final List<MotivoRevision> motivosRevision;

  /// La imagen no pudo procesarse (lectura o pipeline); cuenta como error.
  final bool failed;
}

/// Agrega los resultados de una carpeta sin conservar detalle por registro:
/// solo conteos que la consola puede imprimir sin riesgo.
class HarnessAggregate {
  int total = 0;
  int processed = 0;
  int errors = 0;
  int detected = 0;
  int rectified = 0;
  int rectifiedWithDetection = 0;
  int ready = 0;
  int review = 0;
  int pending = 0;
  int redAccepted = 0;
  final Map<MotivoRevision, int> reasonsByCode = {};

  void add(HarnessImageOutcome outcome, {bool lowConfidenceAccepted = false}) {
    total++;
    if (outcome.failed) {
      errors++;
      return;
    }
    processed++;
    if (outcome.detected) detected++;
    if (outcome.rectified) rectified++;
    if (outcome.detected && outcome.rectified) rectifiedWithDetection++;
    switch (outcome.estado) {
      case EstadoRegistro.listo:
        ready++;
        if (lowConfidenceAccepted) redAccepted++;
      case EstadoRegistro.revisar:
        review++;
      case EstadoRegistro.pendiente:
        pending++;
    }
    for (final reason in outcome.motivosRevision) {
      reasonsByCode.update(reason, (count) => count + 1, ifAbsent: () => 1);
    }
  }

  /// Reporte fijo para consola: solo agregados (conteo, detección %,
  /// rectificación %, LISTO/REVISAR y conteo por motivo). Sin rutas,
  /// sin nombres de archivo y sin valores de campos.
  Map<String, Object?> toReport() {
    final reasons = reasonsByCode.entries.toList()
      ..sort((a, b) => a.key.code.compareTo(b.key.code));
    return <String, Object?>{
      'imagenes': {
        'total': total,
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
        // Solo rectificadas con detección cuentan aquí: el respaldo sin
        // detección va en rectificadas y porcentajeDelTotalProcesado.
        'porcentajeDeDetectadas':
            _percentClamped(rectifiedWithDetection, detected),
      },
      'estados': {
        EstadoRegistro.listo.code: ready,
        EstadoRegistro.revisar.code: review,
        EstadoRegistro.pendiente.code: pending,
      },
      'motivosRevision': {
        for (final entry in reasons) entry.key.code: entry.value,
      },
      'compuertas': {
        'porcentajeListo': _percent(ready, processed),
        'minimoListoPorcentaje': 90.0,
        'rojosAceptadosComoValidos': redAccepted,
        'verde': _percent(ready, processed) >= 90.0 && redAccepted == 0,
      },
    };
  }

  static double _percent(int numerator, int denominator) => denominator == 0
      ? 0.0
      : (numerator * 100 / denominator * 100).round() / 100;

  /// Porcentaje de un subconjunto (rectificadas con detección entre las
  /// detectadas), acotado a [0, 100]: jamás más de 100 por construcción.
  static double _percentClamped(int numerator, int denominator) {
    if (denominator == 0) return 0.0;
    final value = _percent(numerator, denominator);
    if (value < 0) return 0.0;
    if (value > 100) return 100.0;
    return value;
  }
}

/// Devuelve si el borrador quedó LISTO pese a confianza baja, reutilizando
/// el criterio del harness sintético (confianza global o por campo < 0.70).
bool harnessLowConfidenceAccepted(CaptureRecordDraft draft) {
  if (draft.validation.estado != EstadoRegistro.listo) return false;
  final minimum = defaultOcrConfidenceThreshold;
  if (draft.recognition.confidence < minimum) return true;
  return draft.fields.confidenceByField.values.any((value) => value < minimum);
}
