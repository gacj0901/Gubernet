import 'dart:io';
import 'dart:typed_data';

import 'package:idc_rebuild/core/pipeline/capture_pipeline.dart';
import 'package:image/image.dart' as img;

/// Resultado mínimo de un proceso externo, desacoplado de [ProcessResult]
/// para poder probar el adaptador con un corredor falso.
class DesktopOcrProcessResult {
  const DesktopOcrProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  final int exitCode;
  final String stdout;
  final String stderr;
}

/// Ejecuta el binario OCR con [arguments] y devuelve su salida.
typedef DesktopProcessRunner = Future<DesktopOcrProcessResult> Function(
  String executable,
  List<String> arguments,
);

Future<DesktopOcrProcessResult> _defaultRunner(
  String executable,
  List<String> arguments,
) async {
  final result = await Process.run(executable, arguments);
  return DesktopOcrProcessResult(
    exitCode: result.exitCode,
    stdout: result.stdout.toString(),
    stderr: result.stderr.toString(),
  );
}

/// Adaptador de escritorio sobre la misma interfaz del núcleo
/// ([IOcrEngine]): invoca el binario `tesseract` local por proceso.
///
/// Privacidad: la imagen se escribe en un archivo temporal propio, se pasa
/// al proceso local y el directorio temporal se borra siempre al terminar
/// (éxito o error). Si el binario no existe o sale con código distinto de
/// cero se lanza un error genérico, sin rutas ni contenido de la imagen.
class DesktopTesseractOcrAdapter implements IOcrEngine {
  DesktopTesseractOcrAdapter({
    this.executable = 'tesseract',
    this.language = 'spa+eng',
    DesktopProcessRunner? runProcess,
  }) : _runProcess = runProcess ?? _defaultRunner;

  final String executable;
  final String language;
  final DesktopProcessRunner _runProcess;

  @override
  Future<OcrRecognition> recognize(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) {
      throw ArgumentError.value(imageBytes, 'imageBytes', 'Imagen vacía.');
    }
    final tempDir = await Directory.systemTemp.createTemp('idc_ocr_');
    try {
      final inputFile =
          File('${tempDir.path}${Platform.pathSeparator}input.png');
      await inputFile.writeAsBytes(imageBytes, flush: true);
      final result = await _runProcess(executable, [
        inputFile.path,
        'stdout',
        '-l',
        language,
        '--psm',
        '6',
        'tsv',
      ]);
      if (result.exitCode != 0) {
        throw StateError('El OCR de escritorio no pudo procesar la imagen.');
      }
      final decoded = img.decodeImage(imageBytes);
      return parseTesseractTsv(
        result.stdout,
        imageWidth: decoded?.width,
        imageHeight: decoded?.height,
      );
    } finally {
      try {
        await tempDir.delete(recursive: true);
      } on Object {
        // La limpieza es best-effort: nunca debe tapar el resultado real.
      }
    }
  }
}

/// Convierte la salida TSV de Tesseract en [OcrRecognition] del núcleo.
///
/// Agrupa las palabras por bloque/párrafo/línea y normaliza la geometría
/// con las dimensiones conocidas de la imagen (si faltan, los bloques van
/// sin rect). Si la salida no es TSV, se trata como texto plano sin puntuar.
OcrRecognition parseTesseractTsv(
  String output, {
  int? imageWidth,
  int? imageHeight,
}) {
  final lines = output
      .split('\n')
      .map((line) =>
          line.endsWith('\r') ? line.substring(0, line.length - 1) : line)
      .where((line) => line.trim().isNotEmpty)
      .toList();
  if (lines.isEmpty) {
    return OcrRecognition(blocks: const [], confidence: 0);
  }
  final header = lines.first.split('\t');
  final column = <String, int>{
    for (var index = 0; index < header.length; index++) header[index]: index,
  };
  bool isTsv = column.containsKey('level') &&
      column.containsKey('conf') &&
      column.containsKey('text');
  if (!isTsv) {
    return OcrRecognition.unscoredText(output.trim());
  }

  String cell(List<String> row, String name) {
    final index = column[name];
    if (index == null || index >= row.length) return '';
    return row[index];
  }

  double number(List<String> row, String name) =>
      double.tryParse(cell(row, name)) ?? 0;

  final groups = <String, _TsvGroup>{};
  final wordConfidences = <double>[];

  for (final line in lines.skip(1)) {
    final row = line.split('\t');
    if (cell(row, 'level') != '5') continue; // Filas de palabra únicamente.
    final text = cell(row, 'text').trim();
    if (text.isEmpty) continue;
    final rawConf = number(row, 'conf');
    final double clamped =
        rawConf < 0 ? 0.0 : (rawConf / 100 > 1 ? 1.0 : rawConf / 100);
    wordConfidences.add(clamped);
    final key =
        '${cell(row, 'block_num')}/${cell(row, 'par_num')}/${cell(row, 'line_num')}';
    final group = groups.putIfAbsent(key, _TsvGroup.new);
    group.words.add(text);
    group.confidences.add(clamped);
    final left = number(row, 'left');
    final top = number(row, 'top');
    final right = left + number(row, 'width');
    final bottom = top + number(row, 'height');
    if (left < group.minLeft) group.minLeft = left;
    if (top < group.minTop) group.minTop = top;
    if (right > group.maxRight) group.maxRight = right;
    if (bottom > group.maxBottom) group.maxBottom = bottom;
  }

  if (groups.isEmpty) {
    return OcrRecognition(blocks: const [], confidence: 0);
  }

  OcrBlockRect? rectFor(_TsvGroup group) {
    final width = imageWidth;
    final height = imageHeight;
    if (width == null || height == null || width <= 0 || height <= 0) {
      return null;
    }
    double clamp01(double value) => value < 0 ? 0 : (value > 1 ? 1 : value);
    final left = clamp01(group.minLeft / width);
    final top = clamp01(group.minTop / height);
    final rectWidth = clamp01((group.maxRight - group.minLeft) / width);
    final rectHeight = clamp01((group.maxBottom - group.minTop) / height);
    return OcrBlockRect(
      left: left,
      top: top,
      width: rectWidth > 1 - left ? 1 - left : rectWidth,
      height: rectHeight > 1 - top ? 1 - top : rectHeight,
    );
  }

  final blocks = <OcrTextBlock>[];
  for (final group in groups.values) {
    final confidence =
        group.confidences.reduce((a, b) => a + b) / group.confidences.length;
    blocks.add(
      OcrTextBlock(
        text: group.words.join(' '),
        confidence: confidence,
        rect: rectFor(group),
      ),
    );
  }
  final recognitionConfidence =
      wordConfidences.reduce((a, b) => a + b) / wordConfidences.length;
  return OcrRecognition(blocks: blocks, confidence: recognitionConfidence);
}

class _TsvGroup {
  final List<String> words = [];
  final List<double> confidences = [];
  double minLeft = double.infinity;
  double minTop = double.infinity;
  double maxRight = 0;
  double maxBottom = 0;
}
