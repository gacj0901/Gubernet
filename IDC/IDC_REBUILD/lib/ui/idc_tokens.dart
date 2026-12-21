import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'idc_splash.dart';

/// T11a — Tokens exactos de `config/design_tokens.json`.
///
/// Este es el único archivo de `lib/` con literales hex de color. El resto
/// de la app consume [IdcTokens] (valores por tema) y [IdcTheme].
abstract final class IdcTokens {
  /// Acción principal naranja (invariante en claro y oscuro).
  static const accion = Color(0xFFFF4D00);

  /// Gradiente de la tecla principal: `#FF5C14` → `#F24400`.
  static const accionAlto = Color(0xFFFF5C14);
  static const accionBajo = Color(0xFFF24400);

  /// Canto inferior de la tecla principal (`#B23400`, fuera del JSON).
  static const accionCanto = Color(0xFFB23400);

  /// Sombra `accion_sombra` del JSON (`#C23A00`): rol distinto al canto.
  static const sombraAccion = Color(0xFFC23A00);

  /// Pantalla de imagen: siempre `#050505`.
  static const pantalla = Color(0xFF050505);

  /// Blanco sobre imagen (fuera del JSON): invariante en ambos temas,
  /// nunca el texto del tema. Solo para texto/iconos sobre foto o pantalla.
  static const sobreImagen = Color(0xFFF2F5F7);

  /// Ausencia de color (bordes inactivos, marcas sin señal).
  static const transparente = Color(0x00000000);

  /// Ámbar de revisión por tema (oscuro / claro).
  static const revisarOscuro = Color(0xFFC98A10);
  static const revisarClaro = Color(0xFF8F6206);

  /// Verde «listo» por tema (oscuro / claro).
  static const listoOscuro = Color(0xFF2E9E52);
  static const listoClaro = Color(0xFF1D7A3A);

  // --- Oscuro (defecto de fábrica) ---

  /// Chasis oscuro `#222A31`.
  static const oscuroChasis = Color(0xFF222A31);
  static const oscuroSuperficie = Color(0xFF2C353E);
  static const oscuroSuperficieAlta = Color(0xFF39444E);
  static const oscuroTexto = Color(0xFFF2F5F7);
  static const oscuroTextoSecundario = Color(0xFFAEB8C2);
  static const oscuroBorde = Color(0xFF39444E);
  static const oscuroCantoTecla = Color(0xFF141A1F);

  // --- Claro ---

  /// Chasis claro `#D2DAE0`.
  static const claroChasis = Color(0xFFD2DAE0);
  static const claroSuperficie = Color(0xFFE7EDF1);
  static const claroSuperficieAlta = Color(0xFFF2F5F7);
  static const claroTexto = Color(0xFF223140);
  static const claroTextoSecundario = Color(0xFF54636F);
  static const claroBorde = Color(0xFFAFBCC6);
  static const claroCantoTecla = Color(0xFF9DABB6);

  // --- Geometría (tokens `radio` / `espaciado` / `tecla`) ---

  static const radioPanel = 22.0;
  static const radioPantallaImagen = 16.0;
  static const radioTarjeta = 14.0;
  static const radioTecla = 11.0;
  static const radioMiniatura = 8.0;
  static const radioCampo = 8.0;

  static const margenPantalla = 16.0;
  static const rellenoModulo = 12.0;
  static const separacionTeclas = 10.0;
  static const separacionBloques = 20.0;
  static const campoVertical = 10.0;

  /// Alto de la tecla física.
  static const teclaAlto = 56.0;

  /// Canto inferior de la tecla física, en píxeles.
  static const teclaCantoPx = 4.0;

  /// Cuánto baja la tecla al presionarla, en píxeles.
  static const teclaDesplazamientoPx = 3.0;

  /// Transición seca claro/oscuro y entrada del splash.
  static const transicion = Duration(milliseconds: 180);

  /// Curva de las microinteracciones: `cubic-bezier(0.2, 0.8, 0.2, 1)`.
  static const curva = Cubic(0.2, 0.8, 0.2, 1.0);

  // --- Tipografía A (tokens `tipografia`) ---

  static const familiaPrincipal = 'Archivo';
  static const familiaMono = 'IBM Plex Mono';

