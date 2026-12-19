import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:idc_rebuild/core/pipeline/luminance_margin_detector.dart';
import 'package:idc_rebuild/core/pipeline/perspective_rectifier.dart';
import 'package:image/image.dart' as img;

import 'synthetic_geometry_fixtures.dart';

const _outputWidth = 400;
const _outputHeight = 252;
const _meanCornerTolerancePercent = 1.5;
const _maxCornerTolerancePercent = 3.0;
const _meanIoUMinimum = .92;
const _minimumIoU = .85;
const _meanKnownControlTolerancePx = 1.5;
const _maxKnownControlTolerancePx = 3.0;
const _negativeFamilies = {
  SyntheticFixtureFamily.sinCredencial,
  SyntheticFixtureFamily.degenerado,
};

Future<void> main(List<String> arguments) async {
  var useSynthetic = false;
  String? jsonPath;
  for (final argument in arguments) {
    if (argument == '--synthetic') {
      useSynthetic = true;
    } else if (argument.startsWith('--json=')) {
      jsonPath = argument.substring('--json='.length);
    } else {
      stderr.writeln(
        'Uso: dart run tool/t06_geometry_harness.dart --synthetic '
        '[--json=<ruta_agregados>]',
      );
      exitCode = 64;
      return;
    }
  }
  if (!useSynthetic) {
    stderr.writeln('Solo está disponible la entrada sintética en T06.');
    exitCode = 64;
    return;
  }
  try {
    final report = await runSyntheticGeometrySuite();
    final encoded = const JsonEncoder.withIndent('  ').convert(report);
    if (jsonPath != null) {
      await File(jsonPath).writeAsString('$encoded\n', flush: true);
    }
    // No se imprimen fixtures, coordenadas, imágenes ni datos individuales.
    stdout.writeln(encoded);
    if (report['passed'] != true) exitCode = 1;
  } catch (_) {
    stderr.writeln(
        'Fallo agregado del harness sintético; sin datos individuales.');
    exitCode = 1;
  }
}

