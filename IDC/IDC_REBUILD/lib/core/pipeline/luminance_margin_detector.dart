import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'capture_pipeline.dart';

/// Detector local de bajo acoplamiento para capturas con una credencial clara
/// y un margen continuo. No usa Flutter, red, ONNX ni servicios externos.
class LuminanceMarginDetector implements IDetectorMargenes {
  const LuminanceMarginDetector({
    this.maxAnalysisDimension = 320,
    this.minimumAreaFraction = 0.04,
  })  : assert(maxAnalysisDimension >= 96),
        assert(minimumAreaFraction > 0 && minimumAreaFraction < 1);

  final int maxAnalysisDimension;
  final double minimumAreaFraction;

  @override
  Future<List<DetectedQuadrilateral>> detect(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) return const [];
    final decoded = img.decodeImage(imageBytes);
    if (decoded == null) return const [];
    final oriented = img.bakeOrientation(decoded);
    final scale = math.min(
      1.0,
      maxAnalysisDimension / math.max(oriented.width, oriented.height),
    );
    final analysis = scale == 1
        ? oriented
        : img.copyResize(
            oriented,
            width: math.max(1, (oriented.width * scale).round()),
            height: math.max(1, (oriented.height * scale).round()),
            interpolation: img.Interpolation.linear,
          );
    final count = analysis.width * analysis.height;
    final luminance = Uint8List(count);
    final histogram = List<int>.filled(256, 0);
    var minimum = 255;
    var maximum = 0;
    for (var index = 0; index < count; index++) {
      final pixel =
          analysis.getPixel(index % analysis.width, index ~/ analysis.width);
      final value = ((pixel.r.toInt() * 299 +
                  pixel.g.toInt() * 587 +
                  pixel.b.toInt() * 114) /
              1000)
          .round();
      luminance[index] = value;
      histogram[value]++;
      minimum = math.min(minimum, value);
      maximum = math.max(maximum, value);
    }
    if (maximum - minimum < 48) return const [];

    final threshold = _otsuThreshold(histogram, count);
    var foreground = Uint8List(count);
    for (var index = 0; index < count; index++) {
      if (luminance[index] > threshold) foreground[index] = 1;
    }
    foreground = _close(foreground, analysis.width, analysis.height);

    final component = _largestComponent(
      foreground,
      analysis.width,
      analysis.height,
    );
    if (component.length < count * minimumAreaFraction) return const [];
    final points = <math.Point<double>>[
      for (final index in component)
        math.Point(
          (index % analysis.width).toDouble(),
          (index ~/ analysis.width).toDouble(),
        ),
    ];
    final hull = _convexHull(points);
    if (hull.length < 4) return const [];

    final initial = _extremeCorners(hull);
    if (initial == null) return const [];
    final refined = _refineCorners(hull, initial) ??
        [for (final corner in initial) corner.point];
    final width = math.max(1, analysis.width - 1);
    final height = math.max(1, analysis.height - 1);
    final normalized = <NormalizedPoint>[
      for (final point in refined)
        NormalizedPoint(
          (point.x / width).clamp(0.0, 1.0).toDouble(),
          (point.y / height).clamp(0.0, 1.0).toDouble(),
        ),
    ];
    final NormalizedQuadrilateral corners;
    try {
      corners = NormalizedQuadrilateral(
        topLeft: normalized[0],
        topRight: normalized[1],
        bottomRight: normalized[2],
        bottomLeft: normalized[3],
      );
    } on ArgumentError {
      return const [];
    }
    final area = _polygonArea(refined).abs();
    if (area <= 0) return const [];
    final fillRatio = component.length / area;
    if (fillRatio < 0.55 || fillRatio > 1.30) return const [];
    return [
      DetectedQuadrilateral(
        corners: corners,
        confidence: fillRatio.clamp(0.0, 1.0).toDouble(),
      ),
    ];
  }
}

