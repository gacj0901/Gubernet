import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/batch/batch_excel_backup.dart';
import '../../core/batch/batch_mapper.dart';
import '../../core/ocr/ocr_field_parser.dart';
import '../../core/ocr/ocr_service.dart';
import '../form/credential_form_page.dart';
import '../form/form_save_plan.dart';
import 'package:image/image.dart' as img;

import '../../core/models/idc_record.dart';
import '../../core/pipeline/capture_pipeline.dart';
import '../../core/pipeline/luminance_margin_detector.dart';
import '../../core/pipeline/perspective_rectifier.dart';
import '../../core/storage/file_store.dart';
import '../../ui/idc_tokens.dart';
import '../access/access_gate.dart';
import '../access/access_screen.dart';
import '../../core/storage/profile_session.dart';
import '../capture/digitalization_preview.dart';

abstract interface class PreviewImagePicker {
  Future<String?> pickOne();
  Future<List<String>> pickMany();
}

class FileSelectorPreviewImagePicker implements PreviewImagePicker {
  const FileSelectorPreviewImagePicker();

  static const _imageTypes = <XTypeGroup>[
    XTypeGroup(label: 'Imágenes', extensions: ['png', 'jpg', 'jpeg', 'webp']),
  ];

  @override
  Future<String?> pickOne() async =>
      (await openFile(acceptedTypeGroups: _imageTypes))?.path;

  @override
  Future<List<String>> pickMany() async =>
      (await openFiles(acceptedTypeGroups: _imageTypes))
          .map((file) => file.path)
          .toList(growable: false);
}

Future<String> createSyntheticPreviewFile(Directory directory) async {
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
  final file = File('${directory.path}/preview-synthetic.png');
  await file.writeAsBytes(img.encodePng(canvas), flush: true);
  return file.path;
}

class PreviewIdcApp extends StatelessWidget {
  const PreviewIdcApp({
    required this.store,
    required this.syntheticImagePath,
    required this.syncConfigured,
    this.sessionController,
    this.onSessionChanged,
    this.imagePicker = const FileSelectorPreviewImagePicker(),
    this.ports = const <SentAckIndex>[],
    this.excelBackupDirectory,
    this.ocrEngine,
    this.leerOscuro,
    this.mostrarSplash = true,
    super.key,
  });

  final FileStore store;
  final String syntheticImagePath;
  final PreviewImagePicker imagePicker;

  /// T09b2a: palomita de sincronización solo si hay puerto configurado.
  final bool syncConfigured;

  /// T09b2a4: puertos configurados como índices de acuses. Sin puertos
  /// (lista vacía) la pestaña Lote conserva el camino heredado
  /// `syncConfigured`/`sent_cut_path` y no muestra selector.
  final List<SentAckIndex> ports;

  /// T09b2a6: directorio del respaldo Excel en el teléfono. Nulo (defecto)
  /// = hermano del almacenamiento (`layout.root.parent`): el respaldo
  /// nunca vive dentro de la raíz protegida del lote.
  final Directory? excelBackupDirectory;

  /// T09b2b: motor OCR del pipeline de captura (preview). Nulo (defecto) =
  /// [`OcrServicePreviewEngine`] sobre ML Kit/Tesseract; las pruebas
  /// inyectan un motor sintético determinista.
  final IOcrEngine? ocrEngine;

  /// T11a (e): lectura del tema recordado; en pruebas va con mock.
  final Future<bool> Function()? leerOscuro;
  final bool mostrarSplash;

  /// Sesión de perfil (T11f2, preview): con controlador, el lote muestra
  /// el identificador discreto que abre Opciones. Nulo = sin cambios.
  final ProfileSessionController? sessionController;
  final Future<void> Function()? onSessionChanged;

  @override
  Widget build(BuildContext context) => IdcAppGate(
        leerOscuro: leerOscuro ?? IdcThemePill.leerOscuroGuardado,
        mostrarSplash: mostrarSplash,
        home: (context) {
          final Widget homePage = _PreviewHomePage(
            sessionController: sessionController,
            onSessionChanged: onSessionChanged,
            store: store,
            syntheticImagePath: syntheticImagePath,
            syncConfigured: syncConfigured,
            imagePicker: imagePicker,
            ports: ports,
            excelBackupDirectory: excelBackupDirectory,
            ocrEngine: ocrEngine,
          );
          final controller = sessionController;
          if (controller == null) return homePage;
          return SessionScope(
            controller: controller,
            onSessionChanged: onSessionChanged ?? () async {},
            child: homePage,
          );
        },
      );
}

class _PreviewHomePage extends StatefulWidget {
  const _PreviewHomePage({
    this.sessionController,
    this.onSessionChanged,
    required this.store,
    required this.syntheticImagePath,
    required this.syncConfigured,
    required this.imagePicker,
    this.ports = const <SentAckIndex>[],
    this.excelBackupDirectory,
    this.ocrEngine,
  });

