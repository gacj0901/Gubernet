import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/idc_record.dart';
import '../../core/pipeline/capture_pipeline.dart';
import '../../ui/idc_tokens.dart';
import 'form_save_plan.dart';

/// T11c — Página de formulario de credencial (revisión/edición), revestida
/// con los tokens de `lib/ui/idc_tokens.dart` (T11a/T11b). El puente
/// `FormPalette` queda eliminado: esta página consume directamente
/// [IdcTokens] y el rol de tema vigente (`Theme.of(context).idc`).
///
/// Bloques: identidad, domicilio, electoral, contacto y vínculo al final
/// (segmento Simpatizante por defecto; Afiliado/Comité). Se prellena desde
/// un [CaptureRecordDraft] (recién capturado) o desde un [IdcRecord]
/// existente. Los derivados (fecha/estado de nacimiento, INEGI) se muestran
/// atenuados y no editables; el filo ámbar marca lo dudoso; el punto
/// naranja marca los campos manuales.
///
/// Miniaturas Frente/Reverso fijas arriba: al tocar una se despliega la
/// imagen grande sobre [IdcTokens.pantalla] con cambio de lado y cierre
/// discreto; al cerrar, el formulario conserva su estado intacto.
///
/// Apertura en lectura: sin «Guardar local» y sin tecla naranja; solo un
/// botón pequeño «Editar» en acero ([IdcKeyButton]). Al tocar Editar se
/// habilitan los campos, «Guardar local» es la única tecla naranja
/// ([IdcPrimaryButton], anclada abajo) y «Cancelar» queda en acero.
/// Sin botón de envío. Un campo dudoso sin corregir guarda igual y el
/// registro queda REVISAR: ese comportamiento no cambia.
///
/// Persistencia: si existe [existingRecord], guarda con
/// `FileStore.saveEditedRecord` (vía [onSaveEdited]). Si viene de un draft,
/// delega en [onSaveDraft] — la creación del pendiente (copia de imagen,
/// stem, dedupe) la decide el llamador; este widget no inventa archivos.
class CredentialFormPage extends StatefulWidget {
  const CredentialFormPage({
    required this.plan,
    this.existingRecord,
    this.draft,
    this.originalImagePath,
    this.digitalizedImagePath,
    this.onSaveEdited,
    this.onSaveDraft,
    super.key,
  });

  /// Decisión del plan puro: señales, derivados y estado/motivos.
  final FormSaveDecision plan;

  /// Registro existente a editar (modo edición vía saveEditedRecord).
  final IdcRecord? existingRecord;

  /// Borrador de captura (modo creación vía onSaveDraft).
  final CaptureRecordDraft? draft;

  /// Miniaturas expandibles (rutas locales; pueden ser nulas). La primera
  /// ruta ocupa el lado Frente y la segunda el lado Reverso del visor.
  final String? originalImagePath;
  final String? digitalizedImagePath;

  /// Persistencia en modo edición. Recibe el registro editado.
  final Future<void> Function(IdcRecord edited)? onSaveEdited;

  /// Persistencia en modo draft. Recibe plan + valores editados.
  final Future<void> Function(
    FormSaveDecision plan,
    Map<String, String> editedValues,
  )? onSaveDraft;

  @override
  State<CredentialFormPage> createState() => _CredentialFormPageState();
}

class _Block {
  const _Block(this.title, this.fields);
  final String title;
  final List<_FieldSpec> fields;
}

class _FieldSpec {
  const _FieldSpec(this.key, this.label);
  final String key;
  final String label;
}

/// Campos con valor en IBM Plex Mono 14/500 (tokens `valorMono`).
const Set<String> _monoFields = <String>{
  'curp',
  'claveElector',
  'seccion',
  'cp',
  'telefono',
};

