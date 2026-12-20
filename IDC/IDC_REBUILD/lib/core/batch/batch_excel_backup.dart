import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import 'batch_mapper.dart'
    show
        BatchEntry,
        BatchSyncCheck,
        SentAckIndex; // Puerto/estado de envío (T09b2a6) y tipo de fila.
import '../models/idc_record.dart';

/// T09b2a5 — Constructor puro de filas del respaldo Excel.
///
/// Convierte cada [BatchEntry] del lote en una fila de texto en el orden
/// fijo de [BatchExcelBackup.headers]. Sin I/O, sin Flutter, sin paquete
/// Excel: la escritura `.xlsx` vive en [BatchExcelBackupWriter].
abstract final class BatchExcelRows {
  /// Encabezados en el orden exacto de las columnas del respaldo.
  static const headers = <String>[
    'Folio',
    'Estado',
    'Motivo(s) de revisión',
    'Nombre(s)',
    'Apellido paterno',
    'Apellido materno',
    'CURP',
    'Clave de elector',
    'Domicilio',
    'Colonia',
    'Código postal',
    'Sección',
    'Municipio',
    'Clave INEGI',
    'Fecha de nacimiento',
    'Estado de nacimiento',
    'Teléfono',
    'Referente',
    'Vínculo',
    'Origen',
    'Fecha de captura',
    // T09b2a6: dos columnas extra contra el puerto activo del respaldo.
    'Puerto',
    'Estado de envío en el puerto',
  ];

  /// Fila de un registro del lote. Todos los valores son texto; CP y
  /// sección (y la clave INEGI) se conservan como texto con ceros a la
  /// izquierda. Fecha de nacimiento `yyyy-MM-dd`; fecha de captura
  /// `yyyy-MM-ddTHH:mm:ss`.
  ///
  /// T09b2a6: [port] y [sendStatusLabel] son las dos columnas extra del
  /// respaldo enganchado. Sin puerto, la fila base de a5 deja ambas en
  /// blanco; el estado de envío se deriva de `syncCheckForPort` vía
  /// [fromEntries], nunca de un estado inventado aquí.
  static List<String> fromRecord(
    IdcRecord record, {
    String port = '',
    String sendStatusLabel = '',
  }) {
    final domicile = <String>[
      record.calle ?? '',
      record.numeroDomicilio ?? '',
      record.colonia ?? '',
    ].where((part) => part.trim().isNotEmpty).join(', ');

    return <String>[
      record.id,
      record.estado.code,
      record.motivosRevision.map((motivo) => motivo.code).join(', '),
      record.nombre,
      record.paterno,
      record.materno,
      record.curp ?? '',
      record.claveElector ?? '',
      domicile,
      record.colonia ?? '',
      record.cp ?? '',
      record.seccion ?? '',
      record.municipio ?? '',
      record.municipioInegi,
      _dateOnly(record.fechaNacimiento),
      record.estadoNacimiento ?? '',
      record.numeroTelefonico ?? '',
      record.referente ?? '',
      record.vinculo.name,
      record.origenCaptura.name,
      record.createdAt.toIso8601String(),
      port,
      sendStatusLabel,
    ];
  }

  /// Una fila por registro, en el orden recibido.
  ///
  /// T09b2a6: con [port] (índice de acuses), cada fila lleva el puerto
  /// (`portId`) y su estado de envío contra ese puerto:
  /// `syncCheckForPort` → al día / editado sin actualizar / sin enviar.
  /// Sin puerto, las dos columnas extra quedan en blanco (fila base a5).
  static List<List<String>> fromEntries(
    Iterable<BatchEntry> entries, {
    SentAckIndex? port,
  }) =>
      <List<String>>[
        for (final entry in entries)
          fromRecord(
            entry.record,
            port: port?.portId ?? '',
            sendStatusLabel: port == null
                ? ''
                : _sendStatusLabel(entry.syncCheckForPort(port)),
          ),
      ];

  /// Etiqueta legible del estado de envío contra un puerto (a6).
  static String _sendStatusLabel(BatchSyncCheck check) => switch (check) {
        BatchSyncCheck.enviadoAlDia => 'al día',
        BatchSyncCheck.enviadoEditadoSinActualizacion =>
          'editado sin actualizar',
        BatchSyncCheck.ninguna => 'sin enviar',
      };

