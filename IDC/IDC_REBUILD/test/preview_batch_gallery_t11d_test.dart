import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/batch/batch_mapper.dart';
import 'package:idc_rebuild/core/models/idc_record.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:idc_rebuild/features/preview/preview_app.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';

// T11d — Pruebas compactas del lote y la galería revestidos con tokens.
// Dados como hechos (no se re-verifica la lógica T09b): puntitos por estado
// con filo ámbar en REVISAR, palomita verde/amarilla/ausente por puerto,
// filtro Interno/Enviados con conteo, lote sin tecla naranja, galería con
// una sola tecla naranja (Escanear), orden/contador y sin desborde.

IdcRecord _record({
  required String id,
  required EstadoRegistro estado,
  List<MotivoRevision> motivos = const <MotivoRevision>[],
  SyncStatus status = SyncStatus.pending,
  String? sourceImageFilename,
}) =>
    IdcRecord(
      id: id,
      jornadaId: 'jornada-t11d',
      nombre: 'Juan',
      paterno: 'Pérez',
      materno: 'López',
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
      sourceImageFilename: sourceImageFilename,
    );

BatchEntry _entry(IdcRecord record) =>
    BatchEntry(record: record, status: record.status);

class _FakeStore extends Fake implements FileStore {
  _FakeStore(this._entries);

  List<BatchEntry> _entries;

  @override
  StorageLayout get layout =>
      StorageLayout.forTesting(Directory('IDC_T11D_TEST'));

  @override
  Future<List<BatchEntry>> readBatch() async =>
      List<BatchEntry>.unmodifiable(_entries);

