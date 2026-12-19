import 'dart:math' as math;
import 'dart:typed_data';

import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:image/image.dart' as img;

/// Generador independiente: proyecta patrones matemáticos con matrices 3x3.
/// No lee archivos, no contiene texto personal y no reproduce credenciales.
enum SyntheticFixtureFamily {
  inclinacionIntermedia('inclinacion_intermedia'),
  perspectivaAmbosEjes('perspectiva_ambos_ejes'),
  descentrada('descentrada'),
  ocupacion30('ocupacion_30'),
  ocupacion90('ocupacion_90'),
  fondoRuido('fondo_ruido'),
  bajoContraste('bajo_contraste'),
  sinCredencial('sin_credencial'),
  degenerado('degenerado');

  const SyntheticFixtureFamily(this.jsonName);

  final String jsonName;
}

enum SyntheticFixtureGeometry { rotation, perspective, absent, degenerate }

enum _SyntheticBackground { normal, noise, lowContrast }

class SyntheticControlMarker {
  const SyntheticControlMarker(this.x, this.y, this.r, this.g, this.b);

  final double x;
  final double y;
  final int r;
  final int g;
  final int b;
}

class SyntheticGeometryFixture {
  const SyntheticGeometryFixture({
    required this.family,
    required this.geometry,
    required this.imageBytes,
    required this.width,
    required this.height,
    required this.corners,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.markers,
  });

  final SyntheticFixtureFamily family;
  final SyntheticFixtureGeometry geometry;
  final Uint8List imageBytes;
  final int width;
  final int height;
  final NormalizedQuadrilateral? corners;
  final int sourceWidth;
  final int sourceHeight;
  final List<SyntheticControlMarker> markers;

  bool get expectsDetection => corners != null;

  math.Point<double> expectedControlPoint(
    SyntheticControlMarker marker,
    int outputWidth,
    int outputHeight,
  ) {
    return math.Point(
      marker.x * (outputWidth - 1) / (sourceWidth - 1),
      marker.y * (outputHeight - 1) / (sourceHeight - 1),
    );
  }
}

List<SyntheticGeometryFixture> createSyntheticGeometryFixtures() {
  const specifications = [
    _FixtureSpecification(
      family: SyntheticFixtureFamily.inclinacionIntermedia,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: -32,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.inclinacionIntermedia,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: -14,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.inclinacionIntermedia,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 17,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.inclinacionIntermedia,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 34,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.perspectivaAmbosEjes,
      geometry: SyntheticFixtureGeometry.perspective,
      degrees: -24,
      horizontal: .00075,
      vertical: -.00045,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.perspectivaAmbosEjes,
      geometry: SyntheticFixtureGeometry.perspective,
      degrees: 18,
      horizontal: -.00065,
      vertical: .00055,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.perspectivaAmbosEjes,
      geometry: SyntheticFixtureGeometry.perspective,
      degrees: -8,
      horizontal: -.00050,
      vertical: -.00070,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.perspectivaAmbosEjes,
      geometry: SyntheticFixtureGeometry.perspective,
      degrees: 29,
      horizontal: .00055,
      vertical: .00065,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.descentrada,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: -10,
      offsetX: -.13,
      offsetY: -.08,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.descentrada,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 12,
      offsetX: .12,
      offsetY: -.10,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.descentrada,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: -20,
      offsetX: -.11,
      offsetY: .12,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.descentrada,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 18,
      offsetX: .14,
      offsetY: .09,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.ocupacion30,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: -8,
      targetOccupancy: .30,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.ocupacion30,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 11,
      targetOccupancy: .30,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.ocupacion90,
      geometry: SyntheticFixtureGeometry.rotation,
      targetOccupancy: .90,
      width: 900,
      height: 600,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.ocupacion90,
      geometry: SyntheticFixtureGeometry.rotation,
      targetOccupancy: .90,
      width: 960,
      height: 600,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.fondoRuido,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: -18,
      background: _SyntheticBackground.noise,
      seed: 101,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.fondoRuido,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 7,
      background: _SyntheticBackground.noise,
      seed: 202,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.fondoRuido,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 26,
      background: _SyntheticBackground.noise,
      seed: 303,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.bajoContraste,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: -12,
      background: _SyntheticBackground.lowContrast,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.bajoContraste,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 11,
      background: _SyntheticBackground.lowContrast,
    ),
    _FixtureSpecification(
      family: SyntheticFixtureFamily.bajoContraste,
      geometry: SyntheticFixtureGeometry.rotation,
      degrees: 28,
      background: _SyntheticBackground.lowContrast,
    ),
  ];
  return [
    for (final specification in specifications) _createFixture(specification),
    _createBackgroundOnlyFixture(),
    _createDegenerateFixture(),
  ];
}