Future<Map<String, dynamic>> runSyntheticGeometrySuite() async {
  final fixtures = createSyntheticGeometryFixtures();
  final detector = LuminanceMarginDetector();
  const rectifier = PerspectiveRectifier();
  final families = {
    for (final family in SyntheticFixtureFamily.values)
      family: _FamilyAccumulator(family),
  };

  for (final fixture in fixtures) {
    final family = families[fixture.family]!;
    family.total++;
    final pristineBytes = Uint8List.fromList(fixture.imageBytes);
    final workingBytes = Uint8List.fromList(fixture.imageBytes);
    try {
      final originalImage = img.decodeImage(workingBytes);
      if (originalImage == null) {
        family.failures++;
        continue;
      }
      final originalPixels = _pixelBytes(originalImage);
      final detections = await detector.detect(workingBytes);
      if (_originalIsIntact(workingBytes, pristineBytes, originalPixels)) {
        family.originalsAfterDetection++;
      } else {
        family.failures++;
      }

      if (detections.isNotEmpty) family.detected++;
      if (!fixture.expectsDetection) {
        if (detections.isEmpty) {
          family.correctSinDeteccion++;
        } else {
          family.failures++;
        }
        continue;
      }
      if (detections.length != 1) {
        family.failures++;
        continue;
      }

      final detection = detections.single;
      final expected = fixture.corners!;
      final expectedPixels = _pixelCorners(expected, fixture);
      final detectedPixels = _pixelCorners(detection.corners, fixture);
      final diagonal = math.sqrt(
        math.pow(fixture.width - 1, 2) + math.pow(fixture.height - 1, 2),
      );
      for (var index = 0; index < expectedPixels.length; index++) {
        final error = _distance(expectedPixels[index], detectedPixels[index]);
        family.cornerErrorsPercent.add(error / diagonal * 100);
      }
      family.ious.add(_polygonIoU(expectedPixels, detectedPixels));

      if (await _measureRectification(
        fixture,
        rectifier,
        expected,
        workingBytes,
        pristineBytes,
        originalPixels,
        family.knownControlErrors,
        family,
      )) {
        family.knownRectifications++;
      } else {
        family.failures++;
      }
      if (await _measureRectification(
        fixture,
        rectifier,
        detection.corners,
        workingBytes,
        pristineBytes,
        originalPixels,
        family.detectedControlErrors,
        family,
      )) {
        family.detectedRectifications++;
      } else {
        family.failures++;
      }
    } catch (_) {
      // El reporte conserva únicamente el conteo agregado de fallos.
      family.failures++;
    }
  }

  final positiveFamilies = families.values
      .where((family) => !_negativeFamilies.contains(family.family))
      .toList();
  final global = positiveFamilies.fold(
    _AggregateAccumulator(),
    (sum, family) => sum..addFamily(family),
  );
  final negative = families.values
      .where((family) => _negativeFamilies.contains(family.family))
      .fold(_AggregateAccumulator(), (sum, family) => sum..addFamily(family));
  final passed = families.values.every((family) => family.passed) &&
      families.values.every((family) => family.total > 0) &&
      families[SyntheticFixtureFamily.sinCredencial]!.total == 1 &&
      families[SyntheticFixtureFamily.degenerado]!.total == 1 &&
      fixtures.length ==
          families.values.fold(0, (sum, item) => sum + item.total);

  return {
    'suite': 'T06_GEOMETRIA_SINTETICA',
    'alcance': 'solo_agregados',
    'fixtures': {
      'total': fixtures.length,
      'positivos': global.total,
      'negativos': negative.total,
      'familias': families.length,
    },
    'normalizacion_error': 'porcentaje_diagonal_del_cuadro',
    'umbrales': {
      'deteccion_positiva': 1.0,
      'error_esquina_medio_pct_maximo': _meanCornerTolerancePercent,
      'error_esquina_maximo_pct_maximo': _maxCornerTolerancePercent,
      'iou_medio_minimo': _meanIoUMinimum,
      'iou_minimo_minimo': _minimumIoU,
      'control_conocido_medio_px_maximo': _meanKnownControlTolerancePx,
      'control_conocido_maximo_px_maximo': _maxKnownControlTolerancePx,
      'negativos_sin_deteccion': 1.0,
      'original_intacto': 1.0,
    },
    'familias': {
      for (final entry in families.entries)
        entry.key.jsonName: entry.value.toJson(),
    },
    'global': {
      'positivos': global.toJson(),
      'negativos': negative.toNegativeJson(),
      'rectificacion_conocida': _rectificationJson(
        global.knownRectifications,
        global.total,
        global.knownControlErrors,
      ),
      'rectificacion_detectada': _rectificationJson(
        global.detectedRectifications,
        global.total,
        global.detectedControlErrors,
      ),
      'integridad': {
        'originales_intactos_tras_deteccion':
            global.originalsAfterDetection + negative.originalsAfterDetection,
        'total_detecciones': global.total + negative.total,
        'rectificaciones_sin_sobrescritura':
            global.rectificationsWithoutOverwrite,
        'total_rectificaciones': global.total * 2,
      },
    },
    'passed': passed,
  };
}

List<math.Point<double>> _pixelCorners(
  NormalizedQuadrilateral corners,
  SyntheticGeometryFixture fixture,
) {
  final maxX = (fixture.width - 1).toDouble();
  final maxY = (fixture.height - 1).toDouble();
  return [
    for (final point in corners.points)
      math.Point(point.x * maxX, point.y * maxY),
  ];
}

