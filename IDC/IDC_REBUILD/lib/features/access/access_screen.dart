import 'package:flutter/material.dart';

import '../../core/storage/profile_registry.dart';
import '../../core/storage/profile_session.dart';
import '../../ui/idc_tokens.dart';
import 'delete_profile_confirmation.dart';

/// Pantalla de acceso (T11f2): logos por tema, perfiles guardados con
/// identificador en mono, tipo Local y conteo real; el último usado con
/// filo naranja. Tocar un perfil entra a su espacio; el gesto discreto
/// abre la confirmación de borrado ya existente.
///
/// Sin textos explicativos: solo marca, lista y dos acciones discretas
/// (nuevo identificador e ingresar a Gubernet).
class AccessScreen extends StatefulWidget {
  const AccessScreen({
    required this.session,
    required this.onEnter,
    super.key,
  });

  final ProfileSessionController session;
  final Future<void> Function() onEnter;

  @override
  State<AccessScreen> createState() => _AccessScreenState();
}

class _AccessScreenState extends State<AccessScreen> {
  List<LocalProfile> _profiles = const [];
  final Map<String, int> _counts = {};
  String? _lastUsedId;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final profiles = await widget.session.listProfiles();
    final activeId = await widget.session.registry
        .activeIdentifier(widget.session.globalLayout);
    String? lastId = activeId;
    var lastTime = DateTime.fromMillisecondsSinceEpoch(0);
    for (final profile in profiles) {
      if (profile.lastUsedAt.isAfter(lastTime)) {
        lastTime = profile.lastUsedAt;
        lastId = profile.identifier;
      }
      _counts[profile.identifier] =
          await widget.session.countRecordsFor(profile.identifier);
    }
    if (!mounted) return;
    setState(() {
      _profiles = profiles;
      _lastUsedId = lastId;
      _loaded = true;
    });
  }

  Future<void> _enter(String identifier) async {
    await widget.session.enterProfile(identifier);
    await widget.onEnter();
  }

  Future<void> _delete(LocalProfile profile) async {
    final count = await widget.session.countFilesFor(profile.identifier);
    if (!mounted) return;
    final confirmed = await showDeleteProfileConfirmation(
      context,
      layout: widget.session.globalLayout,
      profile: profile,
      fileCount: count,
    );
    if (!confirmed || !mounted) return;
    await widget.session.deleteProfileById(profile.identifier);
    setState(() {
      _profiles =
          _profiles.where((p) => p.identifier != profile.identifier).toList();
      _counts.remove(profile.identifier);
      if (_lastUsedId == profile.identifier) _lastUsedId = null;
    });
    await _load();
  }

  Future<void> _openNewIdentifier() async {
    final created = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => NewIdentifierPage(session: widget.session),
      ),
    );
    if (created == true) {
      await widget.onEnter();
    } else {
      await _load();
    }
  }

  Future<void> _openGubernet() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => const GubernetLoginPage(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    final oscuro = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(IdcTokens.margenPantalla),
          children: [
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.contain,
              child: Image.asset(
                'assets/brand/icono_idc_simplificado_1024.png',
                height: 56,
                key: const ValueKey('access-app-logo'),
              ),
            ),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.contain,
              child: Image.asset(
                oscuro
                    ? 'assets/brand/logo_gubernet_claro.png'
                    : 'assets/brand/logo_gubernet_oscuro.png',
                height: 28,
                key: const ValueKey('access-gubernet-logo'),
              ),
            ),
            const SizedBox(height: 28),
            if (_loaded && _profiles.isNotEmpty) ...[
              for (final profile in _profiles)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _ProfileTile(
                    profile: profile,
                    count: _counts[profile.identifier] ?? 0,
                    isLastUsed: profile.identifier == _lastUsedId,
                    onTap: () => _enter(profile.identifier),
                    onDelete: () => _delete(profile),
                  ),
                ),
              const SizedBox(height: 8),
            ],
            if (!_loaded) const SizedBox(height: 24),
            IdcKeyButton(
              key: const ValueKey('access-new-identifier'),
              onPressed: _openNewIdentifier,
              child: const Text('NUEVO IDENTIFICADOR'),
            ),
            const SizedBox(height: 16),
            TextButton(
              key: const ValueKey('access-gubernet-link'),
              onPressed: _openGubernet,
              child: Text(
                'Ingresar a Gubernet',
                style: IdcTokens.valor.copyWith(color: tema.textoSecundario),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileTile extends StatelessWidget {
  const _ProfileTile({
    required this.profile,
    required this.count,
    required this.isLastUsed,
    required this.onTap,
    required this.onDelete,
  });

  final LocalProfile profile;
  final int count;
  final bool isLastUsed;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    return Dismissible(
      key: ValueKey('profile-${profile.identifier}'),
      direction: DismissDirection.endToStart,
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 16),
        decoration: BoxDecoration(
          color: tema.revisar,
          borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
        ),
        child: Icon(Icons.delete_outline, color: tema.texto),
      ),
      confirmDismiss: (_) async {
        onDelete();
        return false;
      },
      child: Material(
        color: tema.superficie,
        borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
        child: InkWell(
          key: ValueKey('profile-tile-${profile.identifier}'),
          borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              color: tema.superficie,
              borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
              border: Border.all(color: tema.borde),
            ),
            child: Container(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: isLastUsed ? IdcTokens.accion : tema.borde,
                    width: isLastUsed ? 4 : 1,
                  ),
                ),
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            profile.identifier,
                            style:
                                IdcTokens.valorMono.copyWith(color: tema.texto),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${profile.type == LocalProfileType.gubernet ? 'Gubernet' : 'Local'} · $count registro(s)',
                            key:
                                ValueKey('profile-count-${profile.identifier}'),
                            style: IdcTokens.valor.copyWith(
                              color: tema.textoSecundario,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      key: ValueKey('profile-delete-${profile.identifier}'),
                      onPressed: onDelete,
                      icon: Icon(Icons.delete_outline,
                          color: tema.textoSecundario),
                      tooltip: 'Borrar espacio',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Nuevo identificador: campo en mono y la línea discreta del folio.
/// CONTINUAR es la única tecla naranja de esta pantalla; vacío o
/// duplicado dejan el filo en ámbar con una línea breve, sin alertas.
class NewIdentifierPage extends StatefulWidget {
  const NewIdentifierPage({required this.session, super.key});

  final ProfileSessionController session;

  @override
  State<NewIdentifierPage> createState() => _NewIdentifierPageState();
}

class _NewIdentifierPageState extends State<NewIdentifierPage> {
  final _controller = TextEditingController();
  String? _error;
  Set<String> _existing = const {};

  @override
  void initState() {
    super.initState();
    _loadExisting();
  }

  Future<void> _loadExisting() async {
    final profiles = await widget.session.listProfiles();
    if (!mounted) return;
    setState(() {
      _existing = profiles.map((p) => p.identifier).toSet();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _continue() async {
    final value = _controller.text.trim();
    if (value.isEmpty) {
      setState(() => _error = 'Escribe un identificador.');
      return;
    }
    if (_existing.contains(value)) {
      setState(() => _error = 'Ese identificador ya existe.');
      return;
    }
    await widget.session.createFirst(value);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    final conError = _error != null;
    return Scaffold(
      appBar: AppBar(title: const Text('Nuevo identificador')),
      body: ListView(
        padding: const EdgeInsets.all(IdcTokens.margenPantalla),
        children: [
          TextField(
            key: const ValueKey('new-identifier-field'),
            controller: _controller,
            style: IdcTokens.valorMono.copyWith(color: tema.texto),
            decoration: InputDecoration(
              labelText: 'IDENTIFICADOR',
              labelStyle: IdcTokens.etiquetaCampo.copyWith(
                color: tema.textoSecundario,
              ),
              filled: true,
              fillColor: tema.superficie,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
                borderSide: BorderSide(color: tema.borde),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
                borderSide: BorderSide(
                  color: conError ? tema.revisar : tema.borde,
                  width: conError ? 2 : 1,
                ),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
                borderSide: BorderSide(
                  color: conError ? tema.revisar : IdcTokens.accion,
                  width: 2,
                ),
              ),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _continue(),
          ),
          const SizedBox(height: 8),
          Text(
            'De tu identificador nace el folio de tus archivos',
            style: IdcTokens.valor.copyWith(
              color: tema.textoSecundario,
              fontSize: 13,
            ),
          ),
          if (conError) ...[
            const SizedBox(height: 6),
            Text(
              _error!,
              key: const ValueKey('new-identifier-error'),
              style: IdcTokens.valor.copyWith(
                color: tema.revisar,
                fontSize: 13,
              ),
            ),
          ],
          const SizedBox(height: 24),
          IdcPrimaryButton(
            key: const ValueKey('new-identifier-continue'),
            onPressed: _continue,
            child: const Text('CONTINUAR'),
          ),
        ],
      ),
    );
  }
}

/// Ingresar a Gubernet: la plataforma aún no existe. Al enviar solo se
/// muestra la línea discreta de no disponibilidad; no se crea sesión,
/// cuenta ni recuperación.
class GubernetLoginPage extends StatefulWidget {
  const GubernetLoginPage({super.key});

  @override
  State<GubernetLoginPage> createState() => _GubernetLoginPageState();
}

class _GubernetLoginPageState extends State<GubernetLoginPage> {
  bool _unavailable = false;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    InputDecoration decoration(String label) => InputDecoration(
          labelText: label,
          labelStyle: IdcTokens.etiquetaCampo.copyWith(
            color: tema.textoSecundario,
          ),
          filled: true,
          fillColor: tema.superficie,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
            borderSide: BorderSide(color: tema.borde),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
            borderSide: BorderSide(color: tema.borde),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
            borderSide: BorderSide(color: IdcTokens.accion, width: 2),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: const Text('Gubernet')),
      body: ListView(
        padding: const EdgeInsets.all(IdcTokens.margenPantalla),
        children: [
          TextField(
            key: const ValueKey('gubernet-user-field'),
            style: IdcTokens.valorMono.copyWith(color: tema.texto),
            decoration: decoration('USUARIO'),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('gubernet-password-field'),
            obscureText: true,
            style: IdcTokens.valorMono.copyWith(color: tema.texto),
            decoration: decoration('CONTRASEÑA'),
          ),
          const SizedBox(height: 24),
          IdcPrimaryButton(
            key: const ValueKey('gubernet-submit'),
            onPressed: () => setState(() => _unavailable = true),
            child: const Text('INGRESAR'),
          ),
          if (_unavailable) ...[
            const SizedBox(height: 12),
            Text(
              'Gubernet aún no está disponible',
              key: const ValueKey('gubernet-unavailable'),
              style: IdcTokens.valor.copyWith(
                color: tema.textoSecundario,
                fontSize: 13,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Fila discreta del identificador activo: abre Opciones desde el lote.
class ProfileIdentifierRow extends StatelessWidget {
  const ProfileIdentifierRow({
    required this.identifier,
    required this.recordCount,
    required this.onTap,
    super.key,
  });

  final String identifier;
  final int recordCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    return Material(
      color: tema.superficie,
      borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
      child: InkWell(
        key: const ValueKey('profile-identifier-row'),
        borderRadius: BorderRadius.circular(IdcTokens.radioTarjeta),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  identifier,
                  style: IdcTokens.valorMono.copyWith(color: tema.texto),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                '$recordCount registro(s)',
                style: IdcTokens.valorMono.copyWith(
                  color: tema.textoSecundario,
                  fontSize: 12,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.settings, color: tema.textoSecundario, size: 20),
            ],
          ),
        ),
      ),
    );
  }
}
