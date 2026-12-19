import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'capture_pipeline.dart';

/// Rectifica un cuadrilátero con una homografía, no con interpolación bilineal
/// entre esquinas. Esto conserva líneas rectas en capturas con perspectiva.
class PerspectiveRectifier implements IRectificador {
  const PerspectiveRectifier();

  @override
  Future<Uint8List> rectify(
    Uint8List originalImage,
    NormalizedQuadrilateral corners, {
    required int outputWidth,
    required int outputHeight,
  }) async {
    if (originalImage.isEmpty) {
      throw ArgumentError.value(originalImage, 'originalImage');
    }
    if (outputWidth < 2 || outputHeight < 2) {
      throw ArgumentError('Las dimensiones de salida deben ser al menos 2x2.');
    }
    final decoded = img.decodeImage(originalImage);
    if (decoded == null) {
      throw const FormatException('No se pudo decodificar la captura.');
    }
    final source = img.bakeOrientation(decoded);
    final maxX = source.width - 1;
    final maxY = source.height - 1;
    final sourceCorners = <math.Point<double>>[
      math.Point(corners.topLeft.x * maxX, corners.topLeft.y * maxY),
      math.Point(corners.topRight.x * maxX, corners.topRight.y * maxY),
      math.Point(corners.bottomRight.x * maxX, corners.bottomRight.y * maxY),
      math.Point(corners.bottomLeft.x * maxX, corners.bottomLeft.y * maxY),
    ];
    final transform = _Homography.fromUnitSquare(
      sourceCorners,
      outputWidth - 1,
      outputHeight - 1,
    );
    final output = img.Image(width: outputWidth, height: outputHeight);

    for (var y = 0; y < outputHeight; y++) {
      for (var x = 0; x < outputWidth; x++) {
        final point = transform.project(x.toDouble(), y.toDouble());
        if (!point.x.isFinite || !point.y.isFinite) continue;
        final pixel = source.getPixelInterpolate(
          point.x,
          point.y,
          interpolation: img.Interpolation.linear,
        );
        output.setPixelRgb(x, y, pixel.r, pixel.g, pixel.b);
      }
    }
    return Uint8List.fromList(img.encodePng(output));
  }
}

class _Homography {
  const _Homography(this._coefficients);

  final List<double> _coefficients;

  factory _Homography.fromUnitSquare(
    List<math.Point<double>> targets,
    int width,
    int height,
  ) {
    final origins = <math.Point<double>>[
      const math.Point(0, 0),
      math.Point(width.toDouble(), 0),
      math.Point(width.toDouble(), height.toDouble()),
      math.Point(0, height.toDouble()),
    ];
    final rows = <List<double>>[];
    for (var index = 0; index < 4; index++) {
      final origin = origins[index];
      final target = targets[index];
      final x = origin.x;
      final y = origin.y;
      final u = target.x;
      final v = target.y;
      rows.add([x, y, 1, 0, 0, 0, -u * x, -u * y, u]);
      rows.add([0, 0, 0, x, y, 1, -v * x, -v * y, v]);
    }

    for (var column = 0; column < 8; column++) {
      var pivot = column;
      for (var row = column + 1; row < 8; row++) {
        if (rows[row][column].abs() > rows[pivot][column].abs()) {
          pivot = row;
        }
      }
      if (rows[pivot][column].abs() < 1e-12) {
        throw ArgumentError('Las esquinas no definen una homografía válida.');
      }
      if (pivot != column) {
        final temporary = rows[column];
        rows[column] = rows[pivot];
        rows[pivot] = temporary;
      }
      final divisor = rows[column][column];
      for (var entry = column; entry < 9; entry++) {
        rows[column][entry] /= divisor;
      }
      for (var row = 0; row < 8; row++) {
        if (row == column) continue;
        final factor = rows[row][column];
        if (factor == 0) continue;
        for (var entry = column; entry < 9; entry++) {
          rows[row][entry] -= factor * rows[column][entry];
        }
      }
    }
    return _Homography([
      for (var row = 0; row < 8; row++) rows[row][8],
      1,
    ]);
  }

  math.Point<double> project(double x, double y) {
    final h = _coefficients;
    final denominator = h[6] * x + h[7] * y + h[8];
    if (denominator.abs() < 1e-12) {
      return const math.Point(double.nan, double.nan);
    }
    return math.Point(
      (h[0] * x + h[1] * y + h[2]) / denominator,
      (h[3] * x + h[4] * y + h[5]) / denominator,
    );
  }
}
