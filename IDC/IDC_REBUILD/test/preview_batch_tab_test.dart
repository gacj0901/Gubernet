import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/batch/batch_excel_backup.dart';
import 'package:image/image.dart' as img;
import 'package:idc_rebuild/core/batch/batch_mapper.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:idc_rebuild/features/preview/preview_app.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';

// T09b2a — Pestaña Lote en `preview_app.dart` sobre el núcleo T09b1.
// Pruebas widget: SegmentedButton de filtros, puntito del mapper, palomita
// discreta (verde/amarilla/ninguna) según `syncConfigured`, tap que abre
// `CredentialFormPage` en lectura con Editar y edición de un enviado que
// vuelve amarilla al recargar el lote. Datos sintéticos, sin red ni captura.

IdcRecord _record({
  required String id,
  required EstadoRegistro estado,
  List<MotivoRevision> motivos = const <MotivoRevision>[],
  SyncStatus status = SyncStatus.pending,
  String nombre = 'Juan',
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
      createdAt: DateTime(2026, 12, 20, 10),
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
      seccion: '1234',
      municipio: 'Ciudad de México',
      referente: 'María Ejemplo',
      estadoNacimiento: 'Ciudad de México',
    );

BatchEntry _entry({
  required IdcRecord record,
  required SyncStatus status,
  String? sentCutPath,
}) =>
    BatchEntry(
      record: record,
      status: status,
      sentCutPath: sentCutPath,
    );

class _FakeBatchStore extends Fake implements FileStore {
  _FakeBatchStore(this._entries, {Directory? rootOverride})
      : _rootOverride = rootOverride;

  List<BatchEntry> _entries;
  final Directory? _rootOverride;

  int readBatchCalls = 0;
  int saveEditedRecordCalls = 0;
  int saveEditedSentRecordCalls = 0;
  int createPendingCalls = 0;
  IdcRecord? lastEdited;
  IdcRecord? lastCreated;

  @override
  StorageLayout get layout =>
      StorageLayout.forTesting(_rootOverride ?? Directory('IDC_BATCH_TEST'));

  @override
  Future<List<BatchEntry>> readBatch() async {
    readBatchCalls++;
    return List<BatchEntry>.unmodifiable(_entries);
  }

  @override
  Future<IdcRecord> saveEditedRecord(IdcRecord record) async {
    saveEditedRecordCalls++;
    lastEdited = record;
    // Mismo id, sigue pendiente (ahora con el texto editado).
    _entries = <BatchEntry>[
      for (final entry in _entries)
        if (entry.record.id == record.id)
          BatchEntry(
            record: record,
            status: entry.status,
            pendingPath: entry.pendingPath,
            sentCutPath: entry.sentCutPath,
          )
        else
          entry,
    ];
    return record;
  }

  // T09b2b: creación desde el formulario de captura. Si el id ya existe en
  // el fake (re-guardado tras edición), se reemplaza en vez de duplicar.
  @override
  Future<IdcRecord> createPending({
    required String jornadaId,
    required String nombre,
    required String paterno,
    required String materno,
    required DateTime fechaNacimiento,
    required String municipioInegi,
    String? curp,
    String? claveElector,
    String? sourceImagePath,
    String? numeroTelefonico,
    String? calle,
    String? numeroDomicilio,
    String? colonia,
    String? cp,
    String? seccion,
    String? municipio,
    String? referente,
    Vinculo vinculo = Vinculo.simpatizante,
    OrigenCaptura origenCaptura = OrigenCaptura.credencial,
  }) async {
    createPendingCalls++;
    final id = 'IDC-NEW-$createPendingCalls';
    final record = IdcRecord(
      id: id,
      jornadaId: jornadaId,
      nombre: nombre,
      paterno: paterno,
      materno: materno,
      fechaNacimiento: fechaNacimiento,
      municipioInegi: municipioInegi,
      filenameStem: id,
      filename: '$id.json',
      dedupeKey: 'dedupe-$id',
      createdAt: DateTime(2026, 12, 20),
      vinculo: vinculo,
      origenCaptura: origenCaptura,
      curp: curp,
      claveElector: claveElector,
      numeroTelefonico: numeroTelefonico,
      calle: calle,
      numeroDomicilio: numeroDomicilio,
      colonia: colonia,
      cp: cp,
      seccion: seccion,
      municipio: municipio,
      referente: referente,
    );
    lastCreated = record;
    _entries = <BatchEntry>[
      ..._entries,
      BatchEntry(record: record, status: SyncStatus.pending),
    ];
    return record;
  }

  @override
  Future<List<IdcRecord>> readAllPendingRecords() async =>
      <IdcRecord>[for (final entry in _entries) entry.record];

  @override
  Future<IdcRecord> saveEditedSentRecord(IdcRecord edited) async {
    saveEditedSentRecordCalls++;
    lastEdited = edited;
    // Semántica real de T09b1: la fila pasa sent → pending conservando el
    // acuse (sentCutPath); por eso la palomita vuelve amarilla.
    _entries = <BatchEntry>[
      for (final entry in _entries)
        if (entry.record.id == edited.id)
          BatchEntry(
            record: edited,
            status: SyncStatus.pending,
            pendingPath: entry.pendingPath,
            sentCutPath: entry.sentCutPath,
          )
        else
          entry,
    ];
    return edited;
  }
}

Future<void> _openBatchTab(WidgetTester tester, _FakeBatchStore store,
    {required bool syncConfigured,
    List<SentAckIndex> ports = const <SentAckIndex>[],
    Directory? excelBackupDirectory}) async {
  tester.view.physicalSize = const Size(1200, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PreviewIdcApp(
      leerOscuro: () async => true,
      store: store,
      syntheticImagePath: 'synthetic.png',
      syncConfigured: syncConfigured,
      ports: ports,
      excelBackupDirectory: excelBackupDirectory,
    ),
  );
  await tester.pump(const Duration(seconds: 2)); // T11a (f): splash
  await tester.pumpAndSettle();
  await tester.tap(find.text('Lote'));
  await tester.pumpAndSettle();
}

// T09b2a7: picker falso de la galería múltiple. Devuelve rutas sintéticas
// ya creadas y registra qué se le pidió (pickOne vs pickMany).
class _FakeGalleryPicker implements PreviewImagePicker {
  _FakeGalleryPicker(this._paths);
  final List<String> _paths;
  int pickManyCalls = 0;
  int pickOneCalls = 0;

  @override
  Future<List<String>> pickMany() async {
    pickManyCalls++;
    return List.unmodifiable(_paths);
  }

  @override
  Future<String?> pickOne() async {
    pickOneCalls++;
    return _paths.isEmpty ? null : _paths.first;
  }
}

// T09b2a7: abre la app en la pestaña Galería. La superficie amplia deja la
// rejilla de 3 columnas y el módulo Volver/Escanear dentro del viewport.
Future<void> _openGalleryTab(
  WidgetTester tester,
  _FakeBatchStore store,
  _FakeGalleryPicker picker,
) async {
  tester.view.physicalSize = const Size(1200, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PreviewIdcApp(
      leerOscuro: () async => true,
      store: store,
      syntheticImagePath: 'synthetic.png',
      syncConfigured: false,
      imagePicker: picker,
    ),
  );
  await tester.pump(const Duration(seconds: 2)); // T11a (f): splash
  await tester.pumpAndSettle();
  await tester.tap(find.text('Galería'));
  await tester.pumpAndSettle();
}

// T09b2a7: tres imágenes sintéticas mínimas (PNG válido de 1x1) para la
// rejilla; `Image.file` las decodifica sin tocar red ni captura real.
List<String> _galleryImagePaths(Directory dir) {
  // Credencial sintética mínima (mismo dibujo que createSyntheticPreviewFile,
  // 640x403): el pipeline la acepta igual que una foto tomada en la app.
  final canvas = img.Image(width: 640, height: 403);
  img.fill(canvas, color: img.ColorRgb8(238, 239, 233));
  img.drawRect(canvas,
      x1: 20,
      y1: 24,
      x2: 620,
      y2: 379,
      color: img.ColorRgb8(48, 61, 69),
      thickness: 8);
  img.drawRect(canvas,
      x1: 52,
      y1: 72,
      x2: 197,
      y2: 320,
      color: img.ColorRgb8(179, 185, 184),
      thickness: 5);
  for (final row in const [
    (230, 88, 570, 118),
    (230, 150, 540, 177),
    (230, 209, 500, 236),
    (230, 267, 410, 294)
  ]) {
    img.drawRect(canvas,
        x1: row.$1,
        y1: row.$2,
        x2: row.$3,
        y2: row.$4,
        color: img.ColorRgb8(180, 185, 180),
        thickness: 4);
  }
  final bytes = img.encodePng(canvas);
  return <String>[
    for (var i = 1; i <= 3; i++)
      () {
        final file = File('${dir.path}/galeria_$i.png');
        file.writeAsBytesSync(bytes, flush: true);
        return file.path;
      }(),
  ];
}

// T09b2b: abre la app de captura con el motor OCR sintético inyectado.
Future<void> _openCaptureFlow(
  WidgetTester tester,
  _FakeBatchStore store,
  _FakeCaptureOcrEngine ocr,
  String syntheticPath, {
  Directory? excelBackupDirectory,
}) async {
  tester.view.physicalSize = const Size(1200, 3200);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PreviewIdcApp(
      leerOscuro: () async => true,
      store: store,
      syntheticImagePath: syntheticPath,
      syncConfigured: false,
      ocrEngine: ocr,
      excelBackupDirectory: excelBackupDirectory,
    ),
  );
  await tester.pump(const Duration(seconds: 2)); // T11a (f): splash
  await tester.pumpAndSettle();
}