int _otsuThreshold(List<int> histogram, int count) {
  var total = 0.0;
  for (var value = 0; value < 256; value++) {
    total += value * histogram[value];
  }
  var backgroundCount = 0;
  var backgroundSum = 0.0;
  var bestVariance = -1.0;
  var threshold = 127;
  for (var value = 0; value < 256; value++) {
    backgroundCount += histogram[value];
    if (backgroundCount == 0) continue;
    final foregroundCount = count - backgroundCount;
    if (foregroundCount == 0) break;
    backgroundSum += value * histogram[value];
    final backgroundMean = backgroundSum / backgroundCount;
    final foregroundMean = (total - backgroundSum) / foregroundCount;
    final difference = backgroundMean - foregroundMean;
    final variance =
        backgroundCount * foregroundCount * difference * difference;
    if (variance > bestVariance) {
      bestVariance = variance;
      threshold = value;
    }
  }
  return threshold;
}

Uint8List _close(Uint8List source, int width, int height) {
  final dilated = Uint8List(source.length);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (source[y * width + x] == 0) continue;
      for (var dy = -1; dy <= 1; dy++) {
        final yy = y + dy;
        if (yy < 0 || yy >= height) continue;
        for (var dx = -1; dx <= 1; dx++) {
          final xx = x + dx;
          if (xx >= 0 && xx < width) dilated[yy * width + xx] = 1;
        }
      }
    }
  }
  final eroded = Uint8List(source.length);
  for (var y = 1; y < height - 1; y++) {
    for (var x = 1; x < width - 1; x++) {
      var inside = true;
      for (var dy = -1; dy <= 1 && inside; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
          if (dilated[(y + dy) * width + x + dx] == 0) {
            inside = false;
            break;
          }
        }
      }
      if (inside) eroded[y * width + x] = 1;
    }
  }
  return eroded;
}

List<int> _largestComponent(Uint8List mask, int width, int height) {
  final visited = Uint8List(mask.length);
  var largest = <int>[];
  for (var seed = 0; seed < mask.length; seed++) {
    if (mask[seed] == 0 || visited[seed] != 0) continue;
    final component = <int>[];
    final stack = <int>[seed];
    visited[seed] = 1;
    while (stack.isNotEmpty) {
      final index = stack.removeLast();
      component.add(index);
      final x = index % width;
      final y = index ~/ width;
      for (var dy = -1; dy <= 1; dy++) {
        final yy = y + dy;
        if (yy < 0 || yy >= height) continue;
        for (var dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final xx = x + dx;
          if (xx < 0 || xx >= width) continue;
          final neighbor = yy * width + xx;
          if (mask[neighbor] != 0 && visited[neighbor] == 0) {
            visited[neighbor] = 1;
            stack.add(neighbor);
          }
        }
      }
    }
    if (component.length > largest.length) largest = component;
  }
  return largest;
}

double _cross(
  math.Point<double> origin,
  math.Point<double> first,
  math.Point<double> second,
) {
  return (first.x - origin.x) * (second.y - origin.y) -
      (first.y - origin.y) * (second.x - origin.x);
}

List<math.Point<double>> _convexHull(List<math.Point<double>> points) {
  points.sort((first, second) {
    final byX = first.x.compareTo(second.x);
    return byX != 0 ? byX : first.y.compareTo(second.y);
  });
  final lower = <math.Point<double>>[];
  for (final point in points) {
    while (lower.length >= 2 &&
        _cross(lower[lower.length - 2], lower.last, point) <= 0) {
      lower.removeLast();
    }
    lower.add(point);
  }
  final upper = <math.Point<double>>[];
  for (final point in points.reversed) {
    while (upper.length >= 2 &&
        _cross(upper[upper.length - 2], upper.last, point) <= 0) {
      upper.removeLast();
    }
    upper.add(point);
  }
  return [
    ...lower.sublist(0, lower.length - 1),
    ...upper.sublist(0, upper.length - 1)
  ];
}

