import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../core/ocr/ocr_service.dart';
import '../../core/pipeline/capture_pipeline.dart';
import '../../core/pipeline/luminance_margin_detector.dart';
import '../../core/pipeline/perspective_rectifier.dart';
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
class CameraCapturePage extends StatefulWidget {
  const CameraCapturePage({super.key});

  @override
  State<CameraCapturePage> createState() => _CameraCapturePageState();
}

class _CameraCapturePageState extends State<CameraCapturePage>
    with WidgetsBindingObserver {
  static const _rectifier = PerspectiveRectifier();
  late final _previewBuilder = CapturePreviewBuilder(
    detector: LuminanceMarginDetector(),
    rectifier: _rectifier,
  );

  CameraController? _controller;
  bool _initializing = true;
  bool _busy = false;
  String? _error;
  String _status = 'Iniciando cámara…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeCamera());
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
      _status = 'Tomando fotografía…';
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
    WidgetsBinding.instance.removeObserver(this);
    final controller = _controller;
    _controller = null;
    if (controller != null) unawaited(controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(title: const Text('Capturar credencial')),
      body: SafeArea(
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Text(
                'Centra la credencial y evita reflejos. Después podrás ajustar sus esquinas y corregir la perspectiva.',
                textAlign: TextAlign.center,
              ),
            ),
            Expanded(
              child: Container(
                color: Colors.black,
                width: double.infinity,
                child: _initializing
                    ? const Center(child: CircularProgressIndicator())
                    : controller != null && controller.value.isInitialized
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              Center(child: CameraPreview(controller)),
                              const IgnorePointer(
                                child: CustomPaint(
                                  painter: _CredentialFramePainter(),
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
                                style: const TextStyle(color: Colors.white),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _initializing || controller == null || _busy
                      ? null
                      : _capture,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.camera_alt_outlined),
                  label: Text(_busy ? _status : 'Tomar foto y detectar'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CredentialFramePainter extends CustomPainter {
  const _CredentialFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final frameWidth = size.width * 0.90;
    final frameHeight = frameWidth / 1.586;
    final frame = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(size.width / 2, size.height / 2),
        width: frameWidth,
        height: frameHeight,
      ),
      const Radius.circular(14),
    );
    final shade = Paint()..color = Colors.black.withValues(alpha: 0.42);
    final overlay = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(frame);
    canvas.drawPath(overlay, shade);
    canvas.drawRRect(
      frame,
      Paint()
        ..color = const Color(0xFFFF5F42)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3,
    );
  }

  @override
  bool shouldRepaint(covariant _CredentialFramePainter oldDelegate) => false;
}
