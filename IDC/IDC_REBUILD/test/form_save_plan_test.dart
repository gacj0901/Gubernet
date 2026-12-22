import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/features/form/form_save_plan.dart';

IdcRecord _record({
  EstadoRegistro estado = EstadoRegistro.listo,
  List<MotivoRevision> motivos = const <MotivoRevision>[],
  Vinculo vinculo = Vinculo.simpatizante,
  String? curp = 'ABCD900517HDFXXXX9',
  String? numeroTelefonico = '5512345678',
}) {
  return IdcRecord(
    id: 'test-id',
    jornadaId: 'jornada-test',
    nombre: 'Juan',
    paterno: 'Pérez',
    materno: 'López',
    fechaNacimiento: DateTime(1990, 5, 17),
    municipioInegi: '09001',
    filenameStem: 'test-stem',
    filename: 'test-stem.json',
    dedupeKey: 'test-dedupe',
    createdAt: DateTime(2026, 12, 20, 10),
    vinculo: vinculo,
    estado: estado,
    motivosRevision: motivos,
    curp: curp,
    claveElector: 'ABCDEFGHIJ1',
    numeroTelefonico: numeroTelefonico,
    calle: 'Av. Siempre Viva',
    numeroDomicilio: '742',
    colonia: 'Centro',
    cp: '06000',
    seccion: '1234',
    municipio: 'Ciudad de México',
    referente: 'María Ejemplo',
    estadoNacimiento: 'Ciudad de México',
  );
}