List<_IndexedPoint>? _extremeCorners(List<math.Point<double>> hull) {
  final selected = List<_IndexedPoint?>.filled(4, null);
  final scores = List<double>.filled(4, 0);
  for (var index = 0; index < hull.length; index++) {
    final point = hull[index];
    // Todos los criterios se minimizan: TL, TR, BR y BL respectivamente.
    final values = [
      point.x + point.y,
      -point.x + point.y,
      -point.x - point.y,
      point.x - point.y,
    ];
    for (var corner = 0; corner < 4; corner++) {
      if (selected[corner] == null || values[corner] < scores[corner]) {
        selected[corner] = _IndexedPoint(index, point);
        scores[corner] = values[corner];
      }
    }
  }
  if (selected.any((point) => point == null)) return null;
  final result = selected.cast<_IndexedPoint>();
  if (result.map((point) => point.index).toSet().length != 4) return null;
  if (_polygonArea(result.map((point) => point.point).toList()) <= 0) {
    return null;
  }
  return result;
}

List<math.Point<double>>? _refineCorners(
  List<math.Point<double>> hull,
  List<_IndexedPoint> corners,
) {
  final anchors = corners.map((corner) => corner.index).toSet();
  final lines = <_Line>[];
  for (var edge = 0; edge < 4; edge++) {
    final start = corners[edge].index;
    final end = corners[(edge + 1) % 4].index;
    var side = _arc(hull, start, end, 1);
    final hasIntermediateAnchor = side.length > 2 &&
        side
            .sublist(1, side.length - 1)
            .any((point) => anchors.contains(hull.indexOf(point)));
    if (hasIntermediateAnchor) {
      side = _arc(hull, start, end, -1);
    }
    if (side.length < 2) return null;
    lines.add(_fitLine(side));
  }
  final intersections = <math.Point<double>>[];
  for (var corner = 0; corner < 4; corner++) {
    final point = _intersect(lines[(corner + 3) % 4], lines[corner]);
    if (point == null) return null;
    intersections.add(point);
  }
  for (var index = 0; index < 4; index++) {
    if (intersections[index].distanceTo(corners[index].point) > 12) return null;
  }
  if (_polygonArea(intersections) <= 0) return null;
  return intersections;
}

List<math.Point<double>> _arc(
  List<math.Point<double>> hull,
  int start,
  int end,
  int direction,
) {
  final result = <math.Point<double>>[];
  var index = start;
  while (true) {
    result.add(hull[index]);
    if (index == end) break;
    index = (index + direction + hull.length) % hull.length;
    if (result.length > hull.length) return const [];
  }
  return result;
}

class _IndexedPoint {
  const _IndexedPoint(this.index, this.point);
  final int index;
  final math.Point<double> point;
}

class _Line {
  const _Line(this.x, this.y, this.constant);
  final double x;
  final double y;
  final double constant;
}

_Line _fitLine(List<math.Point<double>> points) {
  var meanX = 0.0;
  var meanY = 0.0;
  for (final point in points) {
    meanX += point.x;
    meanY += point.y;
  }
  meanX /= points.length;
  meanY /= points.length;
  var xx = 0.0;
  var xy = 0.0;
  var yy = 0.0;
  for (final point in points) {
    final x = point.x - meanX;
    final y = point.y - meanY;
    xx += x * x;
    xy += x * y;
    yy += y * y;
  }
  final angle = 0.5 * math.atan2(2 * xy, xx - yy);
  final normalX = -math.sin(angle);
  final normalY = math.cos(angle);
  return _Line(normalX, normalY, normalX * meanX + normalY * meanY);
}

math.Point<double>? _intersect(_Line first, _Line second) {
  final determinant = first.x * second.y - first.y * second.x;
  if (determinant.abs() < 1e-9) return null;
  return math.Point(
    (first.constant * second.y - first.y * second.constant) / determinant,
    (first.x * second.constant - first.constant * second.x) / determinant,
  );
}

double _polygonArea(List<math.Point<double>> points) {
  var area = 0.0;
  for (var index = 0; index < points.length; index++) {
    final next = points[(index + 1) % points.length];
    area += points[index].x * next.y - next.x * points[index].y;
  }
  return area / 2;
}