Future<bool> _measureRectification(
  SyntheticGeometryFixture fixture,
  PerspectiveRectifier rectifier,
  NormalizedQuadrilateral corners,
  Uint8List workingBytes,
  Uint8List pristineBytes,
  Uint8List originalPixels,
  List<double> controlErrors,
  _FamilyAccumulator family,
) async {
  final outputBytes = await rectifier.rectify(
    workingBytes,
    corners,
    outputWidth: _outputWidth,
    outputHeight: _outputHeight,
  );
  final output = img.decodeImage(outputBytes);
  final intact = _originalIsIntact(workingBytes, pristineBytes, originalPixels);
  final distinctOutput = !_byteListsEqual(outputBytes, pristineBytes);
  if (output == null ||
      output.width != _outputWidth ||
      output.height != _outputHeight ||
      !intact ||
      !distinctOutput) {
    return false;
  }
  family.rectificationsWithoutOverwrite++;
  for (final marker in fixture.markers) {
    final centroid = _chromaticCentroid(output, marker);
    if (centroid == null) return false;
    controlErrors.add(
      _distance(
        centroid,
        fixture.expectedControlPoint(
          marker,
          _outputWidth,
          _outputHeight,
        ),
      ),
    );
  }
  return true;
}

bool _originalIsIntact(
  Uint8List currentBytes,
  Uint8List pristineBytes,
  Uint8List pristinePixels,
) {
  if (!_byteListsEqual(currentBytes, pristineBytes)) return false;
  final decoded = img.decodeImage(currentBytes);
  return decoded != null &&
      _byteListsEqual(_pixelBytes(decoded), pristinePixels);
}

Uint8List _pixelBytes(img.Image image) {
  final bytes = Uint8List(image.width * image.height * 4);
  var offset = 0;
  for (final pixel in image) {
    bytes[offset++] = pixel.r.toInt();
    bytes[offset++] = pixel.g.toInt();
    bytes[offset++] = pixel.b.toInt();
    bytes[offset++] = pixel.a.toInt();
  }
  return bytes;
}

bool _byteListsEqual(List<int> first, List<int> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}

math.Point<double>? _chromaticCentroid(
  img.Image image,
  SyntheticControlMarker marker,
) {
  var sumX = 0.0;
  var sumY = 0.0;
  var totalWeight = 0.0;
  for (final pixel in image) {
    final weight = _colorAffinity(pixel, marker);
    if (weight <= 0) continue;
    sumX += pixel.x * weight;
    sumY += pixel.y * weight;
    totalWeight += weight;
  }
  if (totalWeight == 0) return null;
  return math.Point(sumX / totalWeight, sumY / totalWeight);
}

double _colorAffinity(img.Pixel pixel, SyntheticControlMarker marker) {
  final r = pixel.r.toDouble();
  final g = pixel.g.toDouble();
  final b = pixel.b.toDouble();
  final distance = math.sqrt(
    math.pow(r - marker.r, 2) +
        math.pow(g - marker.g, 2) +
        math.pow(b - marker.b, 2),
  );
  final dominant = math.max(marker.r, math.max(marker.g, marker.b));
  final minimum = math.min(marker.r, math.min(marker.g, marker.b));
  final chroma = dominant - minimum;
  final originalChroma =
      math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
  if (originalChroma < chroma * .35) return 0;
  return math.max(0, 100 - distance);
}

double _distance(math.Point<double> first, math.Point<double> second) {
  return math.sqrt(
    math.pow(first.x - second.x, 2) + math.pow(first.y - second.y, 2),
  );
}

double _polygonIoU(
  List<math.Point<double>> expected,
  List<math.Point<double>> detected,
) {
  final first =
      _signedArea(expected) < 0 ? expected.reversed.toList() : expected;
  final second =
      _signedArea(detected) < 0 ? detected.reversed.toList() : detected;
  var intersection = List<math.Point<double>>.of(first);
  for (var index = 0;
      index < second.length && intersection.isNotEmpty;
      index++) {
    final edgeStart = second[index];
    final edgeEnd = second[(index + 1) % second.length];
    intersection = _clipConvexPolygon(intersection, edgeStart, edgeEnd);
  }
  final intersectionArea = _polygonArea(intersection);
  final union = _polygonArea(first) + _polygonArea(second) - intersectionArea;
  return union <= 0 ? 0 : intersectionArea / union;
}

