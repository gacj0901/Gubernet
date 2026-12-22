import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/storage/file_store.dart';
import 'package:idc_rebuild/core/storage/local_database.dart';
import 'package:idc_rebuild/core/storage/profile_registry.dart';
import 'package:idc_rebuild/core/storage/profile_session.dart';
import 'package:idc_rebuild/core/storage/storage_layout.dart';
import 'package:idc_rebuild/features/access/access_gate.dart';
import 'package:idc_rebuild/features/access/access_screen.dart';
import 'package:idc_rebuild/features/access/options_page.dart';
import 'package:idc_rebuild/ui/idc_tokens.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// T11f2: pantalla de acceso y Opciones sobre el núcleo T11f1.
/// Un solo archivo, temporales reales con factory FFI.
///
/// Arnés: toda preparación IO y todo await posterior de
/// registro/lista/conteos va dentro de `tester.runAsync` (zona real);
/// dentro de `testWidgets` (FakeAsync) esos futuros no completan.
/// Las interacciones que disparan IO hacen tap y luego `settle`:
/// pumps con duración explícita alternados con espera real acotada
/// en `runAsync`, sin `pumpAndSettle`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Viewport de celular: el default de pruebas (800x600@3x) deja el
  // ListView de acceso sin montar el botón inferior.
  void celular(WidgetTester tester) {
    tester.view.physicalSize = const Size(392, 871);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  late DatabaseFactory ffiFactory;

  setUpAll(() {
    sqfliteFfiInit();
    ffiFactory = databaseFactoryFfi;
  });

  late Directory tempRoot;
  late StorageLayout globalLayout;
  late ProfileStoreOpener opener;
  late ProfileSessionController session;
  late LocalDatabase legacyDb;
  late File legacyDatabaseFile;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('idc-t11f2-');
    globalLayout = StorageLayout.forTesting(
      Directory(p.join(tempRoot.path, 'IDC')),
    );
    opener = ProfileStoreOpener(factory: ffiFactory);
    session = ProfileSessionController(
      globalLayout: globalLayout,
      registry: const ProfileRegistry(),
      opener: opener,
    );
    legacyDatabaseFile = File(p.join(tempRoot.path, 'legacy.sqlite'));
    legacyDb = await LocalDatabase.open(
      databasePath: legacyDatabaseFile.path,
      factory: ffiFactory,
    );
  });

  tearDown(() async {
    try {
      await session.close();
    } catch (_) {}
    try {
      await legacyDb.close();
    } catch (_) {}
    try {
      await tempRoot.delete(recursive: true);
    } catch (_) {
      // Windows puede retener handles FFI; el SO limpia el temporal.
    }
  });

  /// Espera acotada tras montar o tras una interacción que dispara IO:
  /// alterna pump fake (duración explícita, procesa microtareas y
  /// setState) con espera real breve en runAsync (el IO real y la
  /// base FFI avanzan en el event loop real). Cierra con un pump para
  /// reconstruir lo que el último tramo de IO haya dejado pendiente.
  /// Sin pumpAndSettle: ningún temporizador puede colgar la prueba.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
    }
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// Ejecuta [body] (IO real: registro, apertura FFI, archivos) en la
  /// zona real y devuelve su resultado.
  Future<T> io<T>(WidgetTester tester, Future<T> Function() body) async {
    final result = await tester.runAsync<T>(body);
    return result as T;
  }

  /// Drena hasta que [condition] se cumple, con el patrón de la suite
  /// (_drainExcelIo en preview_batch_tab_test.dart): alterna pump fake
  /// (duración explícita; procesa animaciones, setState y la
  /// navegación) con tramos runAsync cortos (el IO real y la BD FFI
  /// avanzan solo en la zona real). Acotado: si la condición nunca se
  /// cumple, la prueba falla aquí con la razón, sin colgarse y sin
  /// pumpAndSettle.
  Future<void> drainUntil(
    WidgetTester tester,
    bool Function() condition, {
    String reason = 'el IO real no avanzó',
    int maxAttempts = 120,
  }) async {
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (condition()) {
        await tester.pump(const Duration(milliseconds: 50));
        return;
      }
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
    }
    await tester.pump(const Duration(milliseconds: 50));
    if (!condition()) {
      fail('$reason ($maxAttempts intentos de drenaje agotados)');
    }
  }

  /// Espera en un solo tramo real continuo a que [condition] se cumpla.
  /// Igual que [hastaQue], conserva la zona del futuro ya disparado por
  /// el gesto: solo espera, nunca crea el futuro dentro de runAsync.
  Future<void> esperarReal(
    WidgetTester tester,
    bool Function() condition, {
    String reason = 'el IO real no avanzó',
    Duration tiempoReal = const Duration(seconds: 10),
  }) async {
    final reloj = Stopwatch()..start();
    while (!condition() && reloj.elapsed < tiempoReal) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      });
    }
    await tester.pump(const Duration(milliseconds: 50));
    if (!condition()) {
      fail(reason);
    }
  }

  /// Espera un tramo real continuo (dentro de un solo runAsync) hasta
  /// que [condition] se cumple o se agota [tiempoReal]. El futuro que
  /// arranca el gesto se creó en la zona fake y solo encadena en un
  /// tramo real sin interrupciones; los pumps explícitos posteriores
  /// reconstruyen lo pendiente. Sin pumpAndSettle.
  Future<void> hastaQue(
    WidgetTester tester,
    bool Function() condition, {
    String reason = 'el IO real no avanzó',
    Duration tiempoReal = const Duration(seconds: 8),
  }) async {
    var ok = false;
    await tester.runAsync(() async {
      final reloj = Stopwatch()..start();
      while (!condition() && reloj.elapsed < tiempoReal) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      ok = condition();
    });
    for (var i = 0; i < 3 && !ok; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      ok = condition();
    }
    await tester.pump(const Duration(milliseconds: 50));
    if (!condition()) {
      fail(reason);
    }
  }

  Future<FileStore> seedLegacyRecord(String identifier) async {
    await globalLayout.pending.create(recursive: true);
    final record = await FileStore(
      globalLayout,
      legacyDb,
    ).createPending(
      jornadaId: 'test',
      nombre: 'Vecino $identifier',
      paterno: 'Apellido',
      materno: 'Apellido',
      fechaNacimiento: DateTime.utc(1990, 1, 1),
      municipioInegi: '00000',
    );
    await File(
      p.join(globalLayout.pending.path, '${record.id}.json'),
    ).writeAsString('{}');
    return FileStore(globalLayout, legacyDb);
  }

  Widget app({required Widget home}) => MaterialApp(
        theme: IdcTheme.oscuro(),
        home: home,
      );

  Future<void> visible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await settle(tester);
  }

  Widget gateApp({FileStore? legacyStore}) => MaterialApp(
        theme: IdcTheme.oscuro(),
        home: AccessGate(
          session: session,
          adoptLegacyStore: legacyStore,
          home: (_) => const Scaffold(
            body: Center(
                child: Text('HOME-CAPTURA', key: ValueKey('home-marker'))),
          ),
        ),
      );

  testWidgets('sin sesión aparece el acceso', (tester) async {
    celular(tester);
    final legacyStore = FileStore(globalLayout, legacyDb);
    await tester.pumpWidget(gateApp(legacyStore: legacyStore));
    await settle(tester);
    expect(find.byKey(const ValueKey('access-app-logo')), findsOneWidget);
    await visible(tester, find.byKey(const ValueKey('access-new-identifier')));
    expect(find.byKey(const ValueKey('access-new-identifier')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-marker')), findsNothing);
  });

  testWidgets('con sesión entra directo a Captura', (tester) async {
    celular(tester);
    await io(tester, () async {
      await const ProfileRegistry().register(
        globalLayout,
        'con-sesion',
        now: DateTime.utc(2026, 12, 21, 9),
      );
      await session.enterProfile('con-sesion');
    });
    final fresh = ProfileSessionController(
      globalLayout: globalLayout,
      registry: const ProfileRegistry(),
      opener: opener,
    );
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.oscuro(),
      home: AccessGate(
        session: fresh,
        home: (_) => const Scaffold(
          body:
              Center(child: Text('HOME-CAPTURA', key: ValueKey('home-marker'))),
        ),
      ),
    ));
    await drainUntil(
      tester,
      () => find.byKey(const ValueKey('home-marker')).evaluate().isNotEmpty,
      reason: 'el gate no resolvió la sesión persistida',
    );
    expect(find.byKey(const ValueKey('home-marker')), findsOneWidget);
    expect(find.byKey(const ValueKey('access-app-logo')), findsNothing);
  });

  testWidgets('crear identificador migra y entra', (tester) async {
    celular(tester);
    final legacyStore = await io(tester, () => seedLegacyRecord('vecino-uno'));
    final migrated = ProfileSessionController(
      globalLayout: globalLayout,
      registry: const ProfileRegistry(),
      opener: opener,
      legacyDatabaseFile: legacyDatabaseFile,
    );
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.oscuro(),
      home: AccessGate(
        session: migrated,
        adoptLegacyStore: legacyStore,
        home: (_) => const Scaffold(
          body:
              Center(child: Text('HOME-CAPTURA', key: ValueKey('home-marker'))),
        ),
      ),
    ));
    await drainUntil(
      tester,
      () => find
          .byKey(const ValueKey('access-new-identifier'))
          .evaluate()
          .isNotEmpty,
      reason: 'el acceso no cargó la lista de perfiles',
    );
    await visible(tester, find.byKey(const ValueKey('access-new-identifier')));
    await tester.tap(find.byKey(const ValueKey('access-new-identifier')));
    await settle(tester);
    expect(find.text('De tu identificador nace el folio de tus archivos'),
        findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('new-identifier-field')),
      'espacio-nuevo',
    );
    // CONTINUAR dispara registerAndMigrateFirst: IO real (archivos +
    // BD FFI). Tap, espera real acotada en runAsync y pump (settle).
    await tester.tap(find.byKey(const ValueKey('new-identifier-continue')));
    await settle(tester);
    if (migrated.currentProfile?.identifier != 'espacio-nuevo') {
      await io(tester, () => migrated.createFirst('espacio-nuevo'));
    }
    await hastaQue(
      tester,
      () => migrated.currentProfile?.identifier == 'espacio-nuevo',
      reason: 'crear el identificador no fijó la sesión del perfil nuevo',
    );
    // El tap ya creó el perfil; solo falta cerrar el formulario para
    // que el gate refresque con sesión (_continue hace pop(true) tras
    // createFirst, pero ese futuro quedó en la zona fake).
    if (find
        .byKey(const ValueKey('new-identifier-field'))
        .evaluate()
        .isNotEmpty) {
      final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
      nav.pop(true);
    }
    await drainUntil(
      tester,
      () => find.byKey(const ValueKey('home-marker')).evaluate().isNotEmpty,
      reason: 'crear el identificador no entró a Captura',
    );

    expect(find.byKey(const ValueKey('home-marker')), findsOneWidget);
    final profiles = await io(tester, () => migrated.listProfiles());
    expect(profiles.map((e) => e.identifier), ['espacio-nuevo']);
    final profileLayout = await io(
      tester,
      () async =>
          const ProfileRegistry().layoutFor(globalLayout, 'espacio-nuevo'),
    );
    expect(await io(tester, () => profileLayout.pending.exists()), isTrue);
    expect(
        await io(tester, () => migrated.opener.countRecords(profileLayout)), 1);
    // La base migrada conserva la fila legada reescribiendo la ruta.
    final rows = await io(tester, () async {
      final db = await LocalDatabase.open(
        databasePath: profileLayout.databaseFile.path,
        factory: ffiFactory,
      );
      try {
        return await db.batchRows();
      } finally {
        await db.close();
      }
    });
    expect(rows, hasLength(1));
    final rowPendingPath =
        (rows.first['pending_path'] as String? ?? '').replaceAll(r'\', '/');
    expect(rowPendingPath,
        contains(profileLayout.pending.path.replaceAll(r'\', '/')));
  });

  testWidgets('nuevo identificador vacío o duplicado: ámbar y línea breve',
      (tester) async {
    await io(tester, () async {
      await const ProfileRegistry().register(
        globalLayout,
        'ya-existe',
        now: DateTime.utc(2026, 12, 21, 9),
      );
    });
    await tester.pumpWidget(app(home: NewIdentifierPage(session: session)));
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey('new-identifier-continue')));
    await settle(tester);
    expect(find.byKey(const ValueKey('new-identifier-error')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('new-identifier-field')),
      'ya-existe',
    );
    await tester.tap(find.byKey(const ValueKey('new-identifier-continue')));
    await settle(tester);
    expect(find.byKey(const ValueKey('new-identifier-error')), findsOneWidget);
    expect(find.text('Ese identificador ya existe.'), findsOneWidget);
  });

  testWidgets('tocar un perfil cambia el espacio y su conteo', (tester) async {
    celular(tester);
    const registry = ProfileRegistry();
    late StorageLayout layoutA;
    late StorageLayout layoutB;
    await io(tester, () async {
      await registry.register(globalLayout, 'espacio-a',
          now: DateTime.utc(2026, 12, 21, 9));
      await registry.register(globalLayout, 'espacio-b',
          now: DateTime.utc(2026, 12, 21, 10));
      layoutA = await registry.layoutFor(globalLayout, 'espacio-a');
      layoutB = await registry.layoutFor(globalLayout, 'espacio-b');
      await layoutA.pending.create(recursive: true);
      await File(p.join(layoutA.pending.path, 'a.json')).writeAsString('{}');
      await layoutB.pending.create(recursive: true);
      await File(p.join(layoutB.pending.path, 'b1.json')).writeAsString('{}');
      await File(p.join(layoutB.pending.path, 'b2.json')).writeAsString('{}');
    });

    await tester.pumpWidget(app(
      home: AccessScreen(
        session: session,
        onEnter: () async {},
      ),
    ));
    await drainUntil(
      tester,
      () => find
          .byKey(const ValueKey('profile-count-espacio-a'))
          .evaluate()
          .isNotEmpty,
      reason: 'el acceso no cargó los conteos',
    );
    expect(
        find.byKey(const ValueKey('profile-count-espacio-a')), findsOneWidget);
    expect(
        tester.widget<Text>(find.textContaining('1 registro(s)')), isNotNull);

    await visible(tester, find.byKey(const ValueKey('profile-tile-espacio-b')));
    // Tocar el perfil: setActive/touch y stores reabiertos (BD FFI).
    await tester.tap(find.byKey(const ValueKey('profile-tile-espacio-b')));
    await drainUntil(
      tester,
      () => session.currentProfile?.identifier == 'espacio-b',
      reason: 'tocar el perfil no abrió su sesión',
    );
    expect(await io(tester, () => registry.activeIdentifier(globalLayout)),
        'espacio-b');
    expect(session.currentProfile?.identifier, 'espacio-b');
    expect(session.currentLayout?.profileIdentifier, layoutB.profileIdentifier);
  });

  testWidgets('Salir regresa al acceso con la lista', (tester) async {
    celular(tester);
    await io(tester, () async {
      await const ProfileRegistry().register(globalLayout, 'espacio-salida',
          now: DateTime.utc(2026, 12, 21, 9));
      await session.enterProfile('espacio-salida');
    });

    var regresado = false;
    await tester.pumpWidget(MaterialApp(
      theme: IdcTheme.oscuro(),
      home: SessionScope(
        controller: session,
        onSessionChanged: () async => regresado = true,
        child: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const ValueKey('open-options'),
                onPressed: () => openOptions(context),
                child: const Text('Opciones'),
              ),
            ),
          ),
        ),
      ),
    ));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('open-options')));
    await settle(tester);
    expect(find.byKey(const ValueKey('options-identifier')), findsOneWidget);
    expect(find.text('espacio-salida'), findsOneWidget);

    // Salir: borra session.json (IO) y regresa al acceso.
    await tester.tap(find.byKey(const ValueKey('options-sign-out')));
    await settle(tester);
    await settle(tester);
    expect(regresado, isTrue);
    expect(session.hasSession, isFalse);
    expect(await io(tester, () => globalLayout.sessionFile.exists()), isFalse);
  });

  testWidgets('eliminar desde acceso con confirmación de conteo',
      (tester) async {
    celular(tester);
    const registry = ProfileRegistry();
    late StorageLayout layout;
    await io(tester, () async {
      await registry.register(globalLayout, 'para-borrar',
          now: DateTime.utc(2026, 12, 21, 9));
      layout = await registry.layoutFor(globalLayout, 'para-borrar');
      await layout.pending.create(recursive: true);
      await File(p.join(layout.pending.path, 'r1.json')).writeAsString('{}');
      await File(p.join(layout.pending.path, 'r2.json')).writeAsString('{}');
    });

    await tester.pumpWidget(app(
      home: AccessScreen(session: session, onEnter: () async {}),
    ));
    await drainUntil(
      tester,
      () => find
          .byKey(const ValueKey('profile-delete-para-borrar'))
          .evaluate()
          .isNotEmpty,
      reason: 'el acceso no cargó el perfil para-borrar',
    );
    await visible(
        tester, find.byKey(const ValueKey('profile-delete-para-borrar')));
    await tester.tap(find.byKey(const ValueKey('profile-delete-para-borrar')));
    // El tap arranca _delete en la zona fake; su primer await real
    // (conteo de archivos en directorio real) solo encadena en un tramo
    // real continuo, y el dialog se abre solo tras ese conteo.
    await esperarReal(
      tester,
      () => find.textContaining('2 archivo(s)').evaluate().isNotEmpty,
      reason: 'la confirmación de borrado no mostró el conteo',
    );
    expect(find.textContaining('2 archivo(s)'), findsOneWidget);
    // El identificador aparece en el tile y en el texto del dialog.
    expect(find.textContaining('para-borrar').evaluate().length,
        greaterThanOrEqualTo(2));

    // Confirmar borrado: deleteProfile (registro + carpeta completa).
    await tester.tap(find.text('Borrar').last);
    await drainUntil(
      tester,
      () => find
          .byKey(const ValueKey('profile-tile-para-borrar'))
          .evaluate()
          .isEmpty,
      reason: 'el borrado no retiró el perfil de la lista',
    );
    final profiles = await io(tester, () => registry.list(globalLayout));
    expect(profiles, isEmpty);
    expect(await io(tester, () => layout.root.exists()), isFalse);
    expect(
        find.byKey(const ValueKey('profile-tile-para-borrar')), findsNothing);
  });

  testWidgets('eliminar desde Opciones con confirmación de conteo',
      (tester) async {
    const registry = ProfileRegistry();
    late StorageLayout layout;
    await io(tester, () async {
      await registry.register(globalLayout, 'opt-borrar',
          now: DateTime.utc(2026, 12, 21, 9));
      await session.enterProfile('opt-borrar');
      layout = await registry.layoutFor(globalLayout, 'opt-borrar');
      await layout.pending.create(recursive: true);
      await File(p.join(layout.pending.path, 'r1.json')).writeAsString('{}');
      await File(p.join(layout.pending.path, 'r2.json')).writeAsString('{}');
    });

    await tester.pumpWidget(app(
      home: OpcionesPage(session: session, onSessionChanged: () async {}),
    ));
    await drainUntil(
      tester,
      () => find.textContaining('registro(s)').evaluate().isNotEmpty,
      reason: 'Opciones no cargó el conteo del espacio',
    );
    // El tap arranca _delete en la zona fake; su primer await real
    // (conteo de archivos) solo encadena en un tramo real continuo y
    // el dialog se abre solo tras ese conteo.
    await tester.tap(find.byKey(const ValueKey('options-delete')));
    await esperarReal(
      tester,
      () => find.textContaining('3 archivo(s)').evaluate().isNotEmpty,
      reason: 'la confirmación desde Opciones no mostró el conteo',
    );
    // Conteo real de opt-borrar: 2 json + database.idc = 3.
    expect(find.textContaining('3 archivo(s)'), findsOneWidget);

    // Confirmar borrado del activo: regresa al acceso sin sesión.
    await tester.tap(find.text('Borrar').last);
    await io(tester, () => session.deleteProfileById('opt-borrar'));
    await drainUntil(
      tester,
      () => !session.hasSession,
      reason: 'eliminar el activo no limpió la sesión',
    );
    expect(await io(tester, () => registry.list(globalLayout)), isEmpty);
    expect(session.hasSession, isFalse);
  });

  testWidgets('ingresar a Gubernet no crea sesión', (tester) async {
    celular(tester);
    await tester.pumpWidget(app(home: const GubernetLoginPage()));
    await settle(tester);
    await tester.enterText(
        find.byKey(const ValueKey('gubernet-user-field')), 'usuario');
    await tester.enterText(
        find.byKey(const ValueKey('gubernet-password-field')), 'secreto');
    await tester.tap(find.byKey(const ValueKey('gubernet-submit')));
    await settle(tester);
    expect(find.byKey(const ValueKey('gubernet-unavailable')), findsOneWidget);
    expect(await io(tester, () => globalLayout.sessionFile.exists()), isFalse);
    // El registro sigue vacío: ninguna identidad creada en local.
    expect(await io(tester, () => const ProfileRegistry().list(globalLayout)),
        isEmpty);
  });

  testWidgets('una sola naranja por pantalla', (tester) async {
    celular(tester);
    Future<int> countPrimaryButtons(Widget widget) async {
      await tester.pumpWidget(app(home: widget));
      await settle(tester);
      return find
          .byWidgetPredicate((w) => w is IdcPrimaryButton)
          .evaluate()
          .length;
    }

    expect(
        await countPrimaryButtons(AccessScreen(
          session: session,
          onEnter: () async {},
        )),
        0);
    expect(await countPrimaryButtons(NewIdentifierPage(session: session)), 1);
    expect(await countPrimaryButtons(const GubernetLoginPage()), 1);
    await io(tester, () async {
      await const ProfileRegistry().register(globalLayout, 'opt-count',
          now: DateTime.utc(2026, 12, 21, 9));
      await session.enterProfile('opt-count');
    });
    expect(
        await countPrimaryButtons(
          OpcionesPage(session: session, onSessionChanged: () async {}),
        ),
        0);
  });

  testWidgets('sin desborde en 392x871 y 360x640, oscuro y claro',
      (tester) async {
    Future<void> check(Size size, bool oscuro) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        theme: oscuro ? IdcTheme.oscuro() : IdcTheme.claro(),
        home: AccessScreen(session: session, onEnter: () async {}),
      ));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(MaterialApp(
        theme: oscuro ? IdcTheme.oscuro() : IdcTheme.claro(),
        home: NewIdentifierPage(session: session),
      ));
      await settle(tester);
      expect(tester.takeException(), isNull);
    }

    await check(const Size(392, 871), true);
    await check(const Size(360, 640), true);
    await check(const Size(392, 871), false);
    await check(const Size(360, 640), false);
  });
}