// T09b2b: motor OCR sintético del flujo de captura. Devuelve siempre la
// misma credencial ficticia en texto plano; el parser por zonas la lee
// igual que un OCR real, sin red ni captura.
class _FakeCaptureOcrEngine implements IOcrEngine {
  int calls = 0;

  @override
  Future<OcrRecognition> recognize(Uint8List image) async {
    calls++;
    const text = '''
APELLIDO PATERNO: SINTETICA
APELLIDO MATERNO: FICTICIA
NOMBRE: PRUEBA
FECHA DE NACIMIENTO: 10/04/1990
CURP: GOMS900410HDFZRS04
CLAVE DE ELECTOR: ABCDEFGHIJ12345678
DOMICILIO: CALLE PRUEBA 123 COL CENTRO CP 06000 CIUDAD DE MEXICO
SECCION: 1234
''';
    return OcrRecognition(
      blocks: <OcrTextBlock>[
        OcrTextBlock(text: text, confidence: 0.97),
      ],
      confidence: 0.97,
    );
  }
}

void _expectCheckKey(BatchSyncCheck check, {int times = 1}) {
  expect(
    find.byKey(ValueKey('batch-check-${check.name}')),
    findsNWidgets(times),
    reason: 'Se esperaba $times palomita(es) ${check.name}',
  );
}

void _expectDotKey(BatchDot dot, {int times = 1}) {
  expect(
    find.byKey(ValueKey('batch-dot-${dot.name}')),
    findsNWidgets(times),
    reason: 'Se esperaba $times puntito(s) ${dot.name}',
  );
}

