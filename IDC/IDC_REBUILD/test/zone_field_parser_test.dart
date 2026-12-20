import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/ocr/ocr_field_parser.dart';
import 'package:idc_rebuild/core/ocr/zone_field_parser.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';

OcrTextBlock _block(
  String text,
  double left,
  double top,
  double width,
  double height, [
  double confidence = 0.97,
]) =>
    OcrTextBlock(
      text: text,
      confidence: confidence,
      rect: OcrBlockRect(
        left: left,
        top: top,
        width: width,
        height: height,
      ),
    );

void main() {
  test('encabezado fijo en la zona del nombre es ancla negativa, nunca valor',
      () {
    // Fixture T08: el OCR falso devuelve el encabezado fijo como valor del
    // campo NOMBRE dentro de la zona de nombres (con geometría).
    final recognition = OcrRecognition(
      blocks: [
        _block('INSTITUTO NACIONAL ELECTORAL', 0.10, 0.02, 0.70, 0.05),
        _block('NOMBRE: INSTITUTO NACIONAL ELECTORAL', 0.05, 0.20, 0.45, 0.04),
        _block('APELLIDO PATERNO: SINTETICO', 0.05, 0.26, 0.45, 0.04),
        _block('APELLIDO MATERNO: FICTICIO', 0.05, 0.32, 0.45, 0.04),
        _block('CURP: GOMS900410HDFZRS04', 0.60, 0.20, 0.35, 0.04),
        _block('FECHA DE NACIMIENTO: 10/04/1990', 0.60, 0.26, 0.35, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);

    // El encabezado jamás se guarda como nombre.
    expect(fields.values.nombre, isNull);
    expect(
      fields.assignmentByField['nombre'],
      FieldAssignment.anclaNegativa,
    );
    // El encabezado del encabezado superior (y < 0.18) no aporta valores.
    expect(fields.values.paterno, 'SINTETICO');
    expect(fields.values.materno, 'FICTICIO');
    expect(fields.values.curp, 'GOMS900410HDFZRS04');
    expect(fields.values.birthDate, DateTime(1990, 4, 10));

    final validation = const ContractCaptureValidator().validate(
      fields,
      recognitionConfidence: 0.97,
      detected: true,
      usedManualCorners: false,
      duplicateMatch: PipelineDuplicateMatch.none,
    );
    expect(validation.estado, EstadoRegistro.revisar);
    expect(
      validation.motivosRevision.map((reason) => reason.code),
      ['OCR_BAJA_CONFIANZA'],
    );
  });

  test('etiqueta de campo sola jamás se guarda como valor', () {
    final recognition = OcrRecognition(
      blocks: [
        _block('NOMBRE: NOMBRE', 0.05, 0.20, 0.40, 0.04),
        _block('APELLIDO PATERNO: SINTETICO', 0.05, 0.26, 0.45, 0.04),
        _block('APELLIDO MATERNO: FICTICIO', 0.05, 0.32, 0.45, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);

    expect(fields.values.nombre, isNull);
    expect(
      fields.assignmentByField['nombre'],
      FieldAssignment.anclaNegativa,
    );
  });

  test('sin geometría, las anclas negativas siguen protegiendo', () {
    final recognition = OcrRecognition.unscoredText('''
APELLIDO PATERNO: SINTETICO
APELLIDO MATERNO: FICTICIO
NOMBRE: CREDENCIAL PARA VOTAR
''');

    final fields = const ZoneOcrFieldParser().parse(recognition);

    expect(fields.values.nombre, isNull);
    expect(
      fields.assignmentByField['nombre'],
      FieldAssignment.anclaNegativa,
    );
    expect(fields.values.paterno, 'SINTETICO');
    expect(fields.values.materno, 'FICTICIO');
  });

  test('CP con ceros a la izquierda se lee por etiqueta en su zona', () {
    final recognition = OcrRecognition(
      blocks: [
        _block('NOMBRE: PRUEBA', 0.05, 0.20, 0.40, 0.04),
        _block('APELLIDO PATERNO: SINTETICO', 0.05, 0.26, 0.45, 0.04),
        _block('APELLIDO MATERNO: FICTICIO', 0.05, 0.32, 0.45, 0.04),
        _block('C.P.: 06700', 0.05, 0.60, 0.30, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);

    expect(fields.values.cp, '06700');
    expect(fields.assignmentByField['cp'], FieldAssignment.asignado);
  });

  test('domicilio se lee como conjunto de bloques, nunca por orden suelto',
      () {
    final recognition = OcrRecognition(
      blocks: [
        _block('NOMBRE: PRUEBA', 0.05, 0.20, 0.40, 0.04),
        _block('APELLIDO PATERNO: SINTETICO', 0.05, 0.26, 0.45, 0.04),
        _block('APELLIDO MATERNO: FICTICIO', 0.05, 0.32, 0.45, 0.04),
        _block('AV. REFORMA 123', 0.05, 0.56, 0.40, 0.04),
        _block('COLONIA CENTRO', 0.05, 0.62, 0.40, 0.04),
        _block('CP 01100', 0.05, 0.68, 0.30, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);

    expect(fields.values.calle, 'AV REFORMA');
    expect(fields.values.numeroDomicilio, '123');
    expect(fields.values.colonia, 'CENTRO');
    expect(fields.values.cp, '01100');
  });

  test('ancla negativa como colonia queda sin valor y marcada', () {
    final recognition = OcrRecognition(
      blocks: [
        _block('NOMBRE: PRUEBA', 0.05, 0.20, 0.40, 0.04),
        _block('APELLIDO PATERNO: SINTETICO', 0.05, 0.26, 0.45, 0.04),
        _block('APELLIDO MATERNO: FICTICIO', 0.05, 0.32, 0.45, 0.04),
        _block('COLONIA CREDENCIAL PARA VOTAR', 0.05, 0.62, 0.40, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);

    expect(fields.values.colonia, isNull);
    expect(
      fields.assignmentByField['colonia'],
      FieldAssignment.anclaNegativa,
    );
  });

  test('derivados de CURP quedan atenuados, no capturados', () {
    final recognition = OcrRecognition(
      blocks: [
        _block('NOMBRE: PRUEBA', 0.05, 0.20, 0.40, 0.04),
        _block('APELLIDO PATERNO: SINTETICO', 0.05, 0.26, 0.45, 0.04),
        _block('APELLIDO MATERNO: FICTICIO', 0.05, 0.32, 0.45, 0.04),
        _block('CURP: GOMS900410HDFZRS04', 0.60, 0.20, 0.35, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);

    // Derivados de la CURP: fecha y entidad de nacimiento (nombre del
    // catálogo oficial, atenuado).
    expect(fields.values.birthDate, DateTime(1990, 4, 10));
    expect(fields.values.estadoNacimiento, 'CIUDAD DE MÉXICO');
    expect(
      fields.derivedFields,
      containsAll(['fechaNacimiento', 'estadoNacimiento']),
    );
  });

  test('dígito verificador de CURP', () {
    expect(curpCheckDigitValid('GOMS900410HDFZRS04'), isTrue);
    expect(curpCheckDigitValid('GOMS900410HDFZRS05'), isFalse);
    // Largo distinto de 18: inválido.
    expect(curpCheckDigitValid('GOMS900410HDFZRS0'), isFalse);
    // Símbolos fuera del alfabeto oficial: inválido, nunca se inventa.
    expect(curpCheckDigitValid('GOMS900410HDFZRS0!'), isFalse);
  });

  test('CURP fuera del catálogo de entidades no inventa estado', () {
    final recognition = OcrRecognition(
      blocks: [
        _block('CURP: GOMS900410XXFZRS04', 0.60, 0.20, 0.35, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);

    // 'XX' no está en el catálogo DOF: estado nulo, nunca inferido.
    expect(fields.values.estadoNacimiento, isNull);
    expect(
      fields.derivedFields,
      isNot(contains('estadoNacimiento')),
    );
  });

  test('teléfono se lee por etiqueta y exige 10 dígitos al validar', () {
    final recognition = OcrRecognition(
      blocks: [
        _block('NOMBRE: PRUEBA', 0.05, 0.20, 0.40, 0.04),
        _block('APELLIDO PATERNO: SINTETICO', 0.05, 0.26, 0.45, 0.04),
        _block('APELLIDO MATERNO: FICTICIO', 0.05, 0.32, 0.45, 0.04),
        _block('TELEFONO: 5512345678', 0.60, 0.60, 0.35, 0.04),
      ],
      confidence: 0.97,
    );

    final fields = const ZoneOcrFieldParser().parse(recognition);
    expect(fields.values.telefono, '5512345678');
    expect(fields.assignmentByField['telefono'], FieldAssignment.asignado);

    final validation = const ContractCaptureValidator().validate(
      fields,
      recognitionConfidence: 0.97,
      detected: true,
      usedManualCorners: false,
      duplicateMatch: PipelineDuplicateMatch.none,
    );
    expect(validation.estado, EstadoRegistro.listo);

    final invalid = OcrFieldParserResult(
      nombre: 'PRUEBA',
      paterno: 'SINTETICO',
      materno: 'FICTICIO',
      telefono: '551234',
    );
    final invalidFields = ParsedCaptureFields(
      values: invalid,
      confidenceByField: {
        'nombre': 0.97,
        'paterno': 0.97,
        'materno': 0.97,
        'telefono': 0.97,
      },
      assignmentByField: {
        'nombre': FieldAssignment.asignado,
        'paterno': FieldAssignment.asignado,
        'materno': FieldAssignment.asignado,
        'telefono': FieldAssignment.asignado,
      },
    );
    final invalidValidation = const ContractCaptureValidator().validate(
      invalidFields,
      recognitionConfidence: 0.97,
      detected: true,
      usedManualCorners: false,
      duplicateMatch: PipelineDuplicateMatch.none,
    );
    expect(invalidValidation.estado, EstadoRegistro.revisar);
    expect(
      invalidValidation.motivosRevision.map((reason) => reason.code),
      ['TELEFONO_INVALIDO'],
    );
  });

  test('motivos cerrados: CURP, elector, sección y CP inválidos', () {
    ParsedCaptureFields fieldsFor({
      String? curp,
      String? elector,
      String? seccion,
      String? cp,
    }) {
      final assignments = <String, FieldAssignment>{
        'nombre': FieldAssignment.asignado,
        'paterno': FieldAssignment.asignado,
        'materno': FieldAssignment.asignado,
      };
      final confidence = <String, double>{
        'nombre': 0.97,
        'paterno': 0.97,
        'materno': 0.97,
      };
      void add(String key, String value) {
        assignments[key] = FieldAssignment.asignado;
        confidence[key] = 0.97;
      }

      if (curp != null) add('curp', curp);
      if (elector != null) add('claveElector', elector);
      if (seccion != null) add('seccion', seccion);
      if (cp != null) add('cp', cp);
      return ParsedCaptureFields(
        values: OcrFieldParserResult(
          nombre: 'PRUEBA',
          paterno: 'SINTETICO',
          materno: 'FICTICIO',
          curp: curp,
          claveElector: elector,
          seccion: seccion,
          cp: cp,
        ),
        confidenceByField: confidence,
        assignmentByField: assignments,
      );
    }

    final validator = const ContractCaptureValidator();
    Map<String, String> motivos(ParsedCaptureFields fields) => {
          for (final reason
              in validator
                  .validate(
                    fields,
                    recognitionConfidence: 0.97,
                    detected: true,
                    usedManualCorners: false,
                    duplicateMatch: PipelineDuplicateMatch.none,
                  )
                  .motivosRevision) reason.code: reason.code,
        };

    // CURP con estructura correcta pero dígito verificador equivocado.
    expect(
      motivos(fieldsFor(curp: 'GOMS900410HDFZRS05')).keys,
      contains('CURP_INVALIDA'),
    );
    // Clave de elector con formato incorrecto.
    expect(
      motivos(fieldsFor(elector: 'SABCD123456789ABC')).keys,
      contains('CLAVE_ELECTOR_INVALIDA'),
    );
    // Sección no numérica.
    expect(
      motivos(fieldsFor(seccion: '12A4')).keys,
      contains('SECCION_INVALIDA'),
    );
    // CP con dígito de más.
    expect(
      motivos(fieldsFor(cp: '067000')).keys,
      contains('CP_INVALIDO'),
    );
    // CP válido con ceros a la izquierda no invalida.
    expect(
      motivos(fieldsFor(cp: '06700')).keys,
      isNot(contains('CP_INVALIDO')),
    );
    // CURP válida con dígito verificador correcto no invalida.
    expect(
      motivos(fieldsFor(curp: 'GOMS900410HDFZRS04')).keys,
      isNot(contains('CURP_INVALIDA')),
    );
  });
}
