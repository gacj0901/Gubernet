import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;

import '../../core/pipeline/capture_pipeline.dart';

class DigitalizationAcceptance {
  const DigitalizationAcceptance({required this.front, this.back});

  final CapturePreview front;
  final CapturePreview? back;
}

/// Conserva únicamente las capturas originales al regresar a la entrada.
class DigitalizationRepeat {
  DigitalizationRepeat({
    required Uint8List frontOriginal,
    Uint8List? backOriginal,
  })  : _frontOriginal = Uint8List.fromList(frontOriginal),
        _backOriginal =
            backOriginal == null ? null : Uint8List.fromList(backOriginal);

  final Uint8List _frontOriginal;
  final Uint8List? _backOriginal;

  Uint8List get frontOriginal => Uint8List.fromList(_frontOriginal);
  Uint8List? get backOriginal {
    final value = _backOriginal;
    return value == null ? null : Uint8List.fromList(value);
  }
}

/// Vista previa del resultado de T06. No conoce OCR, parser ni repositorio:
/// esas operaciones solo pueden comenzar en el callback de aceptación.
class DigitalizationPreview extends StatefulWidget {
  const DigitalizationPreview({
    super.key,
    required this.front,
    this.back,
    required this.rectifier,
    required this.onAccept,
    required this.onRepeat,
  });

  final CapturePreview front;
  final CapturePreview? back;
  final IRectificador rectifier;
  final ValueChanged<DigitalizationAcceptance> onAccept;
  final ValueChanged<DigitalizationRepeat> onRepeat;

  @override
  State<DigitalizationPreview> createState() => _DigitalizationPreviewState();
}

class DigitalizationPreviewPage extends StatelessWidget {
  const DigitalizationPreviewPage({
    super.key,
    required this.front,
    this.back,
    required this.rectifier,
  });

  final CapturePreview front;
  final CapturePreview? back;
  final IRectificador rectifier;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Vista previa digitalizada')),
      body: SafeArea(
        child: DigitalizationPreview(
          front: front,
          back: back,
          rectifier: rectifier,
          onAccept: (accepted) => Navigator.of(context).pop(accepted),
          onRepeat: (repeat) => Navigator.of(context).pop(repeat),
        ),
      ),
    );
  }
}

class _DigitalizationPreviewState extends State<DigitalizationPreview> {
  static const double _cornerTouchRadius = 44;

  late final List<_PreviewSide> _sides;
  var _selectedIndex = 0;
  var _applying = false;
  int? _draggedCorner;
  Size? _originalSize;

  _PreviewSide get _selected => _sides[_selectedIndex];

  bool get _canAccept =>
      !_applying &&
      _sides.every((side) => side.preview.hasDigitalization && !side.adjusting);

  @override
  void initState() {
    super.initState();
    _sides = [
      _PreviewSide(widget.front),
      if (widget.back != null) _PreviewSide(widget.back!),
    ];
    _readOriginalSize();
  }

  void _readOriginalSize() {
    final decoded = img.decodeImage(_selected.preview.originalImage);
    if (decoded == null) {
      _originalSize = null;
      return;
    }
    final oriented = img.bakeOrientation(decoded);
    _originalSize = Size(oriented.width.toDouble(), oriented.height.toDouble());
  }

  void _selectSide(int index) {
    if (_applying || index == _selectedIndex) return;
    setState(() {
      _selectedIndex = index;
      _draggedCorner = null;
      _readOriginalSize();
    });
  }

  void _beginAdjustment() {
    if (_applying) return;
    setState(() => _selected.adjusting = true);
  }

  void _cancelAdjustment() {
    if (_applying || !_selected.preview.hasDigitalization) return;
    setState(() {
      _selected.adjusting = false;
      _selected.error = null;
      _selected.resetEditPoints();
    });
  }