void main() {
  group('FormSavePlan.fromDraft', () {
    test('LISTO conserva LISTO y sin motivos', () {
      final plan = FormSavePlan.fromDraft(
        values: const <String, String>{
          'nombre': 'Juan',
          'curp': 'ABCD900517HDFXXXX9',
        },
        confidenceByField: const <String, double>{'nombre': 0.99},
        validationEstado: EstadoRegistro.listo,
        validationMotivos: const <MotivoRevision>[],
      );
      expect(plan.estado, EstadoRegistro.listo);
      expect(plan.motivosRevision, isEmpty);
      expect(plan['nombre']!.signal, FormFieldSignal.neutral);
      expect(plan['curp']!.signal, FormFieldSignal.neutral);
    });

    test('REVISAR conserva los motivos originales sin inventar códigos', () {
      final plan = FormSavePlan.fromDraft(
        values: const <String, String>{'nombre': 'Juan'},
        confidenceByField: const <String, double>{},
        validationEstado: EstadoRegistro.revisar,
        validationMotivos: const <MotivoRevision>[
          MotivoRevision.ocrBajaConfianza,
          MotivoRevision.curpInvalida,
        ],
      );
      expect(plan.estado, EstadoRegistro.revisar);
      expect(
        plan.motivosRevision,
        <MotivoRevision>[
          MotivoRevision.ocrBajaConfianza,
          MotivoRevision.curpInvalida,
        ],
      );
    });

    test('ámbar en dudoso por debajo del umbral', () {
      final plan = FormSavePlan.fromDraft(
        values: const <String, String>{
          'nombre': 'Juan',
          'paterno': 'Pérez',
          'materno': 'López',
        },
        confidenceByField: const <String, double>{
          'nombre': 0.95,
          'paterno': FormSavePlan.defaultUncertainBelow - 0.01,
          'materno': FormSavePlan.defaultUncertainBelow,
        },
        validationEstado: EstadoRegistro.listo,
        validationMotivos: const <MotivoRevision>[],
      );
      expect(plan['paterno']!.signal, FormFieldSignal.amber);
      expect(plan['paterno']!.isAmber, isTrue);
      expect(plan['nombre']!.signal, FormFieldSignal.neutral);
      // En el umbral exacto NO es dudoso.
      expect(plan['materno']!.signal, FormFieldSignal.neutral);
      expect(plan.amberKeys, contains('paterno'));
    });

    test('punto naranja en teléfono y referente manuscritos', () {
      final plan = FormSavePlan.fromDraft(
        values: const <String, String>{
          'telefono': '5512345678',
          'referente': 'María Ejemplo',
          'nombre': 'Juan',
        },
        confidenceByField: const <String, double>{
          'telefono': 0.99,
          'referente': 0.99,
        },
        validationEstado: EstadoRegistro.listo,
        validationMotivos: const <MotivoRevision>[],
      );
      expect(plan['telefono']!.signal, FormFieldSignal.orange);
      expect(plan['referente']!.signal, FormFieldSignal.orange);
      expect(plan.orangeKeys, containsAll(<String>['telefono', 'referente']));
      expect(plan['nombre']!.signal, FormFieldSignal.neutral);
    });

    test('derivados atenuados y no editables', () {
      final plan = FormSavePlan.fromDraft(
        values: const <String, String>{
          'fechaNacimiento': '1990-05-17',
          'estadoNacimiento': 'Ciudad de México',
          'nombre': 'Juan',
        },
        confidenceByField: const <String, double>{
          'fechaNacimiento': 0.99,
          'estadoNacimiento': 0.99,
        },
        validationEstado: EstadoRegistro.listo,
        validationMotivos: const <MotivoRevision>[],
      );
      expect(plan['fechaNacimiento']!.signal, FormFieldSignal.derived);
      expect(plan['fechaNacimiento']!.editable, isFalse);
      expect(plan['estadoNacimiento']!.signal, FormFieldSignal.derived);
      expect(plan['estadoNacimiento']!.editable, isFalse);
      expect(plan['nombre']!.editable, isTrue);
      expect(
        plan.derivedKeys,
        containsAll(<String>['fechaNacimiento', 'estadoNacimiento']),
      );
    });

    test('presente solo con texto no vacío tras trim', () {
      final plan = FormSavePlan.fromDraft(
        values: const <String, String>{
          'nombre': '  Juan  ',
          'paterno': '   ',
          'materno': '',
        },
        confidenceByField: const <String, double>{},
        validationEstado: EstadoRegistro.listo,
        validationMotivos: const <MotivoRevision>[],
      );
      expect(plan['nombre']!.present, isTrue);
      expect(plan['nombre']!.value, 'Juan');
      expect(plan['paterno']!.present, isFalse);
      expect(plan['materno']!.present, isFalse);
    });

    test('LISTO con motivos y REVISAR sin motivos lanzan', () {
      expect(
        () => FormSavePlan.fromDraft(
          values: const <String, String>{},
          confidenceByField: const <String, double>{},
          validationEstado: EstadoRegistro.listo,
          validationMotivos: const <MotivoRevision>[
            MotivoRevision.ocrBajaConfianza,
          ],
        ),
        throwsArgumentError,
      );
      expect(
        () => FormSavePlan.fromDraft(
          values: const <String, String>{},
          confidenceByField: const <String, double>{},
          validationEstado: EstadoRegistro.revisar,
          validationMotivos: const <MotivoRevision>[],
        ),
        throwsArgumentError,
      );
    });
  });

  group('FormSavePlan.fromRecord', () {
    test('conserva estado y motivos del registro', () {
      final record = _record(
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[MotivoRevision.telefonoManuscrito],
      );
      final plan = FormSavePlan.fromRecord(record);
      expect(plan.estado, EstadoRegistro.revisar);
      expect(
        plan.motivosRevision,
        <MotivoRevision>[MotivoRevision.telefonoManuscrito],
      );
      expect(plan['telefono']!.signal, FormFieldSignal.orange);
      expect(plan['fechaNacimiento']!.signal, FormFieldSignal.derived);
      expect(plan['estadoNacimiento']!.signal, FormFieldSignal.derived);
      expect(plan['nombre']!.value, 'Juan');
    });
  });

  group('FormSavePlan.applyToRecord', () {
    test('aplica texto editado conservando identidad y derivados', () {
      final base = _record(
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
      );
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{
          'nombre': 'Juan Carlos',
          'calle': 'Nueva Calle',
          'telefono': '5599999999',
          'vinculo': 'afiliado',
          // Intentos de pisar derivados: deben ignorarse.
          'fechaNacimiento': '2000-01-01',
          'estadoNacimiento': 'Otro Estado',
        },
        plan,
      );
      expect(edited.nombre, 'Juan Carlos');
      expect(edited.calle, 'Nueva Calle');
      expect(edited.numeroTelefonico, '5599999999');
      expect(edited.vinculo, Vinculo.afiliado);
      // Derivados no editables: se conserva el valor del registro base.
      expect(edited.fechaNacimiento, DateTime(1990, 5, 17));
      expect(edited.estadoNacimiento, 'Ciudad de México');
      // Identidad física intacta.
      expect(edited.id, base.id);
      expect(edited.filename, base.filename);
      expect(edited.filenameStem, base.filenameStem);
      expect(edited.dedupeKey, base.dedupeKey);
      expect(edited.createdAt, base.createdAt);
      // REVISAR conserva motivos originales.
      expect(edited.estado, EstadoRegistro.revisar);
      expect(
        edited.motivosRevision,
        <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
      );
    });

    test('LISTO conserva LISTO al aplicar', () {
      final base = _record();
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{'nombre': 'Juan'},
        plan,
      );
      expect(edited.estado, EstadoRegistro.listo);
      expect(edited.motivosRevision, isEmpty);
      edited.validate();
    });

    // Revalidación al guardar (spec del expediente §4): la misma regla
    // del pipeline — dígito verificador de CURP y teléfono a 10 dígitos —
    // sin bloquear el guardado.
    test('corregir la CURP retira CURP_INVALIDA y pasa a LISTO', () {
      final base = _record(
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[MotivoRevision.curpInvalida],
        curp: 'GOMS900410HDFZRS05',
      );
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{'curp': 'GOMS900410HDFZRS04'},
        plan,
      );
      expect(edited.curp, 'GOMS900410HDFZRS04');
      expect(edited.estado, EstadoRegistro.listo);
      expect(edited.motivosRevision, isEmpty);
      edited.validate();
    });

    test('pegar una CURP con dígito erróneo agrega CURP_INVALIDA', () {
      final base = _record(curp: 'WXYZ123456HDFYYYY7');
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{'curp': 'GOMS900410HDFZRS05'},
        plan,
      );
      expect(edited.estado, EstadoRegistro.revisar);
      expect(
        edited.motivosRevision,
        <MotivoRevision>[MotivoRevision.curpInvalida],
      );
      edited.validate();
    });

    test('corregir el teléfono retira TELEFONO_INVALIDO', () {
      final base = _record(
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[MotivoRevision.telefonoInvalido],
        numeroTelefonico: '551234567',
      );
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{'telefono': '5512345678'},
        plan,
      );
      expect(edited.numeroTelefonico, '5512345678');
      expect(edited.estado, EstadoRegistro.listo);
      expect(edited.motivosRevision, isEmpty);
      edited.validate();
    });

    test('pegar un teléfono inválido agrega TELEFONO_INVALIDO sin bloquear',
        () {
      final base = _record();
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{'telefono': '55123'},
        plan,
      );
      expect(edited.numeroTelefonico, '55123');
      expect(edited.estado, EstadoRegistro.revisar);
      expect(
        edited.motivosRevision,
        <MotivoRevision>[MotivoRevision.telefonoInvalido],
      );
      edited.validate();
    });

    test('vaciar la CURP no invalida; teléfono vacío conserva base y motivo',
        () {
      final base = _record(
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[
          MotivoRevision.curpInvalida,
          MotivoRevision.telefonoInvalido,
        ],
        curp: 'GOMS900410HDFZRS05',
        numeroTelefonico: '55123',
      );
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{'curp': '', 'telefono': ''},
        plan,
      );
      expect(edited.curp, isNull);
      // Contrato actual del formulario: un teléfono vacío cae al valor base
      // (clave 'telefono' vacía ⇒ respaldo 'numeroTelefonico'); se conserva
      // '55123' y su motivo, sin inventar un borrado que la UI no produce.
      expect(edited.numeroTelefonico, '55123');
      expect(edited.estado, EstadoRegistro.revisar);
      expect(
        edited.motivosRevision,
        <MotivoRevision>[MotivoRevision.telefonoInvalido],
      );
      edited.validate();
    });

    test('otros motivos de captura se conservan intactos', () {
      final base = _record(
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[
          MotivoRevision.ocrBajaConfianza,
          MotivoRevision.curpInvalida,
        ],
        curp: 'GOMS900410HDFZRS05',
      );
      final plan = FormSavePlan.fromRecord(base);
      final edited = FormSavePlan.applyToRecord(
        base,
        const <String, String>{'curp': 'GOMS900410HDFZRS04'},
        plan,
      );
      expect(edited.estado, EstadoRegistro.revisar);
      expect(
        edited.motivosRevision,
        <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
      );
      edited.validate();
    });
  });
}
