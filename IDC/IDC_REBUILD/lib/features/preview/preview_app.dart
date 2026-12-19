import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/models/idc_record.dart';
import '../../core/storage/file_store.dart';
import '../capture/credential_crop_review_page.dart';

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
    this.imagePicker = const FileSelectorPreviewImagePicker(),
    super.key,
  });

  final FileStore store;
  final String syntheticImagePath;
  final PreviewImagePicker imagePicker;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'ID-CAP Preview',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF5F42),
            brightness: Brightness.light,
          ).copyWith(
            primary: const Color(0xFFFF5F42),
            surface: const Color(0xFFE3DCDC),
          ),
          scaffoldBackgroundColor: const Color(0xFFE3DCDC),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF6EFF73),
            foregroundColor: Color(0xFF263238),
          ),
        ),
        home: _PreviewHomePage(
          store: store,
          syntheticImagePath: syntheticImagePath,
          imagePicker: imagePicker,
        ),
      );
}

class _PreviewHomePage extends StatefulWidget {
  const _PreviewHomePage({
    required this.store,
    required this.syntheticImagePath,
    required this.imagePicker,
  });

  final FileStore store;
  final String syntheticImagePath;
  final PreviewImagePicker imagePicker;

  @override
  State<_PreviewHomePage> createState() => _PreviewHomePageState();
}

class _PreviewHomePageState extends State<_PreviewHomePage> {
  int _tabIndex = 0;
  bool _busy = false;
  String? _message;
  List<String> _galleryPaths = const [];
  late Future<List<IdcRecord>> _recordsFuture;

  @override
  void initState() {
    super.initState();
    _recordsFuture = _loadRecords();
  }

  Future<List<IdcRecord>> _loadRecords() async {
    final items = await widget.store.listPending();
    final records = <IdcRecord>[];
    for (final item in items) {
      if (item is File) {
        records.add(await widget.store.readPendingRecord(item.path));
      }
    }
    return records;
  }

