import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core/models/idc_record.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PreviewWebApp());
}

class PreviewWebApp extends StatelessWidget {
  const PreviewWebApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'ID-CAP · Preview web',
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xFFFF5F42),
            brightness: Brightness.light,
          ).copyWith(
              primary: const Color(0xFFFF5F42),
              surface: const Color(0xFFE3DCDC)),
          scaffoldBackgroundColor: const Color(0xFFE3DCDC),
          appBarTheme: const AppBarTheme(
            backgroundColor: Color(0xFF6EFF73),
            foregroundColor: Color(0xFF263238),
          ),
        ),
        home: const _PreviewBootstrap(),
      );
}

class _PreviewBootstrap extends StatefulWidget {
  const _PreviewBootstrap();

  @override
  State<_PreviewBootstrap> createState() => _PreviewBootstrapState();
}

class _PreviewBootstrapState extends State<_PreviewBootstrap> {
  late final Future<Uint8List> _fixture = _loadSyntheticFixture();

  Future<Uint8List> _loadSyntheticFixture() async {
    final data = await rootBundle.load('assets/preview/imagen_sintetica.png');
    return Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: _fixture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Scaffold(
              body: Center(
                  child: Text('No se pudo cargar el fixture sintético.')),
            );
          }
          if (!snapshot.hasData) {
            return const Scaffold(
                body: Center(child: CircularProgressIndicator()));
          }
          return _Home(syntheticBytes: snapshot.data!);
        },
      );
}

class _PreviewImage {
  const _PreviewImage(this.bytes, this.origin, {this.synthetic = false});
  final Uint8List bytes;
  final OrigenCaptura origin;
  final bool synthetic;
}

class _Home extends StatefulWidget {
  const _Home({required this.syntheticBytes});
  final Uint8List syntheticBytes;

  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  static const _types = <XTypeGroup>[
    XTypeGroup(label: 'Imágenes', extensions: ['png', 'jpg', 'jpeg', 'webp']),
  ];
  int _tab = 0;
  bool _busy = false;
  String? _message;
  List<_PreviewImage> _gallery = const [];
  final List<IdcRecord> _records = [];

  Future<void> _selectOne(OrigenCaptura origin) async {
    try {
      final file = await openFile(acceptedTypeGroups: _types);
      if (file == null || !mounted) return;
      await _open(_PreviewImage(await file.readAsBytes(), origin));
    } catch (_) {
      if (mounted) setState(() => _message = 'No se pudo abrir la imagen.');
    }
  }