const List<_Block> _blocks = <_Block>[
  _Block('Identidad', <_FieldSpec>[
    _FieldSpec('nombre', 'Nombre(s)'),
    _FieldSpec('paterno', 'Apellido paterno'),
    _FieldSpec('materno', 'Apellido materno'),
    _FieldSpec('curp', 'CURP'),
    _FieldSpec('fechaNacimiento', 'Fecha de nacimiento'),
    _FieldSpec('estadoNacimiento', 'Estado de nacimiento'),
  ]),
  _Block('Domicilio', <_FieldSpec>[
    _FieldSpec('calle', 'Calle'),
    _FieldSpec('numeroDomicilio', 'Número'),
    _FieldSpec('colonia', 'Colonia'),
    _FieldSpec('cp', 'C.P.'),
    _FieldSpec('municipio', 'Municipio'),
  ]),
  _Block('Electoral', <_FieldSpec>[
    _FieldSpec('claveElector', 'Clave de elector'),
    _FieldSpec('seccion', 'Sección'),
  ]),
  _Block('Contacto', <_FieldSpec>[
    _FieldSpec('telefono', 'Teléfono'),
    _FieldSpec('referente', 'Referente'),
  ]),
];

class _CredentialFormPageState extends State<CredentialFormPage> {
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  final Map<String, String> _initialValues = <String, String>{};
  bool _editing = false;
  bool _saving = false;
  Vinculo _vinculo = Vinculo.simpatizante;
  Vinculo? _initialVinculo;
  String? _error;

  FormSaveDecision get _plan => widget.plan;

  @override
  void initState() {
    super.initState();
    for (final block in _blocks) {
      for (final field in block.fields) {
        final decision = _plan[field.key];
        final text = decision?.value ?? '';
        _controllers[field.key] = TextEditingController(text: text);
        _initialValues[field.key] = text;
      }
    }
    _vinculo = widget.existingRecord?.vinculo ?? Vinculo.simpatizante;
    _initialVinculo = _vinculo;
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, String> get _editedValues => <String, String>{
        for (final entry in _controllers.entries) entry.key: entry.value.text,
        'vinculo': _vinculo.name,
      };

  void _beginEdit() {
    setState(() {
      _editing = true;
      _error = null;
    });
  }

  void _cancelEdit() {
    setState(() {
      for (final entry in _controllers.entries) {
        entry.value.text = _initialValues[entry.key] ?? '';
      }
      _vinculo = _initialVinculo ?? Vinculo.simpatizante;
      _editing = false;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final existing = widget.existingRecord;
      if (existing != null && widget.onSaveEdited != null) {
        final edited = FormSavePlan.applyToRecord(
          existing,
          _editedValues,
          _plan,
        );
        await widget.onSaveEdited!(edited);
      } else if (widget.onSaveDraft != null) {
        await widget.onSaveDraft!(_plan, _editedValues);
      }
      if (mounted) {
        setState(() {
          _editing = false;
          _saving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'No se pudo guardar localmente: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    return Scaffold(
      backgroundColor: tema.chasis,
      appBar: AppBar(
        backgroundColor: tema.chasis,
        foregroundColor: tema.texto,
        title: const Text('Formulario de credencial'),
      ),
      body: Column(
        children: <Widget>[
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                _thumbnails(context),
                const SizedBox(height: 16),
                for (final block in _blocks) ...<Widget>[
                  _blockCard(context, block),
                  const SizedBox(height: 16),
                ],
                _vinculoCard(context),
                if (_error != null) ...<Widget>[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(color: IdcTokens.accion),
                  ),
                ],
              ],
            ),
          ),
          _saveBar(context),
        ],
      ),
    );
  }

  Widget _card(BuildContext context, Widget child) {
    final tema = Theme.of(context).idc;
    return Card(
      elevation: 0,
      color: tema.superficie,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
        side: BorderSide(color: tema.borde),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: child,
      ),
    );
  }

