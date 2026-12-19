import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:idc_rebuild/core/pipeline/luminance_margin_detector.dart';
import 'package:idc_rebuild/core/pipeline/perspective_rectifier.dart';
import 'package:image/image.dart' as img;

import '../tool/synthetic_geometry_fixtures.dart';
import '../tool/t06_geometry_harness.dart';

const _negativeFamilies = {
  SyntheticFixtureFamily.sinCredencial,
  SyntheticFixtureFamily.degenerado,
};

final _fixtures = createSyntheticGeometryFixtures();

void main() {
  const rectifier = PerspectiveRectifier();
  final fixtures = _fixtures;
  final positives = fixtures.where((fixture) => fixture.expectsDetection);

  test('cobertura sintética: geometrías y escalas solicitadas', () {
    expect(fixtures, hasLength(24));
    expect(positives, hasLength(22));
    for (final family in SyntheticFixtureFamily.values) {
      expect(
        fixtures.any((fixture) => fixture.family == family),
        isTrue,
        reason: family.jsonName,
      );
    }

    final rotations = positives
        .where(
          (fixture) =>
              fixture.family == SyntheticFixtureFamily.inclinacionIntermedia,
        )
        .map(_topEdgeDegrees)
        .toList();
    expect(rotations, hasLength(4));
    expect(
      rotations.every((angle) => angle.abs() >= 5 && angle.abs() <= 40),
      isTrue,
    );
    expect(rotations.map((angle) => angle.round()).toSet(), hasLength(4));

    final perspectives = positives.where(
      (fixture) =>
          fixture.family == SyntheticFixtureFamily.perspectivaAmbosEjes,
    );
    expect(perspectives, hasLength(4));
    for (final fixture in perspectives) {
      final points = _pixelPoints(fixture);
      final top = points[1] - points[0];
      final bottom = points[2] - points[3];
      final right = points[2] - points[1];
      final left = points[3] - points[0];
      expect(_relativeCross(top, bottom), greaterThan(.005));
      expect(_relativeCross(right, left), greaterThan(.005));
    }

    for (final fixture in positives.where(
      (fixture) => fixture.family == SyntheticFixtureFamily.descentrada,
    )) {
      final centroid = _centroid(_pixelPoints(fixture));
      final center = math.Point<double>(
        (fixture.width - 1) / 2,
        (fixture.height - 1) / 2,
      );
      final diagonal = math.sqrt(
        math.pow(fixture.width - 1, 2) + math.pow(fixture.height - 1, 2),
      );
      expect(_distance(centroid, center) / diagonal, greaterThan(.05));
    }

    for (final fixture in positives.where(
      (fixture) => fixture.family == SyntheticFixtureFamily.ocupacion30,
    )) {
      expect(_frameOccupancy(fixture), closeTo(.30, .001));
    }
    for (final fixture in positives.where(
      (fixture) => fixture.family == SyntheticFixtureFamily.ocupacion90,
    )) {
      expect(_frameOccupancy(fixture), closeTo(.90, .001));
      expect(
        fixture.corners!.points.every(
          (point) =>
              point.x >= 0 && point.x <= 1 && point.y >= 0 && point.y <= 1,
        ),
        isTrue,
      );
    }
  });

  test('rectifica toda la matriz con esquinas conocidas', () async {
    var controlPoints = 0;
    for (final fixture in positives) {
      final bytes = await rectifier.rectify(
        fixture.imageBytes,
        fixture.corners!,
        outputWidth: 400,
        outputHeight: 252,
      );
      final output = img.decodeImage(bytes)!;
      expect(output.width, 400);
      expect(output.height, 252);
      for (final marker in fixture.markers) {
        final expected = fixture.expectedControlPoint(marker, 400, 252);
        final centroid = _chromaticCentroid(output, expected);
        expect(centroid, isNotNull);
        expect(_distance(centroid!, expected), lessThanOrEqualTo(3));
        controlPoints++;
      }
    }
    expect(controlPoints, positives.length * 5);
  });

  test('homografías conocidas: cinco controles por fixture', () async {
    var controlPoints = 0;
    for (final fixture in positives) {
      final bytes = await rectifier.rectify(
        fixture.imageBytes,
        fixture.corners!,
        outputWidth: 400,
        outputHeight: 252,
      );
      final output = img.decodeImage(bytes)!;
      for (final marker in fixture.markers) {
        final expected = fixture.expectedControlPoint(marker, 400, 252);
        final centroid = _chromaticCentroid(output, expected)!;
        expect(centroid.x, closeTo(expected.x, 1.5));
        expect(centroid.y, closeTo(expected.y, 1.5));
        controlPoints++;
      }
    }
    expect(controlPoints, positives.length * 5);
  });

  test('sin credencial y degenerado: SIN_DETECCION y original intacto',
      () async {
    final detector = LuminanceMarginDetector();
    var negatives = 0;
    for (final fixture in fixtures.where(
      (fixture) => _negativeFamilies.contains(fixture.family),
    )) {
      final pristine = Uint8List.fromList(fixture.imageBytes);
      final decoded = img.decodeImage(fixture.imageBytes)!;
      final pristinePixels = Uint8List.fromList(img.encodePng(decoded));
      final detections = await detector.detect(fixture.imageBytes);
      expect(detections, isEmpty);
      expect(_sameBytes(fixture.imageBytes, pristine), isTrue);
      expect(_sameBytes(img.encodePng(decoded), pristinePixels), isTrue);
      negatives++;
    }
    expect(negatives, 2);
  });

  test('rectificar no sobrescribe bytes, imagen decodificada ni archivo',
      () async {
    final fixture = positives.first;
    final temporary = await Directory.systemTemp.createTemp('idc_t06_');
    addTearDown(() async {
      if (await temporary.exists()) await temporary.delete(recursive: true);
    });
    final originalFile = File('${temporary.path}/original.png');
    await originalFile.writeAsBytes(fixture.imageBytes, flush: true);
    final pristineFile = await originalFile.readAsBytes();
    final originalModified = (await originalFile.stat()).modified;
    final pristineBytes = Uint8List.fromList(fixture.imageBytes);
    final decoded = img.decodeImage(fixture.imageBytes)!;
    final pristinePixels = Uint8List.fromList(img.encodePng(decoded));

    final output = await rectifier.rectify(
      fixture.imageBytes,
      fixture.corners!,
      outputWidth: 400,
      outputHeight: 252,
    );

    expect(img.decodeImage(output)!.width, 400);
    expect(_sameBytes(output, pristineBytes), isFalse);
    expect(_sameBytes(fixture.imageBytes, pristineBytes), isTrue);
    expect(_sameBytes(img.encodePng(decoded), pristinePixels), isTrue);
    expect(_sameBytes(await originalFile.readAsBytes(), pristineFile), isTrue);
    expect((await originalFile.stat()).modified, originalModified);
    expect(await temporary.list().length, 1);
  });

  test('harness agregado: cada familia cumple todos los umbrales', () async {
    final report = await runSyntheticGeometrySuite();
    final families = report['familias']! as Map<String, dynamic>;
    final fixtureCounts = report['fixtures']! as Map<String, dynamic>;
    expect(fixtureCounts['total'], 24);
    expect(fixtureCounts['positivos'], 22);
    expect(fixtureCounts['negativos'], 2);

    for (final family in SyntheticFixtureFamily.values) {
      final data = families[family.jsonName]! as Map<String, dynamic>;
      expect(data['aprobada'], isTrue, reason: family.jsonName);
      expect(data['errores_agregados'], 0, reason: family.jsonName);
      if (_negativeFamilies.contains(family)) {
        expect(data['fixtures'], 1, reason: family.jsonName);
        expect(data['tasa_deteccion'], 0, reason: family.jsonName);
        expect(data['tasa_sin_deteccion'], 1, reason: family.jsonName);
        expect(data['sin_deteccion'], 1, reason: family.jsonName);
        final integrity = data['integridad_original']! as Map<String, dynamic>;
        expect(integrity['intactos'], integrity['total']);
        continue;
      }

      expect(data['tasa_deteccion'], 1, reason: family.jsonName);
      final corner =
          data['error_esquina_pct_diagonal']! as Map<String, dynamic>;
      expect(corner['medio']! as num, lessThanOrEqualTo(1.5));
      expect(corner['maximo']! as num, lessThanOrEqualTo(3));
      final iou = data['iou']! as Map<String, dynamic>;
      expect(iou['medio']! as num, greaterThanOrEqualTo(.92));
      expect(iou['minimo']! as num, greaterThanOrEqualTo(.85));
      final integrity = data['integridad_original']! as Map<String, dynamic>;
      expect(integrity['intactos_tras_deteccion'], integrity['total']);
      expect(
        integrity['rectificaciones_sin_sobrescritura'],
        integrity['total_rectificaciones'],
      );
    }

    final global = report['global']! as Map<String, dynamic>;
    final integrity = global['integridad']! as Map<String, dynamic>;
    expect(integrity['originales_intactos_tras_deteccion'], 24);
    expect(integrity['rectificaciones_sin_sobrescritura'], 44);
    expect(integrity['total_rectificaciones'], 44);
    expect(report['passed'], isTrue);
  });
}