class _FixtureSpecification {
  const _FixtureSpecification({
    required this.family,
    required this.geometry,
    this.degrees = 0,
    this.horizontal = 0,
    this.vertical = 0,
    this.targetOccupancy,
    this.offsetX = 0,
    this.offsetY = 0,
    this.background = _SyntheticBackground.normal,
    this.seed = 0,
    this.width = 720,
    this.height = 540,
  });

  final SyntheticFixtureFamily family;
  final SyntheticFixtureGeometry geometry;
  final double degrees;
  final double horizontal;
  final double vertical;
  final double? targetOccupancy;
  final double offsetX;
  final double offsetY;
  final _SyntheticBackground background;
  final int seed;
  final int width;
  final int height;
}

SyntheticGeometryFixture _createFixture(_FixtureSpecification specification) {
  const sourceWidth = 300;
  const sourceHeight = 190;
  final width = specification.width;
  final height = specification.height;
  final angle = specification.degrees * math.pi / 180;
  final targetOccupancy = specification.targetOccupancy;
  final scale = targetOccupancy == null
      ? 1.12
      : math.sqrt(
          targetOccupancy *
              (width - 1) *
              (height - 1) /
              ((sourceWidth - 1) * (sourceHeight - 1)),
        );
  final centerX = (width - 1) / 2 + specification.offsetX * (width - 1);
  final centerY = (height - 1) / 2 + specification.offsetY * (height - 1);
  final sourceCenterX = (sourceWidth - 1) / 2;
  final sourceCenterY = (sourceHeight - 1) / 2;

  final transform = _multiply(
    _multiply(
      _translation(centerX, centerY),
      <double>[
        scale * math.cos(angle),
        -scale * math.sin(angle),
        0,
        scale * math.sin(angle),
        scale * math.cos(angle),
        0,
        0,
        0,
        1,
      ],
    ),
    _multiply(
      <double>[
        1,
        0,
        0,
        0,
        1,
        0,
        specification.horizontal,
        specification.vertical,
        1
      ],
      _translation(-sourceCenterX, -sourceCenterY),
    ),
  );
  final inverse = _inverse(transform);
  final source = _sourcePattern(
    sourceWidth,
    sourceHeight,
    lowContrast: specification.background == _SyntheticBackground.lowContrast,
  );
  final output = img.Image(width: width, height: height);
  final random = math.Random(specification.seed);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final projected = _project(inverse, x.toDouble(), y.toDouble());
      final sourceX = projected.x.round();
      final sourceY = projected.y.round();
      if (sourceX >= 0 &&
          sourceX < sourceWidth &&
          sourceY >= 0 &&
          sourceY < sourceHeight) {
        final pixel = source.getPixel(sourceX, sourceY);
        output.setPixelRgb(x, y, pixel.r, pixel.g, pixel.b);
      } else {
        _setBackgroundPixel(output, x, y, specification.background, random);
      }
    }
  }
  final pixelCorners = <math.Point<double>>[
    _project(transform, 0, 0),
    _project(transform, sourceWidth - 1, 0),
    _project(transform, sourceWidth - 1, sourceHeight - 1),
    _project(transform, 0, sourceHeight - 1),
  ];
  final corners = <NormalizedPoint>[
    for (final point in pixelCorners)
      NormalizedPoint(point.x / (width - 1), point.y / (height - 1)),
  ];
  return SyntheticGeometryFixture(
    family: specification.family,
    geometry: specification.geometry,
    imageBytes: Uint8List.fromList(img.encodePng(output)),
    width: width,
    height: height,
    corners: NormalizedQuadrilateral(
      topLeft: corners[0],
      topRight: corners[1],
      bottomRight: corners[2],
      bottomLeft: corners[3],
    ),
    sourceWidth: sourceWidth,
    sourceHeight: sourceHeight,
    markers: _controlMarkers(sourceWidth, sourceHeight),
  );
}

SyntheticGeometryFixture _createBackgroundOnlyFixture() {
  const width = 720;
  const height = 540;
  final output = img.Image(width: width, height: height);
  final random = math.Random(404);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      _setBackgroundPixel(
        output,
        x,
        y,
        _SyntheticBackground.normal,
        random,
      );
    }
  }
  return SyntheticGeometryFixture(
    family: SyntheticFixtureFamily.sinCredencial,
    geometry: SyntheticFixtureGeometry.absent,
    imageBytes: Uint8List.fromList(img.encodePng(output)),
    width: width,
    height: height,
    corners: null,
    sourceWidth: 300,
    sourceHeight: 190,
    markers: const [],
  );
}