List<math.Point<double>> _clipConvexPolygon(
  List<math.Point<double>> polygon,
  math.Point<double> edgeStart,
  math.Point<double> edgeEnd,
) {
  final output = <math.Point<double>>[];
  var previous = polygon.last;
  var previousInside = _isInside(previous, edgeStart, edgeEnd);
  for (final current in polygon) {
    final currentInside = _isInside(current, edgeStart, edgeEnd);
    if (currentInside != previousInside) {
      output.add(_lineIntersection(previous, current, edgeStart, edgeEnd));
    }
    if (currentInside) output.add(current);
    previous = current;
    previousInside = currentInside;
  }
  return output;
}

bool _isInside(
  math.Point<double> point,
  math.Point<double> edgeStart,
  math.Point<double> edgeEnd,
) {
  return _cross(edgeEnd - edgeStart, point - edgeStart) >= -1e-9;
}

math.Point<double> _lineIntersection(
  math.Point<double> first,
  math.Point<double> second,
  math.Point<double> edgeStart,
  math.Point<double> edgeEnd,
) {
  final segment = second - first;
  final edge = edgeEnd - edgeStart;
  final denominator = _cross(segment, edge);
  if (denominator.abs() < 1e-12) return second;
  final factor = _cross(edgeStart - first, edge) / denominator;
  return first + segment * factor;
}

double _cross(math.Point<double> first, math.Point<double> second) {
  return first.x * second.y - first.y * second.x;
}

double _signedArea(List<math.Point<double>> polygon) {
  var area = 0.0;
  for (var index = 0; index < polygon.length; index++) {
    area += _cross(polygon[index], polygon[(index + 1) % polygon.length]);
  }
  return area / 2;
}

double _polygonArea(List<math.Point<double>> polygon) {
  return polygon.isEmpty ? 0 : _signedArea(polygon).abs();
}

class _FamilyAccumulator {
  _FamilyAccumulator(this.family);

  final SyntheticFixtureFamily family;
  int total = 0;
  int detected = 0;
  int correctSinDeteccion = 0;
  int originalsAfterDetection = 0;
  int knownRectifications = 0;
  int detectedRectifications = 0;
  int rectificationsWithoutOverwrite = 0;
  int failures = 0;
  final cornerErrorsPercent = <double>[];
  final ious = <double>[];
  final knownControlErrors = <double>[];
  final detectedControlErrors = <double>[];

  bool get isNegative => _negativeFamilies.contains(family);

  bool get passed {
    if (total == 0 || originalsAfterDetection != total) return false;
    if (isNegative) {
      return detected == 0 && correctSinDeteccion == total && failures == 0;
    }
    if (detected != total ||
        knownRectifications != total ||
        detectedRectifications != total ||
        rectificationsWithoutOverwrite != total * 2 ||
        failures != 0) {
      return false;
    }
    return _mean(cornerErrorsPercent) <= _meanCornerTolerancePercent &&
        _maximum(cornerErrorsPercent) <= _maxCornerTolerancePercent &&
        _mean(ious) >= _meanIoUMinimum &&
        _minimum(ious) >= _minimumIoU &&
        _mean(knownControlErrors) <= _meanKnownControlTolerancePx &&
        _maximum(knownControlErrors) <= _maxKnownControlTolerancePx;
  }

  Map<String, dynamic> toJson() {
    if (isNegative) return toNegativeJson();
    return {
      'fixtures': total,
      'tasa_deteccion': _rounded(total == 0 ? 0 : detected / total),
      'detectadas': detected,
      'sin_deteccion': total - detected,
      'error_esquina_pct_diagonal': {
        'medio': _rounded(_mean(cornerErrorsPercent)),
        'maximo': _rounded(_maximum(cornerErrorsPercent)),
      },
      'iou': {
        'medio': _rounded(_mean(ious)),
        'minimo': _rounded(_minimum(ious)),
      },
      'rectificacion_conocida': _rectificationJson(
        knownRectifications,
        total,
        knownControlErrors,
      ),
      'rectificacion_detectada': _rectificationJson(
        detectedRectifications,
        total,
        detectedControlErrors,
      ),
      'integridad_original': {
        'intactos_tras_deteccion': originalsAfterDetection,
        'total': total,
        'rectificaciones_sin_sobrescritura': rectificationsWithoutOverwrite,
        'total_rectificaciones': total * 2,
      },
      'errores_agregados': failures,
      'aprobada': passed,
    };
  }