  final FileStore store;
  final ProfileSessionController? sessionController;
  final Future<void> Function()? onSessionChanged;
  final String syntheticImagePath;
  final bool syncConfigured;
  final PreviewImagePicker imagePicker;

  /// T09b2a4: puertos configurados; vacío = camino heredado.
  final List<SentAckIndex> ports;

  /// T09b2a6: directorio del respaldo Excel; nulo = hermano del
  /// almacenamiento (`store.layout.root.parent`).
  final Directory? excelBackupDirectory;

  /// T09b2b: motor OCR del pipeline de captura; nulo = [`OcrService`].
  final IOcrEngine? ocrEngine;

  @override
  State<_PreviewHomePage> createState() => _PreviewHomePageState();
}

class _PreviewHomePageState extends State<_PreviewHomePage> {
  int _tabIndex = 0;
  bool _busy = false;
  String? _message;
  List<String> _galleryPaths = const [];

  // T09b2a7: selección múltiple de la galería, en el orden de toque.
  // El orden guardado es el orden en que Escanear(n) entra al pipeline:
  // cada imagen se abre igual que una foto tomada en la app.
  List<String> _gallerySelection = const [];
  // T09b2a7: naranja de contrato de la rejilla (filo y orden), T11a.
  static const Color _galleryOrderColor = IdcTokens.accion;
  Future<List<BatchEntry>>? _batchFuture;
  BatchFilter _batchFilter = BatchFilter.interno;

  // T09b2a4: puerto seleccionado; null = camino heredado sin puertos.
  SentAckIndex? _selectedPort;

  SentAckIndex? get _activePort {
    final selected = _selectedPort;
    if (selected != null) return selected;
    return widget.ports.isEmpty ? null : widget.ports.first;
  }

  // T09b2a6: error del último intento de respaldo, visible en el lote.
  // El guardado local nunca depende del Excel: si escribir falla, el
  // registro queda guardado, este mensaje lo marca y el siguiente
  // guardado (o cambio de puerto) reintenta la regeneración.
  String? _excelError;

  /// Destino del respaldo: un archivo por puerto en el teléfono.
  /// T11f1: sin perfil activo conserva el destino histórico (fuera de la
  /// raíz operativa); con perfil activo el layout apunta a `respaldos/`
  /// dentro de la carpeta del perfil. Un directorio inyectado manda.
  File _excelDestination(SentAckIndex? port) {
    final layout = widget.store.layout;
    final injected = widget.excelBackupDirectory;
    if (injected != null) {
      final name =
          port == null ? 'respaldo_local.xlsx' : 'respaldo_${port.portId}.xlsx';
      return File('${injected.path}/$name');
    }
    return layout.excelBackupFile(port?.portId);
  }