// T09b2a6: lectura de vuelta del respaldo generado por el widget. Decodifica
// el ZIP, extrae la hoja y devuelve sus textos en orden (encabezados + filas).
// OJO: testWidgets corre en zona fake-async; los futuros reales de dart:io
// no se completan ahí. Por eso las lecturas del cuerpo usan APIs síncronas
// y la creación/borrado de temporales va con tester.runAsync.
List<String> _excelTexts(File file) {
  final bytes = file.readAsBytesSync();
  final archive = ZipDecoder().decodeBytes(bytes, verify: true);
  for (final entry in archive.files) {
    if (entry.name == 'xl/worksheets/sheet1.xml') {
      final xml = utf8.decode(entry.content as List<int>);
      return RegExp(r'<t>([^<]*)</t>')
          .allMatches(xml)
          .map((match) => match.group(1)!)
          .toList();
    }
  }
  throw StateError('La hoja no está en el respaldo: ${archive.files}');
}

// Temporal real para el respaldo de a6. Se crea con runAsync (I/O real)
// y se borra al final del test, también en zona real.
Future<Directory> _excelTempDir(WidgetTester tester) async {
  late Directory dir;
  await tester.runAsync(() async {
    dir = await Directory.systemTemp.createTemp('idc_a6_');
  });
  addTearDown(() async {
    await tester.runAsync(() async {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    });
  });
  return dir;
}

// Drena la I/O real del respaldo: el guardado entra en la zona fake-async
// de testWidgets, pero dart:io completo sus futuros en la zona real. Se
// alterna pump (fake, procesa animaciones/setState) con runAsync (real,
// deja avanzar la escritura del archivo) hasta que [condition] se cumple
// o agota los intentos. Sin esto, pumpAndSettle se cuelga o el archivo
// nunca llega a disco dentro del test.
Future<void> _drainExcelIo(
  WidgetTester tester,
  bool Function() condition, {
  String reason = 'la I/O real del respaldo no avanzó',
}) async {
  for (var attempt = 0; attempt < 40; attempt++) {
    if (condition()) return;
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
  }
  await tester.pumpAndSettle();
  if (!condition()) {
    fail('$reason (40 intentos de drenaje agotados)');
  }
}