  void _updateCorner(int index, Offset localPosition, Size displaySize) {
    final x = (localPosition.dx / displaySize.width).clamp(0.0, 1.0);
    final y = (localPosition.dy / displaySize.height).clamp(0.0, 1.0);
    final points = List<NormalizedPoint>.of(_selected.editPoints);
    points[index] = NormalizedPoint(x, y);
    final valid = NormalizedQuadrilateral.tryFromPoints(points) != null;
    setState(() {
      _selected.editPoints = points;
      _selected.error = valid
          ? null
          : 'Las esquinas no deben cruzarse ni formar un área degenerada.';
    });
  }

  int? _nearestCorner(Offset position, Size displaySize) {
    var nearest = -1;
    var nearestDistance = double.infinity;
    for (var index = 0; index < _selected.editPoints.length; index++) {
      final point = _selected.editPoints[index];
      final center = Offset(
        point.x * displaySize.width,
        point.y * displaySize.height,
      );
      final distance = (center - position).distance;
      if (distance < nearestDistance) {
        nearest = index;
        nearestDistance = distance;
      }
    }
    return nearestDistance <= _cornerTouchRadius ? nearest : null;
  }

  Future<void> _applyAdjustment() async {
    if (_applying) return;
    final corners = NormalizedQuadrilateral.tryFromPoints(
      _selected.editPoints,
    );
    if (corners == null) {
      setState(() {
        _selected.error =
            'Las esquinas no deben cruzarse ni formar un área degenerada.';
      });
      return;
    }
    setState(() {
      _applying = true;
      _selected.error = null;
    });
    try {
      final rectified = await _selected.preview.rectifyFromOriginal(
        widget.rectifier,
        corners,
      );
      if (!mounted) return;
      setState(() {
        _selected.preview = rectified;
        _selected.adjusting = false;
        _selected.error = null;
        _applying = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _selected.error = 'No se pudo digitalizar. Ajusta las esquinas.';
        _applying = false;
      });
    }
  }

  void _accept() {
    if (!_canAccept) return;
    widget.onAccept(
      DigitalizationAcceptance(
        front: _sides.first.preview,
        back: _sides.length == 2 ? _sides.last.preview : null,
      ),
    );
  }

