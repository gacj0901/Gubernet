import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/batch/batch_excel_backup.dart';
import 'package:idc_rebuild/core/batch/batch_mapper.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';

// T09b2a5 — Respaldo Excel puro: filas desde registros sintéticos y
// archivo .xlsx real legible de vuelta, con ceros a la izquierda.

IdcRecord _record({
  required String id,
  required EstadoRegistro estado,
  List<MotivoRevision> motivos = const <MotivoRevision>[],
  SyncStatus status = SyncStatus.pending,
  String nombre = 'María Ejemplo',
  String paterno = 'Pérez',
  String materno = 'López',
}) =>
    IdcRecord(
      id: id,
      jornadaId: 'jornada-test',
      nombre: nombre,
      paterno: paterno,
      materno: materno,
      fechaNacimiento: DateTime(1990, 5, 17),
      municipioInegi: '09001',
      filenameStem: id,
      filename: '$id.json',
      dedupeKey: 'dedupe-$id',
      createdAt: DateTime(2026, 12, 20, 10, 30),
      status: status,
      estado: estado,
      motivosRevision: motivos,
      curp: 'ABCD900517HDFXXXXX',
      claveElector: 'ABCDEFGHIJ1',
      numeroTelefonico: '5512345678',
      calle: 'Av. Siempre Viva',
      numeroDomicilio: '742',
      colonia: 'Centro',
      cp: '06000',
      seccion: '0123',
      municipio: 'Ciudad de México',
      referente: 'Juan Ejemplo',
      estadoNacimiento: 'Ciudad de México',
      vinculo: Vinculo.afiliado,
      origenCaptura: OrigenCaptura.galeria,
    );

List<String> _sheetTexts(String sheetXml) => RegExp(r'<t>([^<]*)</t>')
    .allMatches(sheetXml)
    .map((match) => match.group(1)!)
    .toList();

String _sheetXmlOf(List<int> xlsxBytes) {
  final archive = ZipDecoder().decodeBytes(xlsxBytes, verify: true);
  for (final file in archive.files) {
    if (file.name == 'xl/worksheets/sheet1.xml') {
      return utf8.decode(file.content as List<int>);
    }
  }
  throw StateError(
      'La hoja no está en el .xlsx: ${archive.files.map((f) => f.name)}');
}

void main() {
  group('BatchExcelRows', () {
    test('filas correctas desde registros sintéticos', () {
      final listo = _record(id: 'IDC-0001', estado: EstadoRegistro.listo);
      final revisar = _record(
        id: 'IDC-0002',
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[
          MotivoRevision.ocrBajaConfianza,
          MotivoRevision.seccionInvalida,
        ],
        status: SyncStatus.sent,
        nombre: 'Juan',
      );

      final rows = BatchExcelRows.fromEntries(<BatchEntry>[
        BatchEntry.fromRecord(listo),
        BatchEntry.fromRecord(revisar),
      ]);

      expect(rows, hasLength(2));
      expect(rows.first, hasLength(BatchExcelRows.headers.length));

      final first = rows.first;
      expect(first[0], 'IDC-0001'); // Folio
      expect(first[1], 'LISTO');
      expect(first[2], '');
      expect(first[3], 'María Ejemplo'); // Nombre(s)
      expect(first[4], 'Pérez');
      expect(first[5], 'López');
      expect(first[6], 'ABCD900517HDFXXXXX'); // CURP
      expect(first[7], 'ABCDEFGHIJ1'); // Clave de elector
      expect(first[8], 'Av. Siempre Viva, 742, Centro'); // Domicilio
      expect(first[9], 'Centro'); // Colonia
      expect(first[10], '06000'); // CP con ceros a la izquierda
      expect(first[11], '0123'); // Sección con ceros a la izquierda
      expect(first[12], 'Ciudad de México'); // Municipio
      expect(first[13], '09001'); // Clave INEGI
      expect(first[14], '1990-05-17'); // Fecha de nacimiento
      expect(first[15], 'Ciudad de México'); // Estado de nacimiento
      expect(first[16], '5512345678'); // Teléfono
      expect(first[17], 'Juan Ejemplo'); // Referente
      expect(first[18], 'afiliado'); // Vínculo
      expect(first[19], 'galeria'); // Origen
      expect(first[20], '2026-12-20T10:30:00.000');

      final second = rows.last;
      expect(second[0], 'IDC-0002');
      expect(second[1], 'REVISAR');
      expect(second[2], 'OCR_BAJA_CONFIANZA, SECCION_INVALIDA');
      expect(second[3], 'Juan');
    });
  });

  group('BatchExcelBackupWriter', () {
    test('archivo .xlsx real legible de vuelta con encabezados y valores',
        () async {
      final listo = _record(id: 'IDC-0001', estado: EstadoRegistro.listo);
      final rows = BatchExcelRows.fromEntries(<BatchEntry>[
        BatchEntry.fromRecord(listo),
      ]);

      final bytes = BatchExcelBackupWriter.encode(rows);
      // Firma ZIP de un .xlsx real (PK\x03\x04), no texto CSV.
      expect(bytes.sublist(0, 2), <int>[0x50, 0x4B]);
      expect(String.fromCharCodes(bytes), isNot(contains('Folio,Estado')));

      final directory = await Directory.systemTemp.createTemp('idc_xlsx_');
      addTearDown(() => directory.delete(recursive: true));
      final destination = File('${directory.path}/respaldo.xlsx');
      await BatchExcelBackupWriter.writeTo(
        rows: rows,
        destination: destination,
      );

      // Escritura atómica: queda el destino y ningún .tmp huérfano.
      expect(await destination.exists(), isTrue);
      final leftovers = directory
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.tmp'))
          .toList();
      expect(leftovers, isEmpty);

      final sheetXml = _sheetXmlOf(await destination.readAsBytes());
      expect(sheetXml, contains('<worksheet'));
      final texts = _sheetTexts(sheetXml);
      expect(texts.sublist(0, BatchExcelRows.headers.length),
          BatchExcelRows.headers);
      final dataRow = texts.sublist(BatchExcelRows.headers.length);
      expect(
          dataRow,
          containsAll(<String>[
            'IDC-0001',
            'LISTO',
            'María Ejemplo',
            '06000',
            '0123',
            '09001',
          ]));
      // Encabezados y valores en el orden de las columnas.
      expect(dataRow.first, 'IDC-0001');
      expect(dataRow[10], '06000');
      expect(dataRow[11], '0123');
    });

    test('el destino dentro del almacenamiento local se rechaza', () async {
      final directory = await Directory.systemTemp.createTemp('idc_xlsx_');
      addTearDown(() => directory.delete(recursive: true));
      final inside = File('${directory.path}/storage/respaldo.xlsx');

      await expectLater(
        BatchExcelBackupWriter.writeTo(
          rows: const <List<String>>[],
          destination: inside,
          protectedRoot: Directory('${directory.path}/storage'),
        ),
        throwsArgumentError,
      );
      expect(await inside.exists(), isFalse);
    });
  });
}
