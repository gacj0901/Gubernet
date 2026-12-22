import 'package:flutter/material.dart';

import 'idc_tokens.dart';

/// Splash de arranque (T11a): composición seca de 180 ms sobre el chasis
/// oscuro de los tokens.

/// Arranque de 2 segundos exactos, sin botones ni toque para saltar.
///
/// Muestra el ícono simplificado grande, el logo «gubernet» en claro
/// (fondo oscuro) y, abajo discreto, el logo de marca AptadynamiK con
/// CYBERNETICS en tracking amplio. Tras 2 s llama [onDone] una sola vez.
class IdcSplashPage extends StatefulWidget {
  const IdcSplashPage({required this.onDone, super.key});

  final VoidCallback onDone;

  static const duracion = Duration(seconds: 2);

  @override
  State<IdcSplashPage> createState() => _IdcSplashPageState();
}

class _IdcSplashPageState extends State<IdcSplashPage> {
  var _visible = false;
  var _terminado = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _visible = true);
    });
    Future<void>.delayed(IdcSplashPage.duracion, () {
      if (!mounted || _terminado) return;
      _terminado = true;
      widget.onDone();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: IdcTokens.oscuroChasis,
      body: SafeArea(
        child: AnimatedOpacity(
          opacity: _visible ? 1 : 0,
          duration: IdcTokens.transicion,
          curve: IdcTokens.curva,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
            child: Column(
              children: [
                const Spacer(flex: 3),
                Image.asset(
                  'assets/brand/icono_idc_simplificado_1024.png',
                  key: const ValueKey('idc-splash-icono'),
                  width: 200,
                  height: 200,
                  fit: BoxFit.contain,
                ),
                const SizedBox(height: 32),
                Image.asset(
                  'assets/brand/logo_gubernet_claro.png',
                  key: const ValueKey('idc-splash-gubernet'),
                  width: 240,
                  fit: BoxFit.contain,
                ),
                const Spacer(flex: 2),
                Opacity(
                  opacity: 0.62,
                  child: Image.asset(
                    'assets/brand/logo_aptadynamik.png',
                    key: const ValueKey('idc-splash-aptadynamik'),
                    width: 110,
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'CYBERNETICS',
                  style: IdcTokens.etiquetaBloque.copyWith(
                    color: IdcTokens.oscuroTextoSecundario,
                    letterSpacing: 10 * 0.30,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
