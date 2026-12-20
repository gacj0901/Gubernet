import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../models/idc_record.dart';

/// T09b1 — Mapper puro del lote (sin Flutter, sin I/O, sin UI).
///
/// Cada registro del lote se describe con dos señales independientes:
///
/// - [BatchDot]: el punto según `EstadoRegistro` de validación/captura.
///   Verde LISTO, ámbar REVISAR, círculo hueco pendiente.
/// - [BatchSyncCheck]: la palomita discreta de sincronización, solo visible
///   cuando el puerto de envío está configurado (`syncConfigured`). Verde:
///   enviado al día. Amarilla: ya se envió alguna vez (`sent_cut_path`
///   presente) pero la fila volvió a pendiente tras una edición, así que
///   falta la actualización. Ninguna: nunca enviado o puerto no configurado.
///
/// Los filtros del lote operan sobre el `SyncStatus` actual de la fila:
/// Interno = `pending` (incluye la actualización pendiente del amarillo),
/// Enviados = `sent` (solo el verde al día).
enum BatchDot { listo, revisar, pendiente }

enum BatchSyncCheck {
  ninguna,
  enviadoAlDia,
  enviadoEditadoSinActualizacion,
}

enum BatchFilter { interno, enviados }

/// T09b2a3 — Índice puro de acuses por puerto.
///
/// Un índice por puerto guarda, por `recordId`, el hash del contenido al
/// que el puerto acusó recibo. La palomita contra un índice es:
/// sin entrada → ninguna; hash igual al actual → verde; distinto
/// (edición posterior al acuse) → amarilla.
class SentAckIndex {
  SentAckIndex({
    required this.portId,
    this.label,
    Map<String, String> hashesByRecordId = const {},
  }) : _hashesByRecordId = Map.unmodifiable(hashesByRecordId);

  final String portId;

  /// Etiqueta visible del puerto en el selector del lote (T09b2a4).
  /// Si es null o vacía, el selector muestra [portId].
  final String? label;

  /// Texto a mostrar para este puerto en el selector.
  String get displayLabel =>
      (label == null || label!.trim().isEmpty) ? portId : label!;
  final Map<String, String> _hashesByRecordId;

  /// Hash acusado para [recordId] en este puerto, o null si no hay acuse.
  String? hashFor(String recordId) => _hashesByRecordId[recordId];

  bool hasAckFor(String recordId) => _hashesByRecordId.containsKey(recordId);

  /// Vista inmutable de todos los acuses del índice.
  Map<String, String> get hashesByRecordId => _hashesByRecordId;
}

/// Entrada del lote ya leída: el registro parseado más el estado TAL COMO
/// está en la BD (la fila manda sobre el JSON: tras la transición
/// enviado→editado la fila es `pending` aunque el corte enviado siga
/// diciendo `sent`).
class BatchEntry {
  const BatchEntry({
    required this.record,
    required this.status,
    this.pendingPath,
    this.sentCutPath,
  });

  factory BatchEntry.fromRecord(
    IdcRecord record, {
    String? pendingPath,
    String? sentCutPath,
  }) =>
      BatchEntry(
        record: record,
        status: record.status,
        pendingPath: pendingPath,
        sentCutPath: sentCutPath,
      );

  final IdcRecord record;

  /// Status de la fila en la BD, no necesariamente el del JSON del registro.
  final SyncStatus status;

  final String? pendingPath;
  final String? sentCutPath;

  /// Hash actual del registro (sha256 del JSON canónico sin `status`).
  /// Si el contenido cambia tras el acuse, este hash deja de coincidir
  /// con el guardado en el índice del puerto.
  String get currentHash => BatchMapper.recordHash(record);

  BatchDot get dot => BatchMapper.dotFor(record.estado);

  BatchSyncCheck syncCheck({required bool syncConfigured}) =>
      BatchMapper.syncCheckFor(
        status: status,
        sentCutPath: sentCutPath,
        syncConfigured: syncConfigured,
      );

  /// Palomita por puerto contra [index] (T09b2a3): sin entrada en el
  /// índice → ninguna; hash acusado igual al actual → verde; distinto
  /// (edición posterior al acuse) → amarilla.
  BatchSyncCheck syncCheckForPort(SentAckIndex index) =>
      BatchMapper.syncCheckForPort(entry: this, index: index);

  bool matches(BatchFilter filter) => BatchMapper.matchesFilter(filter, status);

  /// Filtro contra el índice de un puerto (T09b2a4): Enviados = verde en
  /// ese puerto; Interno = el resto (amarillos y sin acuse).
  bool matchesForPort(BatchFilter filter, SentAckIndex index) =>
      BatchMapper.matchesFilterForPort(filter, this, index);
}

/// Funciones puras del lote: sin estado, testeables sin BD ni archivos.
abstract final class BatchMapper {
  /// Punto por estado de validación del registro.
  static BatchDot dotFor(EstadoRegistro estado) => switch (estado) {
        EstadoRegistro.listo => BatchDot.listo,
        EstadoRegistro.revisar => BatchDot.revisar,
        EstadoRegistro.pendiente => BatchDot.pendiente,
      };