  Map<String, dynamic> toNegativeJson() => {
        'fixtures': total,
        'tasa_deteccion': _rounded(total == 0 ? 0 : detected / total),
        'detectadas': detected,
        'sin_deteccion': correctSinDeteccion,
        'tasa_sin_deteccion': _rounded(
          total == 0 ? 0 : correctSinDeteccion / total,
        ),
        'error_esquina_pct_diagonal': null,
        'iou': null,
        'integridad_original': {
          'intactos': originalsAfterDetection,
          'total': total,
        },
        'errores_agregados': failures,
        'aprobada': passed,
      };
}

class _AggregateAccumulator {
  int total = 0;
  int detected = 0;
  int correctSinDeteccion = 0;
  int originalsAfterDetection = 0;
  int knownRectifications = 0;
  int detectedRectifications = 0;
  int rectificationsWithoutOverwrite = 0;
  int failures = 0;
  final cornerErrorsPercent = <double>[];
  final ious = <double>[];
  final knownControlErrors = <double>[];
  final detectedControlErrors = <double>[];

  void addFamily(_FamilyAccumulator family) {
    total += family.total;
    detected += family.detected;
    correctSinDeteccion += family.correctSinDeteccion;
    originalsAfterDetection += family.originalsAfterDetection;
    knownRectifications += family.knownRectifications;
    detectedRectifications += family.detectedRectifications;
    rectificationsWithoutOverwrite += family.rectificationsWithoutOverwrite;
    failures += family.failures;
    cornerErrorsPercent.addAll(family.cornerErrorsPercent);
    ious.addAll(family.ious);
    knownControlErrors.addAll(family.knownControlErrors);
    detectedControlErrors.addAll(family.detectedControlErrors);
  }

  Map<String, dynamic> toJson() => {
        'total': total,
        'tasa_deteccion': _rounded(total == 0 ? 0 : detected / total),
        'error_esquina_pct_diagonal': {
          'medio': _rounded(_mean(cornerErrorsPercent)),
          'maximo': _rounded(_maximum(cornerErrorsPercent)),
        },
        'iou': {
          'medio': _rounded(_mean(ious)),
          'minimo': _rounded(_minimum(ious)),
        },
        'errores_agregados': failures,
      };

  Map<String, dynamic> toNegativeJson() => {
        'total': total,
        'sin_deteccion': correctSinDeteccion,
        'tasa_sin_deteccion': _rounded(
          total == 0 ? 0 : correctSinDeteccion / total,
        ),
        'originales_intactos': originalsAfterDetection,
        'errores_agregados': failures,
      };
}

Map<String, dynamic> _rectificationJson(
  int passed,
  int total,
  List<double> controlErrors,
) =>
    {
      'correctas': passed,
      'total': total,
      'control_medio_px': _rounded(_mean(controlErrors)),
      'control_maximo_px': _rounded(_maximum(controlErrors)),
    };

double _mean(List<double> values) {
  if (values.isEmpty) return double.infinity;
  return values.reduce((sum, value) => sum + value) / values.length;
}

double _maximum(List<double> values) {
  if (values.isEmpty) return double.infinity;
  return values.reduce(math.max);
}

double _minimum(List<double> values) {
  if (values.isEmpty) return double.negativeInfinity;
  return values.reduce(math.min);
}

double? _rounded(double value) {
  if (!value.isFinite) return null;
  return double.parse(value.toStringAsFixed(6));
}