  @override
  Future<IdcRecord> saveEditedRecord(IdcRecord record) async {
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

  @override
  Future<IdcRecord> saveEditedSentRecord(IdcRecord edited) async {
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

class _FakePicker implements PreviewImagePicker {
  _FakePicker(this._paths);

  final List<String> _paths;

  @override
  Future<List<String>> pickMany() async => List.unmodifiable(_paths);

  @override
  Future<String?> pickOne() async => _paths.isEmpty ? null : _paths.first;
}

Future<void> _pumpBatch(
  WidgetTester tester,
  _FakeStore store, {
  List<SentAckIndex> ports = const <SentAckIndex>[],
  bool oscuro = true,
  Size size = const Size(392, 871),
  bool syncConfigured = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PreviewIdcApp(
      leerOscuro: () async => oscuro,
      mostrarSplash: false,
      store: store,
      syntheticImagePath: 'synthetic.png',
      syncConfigured: syncConfigured,
      ports: ports,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Lote'));
  await tester.pumpAndSettle();
}

Future<void> _pumpGallery(
  WidgetTester tester,
  _FakeStore store,
  _FakePicker picker, {
  bool oscuro = true,
  Size size = const Size(360, 640),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    PreviewIdcApp(
      leerOscuro: () async => oscuro,
      mostrarSplash: false,
      store: store,
      syntheticImagePath: 'synthetic.png',
      syncConfigured: false,
      imagePicker: picker,
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Galería'));
  await tester.pumpAndSettle();
}

Color _dotColor(WidgetTester tester, String key) {
  final container = tester.widget<Container>(find.byKey(ValueKey(key)));
  final decoration = container.decoration as BoxDecoration;
  return decoration.color!;
}

Color _rowBorderColor(WidgetTester tester, String recordId) {
  final material = tester.widget<Material>(
    find.byKey(ValueKey('batch-entry-row-$recordId')),
  );
  final shape = material.shape as RoundedRectangleBorder;
  return shape.side.color;
}

void main() {
  testWidgets(
    'puntitos por estado, filo ámbar en REVISAR y hueco en pendiente',
    (tester) async {
      final listo = _record(id: 'IDC-L1', estado: EstadoRegistro.listo);
      final revisar = _record(
        id: 'IDC-R1',
        estado: EstadoRegistro.revisar,
        motivos: const <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
      );
      final pendiente = _record(id: 'IDC-P1', estado: EstadoRegistro.pendiente);
      final store = _FakeStore(<BatchEntry>[
        _entry(listo),
        _entry(revisar),
        _entry(pendiente),
      ]);
      await _pumpBatch(tester, store);

      expect(find.byKey(const ValueKey('batch-dot-listo')), findsOneWidget);
      expect(find.byKey(const ValueKey('batch-dot-revisar')), findsOneWidget);
      expect(find.byKey(const ValueKey('batch-dot-pendiente')), findsOneWidget);

      final tema = Theme.of(
        tester.element(find.byKey(const ValueKey('batch-counts'))),
      ).idc;
      expect(_dotColor(tester, 'batch-dot-listo'), tema.listo);
      expect(_dotColor(tester, 'batch-dot-revisar'), tema.revisar);

      // Pendiente: circulito blanco hueco (borde tema.texto, sin relleno).
      final hueco = tester.widget<Container>(
        find.byKey(const ValueKey('batch-dot-pendiente')),
      );
      final huecoDeco = hueco.decoration as BoxDecoration;
      expect(huecoDeco.color, IdcTokens.transparente);
      expect((huecoDeco.border as Border).top.color, tema.texto);

      // Filo ámbar solo en la fila REVISAR.
      expect(_rowBorderColor(tester, 'IDC-R1'), tema.revisar);
      expect(_rowBorderColor(tester, 'IDC-L1'), tema.borde);
      expect(_rowBorderColor(tester, 'IDC-P1'), tema.borde);

      // Sin tecla naranja en el lote y respaldo discreto en mono.
      // El backup va al final del ListView: primero se explora el
      // scrollable hasta construirlo (ensureVisible solo no lo encuentra
      // fuera del viewport), luego se lee el texto.
      expect(find.byType(IdcPrimaryButton), findsNothing);
      final backupFinder = find.byKey(const ValueKey('batch-backup-file'));
      await tester.dragUntilVisible(
        backupFinder,
        find.byType(Scrollable),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Text>(backupFinder).data, 'respaldo_local.xlsx');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'palomita verde/amarilla/ausente y cambio al cambiar de puerto',
    (tester) async {
      final r1 = _record(id: 'IDC-A1', estado: EstadoRegistro.listo);
      final r2 = _record(id: 'IDC-A2', estado: EstadoRegistro.listo);
      final r3 = _record(id: 'IDC-A3', estado: EstadoRegistro.listo);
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
      final store = _FakeStore(<BatchEntry>[
        _entry(r1),
        _entry(r2),
        _entry(r3),
      ]);
      await _pumpBatch(tester, store, ports: <SentAckIndex>[puertoA, puertoB]);

      // Puerto A (defecto): r1/r2 enviados al día, r3 amarilla (editado).
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('batch-counts'))).data,
        'Internos 1 · Enviados 2',
      );
      await tester.tap(find.text('Enviados'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('batch-check-enviadoAlDia')),
        findsNWidgets(2),
      );

      // Cambiar a Puerto B: solo r1 verde en Enviados; r2 sale del filtro.
      await tester.tap(find.byKey(const ValueKey('batch-port-selector')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Puerto B').last);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('batch-check-enviadoAlDia')),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('batch-backup-file')))
            .data,
        'respaldo_puerto-b.xlsx',
      );

      // Interno en B: r2 amarilla, r3 sin acuse (ausente).
      await tester.tap(find.text('Interno'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(
          const ValueKey('batch-check-enviadoEditadoSinActualizacion'),
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('batch-check-ninguna')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('filtro Interno/Enviados y conteo con key batch-counts', (
    tester,
  ) async {
    final interno = _record(id: 'IDC-I1', estado: EstadoRegistro.listo);
    final enviado = _record(
      id: 'IDC-S1',
      estado: EstadoRegistro.listo,
      status: SyncStatus.sent,
    );
    final store = _FakeStore(<BatchEntry>[
      _entry(interno),
      BatchEntry(
        record: enviado,
        status: SyncStatus.sent,
        sentCutPath: 'CORTE_TEST/IDC-S1.json',
      ),
    ]);
    await _pumpBatch(tester, store, syncConfigured: false);

    expect(
      tester.widget<Text>(find.byKey(const ValueKey('batch-counts'))).data,
      'Internos 1 · Enviados 1',
    );
    expect(
      find.byKey(const ValueKey('batch-entry-title-IDC-I1')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('batch-entry-title-IDC-S1')),
      findsNothing,
    );

    await tester.tap(find.text('Enviados'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('batch-entry-title-IDC-I1')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey('batch-entry-title-IDC-S1')),
      findsOneWidget,
    );

    await tester.tap(find.text('Interno'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('batch-entry-title-IDC-I1')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'galería: una sola IdcPrimaryButton, orden, contador y apagada',
    (tester) async {
      late Directory dir_;
      late List<String> paths_;
      await tester.runAsync(() async {
        final directory = await Directory.systemTemp.createTemp('idc_t11d_');
        dir_ = directory;
        final paths = <String>[];
        for (var i = 0; i < 3; i++) {
          final file = File('${directory.path}/img$i.png');
          // PNG 1x1 válido para Image.file sin tocar red.
          await file.writeAsBytes(const <int>[
            0x89,
            0x50,
            0x4E,
            0x47,
            0x0D,
            0x0A,
            0x1A,
            0x0A,
            0x00,
            0x00,
            0x00,
            0x0D,
            0x49,
            0x48,
            0x44,
            0x52,
            0x00,
            0x00,
            0x00,
            0x01,
            0x00,
            0x00,
            0x00,
            0x01,
            0x08,
            0x06,
            0x00,
            0x00,
            0x00,
            0x1F,
            0x15,
            0xC4,
            0x89,
            0x00,
            0x00,
            0x00,
            0x0A,
            0x49,
            0x44,
            0x41,
            0x54,
            0x78,
            0x9C,
            0x63,
            0x00,
            0x01,
            0x00,
            0x00,
            0x05,
            0x00,
            0x01,
            0x0D,
            0x0A,
            0x2D,
            0xB4,
            0x00,
            0x00,
            0x00,
            0x00,
            0x49,
            0x45,
            0x4E,
            0x44,
            0xAE,
            0x42,
            0x60,
            0x82,
          ]);
          paths.add(file.path);
        }
        paths_ = paths;
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          if (await dir_.exists()) {
            await dir_.delete(recursive: true);
          }
        });
      });

      final picker = _FakePicker(paths_);
      final store = _FakeStore(const <BatchEntry>[]);
      await _pumpGallery(tester, store, picker);

      await tester.tap(find.text('Seleccionar imágenes'));
      await tester.pumpAndSettle();

      expect(find.byType(IdcPrimaryButton), findsOneWidget);
      expect(
        tester
            .widget<IdcPrimaryButton>(
                find.byKey(const ValueKey('gallery-scan')))
            .onPressed,
        isNull,
      );
      expect(find.text('Escanear (0)'), findsOneWidget);
      expect(find.text('GALERÍA 3 · 0 MARCADAS'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('gallery-item-2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('gallery-item-0')));
      await tester.pumpAndSettle();

      expect(find.text('GALERÍA 3 · 2 MARCADAS'), findsOneWidget);
      expect(find.text('Escanear (2)'), findsOneWidget);
      expect(find.byKey(const ValueKey('gallery-order-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('gallery-order-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('gallery-order-1')), findsNothing);
      expect(
        tester
            .widget<IdcPrimaryButton>(
                find.byKey(const ValueKey('gallery-scan')))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('sin desborde en 392x871 y 360x640, oscuro y claro', (
    tester,
  ) async {
    for (final size in <Size>[const Size(392, 871), const Size(360, 640)]) {
      for (final oscuro in <bool>[true, false]) {
        final listo = _record(id: 'IDC-L1', estado: EstadoRegistro.listo);
        final revisar = _record(
          id: 'IDC-R1',
          estado: EstadoRegistro.revisar,
          motivos: const <MotivoRevision>[MotivoRevision.ocrBajaConfianza],
        );
        final store = _FakeStore(<BatchEntry>[_entry(listo), _entry(revisar)]);
        await _pumpBatch(tester, store, oscuro: oscuro, size: size);
        expect(tester.takeException(), isNull);

        await _pumpGallery(
          tester,
          _FakeStore(const <BatchEntry>[]),
          _FakePicker(const <String>[]),
          oscuro: oscuro,
          size: size,
        );
        expect(tester.takeException(), isNull);
      }
    }
  });
}