  static String _dateOnly(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}

/// Escapa texto para XML: solo los caracteres que rompen el documento.
String _xmlEscape(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String _columnLetter(int index1Based) {
  var remaining = index1Based;
  var letters = '';
  while (remaining > 0) {
    final remainder = (remaining - 1) % 26;
    letters = String.fromCharCode(65 + remainder) + letters;
    remaining = (remaining - 1) ~/ 26;
  }
  return letters;
}

/// T09b2a5 — Escritor `.xlsx` real (OOXML) con escritura atómica.
///
/// `.xlsx` es un ZIP de partes XML (`[Content_Types].xml`, relaciones,
/// workbook y hoja con celdas de texto inline). Se construye con el
/// paquete `archive` ya presente en dependencias (el mismo de
/// `LocalBackupService`); no se agrega paquete Excel nuevo porque el
/// mantenido (`excel` 4.0.x) exige `archive ^3.6.1`, incompatible con el
/// `archive ^4.5.2` del proyecto. Nada de CSV disfrazado: el archivo es
/// un workbook OOXML legible por Excel y por esta misma suite.
///
/// Escritura atómica tmp+rename, como `LocalBackupService.exportTo`:
/// escribe `${destino}.<ts>.tmp`, renombra y borra el temporal si falla.
abstract final class BatchExcelBackupWriter {
  static const _contentTypes =
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>''';

  static const _packageRels =
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>''';

  static const _workbookRels =
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>''';

  static const _workbook =
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Registros" sheetId="1" r:id="rId1"/></sheets></workbook>''';

  /// Bytes `.xlsx` del respaldo: encabezados + [rows].
  static List<int> encode(List<List<String>> rows) {
    final archive = Archive()
      ..addFile(
        ArchiveFile.bytes('[Content_Types].xml', utf8.encode(_contentTypes)),
      )
      ..addFile(
        ArchiveFile.bytes('_rels/.rels', utf8.encode(_packageRels)),
      )
      ..addFile(
        ArchiveFile.bytes(
          'xl/_rels/workbook.xml.rels',
          utf8.encode(_workbookRels),
        ),
      )
      ..addFile(ArchiveFile.bytes('xl/workbook.xml', utf8.encode(_workbook)))
      ..addFile(
        ArchiveFile.bytes(
          'xl/worksheets/sheet1.xml',
          utf8.encode(
            _sheetXml(<List<String>>[BatchExcelRows.headers, ...rows]),
          ),
        ),
      );
    return ZipEncoder().encode(archive);
  }

  /// Escribe el respaldo atómicamente en [destination] (fuera de
  /// [protectedRoot] si se indica). Crea el directorio padre si falta.
  static Future<File> writeTo({
    required List<List<String>> rows,
    required File destination,
    Directory? protectedRoot,
  }) async {
    if (protectedRoot != null) {
      final rootPath = p.normalize(p.absolute(protectedRoot.path));
      final destinationPath = p.normalize(p.absolute(destination.path));
      if (p.isWithin(rootPath, destinationPath)) {
        throw ArgumentError(
          'El respaldo Excel debe guardarse fuera del almacenamiento local.',
        );
      }
    }

    final bytes = encode(rows);
    await destination.parent.create(recursive: true);
    final temporary = File(
      '${destination.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(destination.path);
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
    return destination;
  }

  static String _sheetXml(List<List<String>> rows) {
    final buffer = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n')
      ..write(
        '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>',
      );
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++) {
      final rowNumber = rowIndex + 1;
      buffer.write('<row r="$rowNumber">');
      final row = rows[rowIndex];
      for (var columnIndex = 0; columnIndex < row.length; columnIndex++) {
        final reference = '${_columnLetter(columnIndex + 1)}$rowNumber';
        final value = _xmlEscape(row[columnIndex]);
        buffer.write(
          '<c r="$reference" t="inlineStr"><is><t>$value</t></is></c>',
        );
      }
      buffer.write('</row>');
    }
    buffer.write('</sheetData></worksheet>');
    return buffer.toString();
  }
}