List<math.Point<double>> _pixelPoints(SyntheticGeometryFixture fixture) {
  return [
    for (final point in fixture.corners!.points)
      math.Point(
        point.x * (fixture.width - 1),
        point.y * (fixture.height - 1),
      ),
  ];
}

double _topEdgeDegrees(SyntheticGeometryFixture fixture) {
  final points = _pixelPoints(fixture);
  final edge = points[1] - points[0];
  return math.atan2(edge.y, edge.x) * 180 / math.pi;
}

double _frameOccupancy(SyntheticGeometryFixture fixture) {
  final points = _pixelPoints(fixture);
  var twiceArea = 0.0;
  for (var index = 0; index < points.length; index++) {
    twiceArea += _cross(points[index], points[(index + 1) % points.length]);
  }
  return twiceArea.abs() / (2 * (fixture.width - 1) * (fixture.height - 1));
}

math.Point<double> _centroid(List<math.Point<double>> points) {
  var x = 0.0;
  var y = 0.0;
  for (final point in points) {
    x += point.x;
    y += point.y;
  }
  return math.Point(x / points.length, y / points.length);
}

double _cross(math.Point<double> first, math.Point<double> second) {
  return first.x * second.y - first.y * second.x;
}

double _relativeCross(
  math.Point<double> first,
  math.Point<double> second,
) {
  final denominator = _distance(first, const math.Point(0, 0)) *
      _distance(second, const math.Point(0, 0));
  return _cross(first, second).abs() / denominator;
}