  Future<void> _selectMany() async {
    try {
      final files = await openFiles(acceptedTypeGroups: _types);
      if (!mounted || files.isEmpty) return;
      final images = <_PreviewImage>[];
      for (final file in files) {
        images.add(
            _PreviewImage(await file.readAsBytes(), OrigenCaptura.galeria));
      }
      if (mounted) {
        setState(() {
          _gallery = List.unmodifiable(images);
          _tab = 1;
          _message = '${images.length} imagen(es) listas para revisar.';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'No se pudo abrir la galería.');
    }
  }

  Future<void> _openSynthetic() => _open(
        _PreviewImage(widget.syntheticBytes, OrigenCaptura.galeria,
            synthetic: true),
      );

  Future<void> _open(_PreviewImage image) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final accepted = await Navigator.of(context).push<_PreviewImage>(
        MaterialPageRoute(builder: (_) => _ReviewPage(image: image)),
      );
      if (!mounted || accepted == null) return;
      final record = await Navigator.of(context).push<IdcRecord>(
        MaterialPageRoute(builder: (_) => _FormPage(image: accepted)),
      );
      if (mounted && record != null) {
        setState(() {
          _records.add(record);
          _tab = 2;
          _message =
              'Ficha guardada solo en memoria temporal. Envío desactivado.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _banner() => const Card(
        child: ListTile(
          leading: Icon(Icons.science_outlined),
          title: Text('PREVIEW · BASE TEMPORAL'),
          subtitle:
              Text('La memoria temporal se descarta al cerrar esta pestaña.'),
        ),
      );

  Widget _capture() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _banner(),
          const SizedBox(height: 16),
          Container(
            height: 220,
            decoration: BoxDecoration(
                color: Colors.black, borderRadius: BorderRadius.circular(14)),
            child: const Center(
                child: Icon(Icons.image_search_outlined,
                    size: 44, color: Colors.white70)),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : () => _selectOne(OrigenCaptura.galeria),
            icon: const Icon(Icons.folder_open_outlined),
            label: const Text('Seleccionar archivo'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed:
                _busy ? null : () => _selectOne(OrigenCaptura.credencial),
            icon: const Icon(Icons.camera_alt_outlined),
            label: const Text('Cámara simulada'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _selectMany,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Galería (selección múltiple)'),
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _busy ? null : _openSynthetic,
            icon: const Icon(Icons.science_outlined),
            label: const Text('Usar archivo de imagen sintético'),
          ),
          if (_message != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_message!, textAlign: TextAlign.center),
            ),
        ],
      );

  Widget _galleryPage() => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _banner(),
          const SizedBox(height: 16),
          Text('Galería · ${_gallery.length} seleccionada(s)',
              style: Theme.of(context).textTheme.titleLarge),
          OutlinedButton.icon(
            onPressed: _busy ? null : _selectMany,
            icon: const Icon(Icons.add_photo_alternate_outlined),
            label: const Text('Seleccionar imágenes'),
          ),
          if (_gallery.isEmpty)
            const Card(
                child: ListTile(title: Text('Sin imágenes seleccionadas'))),
          ...List.generate(
              _gallery.length,
              (index) => Card(
                    child: ListTile(
                      leading: SizedBox(
                          width: 48,
                          height: 48,
                          child: Image.memory(_gallery[index].bytes,
                              fit: BoxFit.cover)),
                      title: Text('Imagen ${index + 1}'),
                      subtitle: Text('Orden ${index + 1} · tocar para revisar'),
                      onTap: _busy ? null : () => _open(_gallery[index]),
                    ),
                  )),
        ],
      );

  Widget _batch() {
    final ready =
        _records.where((r) => r.estado == EstadoRegistro.listo).length;
    final review =
        _records.where((r) => r.estado == EstadoRegistro.revisar).length;
    final pending =
        _records.where((r) => r.estado == EstadoRegistro.pendiente).length;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _banner(),
        const SizedBox(height: 16),
        Text('Lote temporal · ${_records.length} registro(s)',
            style: Theme.of(context).textTheme.titleLarge),
        Card(
            child: ListTile(
          leading: const Icon(Icons.fact_check_outlined),
          title:
              Text('LISTO $ready  ·  REVISAR $review  ·  PENDIENTE $pending'),
          subtitle: const Text('Resumen local; no se envía ningún registro.'),
        )),
        if (_records.isEmpty)
          const Card(child: ListTile(title: Text('El lote está vacío.'))),
        ...List.generate(
            _records.length,
            (index) => Card(
                    child: ListTile(
                  leading: const Icon(Icons.pending_outlined),
                  title: Text(
                      'Registro ${index + 1} · ${_records[index].estado.code}'),
                  subtitle:
                      const Text('Fixture guardado en la memoria temporal.'),
                ))),
        const Card(
            child: ListTile(
          leading: Icon(Icons.cloud_off_outlined),
          title: Text('Envío desactivado'),
          subtitle: Text('El preview no tiene acciones de envío.'),
        )),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar:
            AppBar(title: const Text('ID-CAP · Preview web'), actions: const [
          Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Center(child: Text('ENVÍO DESACTIVADO'))),
        ]),
        body: IndexedStack(
            index: _tab, children: [_capture(), _galleryPage(), _batch()]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (index) => setState(() => _tab = index),
          destinations: const [
            NavigationDestination(
                icon: Icon(Icons.document_scanner_outlined), label: 'Captura'),
            NavigationDestination(
                icon: Icon(Icons.photo_library_outlined), label: 'Galería'),
            NavigationDestination(
                icon: Icon(Icons.view_list_outlined), label: 'Lote'),
          ],
        ),
      );
}

class _ReviewPage extends StatefulWidget {
  const _ReviewPage({required this.image});
  final _PreviewImage image;

  @override
  State<_ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<_ReviewPage> {
  bool _adjusting = false;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Vista previa digitalizada')),
        body: SafeArea(
            child: Column(children: [
          Expanded(
              child: Container(
            color: Colors.black,
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            child: Center(
                child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: Stack(fit: StackFit.expand, children: [
                Image.memory(widget.image.bytes, fit: BoxFit.contain),
                if (_adjusting) const _AdjustmentOverlay(),
              ]),
            )),
          )),
          if (widget.image.synthetic)
            const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text('Imagen ficticia de prueba')),
          Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Row(children: [
                  Expanded(
                      child: OutlinedButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Repetir'))),
                  const SizedBox(width: 10),
                  Expanded(
                      child: OutlinedButton.icon(
                    onPressed: () => setState(() => _adjusting = !_adjusting),
                    icon: const Icon(Icons.crop_rotate),
                    label:
                        Text(_adjusting ? 'Listo ajuste' : 'Ajustar esquinas'),
                  )),
                ]),
                const SizedBox(height: 8),
                SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(context, widget.image),
                      icon: const Icon(Icons.check),
                      label: const Text('Aceptar y continuar'),
                    )),
              ])),
        ])),
      );
}

class _AdjustmentOverlay extends StatelessWidget {
  const _AdjustmentOverlay();

  @override
  Widget build(BuildContext context) =>
      IgnorePointer(child: CustomPaint(painter: _GuidePainter()));
}