  Widget _blockCard(BuildContext context, _Block block) {
    final tema = Theme.of(context).idc;
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            block.title,
            style:
                IdcTokens.etiquetaBloque.copyWith(color: tema.textoSecundario),
          ),
          const SizedBox(height: 8),
          for (final field in block.fields) _fieldRow(context, field),
        ],
      ),
    );
  }

  Widget _fieldRow(BuildContext context, _FieldSpec field) {
    final tema = Theme.of(context).idc;
    final decision = _plan[field.key];
    final signal = decision?.signal ?? FormFieldSignal.neutral;
    final derived = signal == FormFieldSignal.derived;
    final editable = _editing && !derived && (decision?.editable ?? true);
    final controller = _controllers[field.key]!;

    final borderColor = switch (signal) {
      FormFieldSignal.amber => tema.revisar,
      FormFieldSignal.orange => IdcTokens.accion,
      _ => null,
    };
    final textColor = derived ? tema.textoSecundario : tema.texto;
    final valueStyle = (_monoFields.contains(field.key)
            ? IdcTokens.valorMono
            : IdcTokens.valor)
        .copyWith(color: textColor);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          if (signal == FormFieldSignal.orange)
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Icon(
                Icons.circle,
                size: 10,
                color: IdcTokens.accion,
                key: Key('attention-dot'),
              ),
            ),
          Expanded(
            child: TextField(
              key: Key('field-${field.key}'),
              controller: controller,
              enabled: editable,
              readOnly: !editable,
              style: valueStyle,
              decoration: InputDecoration(
                labelText: field.label,
                labelStyle: IdcTokens.etiquetaCampo.copyWith(color: textColor),
                enabledBorder: borderColor == null
                    ? null
                    : OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(IdcTokens.radioCampo),
                        borderSide: BorderSide(color: borderColor, width: 2),
                      ),
                focusedBorder: borderColor == null
                    ? null
                    : OutlineInputBorder(
                        borderRadius:
                            BorderRadius.circular(IdcTokens.radioCampo),
                        borderSide: BorderSide(color: borderColor, width: 2),
                      ),
                suffixIcon: signal == FormFieldSignal.amber
                    ? Icon(Icons.help_outline, color: tema.revisar)
                    : signal == FormFieldSignal.derived
                        ? Icon(Icons.verified_outlined,
                            color: tema.textoSecundario)
                        : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _vinculoCard(BuildContext context) {
    final tema = Theme.of(context).idc;
    return _card(
      context,
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            'Vínculo',
            style:
                IdcTokens.etiquetaBloque.copyWith(color: tema.textoSecundario),
          ),
          const SizedBox(height: 8),
          SegmentedButton<Vinculo>(
            segments: <ButtonSegment<Vinculo>>[
              for (final vinculo in Vinculo.values)
                ButtonSegment<Vinculo>(
                  value: vinculo,
                  label: Text(_vinculoLabel(vinculo)),
                ),
            ],
            selected: <Vinculo>{_vinculo},
            showSelectedIcon: false,
            onSelectionChanged: !_editing
                ? null
                : (selection) {
                    if (selection.isNotEmpty) {
                      setState(() => _vinculo = selection.first);
                    }
                  },
            style: ButtonStyle(
              backgroundColor: WidgetStateProperty.resolveWith<Color?>(
                (states) => states.contains(WidgetState.selected)
                    ? IdcTokens.accion
                    : tema.superficieAlta,
              ),
              foregroundColor: WidgetStateProperty.resolveWith<Color?>(
                (states) => states.contains(WidgetState.selected)
                    ? IdcTokens.oscuroTexto
                    : tema.texto,
              ),
              side: WidgetStateProperty.all(BorderSide(color: tema.borde)),
              shape: WidgetStateProperty.all(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
                ),
              ),
              textStyle: WidgetStateProperty.all(IdcTokens.segmento),
            ),
          ),
        ],
      ),
    );
  }

  String _vinculoLabel(Vinculo vinculo) => switch (vinculo) {
        Vinculo.simpatizante => 'Simpatizante',
        Vinculo.afiliado => 'Afiliado',
        Vinculo.comite => 'Comité',
      };

  Widget _saveBar(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: _editing
            ? Row(
                children: <Widget>[
                  Expanded(
                    child: IdcPrimaryButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? 'Guardando…' : 'Guardar local'),
                    ),
                  ),
                  const SizedBox(width: IdcTokens.separacionTeclas),
                  SizedBox(
                    width: 132,
                    child: IdcKeyButton(
                      onPressed: _saving ? null : _cancelEdit,
                      child: const Text('Cancelar'),
                    ),
                  ),
                ],
              )
            : Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: 132,
                  child: IdcKeyButton(
                    onPressed: _beginEdit,
                    child: const Text('Editar'),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _thumbnails(BuildContext context) {
    final slots = <({String path, String label, Key key})>[
      if (widget.originalImagePath != null &&
          widget.originalImagePath!.isNotEmpty)
        (
          path: widget.originalImagePath!,
          label: 'Frente',
          key: const Key('thumb-frente'),
        ),
      if (widget.digitalizedImagePath != null &&
          widget.digitalizedImagePath!.isNotEmpty)
        (
          path: widget.digitalizedImagePath!,
          label: 'Reverso',
          key: const Key('thumb-reverso'),
        ),
    ];
    if (slots.isEmpty) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        for (var i = 0; i < slots.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 12),
          Expanded(
            child: _Thumbnail(
              path: slots[i].path,
              label: slots[i].label,
              thumbKey: slots[i].key,
              onTap: () => _openViewer(i),
            ),
          ),
        ],
      ],
    );
  }

  void _openViewer(int initialSide) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _FormImageViewer(
          frontPath: widget.originalImagePath,
          backPath: widget.digitalizedImagePath,
          initialSide: initialSide,
        ),
      ),
    );
  }
}

