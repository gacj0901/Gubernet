import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/idc_record.dart';
import '../../core/pipeline/capture_pipeline.dart';
import 'form_palette.dart';
import 'form_save_plan.dart';

/// T09a — Página de formulario de credencial (revisión/edición).
///
/// Bloques: identidad, domicilio, electoral, contacto y vínculo al final
/// (Simpatizante por defecto; Afiliado/Comité). Se prellena desde un
/// [CaptureRecordDraft] (recién capturado) o desde un [IdcRecord] existente.
/// Los derivados (fecha/estado de nacimiento) se muestran atenuados y no
/// editables; el ámbar marca lo dudoso; el punto naranja marca
/// teléfono/referente manuscritos.
///
/// Apertura en lectura con botón pequeño «Editar»; «Guardar local» anclado
/// abajo. Sin botón de envío: el envío es de otra tarea (T09b).
///
/// Persistencia: si existe [existingRecord], guarda con
/// `FileStore.saveEditedRecord` (vía [onSaveEdited]). Si viene de un draft,
/// delega en [onSaveDraft] — la creación del pendiente (copia de imagen,
/// stem, dedupe) la decide el llamador; este widget no inventa archivos.
///
/// Paleta: [FormPalette] (deuda temporal del preview; contrato acero
/// azulado con naranja #FF4D00). No declarar la paleta provisional como
/// definitiva.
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

  /// Miniaturas expandibles (rutas locales; pueden ser nulas).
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
  bool _editing = false;
  bool _saving = false;
  Vinculo _vinculo = Vinculo.simpatizante;
  String? _error;

  FormSaveDecision get _plan => widget.plan;

  @override
  void initState() {
    super.initState();
    for (final block in _blocks) {
      for (final field in block.fields) {
        final decision = _plan[field.key];
        _controllers[field.key] = TextEditingController(
          text: decision?.value ?? '',
        );
      }
    }
    _vinculo = widget.existingRecord?.vinculo ?? Vinculo.simpatizante;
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
    return Scaffold(
      backgroundColor: FormPalette.background,
      appBar: AppBar(
        backgroundColor: FormPalette.header,
        foregroundColor: FormPalette.text,
        title: const Text('Formulario de credencial'),
        actions: <Widget>[
          if (!_editing)
            TextButton(
              onPressed: () => setState(() => _editing = true),
              child: const Text('Editar'),
            ),
        ],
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
                    style: const TextStyle(color: Colors.red),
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

  Widget _thumbnails(BuildContext context) {
    final original = widget.originalImagePath;
    final digitalized = widget.digitalizedImagePath;
    final hasAny =
        (original != null && original.isNotEmpty) ||
            (digitalized != null && digitalized.isNotEmpty);
    if (!hasAny) return const SizedBox.shrink();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        if (original != null && original.isNotEmpty)
          Expanded(
            child: _Thumbnail(
              path: original,
              label: 'Original',
              colorScheme: Theme.of(context).colorScheme,
            ),
          ),
        if (original != null && digitalized != null) const SizedBox(width: 12),
        if (digitalized != null && digitalized.isNotEmpty)
          Expanded(
            child: _Thumbnail(
              path: digitalized,
              label: 'Digitalizada',
              colorScheme: Theme.of(context).colorScheme,
            ),
          ),
      ],
    );
  }

  Widget _blockCard(BuildContext context, _Block block) {
    return Card(
      color: FormPalette.background,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              block.title,
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(color: FormPalette.text),
            ),
            const SizedBox(height: 8),
            for (final field in block.fields)
              _fieldRow(context, field),
          ],
        ),
      ),
    );
  }

  Widget _fieldRow(BuildContext context, _FieldSpec field) {
    final decision = _plan[field.key];
    final signal = decision?.signal ?? FormFieldSignal.neutral;
    final derived = signal == FormFieldSignal.derived;
    final editable = _editing && !derived && (decision?.editable ?? true);
    final controller = _controllers[field.key]!;

    final borderColor = switch (signal) {
      FormFieldSignal.amber => FormPalette.amber,
      FormFieldSignal.orange => FormPalette.attentionDot,
      _ => null,
    };
    final textColor = derived ? FormPalette.derivedText : FormPalette.text;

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
                color: FormPalette.attentionDot,
                key: Key('attention-dot'),
              ),
            ),
          Expanded(
            child: TextField(
              key: Key('field-${field.key}'),
              controller: controller,
              enabled: editable,
              readOnly: !editable,
              style: TextStyle(color: textColor),
              decoration: InputDecoration(
                labelText: field.label,
                labelStyle: TextStyle(color: textColor),
                enabledBorder: borderColor == null
                    ? null
                    : OutlineInputBorder(
                        borderSide: BorderSide(color: borderColor, width: 2),
                      ),
                focusedBorder: borderColor == null
                    ? null
                    : OutlineInputBorder(
                        borderSide: BorderSide(color: borderColor, width: 2),
                      ),
                suffixIcon: signal == FormFieldSignal.amber
                    ? const Icon(Icons.help_outline, color: FormPalette.amber)
                    : signal == FormFieldSignal.derived
                        ? const Icon(Icons.verified_outlined,
                            color: FormPalette.derivedText)
                        : null,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _vinculoCard(BuildContext context) {
    return Card(
      color: FormPalette.background,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              'Vínculo',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(color: FormPalette.text),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: <Widget>[
                for (final vinculo in Vinculo.values)
                  ChoiceChip(
                    label: Text(_vinculoLabel(vinculo)),
                    selected: _vinculo == vinculo,
                    onSelected: !_editing
                        ? null
                        : (selected) {
                            if (selected) {
                              setState(() => _vinculo = vinculo);
                            }
                          },
                  ),
              ],
            ),
          ],
        ),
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
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: FormPalette.primary,
              foregroundColor: Colors.white,
            ),
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Guardando…' : 'Guardar local'),
          ),
        ),
      ),
    );
  }
}

/// Miniatura expandible: toca para ver la imagen completa.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({
    required this.path,
    required this.label,
    required this.colorScheme,
  });

  final String path;
  final String label;
  final ColorScheme colorScheme;

  @override
  Widget build(BuildContext context) {
    final file = File(path);
    return InkWell(
      onTap: () => _expand(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          AspectRatio(
            aspectRatio: 4 / 3,
            child: Container(
              color: colorScheme.surfaceContainerHighest,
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
          const SizedBox(height: 4),
          Text(label, style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    );
  }

  void _expand(BuildContext context) {
    final file = File(path);
    showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(label,
                  style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 8),
              if (file.existsSync())
                Image.file(file, fit: BoxFit.contain)
              else
                const Text('Imagen no disponible'),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cerrar'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
