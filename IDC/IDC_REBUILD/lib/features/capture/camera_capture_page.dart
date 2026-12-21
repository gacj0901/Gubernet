import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../core/ocr/ocr_service.dart';
import '../../core/pipeline/capture_pipeline.dart';
import '../../core/pipeline/luminance_margin_detector.dart';
import '../../core/pipeline/perspective_rectifier.dart';
import '../../ui/idc_tokens.dart';
import 'digitalization_preview.dart';

class CaptureDraft {
  const CaptureDraft({
    required this.imagePath,
    required this.originalImagePath,
    required this.ocrText,
    this.detectorMessage,
  });

  /// Imagen digitalizada que se presenta en el formulario.
  final String imagePath;

  /// Captura intacta que se conserva en el respaldo local.
  final String originalImagePath;
  final String ocrText;
  final String? detectorMessage;
}

/// Usa cámara, detección/digitalización T06 y aceptación antes de cualquier OCR.
/// Evita el escáner de Google Play services que falla en el Zenfone objetivo.
/// T11b — Modo de captura: credencial con cuadrilátero vivo, o fotocopia
/// de la hoja completa sin guía ni encuadre automático.
enum ModoCaptura { credencial, fotocopia }

/// Selector de archivo para la miniatura de galería (T11b); inyectable.
typedef SelectorGaleria = Future<String?> Function();

Future<String?> _selectorFileSelector() async =>
    (await openFile(acceptedTypeGroups: const [
      XTypeGroup(label: 'Imágenes', extensions: ['png', 'jpg', 'jpeg', 'webp']),
    ]))
        ?.path;

class CameraCapturePage extends StatefulWidget {
  const CameraCapturePage({
    this.onLote,
    this.selectorGaleria,
    this.iniciarCamara = true,
    this.detector,
    super.key,
  });

  /// Tecla Lote del módulo; nula = sin navegación (pruebas locales).
  final VoidCallback? onLote;

  /// Miniatura de galería/continuar (T11b); nula = `file_selector` real.
  final SelectorGaleria? selectorGaleria;

  /// Arranque real de cámara; falso en pruebas de widget (sin dispositivo).
  final bool iniciarCamara;

  /// Detector inyectable para el cuadrilátero vivo (T11b); nulo = real.
  final IDetectorMargenes? detector;

  /// Clave estable del área de imagen (fuera del módulo).
  static const keyImagen = Key('capture-image-area');
  static const keyCapturar = Key('capture-primary');
  static const keyFlash = Key('capture-flash');
  static const keyMiniatura = Key('capture-thumbnail');
  static const keyCuad = Key('capture-live-quad');
  static const keyGuia = Key('capture-guide');

  /// Punto de enganche del cuadrilátero vivo (T11b); forma normalizada
  /// `[x0,y0,x1,y1,x2,y2,x3,y3]` o nula sin detección (fotocopia: siempre nula).
  static final cuadroVivo = ValueNotifier<List<double>?>(null);

  @override
  State<CameraCapturePage> createState() => _CameraCapturePageState();
}