  /// Etiqueta de bloque: 10 / 800 / tracking 0.20em / mayúsculas.
  static const etiquetaBloque = TextStyle(
    fontFamily: familiaPrincipal,
    fontSize: 10,
    fontWeight: FontWeight.w800,
    letterSpacing: 10 * 0.20,
  );

  /// Etiqueta de campo: 9 / 800 / tracking 0.17em / mayúsculas.
  static const etiquetaCampo = TextStyle(
    fontFamily: familiaPrincipal,
    fontSize: 9,
    fontWeight: FontWeight.w800,
    letterSpacing: 9 * 0.17,
  );

  /// Valor: 16 / 600.
  static const valor = TextStyle(
    fontFamily: familiaPrincipal,
    fontSize: 16,
    fontWeight: FontWeight.w600,
  );

  /// Valor mono: 14 / 500 (CURP, clave de elector, sección, CP, teléfono).
  static const valorMono = TextStyle(
    fontFamily: familiaMono,
    fontSize: 14,
    fontWeight: FontWeight.w500,
  );

  /// Tecla: 12 / 700 / tracking 0.10em / mayúsculas.
  static const tecla = TextStyle(
    fontFamily: familiaPrincipal,
    fontSize: 12,
    fontWeight: FontWeight.w700,
    letterSpacing: 12 * 0.10,
  );

  /// Segmento: 12.5 / 600, caja normal.
  static const segmento = TextStyle(
    fontFamily: familiaPrincipal,
    fontSize: 12.5,
    fontWeight: FontWeight.w600,
  );
}

/// Valores de tema resueltos para el modo vigente.
class IdcTema {
  const IdcTema({
    required this.esOscuro,
    required this.chasis,
    required this.superficie,
    required this.superficieAlta,
    required this.texto,
    required this.textoSecundario,
    required this.borde,
    required this.cantoTecla,
    required this.revisar,
    required this.listo,
  });

  static const oscuro = IdcTema(
    esOscuro: true,
    chasis: IdcTokens.oscuroChasis,
    superficie: IdcTokens.oscuroSuperficie,
    superficieAlta: IdcTokens.oscuroSuperficieAlta,
    texto: IdcTokens.oscuroTexto,
    textoSecundario: IdcTokens.oscuroTextoSecundario,
    borde: IdcTokens.oscuroBorde,
    cantoTecla: IdcTokens.oscuroCantoTecla,
    revisar: IdcTokens.revisarOscuro,
    listo: IdcTokens.listoOscuro,
  );

  static const claro = IdcTema(
    esOscuro: false,
    chasis: IdcTokens.claroChasis,
    superficie: IdcTokens.claroSuperficie,
    superficieAlta: IdcTokens.claroSuperficieAlta,
    texto: IdcTokens.claroTexto,
    textoSecundario: IdcTokens.claroTextoSecundario,
    borde: IdcTokens.claroBorde,
    cantoTecla: IdcTokens.claroCantoTecla,
    revisar: IdcTokens.revisarClaro,
    listo: IdcTokens.listoClaro,
  );

  final bool esOscuro;
  final Color chasis;
  final Color superficie;
  final Color superficieAlta;
  final Color texto;
  final Color textoSecundario;
  final Color borde;
  final Color cantoTecla;
  final Color revisar;
  final Color listo;

  /// Acción principal: siempre `#FF4D00`.
  Color get accion => IdcTokens.accion;

  /// Pantalla de imagen: siempre `#050505`.
  Color get pantalla => IdcTokens.pantalla;

  /// Blanco sobre imagen: invariante, nunca [texto] del tema.
  Color get sobreImagen => IdcTokens.sobreImagen;

  /// Sombra de acción del JSON (`#C23A00`), rol distinto al canto.
  Color get sombraAccion => IdcTokens.sombraAccion;

  /// Ausencia de color.
  Color get transparente => IdcTokens.transparente;
}

/// Resuelve el tema de IDC desde el `ThemeData` vigente.
extension IdcTemaX on ThemeData {
  IdcTema get idc =>
      brightness == Brightness.dark ? IdcTema.oscuro : IdcTema.claro;
}

/// Constructor de `ThemeData` claro/oscuro desde los tokens.
abstract final class IdcTheme {
  static ThemeData oscuro() => _construir(IdcTema.oscuro);
  static ThemeData claro() => _construir(IdcTema.claro);