/// Miniatura expandible (radio 8): toca para ver la imagen grande.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.path,
    required this.label,
    required this.thumbKey,
    required this.onTap,
  });

  final String path;
  final String label;
  final Key thumbKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    final file = File(path);
    return InkWell(
      key: thumbKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(IdcTokens.radioMiniatura),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AspectRatio(
            aspectRatio: 4 / 3,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(IdcTokens.radioMiniatura),
              child: Container(
                color: tema.superficieAlta,
                child: file.existsSync()
                    ? Image.file(
                        file,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) =>
                            const Center(child: Icon(Icons.broken_image)),
                      )
                    : const Center(child: Icon(Icons.image_not_supported)),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            style:
                IdcTokens.etiquetaCampo.copyWith(color: tema.textoSecundario),
          ),
        ],
      ),
    );
  }
}

/// Imagen grande a pantalla completa sobre [IdcTokens.pantalla]: cambio
/// Frente/Reverso y cierre discreto, sin marca ni textos decorativos.
/// Al cerrar, la ruta anterior (el formulario) conserva su estado.
class _FormImageViewer extends StatefulWidget {
  const _FormImageViewer({
    required this.frontPath,
    required this.backPath,
    required this.initialSide,
  });

  final String? frontPath;
  final String? backPath;
  final int initialSide;

  @override
  State<_FormImageViewer> createState() => _FormImageViewerState();
}

class _FormImageViewerState extends State<_FormImageViewer> {
  late int _side;

  String? get _path => _side == 0 ? widget.frontPath : widget.backPath;

  bool get _hasBoth =>
      (widget.frontPath != null && widget.frontPath!.isNotEmpty) &&
      (widget.backPath != null && widget.backPath!.isNotEmpty);

  @override
  void initState() {
    super.initState();
    _side = widget.initialSide == 1 && _hasBoth ? 1 : 0;
  }

  @override
  Widget build(BuildContext context) {
    final path = _path;
    final file = (path != null && path.isNotEmpty) ? File(path) : null;
    return Scaffold(
      key: const Key('visor-scaffold'),
      backgroundColor: IdcTokens.pantalla,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Align(
              alignment: Alignment.centerRight,
              child: IconButton(
                key: const Key('visor-cerrar'),
                icon: const Icon(Icons.close),
                color: IdcTokens.sobreImagen,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: Center(
                child: file != null && file.existsSync()
                    ? Image.file(
                        file,
                        key: const Key('visor-foto'),
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            const Icon(
                          Icons.broken_image,
                          color: IdcTokens.sobreImagen,
                        ),
                      )
                    : const Icon(
                        Icons.image_not_supported,
                        color: IdcTokens.sobreImagen,
                      ),
              ),
            ),
            if (_hasBoth)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    _sideButton(
                      key: const Key('visor-frente'),
                      label: 'Frente',
                      active: _side == 0,
                      onPressed: () => setState(() => _side = 0),
                    ),
                    const SizedBox(width: 24),
                    _sideButton(
                      key: const Key('visor-reverso'),
                      label: 'Reverso',
                      active: _side == 1,
                      onPressed: () => setState(() => _side = 1),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sideButton({
    required Key key,
    required String label,
    required bool active,
    required VoidCallback onPressed,
  }) {
    return TextButton(
      key: key,
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: IdcTokens.sobreImagen,
        textStyle: IdcTokens.segmento.copyWith(
          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
        ),
      ),
      child: Text(label),
    );
  }
}