class _GuidePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFFF5F42)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    final rect = Rect.fromLTWH(size.width * .06, size.height * .06,
        size.width * .88, size.height * .88);
    canvas.drawRect(rect, paint);
    final dot = Paint()..color = const Color(0xFFFF5F42);
    for (final point in [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft
    ]) {
      canvas.drawCircle(point, 8, dot);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _FormPage extends StatefulWidget {
  const _FormPage({required this.image});
  final _PreviewImage image;

  @override
  State<_FormPage> createState() => _FormPageState();
}

class _FormPageState extends State<_FormPage> {
  final _name = TextEditingController();
  final _paternal = TextEditingController();
  final _maternal = TextEditingController();
  final _curp = TextEditingController();
  final _voter = TextEditingController();
  final _street = TextEditingController();
  final _number = TextEditingController();
  final _colony = TextEditingController();
  final _cp = TextEditingController();
  final _section = TextEditingController();
  final _municipality = TextEditingController();
  final _phone = TextEditingController();
  final _reference = TextEditingController();
  DateTime? _birthDate;
  Vinculo _vinculo = Vinculo.simpatizante;
  String? _error;

  @override
  void initState() {
    super.initState();
    if (widget.image.synthetic) {
      _name.text = 'PRUEBA';
      _paternal.text = 'SINTETICA';
      _maternal.text = 'FICTICIA';
      _birthDate = DateTime(1990, 4, 10);
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _paternal,
      _maternal,
      _curp,
      _voter,
      _street,
      _number,
      _colony,
      _cp,
      _section,
      _municipality,
      _phone,
      _reference
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _selectDate() async {
    final date = await showDatePicker(
        context: context,
        firstDate: DateTime(1900),
        lastDate: DateTime.now(),
        initialDate: _birthDate ?? DateTime(1990, 4, 10));
    if (date != null) setState(() => _birthDate = date);
  }

  void _save() {
    if (_name.text.trim().isEmpty || _birthDate == null) {
      setState(
          () => _error = 'Completa nombre y fecha para guardar el fixture.');
      return;
    }
    final now = DateTime.now();
    final id = 'PREVIEW-${now.microsecondsSinceEpoch}';
    Navigator.pop(
        context,
        IdcRecord(
          id: id,
          jornadaId: 'PREVIEW_TEMPORAL',
          nombre: _name.text.trim(),
          paterno: _paternal.text.trim(),
          materno: _maternal.text.trim(),
          fechaNacimiento: _birthDate!,
          municipioInegi: '00000',
          filenameStem: id,
          filename: '$id.json',
          dedupeKey: '$id-${_name.text.trim()}',
          createdAt: now,
          vinculo: _vinculo,
          origenCaptura: widget.image.origin,
          curp: _curp.text.trim().isEmpty ? null : _curp.text.trim(),
          claveElector: _voter.text.trim().isEmpty ? null : _voter.text.trim(),
          sourceImageFilename: '$id.png',
          calle: _street.text.trim(),
          numeroDomicilio: _number.text.trim(),
          colonia: _colony.text.trim(),
          cp: _cp.text.trim(),
          seccion: _section.text.trim(),
          municipio: _municipality.text.trim(),
          numeroTelefonico: _phone.text.trim(),
          referente: _reference.text.trim(),
        ));
  }

  Widget _field(String label, TextEditingController controller) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: TextField(
            controller: controller,
            decoration: InputDecoration(
                labelText: label, border: const OutlineInputBorder())),
      );

  Widget _group(String title, List<Widget> children) => Card(
          child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 10),
          ...children,
        ]),
      ));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Formulario de revisión')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          Card(
              child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(children: [
                    Expanded(
                        child: Column(children: [
                      Image.memory(widget.image.bytes,
                          height: 100, fit: BoxFit.contain),
                      const Text('Frente')
                    ])),
                    Expanded(
                        child: Column(children: [
                      Image.memory(widget.image.bytes,
                          height: 100, fit: BoxFit.contain),
                      const Text('Vista previa')
                    ])),
                  ]))),
          _group('Identidad', [
            _field('Nombre(s)', _name),
            _field('Apellido paterno', _paternal),
            _field('Apellido materno', _maternal),
            _field('CURP', _curp),
            _field('Clave de elector', _voter),
            ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fecha de nacimiento'),
                subtitle: Text(_birthDate == null
                    ? 'Selecciona para el fixture temporal'
                    : '${_birthDate!.day}/${_birthDate!.month}/${_birthDate!.year}'),
                trailing: IconButton(
                    onPressed: _selectDate,
                    icon: const Icon(Icons.calendar_month))),
            if (widget.image.synthetic)
              const Text('Campos ficticios precargados solo para el fixture.'),
          ]),
          _group('Domicilio', [
            _field('Calle', _street),
            _field('Número de domicilio', _number),
            _field('Colonia', _colony),
            _field('Código postal', _cp),
            _field('Municipio', _municipality)
          ]),
          _group('Electoral y contacto', [
            _field('Sección', _section),
            _field('Teléfono', _phone),
            _field('Referente', _reference),
            DropdownButtonFormField<Vinculo>(
                initialValue: _vinculo,
                decoration: const InputDecoration(labelText: 'Vínculo'),
                items: Vinculo.values
                    .map((value) =>
                        DropdownMenuItem(value: value, child: Text(value.name)))
                    .toList(),
                onChanged: (value) {
                  if (value != null) setState(() => _vinculo = value);
                }),
          ]),
          if (_error != null)
            Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error))),
          FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Guardar localmente')),
          const SizedBox(height: 8),
          const Text(
              'La ficha se guarda en memoria temporal. No hay envío remoto.'),
        ]),
      );
}
