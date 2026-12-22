import 'package:flutter/material.dart';

import '../../core/storage/profile_registry.dart';
import '../../core/storage/profile_session.dart';
import '../../ui/idc_tokens.dart';
import 'delete_profile_confirmation.dart';

/// Opciones del espacio activo (punto 6): perfil, tipo y conteo real;
/// Salir en acero limpia la sesión y regresa al acceso; Eliminar usa la
/// misma confirmación con identificador y conteo y también regresa.
class OpcionesPage extends StatefulWidget {
  const OpcionesPage({
    required this.session,
    required this.onSessionChanged,
    super.key,
  });

  final ProfileSessionController session;
  final Future<void> Function() onSessionChanged;

  @override
  State<OpcionesPage> createState() => _OpcionesPageState();
}

class _OpcionesPageState extends State<OpcionesPage> {
  int _count = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final profile = widget.session.currentProfile;
    if (profile == null) return;
    final count =
        await widget.session.opener.countRecords(widget.session.currentLayout!);
    if (!mounted) return;
    setState(() => _count = count);
  }

  Future<void> _signOut() async {
    await widget.session.signOut();
    await widget.onSessionChanged();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final profile = widget.session.currentProfile;
    if (profile == null) return;
    final count = await widget.session.countFilesFor(profile.identifier);
    if (!mounted) return;
    final confirmed = await showDeleteProfileConfirmation(
      context,
      layout: widget.session.globalLayout,
      profile: profile,
      fileCount: count,
    );
    if (!confirmed || !mounted) return;
    await widget.session.deleteActive();
    await widget.onSessionChanged();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final tema = Theme.of(context).idc;
    final profile = widget.session.currentProfile;
    return Scaffold(
      appBar: AppBar(title: const Text('Opciones')),
      body: ListView(
        padding: const EdgeInsets.all(IdcTokens.margenPantalla),
        children: [
          if (profile != null) ...[
            Text(
              profile.identifier,
              key: const ValueKey('options-identifier'),
              style: IdcTokens.valorMono.copyWith(color: tema.texto),
            ),
            const SizedBox(height: 6),
            Text(
              '${profile.type == LocalProfileType.gubernet ? 'Gubernet' : 'Local'} · $_count registro(s)',
              key: const ValueKey('options-count'),
              style: IdcTokens.valor.copyWith(
                color: tema.textoSecundario,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 28),
          ],
          IdcKeyButton(
            key: const ValueKey('options-sign-out'),
            onPressed: _signOut,
            child: const Text('SALIR'),
          ),
          const SizedBox(height: 12),
          IdcKeyButton(
            key: const ValueKey('options-delete'),
            onPressed: _delete,
            child: const Text('ELIMINAR ESPACIO'),
          ),
        ],
      ),
    );
  }
}