void main() {
  testWidgets(
      'SegmentedButton Interno / Enviados cambia la lista visible y el conteo',
      (tester) async {
    final listo = _record(id: 'IDC-P1', estado: EstadoRegistro.listo);
    final revisar = _record(
      id: 'IDC-R1',
      estado: EstadoRegistro.revisar,
      motivos: const <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
    );
    final enviado = _record(
      id: 'IDC-S1',
      estado: EstadoRegistro.listo,
      status: SyncStatus.sent,
    );
    final store = _FakeBatchStore(<BatchEntry>[
      _entry(record: listo, status: SyncStatus.pending),
      _entry(record: revisar, status: SyncStatus.pending),
      _entry(
        record: enviado,
        status: SyncStatus.sent,
        sentCutPath: 'CORTE_TEST/IDC-S1.json',
      ),
    ]);
    await _openBatchTab(tester, store, syncConfigured: false);

    // Conteo resumen arriba del lote: 2 internos, 1 enviado.
    expect(tester.widget<Text>(find.byKey(const ValueKey('batch-counts'))).data,
        'Internos 2 · Enviados 1');

    // Interno (default): solo pending. El título incluye estado y status.
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-P1')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-R1')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-S1')), findsNothing);
    expect(find.text('Todos'), findsNothing);
    expect(find.text('Sin enviar'), findsNothing);

    await tester.tap(find.text('Enviados'));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-P1')), findsNothing);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-R1')), findsNothing);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-S1')), findsOneWidget);

    await tester.tap(find.text('Interno'));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-P1')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-S1')), findsNothing);
  });

  testWidgets('puntitos y palomitas según el mapper con syncConfigured',
      (tester) async {
    final listo = _record(id: 'IDC-P1', estado: EstadoRegistro.listo);
    final revisar = _record(
      id: 'IDC-R1',
      estado: EstadoRegistro.revisar,
      motivos: const <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
    );
    final pendienteEditado =
        _record(id: 'IDC-E1', estado: EstadoRegistro.pendiente);
    final enviado = _record(
      id: 'IDC-S1',
      estado: EstadoRegistro.listo,
      status: SyncStatus.sent,
    );
    final store = _FakeBatchStore(<BatchEntry>[
      _entry(record: listo, status: SyncStatus.pending),
      _entry(record: revisar, status: SyncStatus.pending),
      // Editado tras envío: fila pending con acuse → amarilla.
      _entry(
        record: pendienteEditado,
        status: SyncStatus.pending,
        sentCutPath: 'CORTE_TEST/IDC-E1.json',
      ),
      // Enviado al día con acuse → verde.
      _entry(
        record: enviado,
        status: SyncStatus.sent,
        sentCutPath: 'CORTE_TEST/IDC-S1.json',
      ),
    ]);
    await _openBatchTab(tester, store, syncConfigured: true);

    // Puntitos del mapper sobre Interno (pending): listo ×1 (IDC-P1),
    // revisar ×1, pendiente ×1 (IDC-E1). IDC-S1 vive en Enviados.
    _expectDotKey(BatchDot.listo, times: 1);
    _expectDotKey(BatchDot.revisar, times: 1);
    _expectDotKey(BatchDot.pendiente, times: 1);

    // Palomitas en Interno: amarilla solo el editado; ninguna en los dos
    // sin acuse. La verde vive en Enviados.
    _expectCheckKey(BatchSyncCheck.enviadoEditadoSinActualizacion, times: 1);
    _expectCheckKey(BatchSyncCheck.ninguna, times: 2);
    expect(
      find.byKey(const ValueKey('batch-check-enviadoAlDia')),
      findsNothing,
    );

    await tester.tap(find.text('Enviados'));
    await tester.pumpAndSettle();

    // En Enviados: puntito listo ×1 (IDC-S1) y palomita verde al día.
    _expectDotKey(BatchDot.listo, times: 1);
    _expectDotKey(BatchDot.revisar, times: 0);
    _expectDotKey(BatchDot.pendiente, times: 0);
    _expectCheckKey(BatchSyncCheck.enviadoAlDia, times: 1);
    _expectCheckKey(BatchSyncCheck.enviadoEditadoSinActualizacion, times: 0);
    _expectCheckKey(BatchSyncCheck.ninguna, times: 0);

    // Icono discreto + color según el tipo.
    final greenCheck = tester.widget<Icon>(
      find.byKey(const ValueKey('batch-check-enviadoAlDia')),
    );
    expect(greenCheck.icon, Icons.check);
    expect(greenCheck.color, IdcTokens.listoOscuro);

    await tester.tap(find.text('Interno'));
    await tester.pumpAndSettle();
    final amberCheck = tester.widget<Icon>(
      find.byKey(const ValueKey('batch-check-enviadoEditadoSinActualizacion')),
    );
    expect(amberCheck.icon, Icons.check);
    expect(amberCheck.color, IdcTokens.revisarOscuro);
    // T11d: la palomita ausente no pinta icono (hueco discreto).
    expect(find.byType(Icon), findsWidgets);
    expect(
      tester.getSize(find.byKey(const ValueKey('batch-check-ninguna')).first),
      const Size(14, 14),
    );
  });

  testWidgets('sin syncConfigured no hay palomita visible (todo ninguna)',
      (tester) async {
    final enviado = _record(
      id: 'IDC-S1',
      estado: EstadoRegistro.listo,
      status: SyncStatus.sent,
    );
    final store = _FakeBatchStore(<BatchEntry>[
      _entry(
        record: enviado,
        status: SyncStatus.sent,
        sentCutPath: 'CORTE_TEST/IDC-S1.json',
      ),
    ]);
    await _openBatchTab(tester, store, syncConfigured: false);

    // T09b2a4: sin puertos configurados no aparece el selector y el
    // comportamiento heredado queda igual.
    expect(
      find.byKey(const ValueKey('batch-port-selector')),
      findsNothing,
    );

    // Sin `syncConfigured` el enviado al día no muestra palomita: al abrir
    // Enviados se ve `ninguna` y nunca la verde.
    await tester.tap(find.text('Enviados'));
    await tester.pumpAndSettle();

    _expectCheckKey(BatchSyncCheck.ninguna, times: 1);
    expect(
      find.byKey(const ValueKey('batch-check-enviadoAlDia')),
      findsNothing,
    );
  });

  testWidgets(
      'tap en un registro abre CredentialFormPage en lectura con Editar',
      (tester) async {
    final pendiente = _record(id: 'IDC-P1', estado: EstadoRegistro.listo);
    final store = _FakeBatchStore(<BatchEntry>[
      _entry(record: pendiente, status: SyncStatus.pending),
    ]);
    await _openBatchTab(tester, store, syncConfigured: false);

    await tester.tap(find.byKey(const ValueKey('batch-entry-title-IDC-P1')));
    await tester.pumpAndSettle();

    expect(find.text('Formulario de credencial'), findsOneWidget);
    expect(find.text('Editar'), findsOneWidget);
    final nombreField = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombreField.enabled, isFalse, reason: 'Abre en lectura');
    expect(find.text('Identidad'), findsOneWidget);

    // Editar habilita el campo.
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    final nombreAfter = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombreAfter.enabled, isTrue);

    // Volver: recarga el lote.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-P1')), findsOneWidget);
    expect(store.readBatchCalls, greaterThanOrEqualTo(2));
  });

  testWidgets(
      'editar un enviado (saveEditedSentRecord) recarga y vuelve amarillo',
      (tester) async {
    final enviado = _record(
      id: 'IDC-S1',
      estado: EstadoRegistro.listo,
      status: SyncStatus.sent,
      nombre: 'Juan',
    );
    final store = _FakeBatchStore(<BatchEntry>[
      _entry(
        record: enviado,
        status: SyncStatus.sent,
        sentCutPath: 'CORTE_TEST/IDC-S1.json',
      ),
    ]);
    await _openBatchTab(tester, store, syncConfigured: true);

    // La fila sent vive en Enviados; arranca verde (enviado al día).
    await tester.tap(find.text('Enviados'));
    await tester.pumpAndSettle();
    _expectCheckKey(BatchSyncCheck.enviadoAlDia, times: 1);

    await tester.tap(find.byKey(const ValueKey('batch-entry-title-IDC-S1')));
    await tester.pumpAndSettle();
    expect(find.text('Formulario de credencial'), findsOneWidget);

    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('field-nombre')),
      'Juan Carlos',
    );
    final guardar = find.text('Guardar local');
    await tester.ensureVisible(guardar);
    await tester.tap(guardar);
    await tester.pumpAndSettle();

    // El guardado usó la ruta de enviado, no la de pendiente.
    expect(store.saveEditedSentRecordCalls, 1);
    expect(store.saveEditedRecordCalls, 0);
    expect(store.lastEdited?.nombre, 'Juan Carlos');

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Al volver se recargó el lote y la fila quedó pending con acuse:
    // vuelve a Interno con palomita amarilla (ya no verde en Enviados).
    expect(store.readBatchCalls, greaterThanOrEqualTo(2));
    await tester.tap(find.text('Interno'));
    await tester.pumpAndSettle();
    _expectCheckKey(BatchSyncCheck.enviadoEditadoSinActualizacion, times: 1);
    expect(
      find.byKey(const ValueKey('batch-check-enviadoAlDia')),
      findsNothing,
    );
  });

  testWidgets(
      'guardar una edición pendiente usa saveEditedRecord y no la de enviado',
      (tester) async {
    final pendiente = _record(
      id: 'IDC-P1',
      estado: EstadoRegistro.listo,
      nombre: 'Juan',
    );
    final store = _FakeBatchStore(<BatchEntry>[
      _entry(record: pendiente, status: SyncStatus.pending),
    ]);
    await _openBatchTab(tester, store, syncConfigured: false);

    await tester.tap(find.byKey(const ValueKey('batch-entry-title-IDC-P1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('field-nombre')),
      'Juan Pablo',
    );
    final guardar = find.text('Guardar local');
    await tester.ensureVisible(guardar);
    await tester.tap(guardar);
    await tester.pumpAndSettle();

    expect(store.saveEditedRecordCalls, 1);
    expect(store.saveEditedSentRecordCalls, 0);
    expect(store.lastEdited?.nombre, 'Juan Pablo');
  });

  testWidgets('selector de puerto mueve palomita, filtro y conteo',
      (tester) async {
    final r1 = _record(id: 'IDC-A1', estado: EstadoRegistro.listo);
    final r2 = _record(id: 'IDC-A2', estado: EstadoRegistro.listo);
    final r3 = _record(id: 'IDC-A3', estado: EstadoRegistro.listo);

    // Puerto A: r1 y r2 verdes, r3 amarilla (acuse de otra versión).
    // Puerto B: solo r1 verde; r2 amarilla, r3 sin acuse.
    final puertoA = SentAckIndex(
      portId: 'puerto-a',
      label: 'Puerto A',
      hashesByRecordId: <String, String>{
        r1.id: BatchMapper.recordHash(r1),
        r2.id: BatchMapper.recordHash(r2),
        r3.id: 'hash-de-otra-version',
      },
    );
    final puertoB = SentAckIndex(
      portId: 'puerto-b',
      label: 'Puerto B',
      hashesByRecordId: <String, String>{
        r1.id: BatchMapper.recordHash(r1),
        r2.id: 'hash-de-otra-version',
      },
    );

    final store = _FakeBatchStore(<BatchEntry>[
      _entry(record: r1, status: SyncStatus.pending),
      _entry(record: r2, status: SyncStatus.pending),
      _entry(record: r3, status: SyncStatus.pending),
    ]);
    await _openBatchTab(
      tester,
      store,
      syncConfigured: false,
      ports: <SentAckIndex>[puertoA, puertoB],
    );

    // Con puertos aparece el selector, con la etiqueta del primero.
    expect(
      find.byKey(const ValueKey('batch-port-selector')),
      findsOneWidget,
    );
    expect(find.text('Puerto A'), findsOneWidget);

    // Puerto A por defecto: 1 interno (r3 amarilla), 2 enviados (verdes).
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('batch-counts'))).data,
      'Internos 1 · Enviados 2',
    );
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A1')), findsNothing);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A2')), findsNothing);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A3')), findsOneWidget);
    _expectCheckKey(BatchSyncCheck.enviadoEditadoSinActualizacion, times: 1);

    // Enviados en A: los dos verdes.
    await tester.tap(find.text('Enviados'));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A1')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A2')), findsOneWidget);
    _expectCheckKey(BatchSyncCheck.enviadoAlDia, times: 2);

    // Cambiar a Puerto B: el filtro Enviados se relee contra B (solo r1
    // verde) y el conteo se mueve.
    await tester.tap(find.byKey(const ValueKey('batch-port-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puerto B').last);
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const ValueKey('batch-counts'))).data,
      'Internos 2 · Enviados 1',
    );
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A1')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A2')), findsNothing);
    _expectCheckKey(BatchSyncCheck.enviadoAlDia, times: 1);

    // Interno en B: r2 amarilla + r3 sin acuse.
    await tester.tap(find.text('Interno'));
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A2')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-A3')), findsOneWidget);
    _expectCheckKey(BatchSyncCheck.enviadoEditadoSinActualizacion, times: 1);
    _expectCheckKey(BatchSyncCheck.ninguna, times: 1);
  });

  // ── T09b2a6: enganche del respaldo Excel ──────────────────────────────
  // Tras cada guardado (edición pendiente/enviado o creación) se regenera
  // el respaldo completo del puerto activo; cambiar de puerto regenera el
  // archivo de ese puerto. Un fallo de escritura conserva el registro.
  //
  // Nota: los testWidgets corren en zona fake-async; el guardado del widget
  // dispara I/O real (dart:io). Se espera con tester.runAsync tras el tap
  // para que los futuros reales (respaldo completo) se completen.

  testWidgets('editar pendiente crea respaldo_local.xlsx con la fila editada',
      (tester) async {
    final backupDir = await _excelTempDir(tester);
    final pendiente = _record(id: 'IDC-P1', estado: EstadoRegistro.listo);
    final store = _FakeBatchStore(
      <BatchEntry>[_entry(record: pendiente, status: SyncStatus.pending)],
      rootOverride: Directory('${backupDir.path}/storage'),
    );
    await _openBatchTab(
      tester,
      store,
      syncConfigured: false,
      excelBackupDirectory: backupDir,
    );

    await tester.tap(find.byKey(const ValueKey('batch-entry-title-IDC-P1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('field-nombre')), 'Editado');
    final guardar = find.text('Guardar local');
    await tester.ensureVisible(guardar);
    await tester.pumpAndSettle();
    await tester.tap(guardar);
    await _drainExcelIo(
      tester,
      () => File('${backupDir.path}/respaldo_local.xlsx').existsSync(),
      reason: 'respaldo_local.xlsx no se creó tras el primer guardado',
    );
    await tester.pumpAndSettle();

    expect(store.saveEditedRecordCalls, 1);

    // Sin puertos: archivo local con encabezados (incl. columnas extra en
    // blanco) y la fila ya editada, sin duplicar.
    final file = File('${backupDir.path}/respaldo_local.xlsx');
    expect(file.existsSync(), isTrue);
    final texts = _excelTexts(file);
    expect(texts.sublist(0, BatchExcelRows.headers.length),
        BatchExcelRows.headers);
    expect(texts.where((text) => text == 'IDC-P1'), hasLength(1));
    expect(texts, contains('Editado'));
    expect(texts, isNot(contains('Juan')));

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Volver a editar y guardar de nuevo: misma fila, actualizada.
    await tester.tap(find.byKey(const ValueKey('batch-entry-title-IDC-P1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('field-nombre')), 'Reeditado');
    final guardar2 = find.text('Guardar local');
    await tester.ensureVisible(guardar2);
    await tester.pumpAndSettle();
    await tester.tap(guardar2);
    await _drainExcelIo(
      tester,
      () {
        if (!File('${backupDir.path}/respaldo_local.xlsx').existsSync()) {
          return false;
        }
        return _excelTexts(file).contains('Reeditado');
      },
      reason: 'respaldo_local.xlsx no reflejó la segunda edición',
    );
    await tester.pumpAndSettle();

    expect(store.saveEditedRecordCalls, 2);
    final texts2 = _excelTexts(file);
    expect(texts2.where((text) => text == 'IDC-P1'), hasLength(1));
    expect(texts2, contains('Reeditado'));
    expect(texts2, isNot(contains('Editado')));
    expect(
      backupDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((candidate) => candidate.path.endsWith('.tmp')),
      isEmpty,
      reason: 'Sin temporales huérfanos tras la escritura atómica',
    );
  });

  testWidgets('cambiar de puerto crea el respaldo de ese puerto con su estado',
      (tester) async {
    final backupDir = await _excelTempDir(tester);
    final r1 = _record(id: 'IDC-A1', estado: EstadoRegistro.listo);
    final r2 = _record(id: 'IDC-A2', estado: EstadoRegistro.listo);
    // Puerto A: r1 al día, r2 editado. Puerto B: r1 al día, r2 sin enviar.
    final puertoA = SentAckIndex(
      portId: 'puerto-a',
      label: 'Puerto A',
      hashesByRecordId: <String, String>{
        r1.id: BatchMapper.recordHash(r1),
        r2.id: 'hash-de-otra-version',
      },
    );
    final puertoB = SentAckIndex(
      portId: 'puerto-b',
      label: 'Puerto B',
      hashesByRecordId: <String, String>{
        r1.id: BatchMapper.recordHash(r1),
      },
    );
    final store = _FakeBatchStore(
      <BatchEntry>[
        _entry(record: r1, status: SyncStatus.pending),
        _entry(record: r2, status: SyncStatus.pending),
      ],
      rootOverride: Directory('${backupDir.path}/storage'),
    );
    await _openBatchTab(
      tester,
      store,
      syncConfigured: false,
      ports: <SentAckIndex>[puertoA, puertoB],
      excelBackupDirectory: backupDir,
    );

    // Sin guardado previo no hay archivo todavía.
    expect(
        File('${backupDir.path}/respaldo_puerto-a.xlsx').existsSync(), isFalse);

    await tester.tap(find.byKey(const ValueKey('batch-port-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puerto B').last);
    await _drainExcelIo(
      tester,
      () => File('${backupDir.path}/respaldo_puerto-b.xlsx').existsSync(),
      reason: 'respaldo_puerto-b.xlsx no se creó al cambiar a Puerto B',
    );
    await tester.pumpAndSettle();

    final fileB = File('${backupDir.path}/respaldo_puerto-b.xlsx');
    expect(fileB.existsSync(), isTrue);
    final textsB = _excelTexts(fileB);
    expect(textsB.sublist(0, 2), <String>['Folio', 'Estado']);
    expect(textsB.sublist(textsB.length - 2),
        <String>['puerto-b', 'sin enviar']); // r2 contra B
    expect(textsB, containsAll(<String>['puerto-b', 'al día']));
    expect(
        File('${backupDir.path}/respaldo_puerto-a.xlsx').existsSync(), isFalse);

    // Y de vuelta a A: se crea su archivo con r2 editado sin actualizar.
    await tester.tap(find.byKey(const ValueKey('batch-port-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Puerto A').last);
    await _drainExcelIo(
      tester,
      () => File('${backupDir.path}/respaldo_puerto-a.xlsx').existsSync(),
      reason: 'respaldo_puerto-a.xlsx no se creó al volver a Puerto A',
    );
    await tester.pumpAndSettle();

    final fileA = File('${backupDir.path}/respaldo_puerto-a.xlsx');
    expect(fileA.existsSync(), isTrue);
    final textsA = _excelTexts(fileA);
    expect(textsA.sublist(textsA.length - 2),
        <String>['puerto-a', 'editado sin actualizar']); // r2 contra A
    expect(textsA, containsAll(<String>['puerto-a', 'al día']));
  });

  testWidgets('fallo de escritura conserva el registro y marca el error',
      (tester) async {
    final backupDir = await _excelTempDir(tester);
    // Directorio destino obstruido por un ARCHIVO: la escritura del tmp
    // (dentro de ese directorio) falla, pero el guardado local manda.
    final blocker = File('${backupDir.path}/bloqueo');
    blocker.writeAsStringSync('no es un directorio');
    final pendiente = _record(id: 'IDC-P1', estado: EstadoRegistro.listo);
    final store = _FakeBatchStore(
      <BatchEntry>[_entry(record: pendiente, status: SyncStatus.pending)],
      rootOverride: Directory('${backupDir.path}/storage'),
    );
    await _openBatchTab(
      tester,
      store,
      syncConfigured: false,
      excelBackupDirectory: Directory(blocker.path),
    );

    await tester.tap(find.byKey(const ValueKey('batch-entry-title-IDC-P1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('field-nombre')), 'Guardado');
    final guardar = find.text('Guardar local');
    await tester.ensureVisible(guardar);
    await tester.pumpAndSettle();
    await tester.tap(guardar);
    await _drainExcelIo(
      tester,
      () => store.saveEditedRecordCalls == 1,
      reason: 'el error del respaldo no se marcó tras el guardado',
    );
    await tester.pumpAndSettle();

    // El guardado local ocurrió igualmente.
    expect(store.saveEditedRecordCalls, 1);
    expect(store.lastEdited?.nombre, 'Guardado');

    // Al volver se recargó el lote: el registro sigue ahí...
    await tester.pageBack();
    await tester.pumpAndSettle();
    // Ya en la pestaña Lote visible: drena hasta que la regeneración
    // fallida marque el error (la I/O real sigue viva tras el pop).
    await _drainExcelIo(
      tester,
      () =>
          find.byKey(const ValueKey('batch-excel-error')).evaluate().isNotEmpty,
      reason: 'la tarjeta de error del respaldo no apareció al volver al lote',
    );
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('batch-entry-title-IDC-P1')), findsOneWidget);
    // ...y el fallo del respaldo quedó marcado, sin perder el registro.
    expect(find.byKey(const ValueKey('batch-excel-error')), findsOneWidget);
    expect(find.text('Respaldo Excel sin actualizar'), findsOneWidget);
  });

  // ── T09b2a7: galería múltiple (interfaz aprobada 2026-12-19) ──────────
  // Rejilla de 3, miniaturas con radio 8; seleccionada con filo naranja y
  // número de orden en círculo naranja; contador en mono arriba; módulo
  // Volver / Escanear(n), apagado sin selección. La selección entra en
  // orden al mismo pipeline de captura (revisión digitalizada → ficha).

  testWidgets(
      'seleccionar marca orden y contador; Escanear(n) se apaga '
      'sin selección', (tester) async {
    final dir = await _excelTempDir(tester);
    final paths = _galleryImagePaths(dir);
    final picker = _FakeGalleryPicker(paths);
    final store = _FakeBatchStore(const <BatchEntry>[]);
    await _openGalleryTab(tester, store, picker);

    // Rejilla de 3 disponible (vacía hasta elegir imágenes) y módulo
    // abajo: Volver + Escanear(0) apagado.
    final gridBefore = find.byKey(const ValueKey('gallery-grid'));
    expect(gridBefore, findsNothing);
    expect(find.text('Sin imágenes seleccionadas'), findsOneWidget);
    await tester.tap(find.text('Seleccionar imágenes'));
    await tester.pumpAndSettle();
    expect(picker.pickManyCalls, 1);
    expect(find.byKey(ValueKey('gallery-grid')), findsOneWidget);
    expect(find.byKey(const ValueKey('gallery-count')), findsOneWidget);
    expect(find.text('GALERÍA 3 · 0 MARCADAS'), findsOneWidget);
    // Sin selección, Escanear(n) está apagado (IdcPrimaryButton).
    final scanButton = tester.widget<IdcPrimaryButton>(
      find.byKey(const ValueKey('gallery-scan')),
    );
    expect(scanButton.onPressed, isNull);
    expect(find.text('Escanear (0)'), findsOneWidget);

    // Toca la tercera y luego la primera: orden 1 = tercera, 2 = primera.
    await tester.tap(find.byKey(const ValueKey('gallery-item-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gallery-item-0')));
    await tester.pumpAndSettle();

    expect(find.text('GALERÍA 3 · 2 MARCADAS'), findsOneWidget);
    expect(find.text('Escanear (2)'), findsOneWidget);
    final order2 = tester.widget<Container>(
      find.byKey(const ValueKey('gallery-order-2')),
    );
    expect(
        (find.text('1').evaluate().toList().single.widget as Text).data, '1');
    expect(order2.decoration, isA<BoxDecoration>());
    final order0 = tester.widget<Container>(
      find.byKey(const ValueKey('gallery-order-0')),
    );
    expect(order0.decoration, isA<BoxDecoration>());
    expect(find.byKey(const ValueKey('gallery-order-1')), findsNothing);
    // Escanear(n) encendido con selección.
    expect(
      tester
          .widget<IdcPrimaryButton>(find.byKey(const ValueKey('gallery-scan')))
          .onPressed,
      isNotNull,
    );

    // Desmarcar la tercera quita su orden; la primera marcada queda con 1.
    await tester.tap(find.byKey(const ValueKey('gallery-item-2')));
    await tester.pumpAndSettle();
    expect(find.text('GALERÍA 3 · 1 MARCADAS'), findsOneWidget);
    expect(find.text('Escanear (1)'), findsOneWidget);
    expect(
      (find.text('1').evaluate().toList().single.widget as Text).data,
      '1',
    );
  });

  testWidgets('la selección llega al pipeline en orden', (tester) async {
    final dir = await _excelTempDir(tester);
    final paths = _galleryImagePaths(dir);
    final picker = _FakeGalleryPicker(paths);
    final store = _FakeBatchStore(const <BatchEntry>[]);
    await _openGalleryTab(tester, store, picker);

    await tester.tap(find.text('Seleccionar imágenes'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('gallery-item-2')), findsOneWidget);

    // Marca en orden inverso: primero la tercera, luego la primera.
    await tester.tap(find.byKey(const ValueKey('gallery-item-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('gallery-item-0')));
    await tester.pumpAndSettle();
    expect(find.text('Escanear (2)'), findsOneWidget);

    // Escanear abre la PRIMERA marcada (item-2, marcada en orden 1) en el
    // mismo pipeline: revisión digitalizada con su botón de aceptación.
    // T11b: sin título de paso; la llegada al pipeline es que el botón de
    // aceptación se monte tras preparar la imagen.
    await tester.tap(find.byKey(const ValueKey('gallery-scan')));
    await tester.pump();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      if (find.text('Aceptar').evaluate().isNotEmpty) break;
    }
    // Sin pumpAndSettle: la página en carga muestra spinner animado.
    await tester.pump(const Duration(milliseconds: 50));
    if (find
        .text('No se pudo digitalizar esta imagen.')
        .evaluate()
        .isNotEmpty) {
      fail('la revisión no preparó la primera imagen marcada');
    }
    expect(find.text('Aceptar'), findsOneWidget);
    // Sin tocar lote/Excel/envío en esta tarjeta: la revisión no guardó.
    expect(store.readBatchCalls, 1); // solo initState
  });

  // ── T09b2b: flujo de captura preview → formulario → Guardar local ──────
  // El OCR sintético devuelve el nombre en mayúsculas; la expectativa de
  // prellenado es ese valor OCR (`PRUEBA`), no una normalización supuesta.

  testWidgets('preview aceptada abre CredentialFormPage prellenada sin Enviar',
      (tester) async {
    final backupDir = await _excelTempDir(tester);
    final syntheticPath = _galleryImagePaths(backupDir).first;
    final store = _FakeBatchStore(
      const <BatchEntry>[],
      rootOverride: Directory('${backupDir.path}/storage'),
    );
    final ocr = _FakeCaptureOcrEngine();
    await _openCaptureFlow(
      tester,
      store,
      ocr,
      syntheticPath,
      excelBackupDirectory: backupDir,
    );

    await tester.tap(find.text('Usar archivo de imagen sintético'));
    await tester.pump();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      if (find.text('Aceptar').evaluate().isNotEmpty) break;
    }
    await tester.tap(find.text('Aceptar'));
    await tester.pump();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      if (find.byKey(const Key('field-nombre')).evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Formulario de credencial'), findsOneWidget);
    final nombreField = tester.widget<TextField>(
      find.byKey(const Key('field-nombre')),
    );
    expect(nombreField.controller?.text, 'PRUEBA');
    // T11c: en lectura solo hay Editar; «Guardar local» aparece al editar.
    await tester.ensureVisible(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Guardar local'));
    await tester.pumpAndSettle();
    expect(find.text('Guardar local'), findsOneWidget);
    expect(find.textContaining('Enviar'), findsNothing);
    // Textos propios de la antigua PreviewFormPage: ya no deben aparecer.
    expect(find.text('Revisión'), findsNothing);
    expect(find.text('Tu resultado'), findsNothing);
    expect(ocr.calls, 1);
    expect(store.createPendingCalls, 0);
    expect(store.saveEditedRecordCalls, 0);
  });

  testWidgets(
      'Guardar local deja el registro en Interno con puntito y regenera '
      'respaldo_local.xlsx', (tester) async {
    final backupDir = await _excelTempDir(tester);
    final syntheticPath = _galleryImagePaths(backupDir).first;
    final store = _FakeBatchStore(
      const <BatchEntry>[],
      rootOverride: Directory('${backupDir.path}/storage'),
    );
    final ocr = _FakeCaptureOcrEngine();
    await _openCaptureFlow(
      tester,
      store,
      ocr,
      syntheticPath,
      excelBackupDirectory: backupDir,
    );

    await tester.tap(find.text('Usar archivo de imagen sintético'));
    await tester.pump();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      if (find.text('Aceptar').evaluate().isNotEmpty) break;
    }
    await tester.tap(find.text('Aceptar'));
    await tester.pump();
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      if (find.byKey(const Key('field-nombre')).evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 50));

    // T11c: lectura → Editar habilita y muestra «Guardar local».
    await tester.ensureVisible(find.text('Editar'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Editar'));
    await tester.pumpAndSettle();
    final guardar = find.text('Guardar local');
    await tester.ensureVisible(guardar);
    await tester.pumpAndSettle();
    await tester.tap(guardar);
    final excelFile = File('${backupDir.path}/respaldo_local.xlsx');
    await _drainExcelIo(
      tester,
      () => excelFile.existsSync() && store.createPendingCalls == 1,
      reason: 'respaldo_local.xlsx no se regeneró tras Guardar local',
    );
    // El formulario cerrado no hace pop tras guardar: se vuelve con la
    // flecha y el lote se refresca tras cerrar la ruta. Se espera el título
    // real del lote (patrón ya usado en este expediente tras pageBack),
    // alternando zona fake y real hasta que la fila creada aparezca.
    await tester.pageBack();
    await _drainExcelIo(
      tester,
      () => find
          .byKey(const ValueKey('batch-entry-title-IDC-NEW-1'))
          .evaluate()
          .isNotEmpty,
      reason: 'la fila IDC-NEW-1 no apareció en el lote tras guardar',
    );
    await tester.pumpAndSettle();

    expect(store.createPendingCalls, 1);
    expect(store.lastCreated?.nombre, 'PRUEBA');
    expect(find.byKey(const ValueKey('batch-entry-title-IDC-NEW-1')),
        findsOneWidget);
    expect(find.text('Interno'), findsOneWidget);
    // La fila guardada conserva el estado del plan del formulario
    // (validation.estado vía FormSaveDecision), no el default pendiente
    // de createPending: el puntito sale de ese estado vía BatchMapper.dotFor.
    _expectDotKey(BatchDot.listo, times: 1);

    expect(excelFile.existsSync(), isTrue);
    final texts = _excelTexts(excelFile);
    expect(texts.sublist(0, BatchExcelRows.headers.length),
        BatchExcelRows.headers);
    expect(texts.where((text) => text == 'IDC-NEW-1'), hasLength(1));
    expect(texts, contains('PRUEBA'));
    expect(
      backupDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((candidate) => candidate.path.endsWith('.tmp')),
      isEmpty,
      reason: 'Sin temporales huérfanos tras la escritura atómica',
    );
  });
}