SyntheticGeometryFixture _createDegenerateFixture() {
  const width = 720;
  const height = 540;
  final output = img.Image(width: width, height: height);
  final random = math.Random(505);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      _setBackgroundPixel(
        output,
        x,
        y,
        _SyntheticBackground.normal,
        random,
      );
    }
  }
  // Componente luminoso casi colineal: área muy inferior al mínimo contractual.
  for (var y = 269; y <= 271; y++) {
    for (var x = 160; x <= 560; x++) {
      output.setPixelRgb(x, y, 232, 235, 237);
    }
  }
  return SyntheticGeometryFixture(
    family: SyntheticFixtureFamily.degenerado,
    geometry: SyntheticFixtureGeometry.degenerate,
    imageBytes: Uint8List.fromList(img.encodePng(output)),
    width: width,
    height: height,
    corners: null,
    sourceWidth: 300,
    sourceHeight: 190,
    markers: const [],
  );
}

void _setBackgroundPixel(
  img.Image output,
  int x,
  int y,
  _SyntheticBackground background,
  math.Random random,
) {
  switch (background) {
    case _SyntheticBackground.normal:
      final noise = (x * 17 + y * 31) % 16;
      output.setPixelRgb(x, y, 18 + noise, 22 + noise, 28 + noise);
    case _SyntheticBackground.noise:
      final noise = random.nextInt(84);
      output.setPixelRgb(x, y, 12 + noise, 16 + noise, 20 + noise);
    case _SyntheticBackground.lowContrast:
      final noise = (x * 13 + y * 7) % 12;
      output.setPixelRgb(x, y, 118 + noise, 122 + noise, 126 + noise);
  }
}

img.Image _sourcePattern(
  int width,
  int height, {
  required bool lowContrast,
}) {
  final source = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final variation = (x + y) % 5;
      final base = lowContrast ? 176 : 232;
      source.setPixelRgb(
        x,
        y,
        base + variation,
        base + 3 + variation,
        base + 5 + variation,
      );
    }
  }
  // Barras geométricas deliberadamente ilegibles: no simulan datos personales.
  for (var y = 64; y <= 142; y += 26) {
    for (var yy = y; yy < y + 5; yy++) {
      for (var x = 62; x < width - 52 - (y % 3) * 12; x++) {
        if (lowContrast) {
          source.setPixelRgb(x, yy, 108, 116, 124);
        } else {
          source.setPixelRgb(x, yy, 80, 92, 104);
        }
      }
    }
  }
  for (final marker in _controlMarkers(width, height)) {
    _fillRectangle(
      source,
      marker.x.round() - 6,
      marker.y.round() - 6,
      marker.x.round() + 6,
      marker.y.round() + 6,
      marker,
    );
  }
  return source;
}

void _fillRectangle(
  img.Image image,
  int left,
  int top,
  int right,
  int bottom,
  SyntheticControlMarker marker,
) {
  for (var y = top; y <= bottom; y++) {
    for (var x = left; x <= right; x++) {
      image.setPixelRgb(x, y, marker.r, marker.g, marker.b);
    }
  }
}

List<SyntheticControlMarker> _controlMarkers(int width, int height) => [
      SyntheticControlMarker(36, 30, 230, 30, 40),
      SyntheticControlMarker(width - 37, 30, 20, 170, 70),
      SyntheticControlMarker(width - 37, height - 31, 30, 80, 220),
      SyntheticControlMarker(36, height - 31, 240, 190, 20),
      SyntheticControlMarker((width - 1) / 2, (height - 1) / 2, 200, 30, 180),
    ];

List<double> _translation(double x, double y) => [1, 0, x, 0, 1, y, 0, 0, 1];

List<double> _multiply(List<double> first, List<double> second) {
  return [
    for (var row = 0; row < 3; row++)
      for (var column = 0; column < 3; column++)
        first[row * 3] * second[column] +
            first[row * 3 + 1] * second[column + 3] +
            first[row * 3 + 2] * second[column + 6],
  ];
}

math.Point<double> _project(List<double> matrix, double x, double y) {
  final denominator = matrix[6] * x + matrix[7] * y + matrix[8];
  return math.Point(
    (matrix[0] * x + matrix[1] * y + matrix[2]) / denominator,
    (matrix[3] * x + matrix[4] * y + matrix[5]) / denominator,
  );
}

List<double> _inverse(List<double> matrix) {
  final a = matrix[0];
  final b = matrix[1];
  final c = matrix[2];
  final d = matrix[3];
  final e = matrix[4];
  final f = matrix[5];
  final g = matrix[6];
  final h = matrix[7];
  final i = matrix[8];
  final determinant =
      a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
  if (determinant.abs() < 1e-12) throw StateError('Matriz sintética singular.');
  return [
    e * i - f * h,
    c * h - b * i,
    b * f - c * e,
    f * g - d * i,
    a * i - c * g,
    c * d - a * f,
    d * h - e * g,
    b * g - a * h,
    a * e - b * d,
  ].map((value) => value / determinant).toList();
}