  static ThemeData _construir(IdcTema t) {
    final esquema = ColorScheme(
      brightness: t.esOscuro ? Brightness.dark : Brightness.light,
      primary: IdcTokens.accion,
      onPrimary: t.texto,
      secondary: t.superficieAlta,
      onSecondary: t.texto,
      surface: t.superficie,
      onSurface: t.texto,
      error: IdcTokens.accion,
      onError: t.texto,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: t.esOscuro ? Brightness.dark : Brightness.light,
      fontFamily: IdcTokens.familiaPrincipal,
      colorScheme: esquema,
      scaffoldBackgroundColor: t.chasis,
      appBarTheme: AppBarTheme(
        backgroundColor: t.chasis,
        foregroundColor: t.texto,
        surfaceTintColor: IdcTokens.transparente,
        elevation: 0,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: _teclaPrincipal(),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: _teclaPrincipal(),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: t.texto,
          side: BorderSide(color: t.borde),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(IdcTokens.radioTecla),
          ),
          minimumSize: const Size.fromHeight(IdcTokens.teclaAlto),
          textStyle: IdcTokens.tecla.copyWith(color: t.texto),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: t.textoSecundario,
          textStyle: IdcTokens.tecla.copyWith(color: t.textoSecundario),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: IdcTokens.accion,
        foregroundColor: t.texto,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: t.superficie,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
          borderSide: BorderSide(color: t.borde),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
          borderSide: BorderSide(color: t.borde),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(IdcTokens.radioCampo),
          borderSide: BorderSide(color: IdcTokens.accion),
        ),
        labelStyle: IdcTokens.etiquetaCampo.copyWith(color: t.textoSecundario),
        hintStyle: IdcTokens.valor.copyWith(color: t.textoSecundario),
      ),
      textTheme: TextTheme(
        bodyLarge: IdcTokens.valor.copyWith(color: t.texto),
        bodyMedium: IdcTokens.valor.copyWith(color: t.texto, fontSize: 14),
        bodySmall: IdcTokens.valor.copyWith(color: t.textoSecundario),
        labelLarge: IdcTokens.tecla.copyWith(color: t.texto),
        labelMedium: IdcTokens.etiquetaCampo.copyWith(color: t.textoSecundario),
        labelSmall: IdcTokens.etiquetaBloque.copyWith(color: t.textoSecundario),
      ),
    );
  }

  /// Estilo de la tecla principal naranja (misma geometría que la física).
  static ButtonStyle _teclaPrincipal() {
    return FilledButton.styleFrom(
      backgroundColor: IdcTokens.accion,
      foregroundColor: IdcTokens.oscuroTexto,
      minimumSize: const Size.fromHeight(IdcTokens.teclaAlto),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(IdcTokens.radioTecla),
      ),
      textStyle: IdcTokens.tecla.copyWith(color: IdcTokens.oscuroTexto),
    );
  }
}

/// Tecla principal naranja con la geometría física: alto 56, radio 11,
/// luz en el filo superior, canto inferior 4 px, baja 3 px al presionar,
/// sin glow. El dibujo de presión es propio del widget (no del tema).
class IdcPrimaryButton extends StatefulWidget {
  const IdcPrimaryButton({
    required this.onPressed,
    required this.child,
    super.key,
  });

  final VoidCallback? onPressed;
  final Widget child;

  @override
  State<IdcPrimaryButton> createState() => _IdcPrimaryButtonState();
}

class _IdcPrimaryButtonState extends State<IdcPrimaryButton> {
  bool _presionada = false;