  Future<void> _refreshRecords() async {
    setState(() => _recordsFuture = _loadRecords());
    await _recordsFuture;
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
        _tabIndex = 1;
        _message = '${paths.length} imagen(es) listas para revisar.';
      });
    } catch (_) {
      if (mounted) setState(() => _message = 'No se pudo abrir la galería.');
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
      final draft = await Navigator.of(context).push<PreviewDraft>(
        MaterialPageRoute(
          builder: (_) => PreviewReviewPage(
            sourcePath: path,
            origin: origin,
            synthetic: synthetic,
          ),
        ),
      );
      if (!mounted || draft == null) return;
      final saved = await Navigator.of(context).push<IdcRecord>(
        MaterialPageRoute(
          builder: (_) => PreviewFormPage(store: widget.store, draft: draft),
        ),
      );
      if (!mounted || saved == null) return;
      await _refreshRecords();
      setState(() {
        _tabIndex = 2;
        _message =
            'Ficha guardada solo en la base temporal. Envío desactivado.';
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _captureTab() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const _PreviewStatusBanner(),
          const SizedBox(height: 16),
          Container(
            height: 230,
            decoration: BoxDecoration(
              color: Colors.black,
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
                        color: const Color(0xFFFF5F42),
                        width: 3,
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const Center(
                  child: Icon(Icons.image_search_outlined,
                      size: 44, color: Colors.white70),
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

  Widget _galleryTab() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const _PreviewStatusBanner(),
          const SizedBox(height: 16),
          Text('Galería · ${_galleryPaths.length} seleccionada(s)',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickGallery,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Seleccionar imágenes'),
          ),
          if (_galleryPaths.isEmpty)
            const Card(
              child: ListTile(
                leading: Icon(Icons.photo_library_outlined),
                title: Text('Sin imágenes seleccionadas'),
              ),
            ),
          ...List.generate(_galleryPaths.length, (index) {
            final path = _galleryPaths[index];
            return Card(
              child: ListTile(
                leading: SizedBox(
                  width: 48,
                  height: 48,
                  child: Image.file(File(path), fit: BoxFit.cover),
                ),
                title: Text('Imagen ${index + 1}'),
                subtitle: Text('Orden ${index + 1} · tocar para revisar'),
                onTap: _busy
                    ? null
                    : () => _openImage(path, origin: OrigenCaptura.galeria),
              ),
            );
          }),
        ],
      );

  Widget _batchTab() => FutureBuilder<List<IdcRecord>>(
        future: _recordsFuture,
        builder: (context, snapshot) {
          final records = snapshot.data ?? const <IdcRecord>[];
          final ready = records
              .where((item) => item.estado == EstadoRegistro.listo)
              .length;
          final review = records
              .where((item) => item.estado == EstadoRegistro.revisar)
              .length;
          final pending = records
              .where((item) => item.estado == EstadoRegistro.pendiente)
              .length;
          return RefreshIndicator(
            onRefresh: _refreshRecords,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                const _PreviewStatusBanner(),
                const SizedBox(height: 16),
                Text('Lote temporal · ${records.length} registro(s)',
                    style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.fact_check_outlined),
                    title: Text(
                        'LISTO $ready  ·  REVISAR $review  ·  PENDIENTE $pending'),
                    subtitle: const Text(
                        'Resumen local; no se envía ningún registro.'),
                  ),
                ),
                if (snapshot.connectionState == ConnectionState.waiting)
                  const Center(child: CircularProgressIndicator()),
                if (snapshot.hasError)
                  const ListTile(
                      title: Text('No se pudo cargar el lote temporal.')),
                if (records.isEmpty)
                  const Card(
                    child: ListTile(
                      leading: Icon(Icons.inbox_outlined),
                      title: Text('El lote está vacío.'),
                    ),
                  ),
                ...List.generate(records.length, (index) {
                  final record = records[index];
                  return Card(
                    child: ListTile(
                      leading: Icon(_statusIcon(record.estado)),
                      title:
                          Text('Registro ${index + 1} · ${record.estado.code}'),
                      subtitle: Text(record.motivosRevision.isEmpty
                          ? 'Sin motivos de revisión registrados.'
                          : record.motivosRevision
                              .map((item) => item.code)
                              .join(', ')),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.cloud_off_outlined),
                    title: Text('Envío desactivado'),
                    subtitle: Text(
                        'El preview no tiene configuración ni acciones de envío.'),
                  ),
                ),
              ],
            ),
          );
        },
      );

  IconData _statusIcon(EstadoRegistro status) => switch (status) {
        EstadoRegistro.listo => Icons.check_circle_outline,
        EstadoRegistro.revisar => Icons.warning_amber_outlined,
        EstadoRegistro.pendiente => Icons.pending_outlined,
      };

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

class PreviewDraft {
  const PreviewDraft({
    required this.sourcePath,
    required this.previewPath,
    required this.origin,
    required this.synthetic,
  });

  final String sourcePath;
  final String previewPath;
  final OrigenCaptura origin;
  final bool synthetic;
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
  late String _previewPath = widget.sourcePath;
  bool _adjusting = false;

  Future<void> _adjustCorners() async {
    setState(() => _adjusting = true);
    try {
      final corrected = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) =>
              CredentialCropReviewPage(sourcePath: widget.sourcePath),
        ),
      );
      if (mounted && corrected != null) {
        setState(() => _previewPath = corrected);
      }
    } finally {
      if (mounted) setState(() => _adjusting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Vista previa digitalizada')),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Container(
                  color: Colors.black,
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  child: Image.file(File(_previewPath), fit: BoxFit.contain),
                ),
              ),
              if (widget.synthetic)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('Imagen ficticia de prueba'),
                ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _adjusting
                                ? null
                                : () => Navigator.of(context).pop(),
                            child: const Text('Repetir'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _adjusting ? null : _adjustCorners,
                            icon: const Icon(Icons.crop_rotate),
                            label: Text(
                                _adjusting ? 'Ajustando…' : 'Ajustar esquinas'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _adjusting
                            ? null
                            : () => Navigator.of(context).pop(
                                  PreviewDraft(
                                    sourcePath: widget.sourcePath,
                                    previewPath: _previewPath,
                                    origin: widget.origin,
                                    synthetic: widget.synthetic,
                                  ),
                                ),
                        icon: const Icon(Icons.check),
                        label: const Text('Aceptar y continuar'),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
}

class PreviewFormPage extends StatefulWidget {
  const PreviewFormPage({
    required this.store,
    required this.draft,
    super.key,
  });

  final FileStore store;
  final PreviewDraft draft;

  @override
  State<PreviewFormPage> createState() => _PreviewFormPageState();
}

class _PreviewFormPageState extends State<PreviewFormPage> {
  late final TextEditingController _name =
      TextEditingController(text: widget.draft.synthetic ? 'PRUEBA' : '');
  late final TextEditingController _paternal =
      TextEditingController(text: widget.draft.synthetic ? 'SINTETICA' : '');
  late final TextEditingController _maternal =
      TextEditingController(text: widget.draft.synthetic ? 'FICTICIA' : '');
  final TextEditingController _curp = TextEditingController();
  final TextEditingController _voterKey = TextEditingController();
  final TextEditingController _street = TextEditingController();
  final TextEditingController _number = TextEditingController();
  final TextEditingController _colony = TextEditingController();
  final TextEditingController _postalCode = TextEditingController();
  final TextEditingController _sectionController = TextEditingController();
  final TextEditingController _municipality = TextEditingController();
  final TextEditingController _phone = TextEditingController();
  final TextEditingController _reference = TextEditingController();
  DateTime? _birthDate;
  Vinculo _vinculo = Vinculo.simpatizante;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.draft.synthetic) _birthDate = DateTime(1990, 4, 10);
  }

  @override
  void dispose() {
    _name.dispose();
    _paternal.dispose();
    _maternal.dispose();
    _curp.dispose();
    _voterKey.dispose();
    _street.dispose();
    _number.dispose();
    _colony.dispose();
    _postalCode.dispose();
    _sectionController.dispose();
    _municipality.dispose();
    _phone.dispose();
    _reference.dispose();
    super.dispose();
  }

  Future<void> _chooseBirthDate() async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(1900),
      lastDate: DateTime.now(),
      initialDate: _birthDate ?? DateTime(1990, 4, 10),
    );
    if (date != null) setState(() => _birthDate = date);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_name.text.trim().isEmpty || _birthDate == null) {
      setState(
          () => _error = 'Completa nombre y fecha para guardar el fixture.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // 00000 is a non-production sentinel required by the existing record model.
      final record = await widget.store.createPending(
        jornadaId: 'PREVIEW_TEMPORAL',
        nombre: _name.text.trim(),
        paterno: _paternal.text.trim(),
        materno: _maternal.text.trim(),
        fechaNacimiento: _birthDate!,
        municipioInegi: '00000',
        curp: _curp.text.trim().isEmpty ? null : _curp.text.trim(),
        claveElector:
            _voterKey.text.trim().isEmpty ? null : _voterKey.text.trim(),
        sourceImagePath: widget.draft.sourcePath,
        calle: _street.text.trim(),
        numeroDomicilio: _number.text.trim(),
        colonia: _colony.text.trim(),
        cp: _postalCode.text.trim(),
        seccion: _sectionController.text.trim(),
        municipio: _municipality.text.trim(),
        numeroTelefonico: _phone.text.trim(),
        referente: _reference.text.trim(),
        origenCaptura: widget.draft.origin,
        vinculo: _vinculo,
      );
      if (mounted) Navigator.of(context).pop(record);
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo guardar la ficha temporal.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String label, TextEditingController controller) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
        ),
      );

  Widget _section(String title, List<Widget> children) => Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 10),
              ...children,
            ],
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Formulario de revisión')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          Image.file(File(widget.draft.sourcePath),
                              height: 100, fit: BoxFit.contain),
                          const Text('Frente'),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Image.file(File(widget.draft.previewPath),
                              height: 100, fit: BoxFit.contain),
                          const Text('Vista previa'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _section('Identidad', [
              _field('Nombre(s)', _name),
              _field('Apellido paterno', _paternal),
              _field('Apellido materno', _maternal),
              _field('CURP', _curp),
              _field('Clave de elector', _voterKey),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fecha de nacimiento'),
                subtitle: Text(_birthDate == null
                    ? 'Selecciona para el fixture temporal'
                    : '${_birthDate!.day.toString().padLeft(2, '0')}/${_birthDate!.month.toString().padLeft(2, '0')}/${_birthDate!.year}'),
                trailing: IconButton(
                  onPressed: _chooseBirthDate,
                  icon: const Icon(Icons.calendar_month),
                ),
              ),
              if (widget.draft.synthetic)
                const Text(
                    'Campos ficticios precargados solo para el fixture.'),
            ]),
            _section('Domicilio', [
              _field('Calle', _street),
              _field('Número de domicilio', _number),
              _field('Colonia', _colony),
              _field('Código postal', _postalCode),
              _field('Municipio', _municipality),
            ]),
            _section('Electoral y contacto', [
              _field('Sección', _sectionController),
              _field('Teléfono', _phone),
              _field('Referente', _reference),
              DropdownButtonFormField<Vinculo>(
                initialValue: _vinculo,
                decoration: const InputDecoration(labelText: 'Vínculo'),
                items: Vinculo.values
                    .map((value) => DropdownMenuItem(
                          value: value,
                          child: Text(value.name),
                        ))
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => _vinculo = value);
                },
              ),
            ]),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(_saving ? 'Guardando…' : 'Guardar localmente'),
            ),
            const SizedBox(height: 8),
            const Text(
                'La ficha se guarda en la base temporal. No hay envío remoto.'),
          ],
        ),
      );
}