  /// Palomita según status + acuse (`sent_cut_path`) + puerto configurado.
  ///
  /// Camino heredado de puerto único; se conserva tal cual para no romper
  /// pruebas existentes (T09b2a3 solo agrega la resolución por índice).
  ///
  /// - Sin puerto configurado nunca hay palomita.
  /// - `sent` con acuse → verde (`enviadoAlDia`).
  /// - `pending` con acuse → amarilla (`enviadoEditadoSinActualizacion`):
  ///   la fila regresó a pendiente tras editarse, conservando el acuse.
  /// - Cualquier otro caso (nunca enviado, borrado local, acuse vacío)
  ///   → ninguna.
  static BatchSyncCheck syncCheckFor({
    required SyncStatus status,
    required String? sentCutPath,
    required bool syncConfigured,
  }) {
    if (!syncConfigured) return BatchSyncCheck.ninguna;
    final hasSentCut = sentCutPath != null && sentCutPath.trim().isNotEmpty;
    if (!hasSentCut) return BatchSyncCheck.ninguna;
    return switch (status) {
      SyncStatus.sent => BatchSyncCheck.enviadoAlDia,
      SyncStatus.pending => BatchSyncCheck.enviadoEditadoSinActualizacion,
      SyncStatus.deletedLocal ||
      SyncStatus.sending ||
      SyncStatus.conflict ||
      SyncStatus.failed =>
        BatchSyncCheck.ninguna,
    };
  }

  /// Hash del contenido del registro: sha256 del JSON canónico con las
  /// claves ordenadas y SIN `status` (el status de sincronización no es
  /// contenido: un registro `sent` y su foto `pending` tras editarse
  /// comparten hash si el contenido no cambió). Determinista y estable
  /// ante reordenamientos del mapa.
  static String recordHash(IdcRecord record) {
    final json = Map<String, Object?>.from(record.toJson())..remove('status');
    final keys = json.keys.toList()..sort();
    final canonical =
        keys.map((key) => '$key=${_hashValue(json[key])}').join('|');
    return sha256.convert(utf8.encode(canonical)).toString();
  }

  static String _hashValue(Object? value) => switch (value) {
        null => '',
        List() => value.map(_hashValue).join(','),
        Map() => (value.keys.map((k) => '$k').toList()..sort())
            .map((k) => '$k=${_hashValue(value[k])}')
            .join(','),
        _ => value.toString(),
      };

  /// Palomita contra un índice de acuses por puerto (T09b2a3).
  ///
  /// - Sin entrada para el registro en [index] → ninguna.
  /// - Hash acusado igual al actual → verde (`enviadoAlDia`).
  /// - Hash acusado distinto → amarilla
  ///   (`enviadoEditadoSinActualizacion`): hubo edición posterior al acuse.
  ///
  /// No depende del `status` de la fila ni de `sent_cut_path`: cada puerto
  /// se juzga solo contra su propio índice.
  static BatchSyncCheck syncCheckForPort({
    required BatchEntry entry,
    required SentAckIndex index,
  }) {
    final ackedHash = index.hashFor(entry.record.id);
    if (ackedHash == null) return BatchSyncCheck.ninguna;
    return ackedHash == entry.currentHash
        ? BatchSyncCheck.enviadoAlDia
        : BatchSyncCheck.enviadoEditadoSinActualizacion;
  }

  /// Filtro contra el índice de un puerto (T09b2a4): Enviados = verde en
  /// ese puerto; Interno = el resto (amarillos y sin acuse).
  static bool matchesFilterForPort(
    BatchFilter filter,
    BatchEntry entry,
    SentAckIndex index,
  ) {
    final check = syncCheckForPort(entry: entry, index: index);
    return switch (filter) {
      BatchFilter.enviados => check == BatchSyncCheck.enviadoAlDia,
      BatchFilter.interno => check != BatchSyncCheck.enviadoAlDia,
    };
  }

  /// Conteo contra el índice de un puerto (T09b2a4): enviados = verdes en
  /// ese puerto; internos = el resto (amarillos y sin acuse).
  static ({int internos, int enviados}) countsForPort(
    Iterable<BatchEntry> entries,
    SentAckIndex index,
  ) {
    var internos = 0;
    var enviados = 0;
    for (final entry in entries) {
      if (syncCheckForPort(entry: entry, index: index) ==
          BatchSyncCheck.enviadoAlDia) {
        enviados++;
      } else {
        internos++;
      }
    }
    return (internos: internos, enviados: enviados);
  }

  static List<BatchEntry> applyFilterForPort(
    Iterable<BatchEntry> entries,
    BatchFilter filter,
    SentAckIndex index,
  ) =>
      entries
          .where((entry) => entry.matchesForPort(filter, index))
          .toList(growable: false);

  /// Semántica de filtros sobre el status actual de la fila.
  static bool matchesFilter(BatchFilter filter, SyncStatus status) =>
      switch (filter) {
        BatchFilter.interno => status == SyncStatus.pending,
        BatchFilter.enviados => status == SyncStatus.sent,
      };

  /// Conteo resumen del lote: internos (`pending`, incluye editados con
  /// palomita amarilla) y enviados (`sent` al día).
  static ({int internos, int enviados}) counts(
    Iterable<BatchEntry> entries,
  ) {
    var internos = 0;
    var enviados = 0;
    for (final entry in entries) {
      if (entry.status == SyncStatus.pending) {
        internos++;
      } else if (entry.status == SyncStatus.sent) {
        enviados++;
      }
    }
    return (internos: internos, enviados: enviados);
  }

  static List<BatchEntry> applyFilter(
    Iterable<BatchEntry> entries,
    BatchFilter filter,
  ) =>
      entries.where((entry) => entry.matches(filter)).toList(growable: false);
}
