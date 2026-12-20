import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/batch/batch_mapper.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';

IdcRecord _record({
  required EstadoRegistro estado,
  SyncStatus status = SyncStatus.pending,
  String id = 'r1',
  String nombre = 'Ana',
}) =>
    IdcRecord(
      id: id,
      jornadaId: 'j1',
      nombre: nombre,
      paterno: 'Paz',
      materno: 'Ruiz',
      fechaNacimiento: DateTime(1990, 1, 2),
      municipioInegi: '001',
      filenameStem: id,
      filename: '$id.json',
      dedupeKey: 'dedupe-$id',
      createdAt: DateTime(2026, 1, 1),
      estado: estado,
      status: status,
    );

void main() {
  group('BatchMapper.dotFor', () {
    test('LISTO es verde, REVISAR es ámbar y pendiente es hueco', () {
      expect(BatchMapper.dotFor(EstadoRegistro.listo), BatchDot.listo);
      expect(BatchMapper.dotFor(EstadoRegistro.revisar), BatchDot.revisar);
      expect(
        BatchMapper.dotFor(EstadoRegistro.pendiente),
        BatchDot.pendiente,
      );
    });
  });

  group('BatchMapper.syncCheckFor', () {
    test('sin puerto configurado nunca hay palomita', () {
      for (final status in SyncStatus.values) {
        expect(
          BatchMapper.syncCheckFor(
            status: status,
            sentCutPath: '/corte',
            syncConfigured: false,
          ),
          BatchSyncCheck.ninguna,
          reason: status.name,
        );
      }
    });

    test('enviado al día con acuse es palomita verde', () {
      expect(
        BatchMapper.syncCheckFor(
          status: SyncStatus.sent,
          sentCutPath: '/corte-1',
          syncConfigured: true,
        ),
        BatchSyncCheck.enviadoAlDia,
      );
    });

    test(
        'pendiente con acuse es palomita amarilla (editado sin '
        'actualización)', () {
      expect(
        BatchMapper.syncCheckFor(
          status: SyncStatus.pending,
          sentCutPath: '/corte-1',
          syncConfigured: true,
        ),
        BatchSyncCheck.enviadoEditadoSinActualizacion,
      );
    });

    test('sin acuse no hay palomita en ningún status', () {
      for (final cut in <String?>[null, '', '   ']) {
        for (final status in SyncStatus.values) {
          expect(
            BatchMapper.syncCheckFor(
              status: status,
              sentCutPath: cut,
              syncConfigured: true,
            ),
            BatchSyncCheck.ninguna,
            reason: '${status.name} cut=$cut',
          );
        }
      }
    });

    test('borrado local con acuse tampoco muestra palomita', () {
      expect(
        BatchMapper.syncCheckFor(
          status: SyncStatus.deletedLocal,
          sentCutPath: '/corte-1',
          syncConfigured: true,
        ),
        BatchSyncCheck.ninguna,
      );
    });
  });

  group('BatchMapper.syncCheckForPort (índice por puerto)', () {
    BatchEntry entryOf(IdcRecord record, {SyncStatus? status}) => BatchEntry(
          record: record,
          status: status ?? record.status,
        );

    test(
        'mismo registro: verde en un puerto, amarillo en otro, '
        'sin palomita en un tercero', () {
      final record = _record(estado: EstadoRegistro.listo);
      final entry = entryOf(record);
      final current = entry.currentHash;

      final portA = SentAckIndex(
        portId: 'puerto-a',
        hashesByRecordId: {record.id: current},
      );
      final portB = SentAckIndex(
        portId: 'puerto-b',
        hashesByRecordId: {record.id: 'hash-de-otra-version'},
      );
      final portC = SentAckIndex(portId: 'puerto-c');

      expect(portA.portId, 'puerto-a');
      expect(portA.hashFor(record.id), current);
      expect(portA.hasAckFor(record.id), isTrue);
      expect(portC.hasAckFor(record.id), isFalse);

      expect(entry.syncCheckForPort(portA), BatchSyncCheck.enviadoAlDia);
      expect(
        entry.syncCheckForPort(portB),
        BatchSyncCheck.enviadoEditadoSinActualizacion,
      );
      expect(entry.syncCheckForPort(portC), BatchSyncCheck.ninguna);
    });

    test('edición posterior vuelve amarillos solo los puertos con acuse', () {
      final original = _record(estado: EstadoRegistro.listo);
      final ackedHash = BatchMapper.recordHash(original);

      final portA = SentAckIndex(
        portId: 'puerto-a',
        hashesByRecordId: {original.id: ackedHash},
      );
      final portB = SentAckIndex(
        portId: 'puerto-b',
        hashesByRecordId: {original.id: 'hash-previo-a-otro-envio'},
      );
      final portC = SentAckIndex(portId: 'puerto-c');

      // Editado tras el acuse: cambia el contenido (nombre), no el status.
      final edited = _record(
        estado: EstadoRegistro.listo,
        id: original.id,
        nombre: 'Ana Maria',
      );
      final entry = entryOf(edited, status: SyncStatus.pending);

      expect(entry.currentHash, isNot(ackedHash));
      expect(
        entry.syncCheckForPort(portA),
        BatchSyncCheck.enviadoEditadoSinActualizacion,
      );
      expect(
        entry.syncCheckForPort(portB),
        BatchSyncCheck.enviadoEditadoSinActualizacion,
      );
      // Puerto sin acuse sigue sin palomita tras la edición.
      expect(entry.syncCheckForPort(portC), BatchSyncCheck.ninguna);
    });

    test('el hash ignora el status pero detecta cambios de contenido', () {
      final sent = _record(
        estado: EstadoRegistro.listo,
        status: SyncStatus.sent,
      );
      final pendingSameContent = _record(
        estado: EstadoRegistro.listo,
        status: SyncStatus.pending,
      );
      final edited = _record(
        estado: EstadoRegistro.listo,
        status: SyncStatus.pending,
        nombre: 'Ana Maria',
      );

      expect(
        BatchMapper.recordHash(sent),
        BatchMapper.recordHash(pendingSameContent),
      );
      expect(
        BatchMapper.recordHash(edited),
        isNot(BatchMapper.recordHash(sent)),
      );
    });
  });

  group('BatchMapper.matchesFilter', () {
    test('Interno solo pending; Enviados solo sent', () {
      expect(
        BatchMapper.matchesFilter(BatchFilter.interno, SyncStatus.pending),
        isTrue,
      );
      expect(
        BatchMapper.matchesFilter(BatchFilter.interno, SyncStatus.sent),
        isFalse,
      );
      expect(
        BatchMapper.matchesFilter(BatchFilter.interno, SyncStatus.deletedLocal),
        isFalse,
      );
      expect(
        BatchMapper.matchesFilter(BatchFilter.enviados, SyncStatus.sent),
        isTrue,
      );
      expect(
        BatchMapper.matchesFilter(BatchFilter.enviados, SyncStatus.pending),
        isFalse,
      );
      expect(
        BatchMapper.matchesFilter(
            BatchFilter.enviados, SyncStatus.deletedLocal),
        isFalse,
      );
    });
  });

  group('BatchEntry', () {
    test('el status de la BD manda sobre el del JSON para la palomita', () {
      // El registro dice `sent` en su JSON, pero la fila ya volvió a
      // pendiente conservando el acuse: debe verse AMARILLA.
      final entry = BatchEntry(
        record: _record(
          estado: EstadoRegistro.listo,
          status: SyncStatus.sent,
        ),
        status: SyncStatus.pending,
        pendingPath: '/pending/r1.json',
        sentCutPath: '/corte-1',
      );
      expect(entry.dot, BatchDot.listo);
      expect(
        entry.syncCheck(syncConfigured: true),
        BatchSyncCheck.enviadoEditadoSinActualizacion,
      );
      expect(entry.matches(BatchFilter.interno), isTrue);
      expect(entry.matches(BatchFilter.enviados), isFalse);
    });

    test('applyFilter conserva el orden y aplica la semántica', () {
      final pendingNew = BatchEntry(
        record: _record(id: 'nuevo', estado: EstadoRegistro.pendiente),
        status: SyncStatus.pending,
      );
      final sent = BatchEntry(
        record: _record(
          id: 'enviado',
          estado: EstadoRegistro.listo,
          status: SyncStatus.sent,
        ),
        status: SyncStatus.sent,
        sentCutPath: '/corte-1',
      );
      final pendingEdited = BatchEntry(
        record: _record(id: 'editado', estado: EstadoRegistro.revisar),
        status: SyncStatus.pending,
        pendingPath: '/pending/editado.json',
        sentCutPath: '/corte-1',
      );
      final all = [pendingNew, sent, pendingEdited];

      // La actualización pendiente (amarilla) cuenta como Interno.
      expect(
        BatchMapper.applyFilter(all, BatchFilter.interno)
            .map((e) => e.record.id),
        ['nuevo', 'editado'],
      );
      expect(
        BatchMapper.applyFilter(all, BatchFilter.enviados)
            .map((e) => e.record.id),
        ['enviado'],
      );
      // Conteo resumen: internos incluye el editado amarillo.
      final counts = BatchMapper.counts(all);
      expect(counts.internos, 2);
      expect(counts.enviados, 1);
    });
  });
}