  void _repeat() {
    if (_applying) return;
    widget.onRepeat(
      DigitalizationRepeat(
        frontOriginal: _sides.first.preview.originalImage,
        backOriginal:
            _sides.length == 2 ? _sides.last.preview.originalImage : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final side = _selected;
    return Column(
      children: [
        if (_sides.length > 1) _buildThumbnails(),
        Expanded(
          child: Container(
            key: const Key('digitalization-image-area'),
            width: double.infinity,
            color: Colors.black,
            child: LayoutBuilder(
              builder: (context, constraints) => _buildImage(
                side,
                Size(constraints.maxWidth, constraints.maxHeight),
              ),
            ),
          ),
        ),
        if (side.error != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Text(
              side.error!,
              key: const Key('digitalization-error'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        Padding(
          key: const Key('digitalization-controls'),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
          child: Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                key: const Key('digitalization-repeat'),
                onPressed: _applying ? null : _repeat,
                icon: const Icon(Icons.refresh),
                label: const Text('Repetir'),
              ),
              if (side.adjusting) ...[
                if (side.preview.hasDigitalization)
                  TextButton(
                    key: const Key('digitalization-cancel-adjustment'),
                    onPressed: _applying ? null : _cancelAdjustment,
                    child: const Text('Cancelar ajuste'),
                  ),
                FilledButton.icon(
                  key: const Key('digitalization-apply-adjustment'),
                  onPressed: !_applying && side.validEditPoints
                      ? _applyAdjustment
                      : null,
                  icon: const Icon(Icons.crop),
                  label: Text(_applying ? 'Digitalizando…' : 'Listo ajuste'),
                ),
              ] else ...[
                OutlinedButton.icon(
                  key: const Key('digitalization-adjust'),
                  onPressed: _applying ? null : _beginAdjustment,
                  icon: const Icon(Icons.crop_free),
                  label: const Text('Ajustar esquinas'),
                ),
                FilledButton.icon(
                  key: const Key('digitalization-accept'),
                  onPressed: _canAccept ? _accept : null,
                  icon: const Icon(Icons.check),
                  label: const Text('Aceptar y continuar'),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildThumbnails() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var index = 0; index < _sides.length; index++) ...[
            if (index > 0) const SizedBox(width: 12),
            _SideThumbnail(
              key: Key(
                  'digitalization-thumbnail-${index == 0 ? 'front' : 'back'}'),
              image: _sides[index].preview.previewImage,
              label: index == 0 ? 'Frente' : 'Reverso',
              selected: index == _selectedIndex,
              onTap: _applying ? null : () => _selectSide(index),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildImage(_PreviewSide side, Size available) {
    final sourceSize = side.adjusting
        ? _originalSize
        : Size(
            captureCanvasWidth.toDouble(),
            captureCanvasHeight.toDouble(),
          );
    if (sourceSize == null || available.width <= 0 || available.height <= 0) {
      return const Center(child: CircularProgressIndicator());
    }
    final scale = math.min(
      available.width / sourceSize.width,
      available.height / sourceSize.height,
    );
    final displaySize =
        Size(sourceSize.width * scale, sourceSize.height * scale);
    final imageBytes =
        side.adjusting ? side.preview.originalImage : side.preview.previewImage;
    return Center(
      child: SizedBox(
        key: const Key('digitalization-image-frame'),
        width: displaySize.width,
        height: displaySize.height,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned.fill(
              child: Image.memory(
                imageBytes,
                key: const Key('digitalization-image'),
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
            if (side.adjusting) ...[
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    foregroundPainter: _CornerOverlayPainter(
                      points: side.editPoints,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: GestureDetector(
                  key: const Key('digitalization-corner-gesture'),
                  behavior: HitTestBehavior.opaque,
                  onPanDown: (details) {
                    _draggedCorner = _nearestCorner(
                      details.localPosition,
                      displaySize,
                    );
                  },
                  onPanUpdate: (details) {
                    final corner = _draggedCorner;
                    if (corner != null) {
                      _updateCorner(corner, details.localPosition, displaySize);
                    }
                  },
                  onPanEnd: (_) => _draggedCorner = null,
                  onPanCancel: () => _draggedCorner = null,
                ),
              ),
              for (var index = 0; index < side.editPoints.length; index++)
                Positioned(
                  left: side.editPoints[index].x * displaySize.width - 14,
                  top: side.editPoints[index].y * displaySize.height - 14,
                  child: IgnorePointer(
                    child: Container(
                      key: Key('digitalization-corner-$index'),
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Theme.of(context).colorScheme.surface,
                        border: Border.all(
                          width: 3,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PreviewSide {
  _PreviewSide(this.preview) : adjusting = !preview.hasDigitalization {
    resetEditPoints();
  }

  CapturePreview preview;
  bool adjusting;
  String? error;
  late List<NormalizedPoint> editPoints;

  bool get validEditPoints =>
      NormalizedQuadrilateral.tryFromPoints(editPoints) != null;

  void resetEditPoints() {
    editPoints = List<NormalizedPoint>.of(
      preview.corners?.points ?? _defaultPoints,
    );
  }

  static final List<NormalizedPoint> _defaultPoints = [
    NormalizedPoint(.08, .08),
    NormalizedPoint(.92, .08),
    NormalizedPoint(.92, .92),
    NormalizedPoint(.08, .92),
  ];
}

class _SideThumbnail extends StatelessWidget {
  const _SideThumbnail({
    super.key,
    required this.image,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Uint8List image;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              width: 2,
              color: selected ? color : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 72,
                height: 46,
                child: Image.memory(image, fit: BoxFit.cover),
              ),
              Text(label, style: Theme.of(context).textTheme.labelMedium),
            ],
          ),
        ),
      ),
    );
  }
}

class _CornerOverlayPainter extends CustomPainter {
  const _CornerOverlayPainter({required this.points, required this.color});

  final List<NormalizedPoint> points;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (var index = 0; index < points.length; index++) {
      final offset =
          Offset(points[index].x * size.width, points[index].y * size.height);
      if (index == 0) {
        path.moveTo(offset.dx, offset.dy);
      } else {
        path.lineTo(offset.dx, offset.dy);
      }
    }
    path.close();
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: .12));
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _CornerOverlayPainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.color != color;
}