  /// Regenera el respaldo completo desde el lote, atómicamente, contra
  /// [port] (o el puerto activo). Regenerar entero es idempotente: nunca
  /// duplica filas ni deja celdas viejas. Devuelve `true` si escribió.
  Future<bool> _regenerateExcel([SentAckIndex? requestedPort]) async {
    final port = requestedPort ?? _activePort;
    try {
      final entries = await widget.store.readBatch();
      await BatchExcelBackupWriter.writeTo(
        rows: BatchExcelRows.fromEntries(entries, port: port),
        destination: _excelDestination(port),
        protectedRoot: widget.store.layout.excelProtectedRoot,
      );
      if (mounted) setState(() => _excelError = null);
      return true;
    } catch (_) {
      if (mounted) {
        setState(() {
          _excelError =
              'El registro se guardó, pero el respaldo Excel no se actualizó. '
              'Se reintentará en el siguiente guardado.';
        });
      }
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    _batchFuture = widget.store.readBatch();
  }

  Future<void> _refreshBatch() async {
    final future = widget.store.readBatch();
    setState(() {
      _batchFuture = future;
    });
    await future;
  }

  Future<void> _refreshBatchForCaptureSave() async {
    final future = widget.store.readBatch();
    if (mounted) {
      setState(() {
        _batchFuture = future;
      });
    }
    await future;
  }

  Future<void> _openBatchEntry(BatchEntry entry) async {
    final record = entry.record;
    final plan = FormSavePlan.fromRecord(record);
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CredentialFormPage(
          plan: plan,
          existingRecord: record,
          onSaveEdited: (edited) async {
            if (entry.status == SyncStatus.sent) {
              await widget.store.saveEditedSentRecord(edited);
            } else {
              await widget.store.saveEditedRecord(edited);
            }
            // T09b2a6: tras la edición guardada, el respaldo del puerto
            // activo se regenera desde el lote. Si falla, el registro
            // ya quedó guardado y el error se marca sin perderlo.
            await _regenerateExcel();
          },
        ),
      ),
    );
    if (!mounted) return;
    await _refreshBatch();
  }

  Future<void> _pickSingle(OrigenCaptura origin) async {
    if (_busy) return;
    try {
      final path = await widget.imagePicker.pickOne();
      if (path == null || path.isEmpty || !mounted) return;
      await _openImage(path, origin: origin);
    } catch (_) {
      if (mounted) {
        setState(() => _message = 'No se pudo abrir el selector de imágenes.');
      }
    }
  }

  Future<void> _pickGallery() async {
    if (_busy) return;
    try {
      final paths = await widget.imagePicker.pickMany();
      if (!mounted || paths.isEmpty) return;
      setState(() {
        _galleryPaths = List.unmodifiable(paths);
        // T09b2a7: una selección nueva vuelve a empezar sin marcas.
        _gallerySelection = const [];
        _tabIndex = 1;
        _message = '${paths.length} imagen(es) listas para revisar.';
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'No se pudo abrir la galería.');
    }
  }

  // T09b2a7: alterna la marca de selección manteniendo el orden de toque.
  void _toggleGallerySelection(String path) {
    setState(() {
      _gallerySelection = _gallerySelection.contains(path)
          ? List.unmodifiable(_gallerySelection.where((item) => item != path))
          : List.unmodifiable([..._gallerySelection, path]);
    });
  }

  // T09b2a7: la selección entra en orden al mismo pipeline de captura que
  // una foto tomada en la app: cada imagen se abre en la revisión
  // digitalizada y, si se acepta, llega a su ficha. Se procesa una a una,
  // en el orden marcado; la revisión y el formulario de cada imagen
  // fueron a la primera (y el respaldo de a6 se regenera al guardar).
  Future<void> _scanGallerySelection() async {
    if (_busy || _gallerySelection.isEmpty) return;
    final paths = List.unmodifiable(_gallerySelection);
    for (final path in paths) {
      await _openImage(path, origin: OrigenCaptura.galeria);
    }
  }

  Future<void> _openImage(
    String path, {
    required OrigenCaptura origin,
    bool synthetic = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final accepted = await Navigator.of(context).push<CapturePreview>(
        MaterialPageRoute(
          builder: (_) => PreviewReviewPage(
            sourcePath: path,
            origin: origin,
            synthetic: synthetic,
          ),
        ),
      );
      if (!mounted || accepted == null) return;
      await _openCaptureForm(
        accepted,
        origin: origin,
        synthetic: synthetic,
        sourcePath: path,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // T09b2b: preview aceptada → prepareDraft → FormSavePlan.fromDraft →
  // CredentialFormPage → Guardar local… El formulario cerrado decide las
  // señales/estado; aquí solo se cablea el OCR del pipeline y la
  // persistencia del borrador por el camino ya probado de edición
  // (createPending + saveEditedRecord), que deja el registro en el lote
  // Interno con su puntito y dispara el respaldo Excel de a6 sin tocar
  // núcleo, selector ni galería. Sin botón de envío en esta etapa.
  Future<void> _openCaptureForm(
    CapturePreview preview, {
    required OrigenCaptura origin,
    required bool synthetic,
    required String sourcePath,
  }) async {
    late final CaptureRecordDraft draft;
    try {
      final pipeline = CapturePipeline(
        detector: LuminanceMarginDetector(),
        rectifier: const PerspectiveRectifier(),
        ocr: widget.ocrEngine ?? OcrServicePreviewEngine(),
        parser: const OcrFieldParserAdapter(),
        validator: const ContractCaptureValidator(),
        repository: _PreviewDraftRepository(widget.store),
      );
      draft = await pipeline.prepareDraft(
        preview,
        context: CaptureContext(
          jornadaId: 'PREVIEW_TEMPORAL',
          municipioInegi: '00000',
          origenCaptura: origin,
        ),
      );
    } on StateError catch (e) {
      if (!mounted) return;
      setState(() => _message = '$e');
      return;
    }
    if (!mounted) return;

    final plan = FormSavePlan.fromDraft(
      values: _draftValues(draft.fields.values),
      confidenceByField: draft.fields.confidenceByField,
      derivedFields: draft.fields.derivedFields,
      validationEstado: draft.validation.estado,
      validationMotivos: draft.validation.motivosRevision,
    );

    final previewDir = await Directory.systemTemp.createTemp('idc_t09b2b_');
    final digitalizedPath = '${previewDir.path}/digitalizada.png';
    await File(digitalizedPath).writeAsBytes(
      preview.previewImage,
      flush: true,
    );
    if (!mounted) return;

    var savedRecord = false;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => CredentialFormPage(
          plan: plan,
          draft: draft,
          originalImagePath: sourcePath,
          digitalizedImagePath: digitalizedPath,
          onSaveDraft: (planDecision, edited) async {
            savedRecord = true;
            await _saveCaptureDraft(
              draft,
              planDecision,
              edited,
              origin: origin,
            );
            // Falla real demostrada por T09b2b: el formulario no hace pop
            // tras Guardar local, así que el respaldo debe regenerarse
            // aquí, dentro del guardado, y no solo tras cerrar la ruta.
            await _refreshBatchForCaptureSave();
            await _regenerateExcel();
          },
        ),
      ),
    );
    if (!mounted || !savedRecord) return;
    await _refreshBatch();
    // T09b2a6: tras el Guardar local, el respaldo se regenera desde el
    // lote. Un fallo aquí no pierde el registro recién creado.
    await _regenerateExcel();
    if (!mounted) return;
    setState(() {
      _tabIndex = 2;
      _message = 'Ficha guardada. Envío desactivado.';
    });
  }

  Map<String, String> _draftValues(OcrFieldParserResult values) =>
      <String, String>{
        'nombre': values.nombre ?? '',
        'paterno': values.paterno ?? '',
        'materno': values.materno ?? '',
        'curp': values.curp ?? '',
        'claveElector': values.claveElector ?? '',
        'fechaNacimiento': values.birthDate == null
            ? ''
            : '${values.birthDate!.year.toString().padLeft(4, '0')}-'
                '${values.birthDate!.month.toString().padLeft(2, '0')}-'
                '${values.birthDate!.day.toString().padLeft(2, '0')}',
        'estadoNacimiento': values.estadoNacimiento ?? '',
        'calle': values.calle ?? '',
        'numeroDomicilio': values.numeroDomicilio ?? '',
        'colonia': values.colonia ?? '',
        'cp': values.cp ?? '',
        'municipio': values.municipio ?? '',
        'seccion': values.seccion ?? '',
        'telefono': values.telefono ?? '',
        'referente': '',
      };

  Future<void> _saveCaptureDraft(
    CaptureRecordDraft draft,
    FormSaveDecision plan,
    Map<String, String> editedValues, {
    required OrigenCaptura origin,
  }) async {
    final values = draft.fields.values;
    String text(String key, String? fallback) =>
        (editedValues[key] ?? fallback ?? '').trim();
    String? nullableText(String key, String? fallback) {
      final value = text(key, fallback);
      return value.isEmpty ? null : value;
    }

    DateTime birthDate() {
      final parsed = DateTime.tryParse(text('fechaNacimiento', null));
      if (parsed != null) return parsed;
      return values.birthDate ?? DateTime(1900);
    }

    Vinculo vinculo() {
      final raw = (editedValues['vinculo'] ?? '').trim().toLowerCase();
      for (final item in Vinculo.values) {
        if (item.name == raw) return item;
      }
      return Vinculo.simpatizante;
    }

    final created = await widget.store.createPending(
      jornadaId: draft.context.jornadaId,
      nombre: text('nombre', values.nombre),
      paterno: text('paterno', values.paterno),
      materno: text('materno', values.materno),
      fechaNacimiento: birthDate(),
      municipioInegi: draft.context.municipioInegi,
      curp: nullableText('curp', values.curp),
      claveElector: nullableText('claveElector', values.claveElector),
      numeroTelefonico: nullableText('telefono', values.telefono),
      calle: nullableText('calle', values.calle),
      numeroDomicilio: nullableText('numeroDomicilio', values.numeroDomicilio),
      colonia: nullableText('colonia', values.colonia),
      cp: nullableText('cp', values.cp),
      seccion: nullableText('seccion', values.seccion),
      municipio: nullableText('municipio', values.municipio),
      referente: nullableText('referente', null),
      vinculo: vinculo(),
      origenCaptura: origin,
    );

    final edited = FormSavePlan.applyToRecord(
      created,
      editedValues,
      plan,
    );
    await widget.store.saveEditedRecord(edited);
  }

  Widget _captureTab() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const _PreviewStatusBanner(),
          const SizedBox(height: 16),
          Container(
            height: 230,
            decoration: BoxDecoration(
              color: IdcTokens.pantalla,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: Container(
                    width: 310,
                    height: 196,
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: IdcTokens.sobreImagen,
                        width: 3,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                Center(
                  child: Icon(Icons.image_search_outlined,
                      size: 44,
                      color: IdcTokens.sobreImagen.withValues(alpha: 0.7)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : () => _pickSingle(OrigenCaptura.galeria),
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Seleccionar archivo'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed:
                _busy ? null : () => _pickSingle(OrigenCaptura.credencial),
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('Cámara simulada'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickGallery,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Galería (selección múltiple)'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy
                ? null
                : () => _openImage(
                      widget.syntheticImagePath,
                      origin: OrigenCaptura.galeria,
                      synthetic: true,
                    ),
            icon: const Icon(Icons.science_outlined),
            label: const Text('Usar archivo de imagen sintético'),
          ),
          if (_message != null) ...[
            const SizedBox(height: 8),
            Text(_message!, textAlign: TextAlign.center),
          ],
        ],
      );

  Widget _galleryTab() {
    final selectionCount = _gallerySelection.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _PreviewStatusBanner(),
              const SizedBox(height: 12),
              // Contador en mono arriba de la rejilla.
              Text(
                'GALERÍA ${_galleryPaths.length} · $selectionCount MARCADAS',
                key: const ValueKey('gallery-count'),
                style: IdcTokens.valorMono.copyWith(
                  color: Theme.of(context).idc.textoSecundario,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pickGallery,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Seleccionar imágenes'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Theme.of(context).idc.texto,
                  side: BorderSide(color: Theme.of(context).idc.borde),
                  shape: RoundedRectangleBorder(
                    borderRadius:
                        BorderRadius.circular(IdcTokens.radioMiniatura),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _galleryPaths.isEmpty
              ? const Center(
                  child: Card(
                    margin: EdgeInsets.all(16),
                    child: ListTile(
                      leading: Icon(Icons.photo_library_outlined),
                      title: Text('Sin imágenes seleccionadas'),
                    ),
                  ),
                )
              : GridView.builder(
                  key: const ValueKey('gallery-grid'),
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                  ),
                  itemCount: _galleryPaths.length,
                  itemBuilder: (context, index) {
                    final path = _galleryPaths[index];
                    final order = _gallerySelection.indexOf(path);
                    final selected = order >= 0;
                    return GestureDetector(
                      key: ValueKey('gallery-item-$index'),
                      onTap: _busy ? null : () => _toggleGallerySelection(path),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selected
                                ? _galleryOrderColor
                                : IdcTokens.transparente,
                            width: 3,
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.file(File(path), fit: BoxFit.cover),
                              if (selected)
                                Positioned(
                                  top: 4,
                                  left: 4,
                                  child: Container(
                                    key: ValueKey('gallery-order-$index'),
                                    width: 22,
                                    height: 22,
                                    alignment: Alignment.center,
                                    decoration: const BoxDecoration(
                                      color: _galleryOrderColor,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Text(
                                      '${order + 1}',
                                      style: const TextStyle(
                                        color: IdcTokens.sobreImagen,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
        // Módulo Volver / Escanear(n), apagado sin selección.
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: IdcKeyButton(
                  key: const ValueKey('gallery-back'),
                  onPressed: _busy ? null : () => setState(() => _tabIndex = 0),
                  child: const Text('Volver'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: IdcPrimaryButton(
                  key: const ValueKey('gallery-scan'),
                  onPressed: (_busy || selectionCount == 0)
                      ? null
                      : _scanGallerySelection,
                  child: Text('Escanear ($selectionCount)'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _batchTab() => FutureBuilder<List<BatchEntry>>(
        future: _batchFuture,
        builder: (context, snapshot) {
          final entries = snapshot.data ?? const <BatchEntry>[];
          // T09b2a4: con puertos, filtro y conteo se releen contra el
          // índice seleccionado (Enviados = verde en ese puerto;
          // Interno = el resto). Sin puertos, camino heredado por status.
          final activePort = _activePort;
          final visible = activePort == null
              ? BatchMapper.applyFilter(entries, _batchFilter)
              : BatchMapper.applyFilterForPort(
                  entries,
                  _batchFilter,
                  activePort,
                );
          final ready = entries
              .where((item) => item.record.estado == EstadoRegistro.listo)
              .length;
          final review = entries
              .where((item) => item.record.estado == EstadoRegistro.revisar)
              .length;
          final pending = entries
              .where((item) => item.record.estado == EstadoRegistro.pendiente)
              .length;
          final counts = activePort == null
              ? BatchMapper.counts(entries)
              : BatchMapper.countsForPort(entries, activePort);
          final home = Theme.of(context);
          final tema = home.idc;
          return RefreshIndicator(
            onRefresh: _refreshBatch,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _PreviewStatusBanner(),
                const SizedBox(height: 16),
                if (widget.sessionController != null &&
                    widget.sessionController!.currentProfile != null) ...[
                  ProfileIdentifierRow(
                    identifier:
                        widget.sessionController!.currentProfile!.identifier,
                    recordCount: entries.length,
                    onTap: () => openOptions(context),
                  ),
                  const SizedBox(height: 12),
                ],
                Text('Lote temporal · ${entries.length} registro(s)',
                    style: home.textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  'Internos ${counts.internos} · Enviados ${counts.enviados}',
                  key: const ValueKey('batch-counts'),
                  style: IdcTokens.valorMono.copyWith(
                    color: tema.textoSecundario,
                  ),
                ),
                if (widget.ports.isNotEmpty && activePort != null) ...[
                  const SizedBox(height: 8),
                  DropdownButtonFormField<SentAckIndex>(
                    key: const ValueKey('batch-port-selector'),
                    initialValue: activePort,
                    decoration: InputDecoration(
                      labelText: 'Puerto',
                      isDense: true,
                      filled: true,
                      fillColor: tema.superficie,
                      border: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(IdcTokens.radioCampo),
                        borderSide: BorderSide(color: tema.borde),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(IdcTokens.radioCampo),
                        borderSide: BorderSide(color: tema.borde),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(IdcTokens.radioCampo),
                        borderSide: BorderSide(color: IdcTokens.accion),
                      ),
                      labelStyle: IdcTokens.etiquetaCampo.copyWith(
                        color: tema.textoSecundario,
                      ),
                    ),
                    style: IdcTokens.valor.copyWith(color: tema.texto),
                    dropdownColor: tema.superficie,
                    items: widget.ports
                        .map(
                          (port) => DropdownMenuItem<SentAckIndex>(
                            value: port,
                            child: Text(port.displayLabel),
                          ),
                        )
                        .toList(),
                    onChanged: (port) {
                      if (port == null) return;
                      setState(() => _selectedPort = port);
                      // T09b2a6: cambiar de puerto regenera el archivo de
                      // ese puerto (con su propio estado de envío).
                      unawaited(_regenerateExcel(port));
                    },
                  ),
                ],
                const SizedBox(height: 8),
                // T09b2a6: fallo del último respaldo (el registro quedó
                // guardado; el siguiente guardado reintenta).
                if (_excelError != null)
                  Material(
                    key: const ValueKey('batch-excel-error'),
                    color: tema.superficie,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(IdcTokens.radioTarjeta),
                      side: BorderSide(color: tema.revisar),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: Icon(
                        Icons.warning_amber_outlined,
                        color: tema.revisar,
                      ),
                      title: Text(
                        'Respaldo Excel sin actualizar',
                        style: IdcTokens.valor.copyWith(color: tema.texto),
                      ),
                      subtitle: Text(
                        _excelError!,
                        style: IdcTokens.valorMono.copyWith(
                          color: tema.textoSecundario,
                        ),
                      ),
                    ),
                  ),
                SegmentedButton<BatchFilter>(
                  segments: const [
                    ButtonSegment(
                      value: BatchFilter.interno,
                      label: Text('Interno'),
                    ),
                    ButtonSegment(
                      value: BatchFilter.enviados,
                      label: Text('Enviados'),
                    ),
                  ],
                  selected: {_batchFilter},
                  style: SegmentedButton.styleFrom(
                    foregroundColor: tema.texto,
                    selectedForegroundColor: tema.texto,
                    backgroundColor: tema.superficie,
                    selectedBackgroundColor: tema.superficieAlta,
                    side: BorderSide(color: tema.borde),
                    textStyle: IdcTokens.segmento,
                  ),
                  onSelectionChanged: (selection) {
                    setState(() => _batchFilter = selection.first);
                  },
                ),
                const SizedBox(height: 8),
                Material(
                  color: tema.superficie,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
                    side: BorderSide(color: tema.borde),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Icon(
                      Icons.fact_check_outlined,
                      color: tema.textoSecundario,
                    ),
                    title: Text(
                      'LISTO $ready  ·  REVISAR $review  ·  PENDIENTE $pending',
                      style: IdcTokens.valorMono.copyWith(color: tema.texto),
                    ),
                    subtitle: Text(
                      'Resumen local; no se envía ningún registro.',
                      style: IdcTokens.etiquetaCampo
                          .copyWith(color: tema.textoSecundario),
                    ),
                  ),
                ),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const Center(child: CircularProgressIndicator()),
                if (snapshot.hasError)
                  ListTile(
                    title: Text(
                      'No se pudo cargar el lote temporal.',
                      style: IdcTokens.valor.copyWith(color: tema.texto),
                    ),
                  ),
                if (visible.isEmpty &&
                    snapshot.connectionState != ConnectionState.waiting)
                  Material(
                    color: tema.superficie,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(IdcTokens.radioTarjeta),
                      side: BorderSide(color: tema.borde),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      leading: Icon(
                        Icons.inbox_outlined,
                        color: tema.textoSecundario,
                      ),
                      title: Text(
                        'El lote está vacío.',
                        style: IdcTokens.valor.copyWith(color: tema.texto),
                      ),
                    ),
                  ),
                ...List.generate(visible.length, (index) {
                  final entry = visible[index];
                  final record = entry.record;
                  final enRevisar = entry.dot == BatchDot.revisar;
                  final nombre =
                      '${record.nombre} ${record.paterno} ${record.materno}'
                          .trim();
                  final check = activePort == null
                      ? entry.syncCheck(
                          syncConfigured: widget.syncConfigured,
                        )
                      : entry.syncCheckForPort(activePort);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      key: ValueKey('batch-entry-row-${record.id}'),
                      color: tema.superficie,
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(IdcTokens.radioTarjeta),
                        side: BorderSide(
                          color: enRevisar ? tema.revisar : tema.borde,
                          width: enRevisar ? 2 : 1,
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(
                                IdcTokens.radioMiniatura,
                              ),
                              child: Container(
                                key: ValueKey('batch-entry-thumb-${record.id}'),
                                width: 44,
                                height: 44,
                                color: tema.superficieAlta,
                                child: record.sourceImageFilename == null ||
                                        record.sourceImageFilename!.isEmpty
                                    ? Icon(
                                        Icons.badge_outlined,
                                        color: tema.textoSecundario,
                                        size: 20,
                                      )
                                    : Image.file(
                                        File(record.sourceImageFilename!),
                                        fit: BoxFit.cover,
                                        errorBuilder: (context, error, stack) =>
                                            Icon(
                                          Icons.badge_outlined,
                                          color: tema.textoSecundario,
                                          size: 20,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _BatchDotIndicator(dot: entry.dot),
                                const SizedBox(height: 6),
                                _BatchSyncCheckIndicator(check: check),
                              ],
                            ),
                          ],
                        ),
                        title: Text(
                          nombre.isEmpty
                              ? 'Registro ${index + 1} · ${record.estado.code} · ${entry.status.name}'
                              : nombre,
                          key: ValueKey('batch-entry-title-${record.id}'),
                          style: IdcTokens.valor.copyWith(color: tema.texto),
                        ),
                        subtitle: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const SizedBox(height: 2),
                            Text(
                              'SECCIÓN ${record.seccion ?? '—'}',
                              style: IdcTokens.valorMono.copyWith(
                                color: tema.textoSecundario,
                              ),
                            ),
                            Text(
                              'Registro ${index + 1} · ${record.estado.code} · ${entry.status.name}',
                              style: IdcTokens.etiquetaCampo
                                  .copyWith(color: tema.textoSecundario),
                            ),
                            Text(
                              record.motivosRevision.isEmpty
                                  ? 'Sin motivos de revisión registrados.'
                                  : record.motivosRevision
                                      .map((item) => item.code)
                                      .join(', '),
                              style: IdcTokens.etiquetaCampo
                                  .copyWith(color: tema.textoSecundario),
                            ),
                          ],
                        ),
                        onTap: () => _openBatchEntry(entry),
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                Material(
                  color: tema.superficie,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
                    side: BorderSide(color: tema.borde),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    leading: Icon(
                      Icons.cloud_off_outlined,
                      color: tema.textoSecundario,
                    ),
                    title: Text(
                      'Envío desactivado',
                      style: IdcTokens.valor.copyWith(color: tema.texto),
                    ),
                    subtitle: Text(
                      'El preview no tiene configuración ni acciones de envío.',
                      style: IdcTokens.etiquetaCampo
                          .copyWith(color: tema.textoSecundario),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Módulo de respaldo: dato discreto en mono del archivo
                // por puerto, sin botón de exportar ni tecla naranja.
                Text(
                  activePort == null
                      ? 'respaldo_local.xlsx'
                      : 'respaldo_${activePort.portId}.xlsx',
                  key: const ValueKey('batch-backup-file'),
                  style: IdcTokens.valorMono.copyWith(
                    color: tema.textoSecundario,
                  ),
                ),
              ],
            ),
          );
        },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('ID-CAP · Preview'),
          actions: const [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Center(child: Text('ENVÍO DESACTIVADO')),
            ),
          ],
        ),
        body: IndexedStack(
          index: _tabIndex,
          children: [_captureTab(), _galleryTab(), _batchTab()],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: (index) => setState(() => _tabIndex = index),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.document_scanner_outlined),
              selectedIcon: Icon(Icons.document_scanner),
              label: 'Captura',
            ),
            NavigationDestination(
              icon: Icon(Icons.photo_library_outlined),
              selectedIcon: Icon(Icons.photo_library),
              label: 'Galería',
            ),
            NavigationDestination(
              icon: Icon(Icons.view_list_outlined),
              selectedIcon: Icon(Icons.view_list),
              label: 'Lote',
            ),
          ],
        ),
      );
}

class _PreviewStatusBanner extends StatelessWidget {
  const _PreviewStatusBanner();

  @override
  Widget build(BuildContext context) => const Card(
        child: ListTile(
          leading: Icon(Icons.science_outlined),
          title: Text('PREVIEW · BASE TEMPORAL'),
          subtitle: Text('Los cambios se descartan al cerrar esta ejecución.'),
        ),
      );
}

class _BatchDotIndicator extends StatelessWidget {
  const _BatchDotIndicator({required this.dot});

  final BatchDot dot;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    final color = switch (dot) {
      BatchDot.listo => tema.listo,
      BatchDot.revisar => tema.revisar,
      BatchDot.pendiente => tema.textoSecundario,
    };
    return Semantics(
      label: 'batch-dot-${dot.name}',
      child: Container(
        key: ValueKey('batch-dot-${dot.name}'),
        width: 10,
        height: 10,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          // listo: puntito relleno (verde/ámbar); pendiente: circulito
          // blanco hueco (borde del tema, interior transparente).
          color: dot == BatchDot.pendiente ? IdcTokens.transparente : color,
          border: dot == BatchDot.pendiente
              ? Border.all(color: tema.texto, width: 1.5)
              : null,
        ),
      ),
    );
  }
}

class _BatchSyncCheckIndicator extends StatelessWidget {
  const _BatchSyncCheckIndicator({required this.check});

  final BatchSyncCheck check;

  @override
  Widget build(BuildContext context) {
    // Palomita pequeña y discreta, sin insignia ni círculo.
    if (check == BatchSyncCheck.ninguna) {
      return Semantics(
        label: 'batch-check-${check.name}',
        child: const SizedBox(
          key: ValueKey('batch-check-ninguna'),
          width: 14,
          height: 14,
        ),
      );
    }
    final color = switch (check) {
      BatchSyncCheck.enviadoAlDia => Theme.of(context).idc.listo,
      BatchSyncCheck.enviadoEditadoSinActualizacion =>
        Theme.of(context).idc.revisar,
      BatchSyncCheck.ninguna => IdcTokens.transparente,
    };
    return Semantics(
      label: 'batch-check-${check.name}',
      child: Icon(
        Icons.check,
        key: ValueKey('batch-check-${check.name}'),
        size: 14,
        color: color,
      ),
    );
  }
}

/// T09b2b: repositorio mínimo que `prepareDraft` necesita para el chequeo
/// de duplicados. La persistencia real la hace `CredentialFormPage` vía
/// `onSaveDraft` → createPending + saveEditedRecord; aquí no se guarda
/// nada (prepareDraft es extracción sin guardar).
class _PreviewDraftRepository implements IRepositorioLocal {
  _PreviewDraftRepository(this._store);

  final FileStore _store;

  @override
  Future<PipelineDuplicateMatch> checkDuplicate(
    CaptureContext context,
    ParsedCaptureFields fields,
  ) async {
    // Sin duplicados en el preview: el chequeo real ya vive en createPending.
    return PipelineDuplicateMatch.none;
  }

  @override
  Future<IdcRecord> savePending(CaptureRecordDraft draft) => throw StateError(
      'El preview no guarda por pipeline; guarda el formulario.');

  @override
  Future<List<IdcRecord>> listPending() => _store.readAllPendingRecords();

  @override
  Future<void> createBackup(String destinationPath) async {}
}

/// T09b2b: motor OCR por defecto del preview. Envuelve `OcrService`
/// (ML Kit + respaldo Tesseract offline del teléfono); el pipeline pide
/// bytes, no rutas, así que se materializa un temporal por llamada.
/// Las pruebas inyectan un motor sintético vía `ocrEngine`.
class OcrServicePreviewEngine implements IOcrEngine {
  OcrServicePreviewEngine([OcrService? service])
      : _service = service ?? OcrService();

  final OcrService _service;

  @override
  Future<OcrRecognition> recognize(Uint8List image) async {
    final directory = await Directory.systemTemp.createTemp('idc_t09b2b_ocr_');
    final path = '${directory.path}/ocr-input.png';
    await File(path).writeAsBytes(image, flush: true);
    try {
      final text = await _service.recognizeFile(path);
      return OcrRecognition.unscoredText(text);
    } finally {
      await _service.close();
    }
  }
}

class PreviewReviewPage extends StatefulWidget {
  const PreviewReviewPage({
    required this.sourcePath,
    required this.origin,
    this.synthetic = false,
    super.key,
  });

  final String sourcePath;
  final OrigenCaptura origin;
  final bool synthetic;

  @override
  State<PreviewReviewPage> createState() => _PreviewReviewPageState();
}

class _PreviewReviewPageState extends State<PreviewReviewPage> {
  static const _rectifier = PerspectiveRectifier();
  late final _builder = CapturePreviewBuilder(
    detector: LuminanceMarginDetector(),
    rectifier: _rectifier,
  );

  CapturePreview? _preview;
  String? _error;
  bool _writing = false;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final bytes = await File(widget.sourcePath).readAsBytes();
      final preview = await _builder.prepare(bytes);
      if (mounted) setState(() => _preview = preview);
    } on Object {
      if (mounted) {
        setState(() => _error = 'No se pudo digitalizar esta imagen.');
      }
    }
  }

  Future<void> _accept(DigitalizationAcceptance accepted) async {
    if (_writing) return;
    setState(() => _writing = true);
    try {
      // T09b2b: la revisión devuelve el CapturePreview aceptado; el
      // pipeline (prepareDraft) corre sobre él sin archivos intermedios.
      if (!mounted) return;
      Navigator.of(context).pop(accepted.front);
    } on Object {
      if (mounted) {
        setState(() {
          _writing = false;
          _error = 'No se pudo conservar la vista digitalizada.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return Scaffold(
      appBar: AppBar(
        title: widget.synthetic
            ? const Text('Imagen ficticia de prueba')
            : const SizedBox.shrink(),
      ),
      body: SafeArea(
        child: preview != null
            ? DigitalizationPreview(
                front: preview,
                rectifier: _rectifier,
                onAccept: _accept,
                onRepeat: (_) => Navigator.of(context).pop(),
              )
            : Center(
                child: _error == null
                    ? const CircularProgressIndicator()
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_error!),
                          const SizedBox(height: 12),
                          // T11e: Repetir como tecla de acero, mismo comportamiento.
                          IdcKeyButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Repetir'),
                          ),
                        ],
                      ),
              ),
      ),
    );
  }
}
