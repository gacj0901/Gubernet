import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';

void main() {
  group('IdcRecord v2', () {
    test('uses contract defaults when reading a legacy record', () {
      final record = IdcRecord.fromJson({
        'id': 'test-record',
        'jornada_id': 'test-jornada',
        'nombre': 'TEST',
        'paterno': 'PERSONA',
        'materno': '',
        'fecha_nacimiento': '2000-01-01T00:00:00.000Z',
        'municipio_inegi': '00000',
        'filename_stem': 'test-file',
        'filename': 'test-file.jpg',
        'dedupe_key': 'test-key',
        'created_at': '2026-01-01T00:00:00.000Z',
      });

      expect(record.vinculo, Vinculo.simpatizante);
      expect(record.origenCaptura, OrigenCaptura.credencial);
      expect(record.estado, EstadoRegistro.pendiente);
      expect(record.estadoNacimiento, isNull);
      expect(record.imagenReverso, isNull);
      expect(record.zonaTelefono, isNull);
      expect(record.motivosRevision, isEmpty);
    });

    test('round-trips v2 fields with exact contract codes', () {
      final record = IdcRecord(
        id: 'test-record',
        jornadaId: 'test-jornada',
        nombre: 'TEST',
        paterno: 'PERSONA',
        materno: '',
        fechaNacimiento: DateTime.utc(2000, 1, 1),
        municipioInegi: '00000',
        filenameStem: 'test-file',
        filename: 'test-file.jpg',
        dedupeKey: 'test-key',
        createdAt: DateTime.utc(2026, 1, 1),
        vinculo: Vinculo.afiliado,
        estadoNacimiento: 'ZZ',
        imagenReverso: 'records/test-reverse.jpg',
        origenCaptura: OrigenCaptura.galeria,
        zonaTelefono: 'records/test-phone-zone.jpg',
        estado: EstadoRegistro.revisar,
        motivosRevision: const [
          MotivoRevision.ocrBajaConfianza,
          MotivoRevision.faltaReverso,
        ],
      );
      final json = record.toJson();
      final restored = IdcRecord.fromJson(json);

      expect(json['estado'], 'REVISAR');
      expect(json['motivos_revision'], ['OCR_BAJA_CONFIANZA', 'FALTA_REVERSO']);
      expect(json['vinculo'], 'afiliado');
      expect(json['origen_captura'], 'galeria');
      expect(restored.estado, record.estado);
      expect(restored.motivosRevision, record.motivosRevision);
      expect(restored.estadoNacimiento, record.estadoNacimiento);
      expect(restored.imagenReverso, record.imagenReverso);
      expect(restored.zonaTelefono, record.zonaTelefono);
    });

    test('enforces state and closed reason invariants', () {
      expect(
        () => _record(
          estado: EstadoRegistro.listo,
          motivosRevision: const [MotivoRevision.cpInvalido],
        ).validate(),
        throwsArgumentError,
      );
      expect(
        () => _record(estado: EstadoRegistro.revisar).validate(),
        throwsArgumentError,
      );
      expect(
        () => MotivoRevision.fromCode('MOTIVO_NO_PERMITIDO'),
        throwsFormatException,
      );
      expect(
        () => IdcRecord.fromJson({
          ..._record(
            estado: EstadoRegistro.revisar,
            motivosRevision: const [MotivoRevision.cpInvalido],
          ).toJson(),
          'motivos_revision': ['MOTIVO_NO_PERMITIDO'],
        }),
        throwsFormatException,
      );
    });
  });
}

IdcRecord _record({
  EstadoRegistro estado = EstadoRegistro.pendiente,
  List<MotivoRevision> motivosRevision = const [],
}) =>
    IdcRecord(
      id: 'test-record',
      jornadaId: 'test-jornada',
      nombre: 'TEST',
      paterno: 'PERSONA',
      materno: '',
      fechaNacimiento: DateTime.utc(2000, 1, 1),
      municipioInegi: '00000',
      filenameStem: 'test-file',
      filename: 'test-file.jpg',
      dedupeKey: 'test-key',
      createdAt: DateTime.utc(2026, 1, 1),
      estado: estado,
      motivosRevision: motivosRevision,
    );