  void _fijar(bool valor) {
    if (mounted && _presionada != valor) {
      setState(() => _presionada = valor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final deshabilitada = widget.onPressed == null;
    final baja =
        _presionada && !deshabilitada ? IdcTokens.teclaDesplazamientoPx : 0.0;
    final cantoVisible = IdcTokens.teclaCantoPx - baja;
    final colorFondo = deshabilitada
        ? Theme.of(context).colorScheme.surface
        : IdcTokens.accion;
    return GestureDetector(
      onTap: widget.onPressed,
      onTapDown: (_) => _fijar(true),
      onTapUp: (_) => _fijar(false),
      onTapCancel: () => _fijar(false),
      child: AnimatedContainer(
        duration: IdcTokens.transicion,
        curve: IdcTokens.curva,
        constraints: const BoxConstraints(minHeight: IdcTokens.teclaAlto),
        transform: Matrix4.translationValues(0, baja, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(IdcTokens.radioTecla),
          gradient: deshabilitada
              ? null
              : const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [IdcTokens.accionAlto, IdcTokens.accionBajo],
                ),
          color: deshabilitada ? colorFondo : null,
          boxShadow: [
            BoxShadow(
              color: IdcTokens.accionCanto,
              offset: Offset(0, cantoVisible),
              blurRadius: 0,
            ),
          ],
          border: Border.all(
            color: deshabilitada
                ? Theme.of(context).colorScheme.outline
                : IdcTokens.accionCanto,
          ),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DefaultTextStyle(
          style: IdcTokens.tecla.copyWith(color: IdcTokens.oscuroTexto),
          textAlign: TextAlign.center,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Tecla física de acero reutilizable (secundaria): alto 56, radio 11,
/// luz en el filo superior, canto inferior 4 px, baja 3 px al presionar.
class IdcKeyButton extends StatefulWidget {
  const IdcKeyButton({
    required this.onPressed,
    required this.child,
    super.key,
  });

  final VoidCallback? onPressed;
  final Widget child;

  @override
  State<IdcKeyButton> createState() => _IdcKeyButtonState();
}

class _IdcKeyButtonState extends State<IdcKeyButton> {
  bool _presionada = false;

  void _fijar(bool valor) {
    if (mounted && _presionada != valor) {
      setState(() => _presionada = valor);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).idc;
    final deshabilitada = widget.onPressed == null;
    final baja =
        _presionada && !deshabilitada ? IdcTokens.teclaDesplazamientoPx : 0.0;
    final cantoVisible = IdcTokens.teclaCantoPx - baja;
    return GestureDetector(
      onTap: widget.onPressed,
      onTapDown: (_) => _fijar(true),
      onTapUp: (_) => _fijar(false),
      onTapCancel: () => _fijar(false),
      child: AnimatedContainer(
        duration: IdcTokens.transicion,
        curve: IdcTokens.curva,
        constraints: const BoxConstraints(minHeight: IdcTokens.teclaAlto),
        transform: Matrix4.translationValues(0, baja, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(IdcTokens.radioTecla),
          color: deshabilitada ? t.chasis : t.superficie,
          boxShadow: [
            BoxShadow(
              color: t.cantoTecla,
              offset: Offset(0, cantoVisible),
              blurRadius: 0,
            ),
          ],
          border: Border.all(color: t.borde),
        ),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DefaultTextStyle(
          style: IdcTokens.tecla.copyWith(color: t.texto),
          textAlign: TextAlign.center,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Píldora sol/luna discreta: alterna el tema y recuerda la elección en
/// `shared_preferences`. Oscuro por defecto; sin registro previo, oscuro.
class IdcThemePill extends StatelessWidget {
  const IdcThemePill({
    required this.esOscuro,
    required this.onToggled,
    super.key,
  });

  final bool esOscuro;
  final ValueChanged<bool> onToggled;

  static const prefKey = 'idc_tema_oscuro';

  /// Lee la elección recordada; sin registro, oscuro (defecto de fábrica).
  static Future<bool> leerOscuroGuardado() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefKey) ?? true;
  }

  static Future<void> guardarOscuro(bool oscuro) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefKey, oscuro);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).idc;
    return Semantics(
      label: esOscuro ? 'Cambiar a claro' : 'Cambiar a oscuro',
      button: true,
      child: GestureDetector(
        key: const ValueKey('idc-theme-pill'),
        onTap: () => onToggled(!esOscuro),
        child: Container(
          width: 64,
          height: 32,
          decoration: BoxDecoration(
            color: t.superficie,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: t.borde),
          ),
          child: Stack(
            children: [
              AnimatedAlign(
                duration: IdcTokens.transicion,
                curve: IdcTokens.curva,
                alignment:
                    esOscuro ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: 28,
                  height: 28,
                  margin: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: t.superficieAlta,
                    shape: BoxShape.circle,
                    border: Border.all(color: t.borde),
                  ),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 7),
                    child: Icon(
                      Icons.wb_sunny_outlined,
                      size: 16,
                      color: esOscuro ? t.textoSecundario : t.texto,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 7),
                    child: Icon(
                      Icons.nightlight_outlined,
                      size: 16,
                      color: esOscuro ? t.texto : t.textoSecundario,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Puerta de arranque T11a: lee la elección de tema recordada (mockeable
/// en pruebas vía [leerOscuro]) antes del primer frame del contenido y
/// muestra el splash de 2 s. En pruebas se inyecta la lectura y, si se
/// quiere saltar el splash, [IdcSplashPage.duracion] se avanza con
/// `pump(Duration(seconds: 2))` sin debilitar aserciones.
///
/// La píldora sol/luna ([IdcThemePill]) solo se define aquí; su colocación
/// en Captura es T11b.
class IdcAppGate extends StatefulWidget {
  const IdcAppGate({
    required this.home,
    this.leerOscuro = IdcThemePill.leerOscuroGuardado,
    this.mostrarSplash = true,
    super.key,
  });

  /// Contenido real tras el splash (Captura por ahora en T11a).
  final WidgetBuilder home;

  /// Lectura de la preferencia; inyectable (mock) en pruebas.
  final Future<bool> Function() leerOscuro;

  /// Las pruebas que ya avanzan el reloj falso pueden desactivarlo.
  final bool mostrarSplash;

  @override
  State<IdcAppGate> createState() => _IdcAppGateState();
}

class _IdcAppGateState extends State<IdcAppGate> {
  bool? _oscuro;
  bool _splashTerminado = false;
  int _generacion = 0;

  @override
  void initState() {
    super.initState();
    widget.leerOscuro().then((oscuro) {
      if (mounted) setState(() => _oscuro = oscuro);
    });
  }

  /// Alterna el tema y recuerda la elección (T11b). Al cambiar el brillo se
  /// reconstruye la ruta completa con una Key generacional: el Navigator
  /// conserva la ruta entre pumpWidget y el tema heredado quedaría viejo;
  /// la Key fuerza el re-montaje seco (180 ms) sin reiniciar la app.
  void _alternar(bool valor) {
    // La elección se recuerda sin bloquear el cambio visual seco.
    unawaited(IdcThemePill.guardarOscuro(valor));
    if (mounted) {
      setState(() {
        _oscuro = valor;
        _generacion++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final oscuro = _oscuro ?? true;
    final tema = oscuro ? IdcTheme.oscuro() : IdcTheme.claro();
    // Ámbito DENTRO del MaterialApp: los descendientes de la ruta lo leen con
    // el tema ya aplicado; el callback generacional fuerza rebuild al alternar.
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ID-CAP',
      theme: tema,
      themeAnimationDuration: IdcTokens.transicion,
      home: KeyedSubtree(
        key: ValueKey<int>(_generacion),
        child: _IdcTemaScope(
          esOscuro: oscuro,
          onToggled: _alternar,
          child: widget.mostrarSplash && !_splashTerminado
              ? IdcSplashPage(
                  onDone: () {
                    if (mounted) setState(() => _splashTerminado = true);
                  },
                )
              : Builder(builder: widget.home),
        ),
      ),
    );
  }
}

/// Ámbito del alternador de tema de la puerta (T11b). La píldora de Captura
/// lo lee con [_IdcTemaScope.of]; fuera de la puerta (pruebas sin gate) la
/// lectura devuelve nulo y la píldora no aparece.
class _IdcTemaScope extends InheritedWidget {
  const _IdcTemaScope({
    required this.esOscuro,
    required this.onToggled,
    required super.child,
  });

  final bool esOscuro;
  final ValueChanged<bool> onToggled;

  static _IdcTemaScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_IdcTemaScope>();

  @override
  bool updateShouldNotify(_IdcTemaScope oldWidget) =>
      esOscuro != oldWidget.esOscuro || onToggled != oldWidget.onToggled;
}

/// Píldora sol/luna enlazada a la puerta de arranque: alterna el tema y
/// recuerda la elección. Sin puerta (árbol mínimo de prueba) no aparece.
class IdcTemaPillEnlazada extends StatelessWidget {
  const IdcTemaPillEnlazada({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = _IdcTemaScope.maybeOf(context);
    if (scope == null) return const SizedBox.shrink();
    return IdcThemePill(esOscuro: scope.esOscuro, onToggled: scope.onToggled);
  }
}