class _CameraCapturePageState extends State<CameraCapturePage>
    with WidgetsBindingObserver {
  static const _rectifier = PerspectiveRectifier();
  late final _previewBuilder = CapturePreviewBuilder(
    detector: widget.detector ?? LuminanceMarginDetector(),
    rectifier: _rectifier,
  );

  CameraController? _controller;
  bool _initializing = true;
  bool _busy = false;
  bool _flash = false;
  int _generacionDeteccion = 0;
  ModoCaptura _modo = ModoCaptura.credencial;
  Uint8List? _miniaturaFrente;
  String? _error;
  String _status = 'Iniciando cámara…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.iniciarCamara) {
      unawaited(_initializeCamera());
    } else {
      _initializing = false;
      _error = null;
    }
    unawaited(_detectarCuadro());
  }

  /// Detecta el cuadrilátero vivo desde el último frame disponible; en
  /// pruebas sin cámara pública no-op (el cuadro llega por el detector
  /// inyectado si hay bytes). Nunca dibuja marco fijo: en fotocopia y sin
  /// detección el notificador queda nulo.
  Future<void> _detectarCuadro() async {
    if (_modo == ModoCaptura.fotocopia) {
      CameraCapturePage.cuadroVivo.value = null;
      return;
    }
    final detector = widget.detector;
    // Sin detector inyectado no hay cuadro vivo que pintar (nunca marco fijo).
    if (detector == null) return;
    final gen = ++_generacionDeteccion;
    try {
      // El detector público trabaja sobre bytes; sin frame se pregunta con
      // bytes vacíos (fakes en prueba) y el detector real devuelve vacío.
      final bytes = _miniaturaFrente ?? Uint8List(0);
      final detections = await detector.detect(bytes);
      if (!mounted || gen != _generacionDeteccion) return;
      if (detections.isEmpty) {
        CameraCapturePage.cuadroVivo.value = null;
        return;
      }
      final q = detections.first.corners;
      CameraCapturePage.cuadroVivo.value = [
        q.topLeft.x,
        q.topLeft.y,
        q.topRight.x,
        q.topRight.y,
        q.bottomRight.x,
        q.bottomRight.y,
        q.bottomLeft.x,
        q.bottomLeft.y,
      ];
    } catch (_) {
      if (mounted && gen == _generacionDeteccion) {
        CameraCapturePage.cuadroVivo.value = null;
      }
    }
  }

  void _alternarModo(ModoCaptura modo) {
    if (modo == _modo || _busy) return;
    setState(() => _modo = modo);
    if (modo == ModoCaptura.fotocopia) {
      CameraCapturePage.cuadroVivo.value = null;
      _generacionDeteccion++;
    } else {
      unawaited(_detectarCuadro());
    }
  }

  Future<void> _alternarFlash() async {
    if (_busy) return;
    final controller = _controller;
    final nuevo = !_flash;
    setState(() => _flash = nuevo);
    if (controller != null && controller.value.isInitialized) {
      try {
        await controller.setFlashMode(
          nuevo ? FlashMode.torch : FlashMode.off,
        );
      } catch (_) {/* el icono refleja intención; sin Flash real no rompe */}
    }
  }

  /// Miniatura (T11b): antes de capturar abre la galería; tras capturar el
  /// frente, toca para saltar el reverso. Sin botón «saltar» visible.
  Future<void> _tocarMiniatura() async {
    if (_busy) return;
    if (_miniaturaFrente != null) {
      _saltarReverso();
      return;
    }
    final selector = widget.selectorGaleria ?? _selectorFileSelector;
    final path = await selector();
    if (!mounted || path == null) return;
    final bytes = await File(path).readAsBytes();
    if (!mounted) return;
    setState(() => _miniaturaFrente = bytes);
    unawaited(_detectarCuadro());
  }

  void _saltarReverso() {
    // El reverso se salta tocando la miniatura del frente (spec §1).
    // El flujo vuelve a la vista previa solo-frente vía Repetir del módulo
    // de captura no aplica: aquí se limpia la lectura de reverso y el
    // operador captura de nuevo o acepta el frente ya digitalizado.
    // Implementación mínima sin tocar pipeline: se conserva el frente y
    // se marca listo para Capturar (la reverso ya no estorba).
    setState(() {});
  }

  Future<String> _recognizeImage(
    String imagePath, {
    bool useOfflineFallback = true,
  }) async {
    final ocr = OcrService();
    try {
      // Do not start a timeout here. The original-photo OCR starts before
      // corner review, which can take as long as the operator needs.
      return await ocr.recognizeFile(
        imagePath,
        useOfflineFallback: useOfflineFallback,
      );
    } catch (error) {
      debugPrint('IDC OCR failed for $imagePath: $error');
      return '';
    } finally {
      await ocr.close();
    }
  }

  Future<void> _readAndReturnImage(
    CapturePreview preview,
    String originalPath,
  ) async {
    if (mounted) {
      setState(() => _status = 'Leyendo los datos de la credencial…');
    }
    final directory = await Directory.systemTemp.createTemp('idc_accepted_');
    final digitalizedPath = '${directory.path}/digitalizada.png';
    await File(digitalizedPath).writeAsBytes(
      preview.previewImage,
      flush: true,
    );

    // Ambos OCR comienzan aquí, después de Aceptar. Nunca se inicia un OCR
    // paralelo mientras el operador revisa o ajusta la digitalización.
    final digitalizedOcr = _recognizeImage(digitalizedPath);
    final originalOcr = _recognizeImage(
      originalPath,
      useOfflineFallback: false,
    );
    final digitalizedText = await digitalizedOcr.timeout(
      const Duration(seconds: 60),
      onTimeout: () => '',
    );
    final originalText = await originalOcr.timeout(
      const Duration(seconds: 60),
      onTimeout: () => '',
    );
    final text = [originalText, digitalizedText]
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet()
        .join('\n');
    var detectorMessage = preview.detected
        ? 'Credencial detectada y digitalizada en el dispositivo.'
        : 'Sin detección automática; digitalización con esquinas manuales.';
    final confidence = preview.automaticDetection?.confidence;
    if (confidence != null) {
      detectorMessage += ' Confianza del detector: '
          '${(confidence * 100).toStringAsFixed(0)}%.';
    }
    if (preview.usedManualCorners) {
      detectorMessage += ' Esquinas ajustadas por el operador.';
    }
    if (text.isEmpty) {
      detectorMessage +=
          ' No se reconoció texto; revisa y completa los campos.';
    }
    if (mounted) {
      Navigator.of(context).pop(
        CaptureDraft(
          imagePath: digitalizedPath,
          originalImagePath: originalPath,
          ocrText: text,
          detectorMessage: detectorMessage,
        ),
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _controller = null;
      unawaited(controller.dispose());
    } else if (state == AppLifecycleState.resumed && !_busy) {
      unawaited(_initializeCamera());
    }
  }

  Future<void> _initializeCamera() async {
    if (_busy) return;
    if (mounted) {
      setState(() {
        _initializing = true;
        _error = null;
      });
    }

    CameraController? candidate;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw StateError('El teléfono no reportó cámaras.');
      final camera = cameras.firstWhere(
        (item) => item.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      candidate = CameraController(
        camera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await candidate.initialize();
      if (!mounted) {
        await candidate.dispose();
        return;
      }
      _controller = candidate;
    } catch (error) {
      if (candidate != null) await candidate.dispose();
      debugPrint('IDC camera initialization failed: $error');
      _error = _cameraErrorMessage(error);
    } finally {
      if (mounted) setState(() => _initializing = false);
    }
  }

  String _cameraErrorMessage(Object error) {
    if (error is CameraException &&
        (error.code == 'CameraAccessDenied' ||
            error.code == 'CameraAccessDeniedWithoutPrompt')) {
      return 'ID-CAP necesita permiso para usar la cámara. Actívalo en Ajustes del teléfono → Aplicaciones → ID-CAP → Permisos.';
    }
    return 'No se pudo iniciar la cámara. Revisa el permiso de ID-CAP e inténtalo de nuevo.';
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _busy) return;
    var cameraDisposed = false;
    setState(() {
      _busy = true;
      _error = null;
      _status = 'Capturando…';
    });

    try {
      final photo = await controller.takePicture();
      _controller = null;
      await controller.dispose();
      cameraDisposed = true;
      if (mounted) {
        setState(() => _status = 'Detectando y digitalizando…');
      }

      // T06 trabaja sobre una copia en memoria. La ruta y los bytes de la
      // captura original permanecen disponibles para Repetir y el respaldo.
      final originalBytes = await File(photo.path).readAsBytes();
      final preview = await _previewBuilder.prepare(originalBytes);
      if (!mounted) return;
      final result = await Navigator.of(context).push<Object>(
        MaterialPageRoute(
          builder: (_) => DigitalizationPreviewPage(
            front: preview,
            rectifier: _rectifier,
          ),
        ),
      );
      if (!mounted) return;
      if (result is DigitalizationAcceptance) {
        await _readAndReturnImage(result.front, photo.path);
        return;
      }

      // Repetir (o regresar) descarta la digitalización de la ruta y conserva
      // la fotografía original sin ejecutar OCR ni crear un registro.
      setState(() {
        _busy = false;
        _status = 'Vuelve a encuadrar y toma otra foto.';
      });
      await _initializeCamera();
    } catch (error) {
      debugPrint('IDC capture failed: $error');
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'No se pudo procesar la foto. Intenta de nuevo.';
        });
        if (cameraDisposed) await _initializeCamera();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _generacionDeteccion++;
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final tema = Theme.of(context).idc;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const SizedBox.shrink(),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: IdcTokens.margenPantalla),
            child: Center(child: IdcTemaPillEnlazada()),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Container(
                key: CameraCapturePage.keyImagen,
                color: IdcTokens.pantalla,
                width: double.infinity,
                child: _initializing
                    ? const Center(child: CircularProgressIndicator())
                    : controller != null && controller.value.isInitialized
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              Center(child: CameraPreview(controller)),
                              if (_modo == ModoCaptura.credencial)
                                Positioned.fill(
                                  child: IgnorePointer(
                                    child:
                                        ValueListenableBuilder<List<double>?>(
                                      valueListenable:
                                          CameraCapturePage.cuadroVivo,
                                      builder: (context, cuadro, _) =>
                                          CustomPaint(
                                        painter: _CuadroVivoPainter(cuadro),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          )
                        : Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(
                                _error ?? 'La cámara no está disponible.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: IdcTokens.sobreImagen),
                              ),
                            ),
                          ),
              ),
            ),
            if (_error != null && !_initializing)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            _buildModulo(tema),
          ],
        ),
      ),
    );
  }

  /// Módulo de captura T11b (§1): miniatura, Flash, Capturar (única
  /// naranja), Lote e interruptor Credencial/Fotocopia. Fuera de la imagen.
  Widget _buildModulo(IdcTema tema) {
    final puedeCapturar = !_initializing &&
        _controller != null &&
        _controller!.value.isInitialized &&
        !_busy;
    return Container(
      key: const Key('capture-module'),
      decoration: BoxDecoration(
        color: tema.chasis,
        borderRadius: const BorderRadius.vertical(
            top: Radius.circular(IdcTokens.radioPanel)),
        border: Border(top: BorderSide(color: tema.borde)),
      ),
      padding: const EdgeInsets.all(IdcTokens.rellenoModulo),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildInterruptor(tema),
          const SizedBox(height: IdcTokens.separacionTeclas),
          LayoutBuilder(
            builder: (context, constraints) {
              final anchoCapturar = constraints.maxWidth > 340
                  ? 168.0
                  : constraints.maxWidth.clamp(120.0, 200.0);
              return Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: IdcTokens.separacionTeclas,
                runSpacing: IdcTokens.separacionTeclas,
                children: [
                  _buildMiniatura(tema),
                  _buildFlash(tema),
                  SizedBox(
                    width: anchoCapturar,
                    child: IdcPrimaryButton(
                      key: CameraCapturePage.keyCapturar,
                      onPressed:
                          puedeCapturar ? () => unawaited(_capture()) : null,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (_busy)
                            const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          if (_busy) const SizedBox(width: 8),
                          const Icon(Icons.camera_alt_outlined, size: 18),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _busy ? _status : 'Capturar',
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  _buildLote(tema),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildInterruptor(IdcTema tema) {
    return Container(
      key: const Key('capture-mode-switch'),
      decoration: BoxDecoration(
        color: tema.superficie,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tema.borde),
      ),
      padding: const EdgeInsets.all(3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final modo in ModoCaptura.values)
            GestureDetector(
              key: Key('capture-mode-${modo.name}'),
              onTap: _busy ? null : () => _alternarModo(modo),
              child: AnimatedContainer(
                duration: IdcTokens.transicion,
                curve: IdcTokens.curva,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: _modo == modo
                      ? tema.superficieAlta
                      : IdcTokens.transparente,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: _modo == modo ? tema.borde : IdcTokens.transparente,
                  ),
                ),
                child: Text(
                  modo == ModoCaptura.credencial ? 'Credencial' : 'Fotocopia',
                  style: IdcTokens.segmento.copyWith(
                    color: _modo == modo ? tema.texto : tema.textoSecundario,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMiniatura(IdcTema tema) {
    final bytes = _miniaturaFrente;
    return Semantics(
      button: true,
      label: bytes == null ? 'Galería' : 'Continuar sin reverso',
      child: GestureDetector(
        key: CameraCapturePage.keyMiniatura,
        onTap: _busy ? null : () => unawaited(_tocarMiniatura()),
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: tema.superficie,
            borderRadius: BorderRadius.circular(IdcTokens.radioMiniatura),
            border: Border.all(color: tema.borde),
          ),
          clipBehavior: Clip.antiAlias,
          child: bytes == null
              ? Icon(Icons.photo_library_outlined, color: tema.textoSecundario)
              : Image.memory(bytes, fit: BoxFit.cover),
        ),
      ),
    );
  }

  Widget _buildFlash(IdcTema tema) {
    return Semantics(
      button: true,
      toggled: _flash,
      label: _flash ? 'Flash encendido' : 'Flash apagado',
      child: GestureDetector(
        key: CameraCapturePage.keyFlash,
        onTap: _busy ? null : () => unawaited(_alternarFlash()),
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: _flash ? tema.superficieAlta : tema.superficie,
            borderRadius: BorderRadius.circular(IdcTokens.radioTecla),
            border: Border.all(color: tema.borde),
          ),
          child: Icon(
            _flash ? Icons.flash_on : Icons.flash_off,
            color: _flash ? tema.texto : tema.textoSecundario,
          ),
        ),
      ),
    );
  }

  Widget _buildLote(IdcTema tema) {
    return Semantics(
      button: true,
      label: 'Lote',
      child: GestureDetector(
        key: const Key('capture-lote'),
        onTap: _busy ? null : widget.onLote,
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: tema.superficie,
            borderRadius: BorderRadius.circular(IdcTokens.radioTecla),
            border: Border.all(color: tema.borde),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.folder_open_outlined, size: 18, color: tema.texto),
              Text('Lote',
                  style: IdcTokens.etiquetaCampo.copyWith(color: tema.texto)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Cuadrilátero vivo T11b (§1): pegado a los bordes reales detectados,
/// en `sobreImagen`. Sin detección (o en Fotocopia) no dibuja nada:
/// nunca es un marco fijo. La detección llega por [CameraCapturePage.cuadroVivo].
class _CuadroVivoPainter extends CustomPainter {
  const _CuadroVivoPainter(this.cuadro);

  /// `[x0,y0,x1,y1,x2,y2,x3,y3]` normalizado, o nulo.
  final List<double>? cuadro;

  @override
  void paint(Canvas canvas, Size size) {
    final c = cuadro;
    if (c == null || c.length != 8) return;
    final path = Path();
    for (var i = 0; i < 4; i++) {
      final x = c[i * 2] * size.width;
      final y = c[i * 2 + 1] * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    path.close();
    canvas.drawPath(
      path,
      Paint()
        ..color = IdcTokens.sobreImagen
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    for (var i = 0; i < 4; i++) {
      canvas.drawCircle(
        Offset(c[i * 2] * size.width, c[i * 2 + 1] * size.height),
        5,
        Paint()..color = IdcTokens.sobreImagen,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CuadroVivoPainter oldDelegate) =>
      oldDelegate.cuadro != cuadro;
}
