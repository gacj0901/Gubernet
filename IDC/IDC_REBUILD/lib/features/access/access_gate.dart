import 'package:flutter/material.dart';

import '../../core/storage/file_store.dart';
import '../../core/storage/profile_registry.dart';
import '../../core/storage/profile_session.dart';
import 'access_screen.dart';
import 'options_page.dart';

/// Gate de arranque tras el splash (T11f2): con sesión activa entra
/// directo a Captura con el store del perfil; sin sesión muestra la
/// pantalla de acceso con los perfiles guardados.
///
/// [home] construye la pantalla real (Captura) con el store ya abierto;
/// en pruebas es un marcador. [legacyDatabaseFile] alimenta la migración
/// del primer perfil creado desde el acceso.
class AccessGate extends StatefulWidget {
  const AccessGate({
    required this.session,
    required this.home,
    this.adoptExistingStore,
    this.adoptLegacyStore,
    super.key,
  });

  final ProfileSessionController session;
  final WidgetBuilder home;

  /// Store ya abierto por `main()` cuando había perfil activo persistido.
  final FileStore? adoptExistingStore;

  /// Store histórico abierto sin sesión (primera vez).
  final FileStore? adoptLegacyStore;

  @override
  State<AccessGate> createState() => _AccessGateState();
}

class _AccessGateState extends State<AccessGate> {
  bool _resolviendo = true;
  bool _conSesion = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    final existing = widget.adoptExistingStore;
    final legacy = widget.adoptLegacyStore;
    if (existing != null) {
      final identifier = widget.session.globalLayout.profileIdentifier;
      final profiles = await widget.session.listProfiles();
      LocalProfile? profile;
      if (identifier != null) {
        for (final candidate in profiles) {
          if (candidate.identifier == identifier) {
            profile = candidate;
            break;
          }
        }
      }
      profile ??= profiles.isEmpty
          ? LocalProfile(
              identifier: identifier ?? '',
              type: LocalProfileType.local,
              createdAt: DateTime.now(),
              lastUsedAt: DateTime.now(),
            )
          : profiles.first;
      widget.session.adoptExisting(
        layout: existing.layout,
        profile: profile,
        database: existing.database,
        store: existing,
      );
    } else if (legacy != null) {
      widget.session.adoptLegacy(
        database: legacy.database,
        store: legacy,
      );
    }
    LocalProfile? resolved;
    try {
      resolved = await widget.session.resolve();
    } catch (_) {
      resolved = null;
    }
    if (!mounted) return;
    setState(() {
      _resolviendo = false;
      _conSesion = resolved != null && widget.session.hasSession;
    });
  }

  Future<void> _refreshEntries() async {
    LocalProfile? resolved;
    try {
      resolved = await widget.session.resolve();
    } catch (_) {
      resolved = null;
    }
    if (!mounted) return;
    setState(() {
      _resolviendo = false;
      _conSesion = resolved != null && widget.session.hasSession;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_resolviendo) {
      return const Scaffold(body: SizedBox.shrink());
    }
    if (!_conSesion) {
      return AccessScreen(
        session: widget.session,
        onEnter: _refreshEntries,
      );
    }
    return SessionScope(
      controller: widget.session,
      onSessionChanged: _refreshEntries,
      child: Builder(
        builder: (context) => widget.home(context),
      ),
    );
  }
}

/// Acceso a la sesión de perfil desde cualquier pantalla bajo el gate.
class SessionScope extends InheritedWidget {
  const SessionScope({
    required this.controller,
    required this.onSessionChanged,
    required super.child,
    super.key,
  });

  final ProfileSessionController controller;
  final Future<void> Function() onSessionChanged;

  static SessionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SessionScope>();

  static SessionScope of(BuildContext context) {
    final scope = maybeOf(context);
    if (scope == null) {
      throw StateError('Sin sesión de perfil en el árbol de widgets.');
    }
    return scope;
  }

  @override
  bool updateShouldNotify(SessionScope oldWidget) =>
      controller != oldWidget.controller ||
      onSessionChanged != oldWidget.onSessionChanged;
}

/// Abre Opciones (punto 6) o, sin sesión en alcance, no hace nada.
Future<void> openOptions(BuildContext context) async {
  final scope = SessionScope.maybeOf(context);
  if (scope == null) return;
  await Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => OpcionesPage(
        session: scope.controller,
        onSessionChanged: scope.onSessionChanged,
      ),
    ),
  );
}