double _distance(math.Point<double> first, math.Point<double> second) {
  return math.sqrt(
    math.pow(first.x - second.x, 2) + math.pow(first.y - second.y, 2),
  );
}

bool _sameBytes(List<int> first, List<int> second) {
  if (first.length != second.length) return false;
  for (var index = 0; index < first.length; index++) {
    if (first[index] != second[index]) return false;
  }
  return true;
}

math.Point<double>? _chromaticCentroid(
  img.Image image,
  math.Point<double> expected,
) {
  const radius = 18;
  final left = math.max(0, expected.x.round() - radius);
  final right = math.min(image.width - 1, expected.x.round() + radius);
  final top = math.max(0, expected.y.round() - radius);
  final bottom = math.min(image.height - 1, expected.y.round() + radius);
  var weightedX = 0.0;
  var weightedY = 0.0;
  var weightTotal = 0.0;
  for (var y = top; y <= bottom; y++) {
    for (var x = left; x <= right; x++) {
      final pixel = image.getPixel(x, y);
      final red = pixel.r.toInt();
      final green = pixel.g.toInt();
      final blue = pixel.b.toInt();
      final chroma = math.max(red, math.max(green, blue)) -
          math.min(red, math.min(green, blue));
      if (chroma < 60) continue;
      final weight = chroma.toDouble();
      weightedX += x * weight;
      weightedY += y * weight;
      weightTotal += weight;
    }
  }
  if (weightTotal == 0) return null;
  return math.Point(weightedX / weightTotal, weightedY / weightTotal);
}
