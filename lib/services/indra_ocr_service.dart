import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

import '../models/local_document.dart';

class IndraOcrService {
  IndraOcrService();

  static const _metaAsset = 'assets/ocr/meta.json';
  static const _minConfidence = 0.5;
  static const _detectorSide = 1024;
  static const _lineHeight = 32;
  static const _detectorStride = 2;
  static const _coreXMargin = 0.15;

  Future<_OcrModels>? _modelsFuture;

  Future<List<OcrTextLine>> recognizePage(
    Uint8List imageBytes, {
    int rotationDegrees = 0,
  }) async {
    final models = await (_modelsFuture ??= _loadModels());
    final page = _decodeGray(imageBytes, rotationDegrees);
    final detection = await _detect(models.detector, page);
    if (detection.isEmpty) return const [];

    final lineCrops = [
      for (final box in detection) _cropLine(page, box, window: 1),
    ];
    final scriptProbabilities = await _classifyScripts(models, lineCrops);
    final assignments = <String, List<int>>{};
    for (var index = 0; index < lineCrops.length; index++) {
      final probabilities = scriptProbabilities[index];
      var selected = 0;
      for (var item = 1; item < probabilities.length; item++) {
        if (probabilities[item] > probabilities[selected]) selected = item;
      }
      final group = selected < models.scriptGroups.length
          ? models.scriptGroups[selected]
          : 'base';
      assignments
          .putIfAbsent(
            models.recognizers.containsKey(group) ? group : 'base',
            () => [],
          )
          .add(index);
    }

    final recognized = List<OcrTextLine?>.filled(detection.length, null);
    for (final entry in assignments.entries) {
      final isBase = entry.key == 'base';
      final selectedCrops = [
        for (final index in entry.value)
          isBase
              ? _cropLine(page, detection[index], window: models.baseWindow)
              : lineCrops[index],
      ];
      final session = models.recognizers[entry.key]!;
      for (final batch in _batches(selectedCrops)) {
        final batchCrops = [for (final index in batch) selectedCrops[index]];
        final results = await _recognizeBatch(
          session,
          batchCrops,
          models.vocabularies[entry.key]!,
        );
        for (var item = 0; item < batch.length; item++) {
          final sourceIndex = entry.value[batch[item]];
          final rawResult = results[item];
          final result = entry.key == 'rtl'
              ? _LineRecognition(
                  text: String.fromCharCodes(
                    rawResult.text.runes.toList().reversed,
                  ),
                  confidence: rawResult.confidence,
                )
              : rawResult;
          if (result.text.isEmpty || result.confidence < _minConfidence) {
            continue;
          }
          final box = detection[sourceIndex];
          recognized[sourceIndex] = OcrTextLine(
            text: result.text,
            left: box.left,
            top: box.top,
            right: box.right,
            bottom: box.bottom,
            confidence: result.confidence,
          );
        }
      }
    }

    final lines = recognized.whereType<OcrTextLine>().toList()
      ..sort((a, b) {
        final verticalOrder = a.top.compareTo(b.top);
        if (verticalOrder.abs() > 5) return verticalOrder;
        return a.left.compareTo(b.left);
      });
    return lines;
  }

  Future<void> dispose() async {
    final future = _modelsFuture;
    if (future == null) return;
    final models = await future;
    for (final session in models.recognizers.values.toSet()) {
      await session.close();
    }
    await models.script.close();
    await models.detector.close();
    _modelsFuture = null;
  }

  Future<_OcrModels> _loadModels() async {
    final metadata = jsonDecode(
      await rootBundle.loadString(_metaAsset),
    ) as Map<String, dynamic>;
    final groups = List<String>.from(metadata['script_groups'] as List);
    final runtime = OnnxRuntime();
    final options = OrtSessionOptions(
      intraOpNumThreads: 2,
      interOpNumThreads: 1,
      providers: [OrtProvider.CPU],
      useArena: false,
    );
    final detector = await runtime.createSessionFromAsset(
      'assets/ocr/det.onnx',
      options: options,
    );
    final base = await runtime.createSessionFromAsset(
      'assets/ocr/rec.onnx',
      options: options,
    );
    final script = await runtime.createSessionFromAsset(
      'assets/ocr/script.onnx',
      options: options,
    );
    final recognizers = <String, OrtSession>{'base': base};
    for (final group in ['cjk', 'rtl', 'world']) {
      recognizers[group] = await runtime.createSessionFromAsset(
        'assets/ocr/rec_$group.onnx',
        options: options,
      );
    }
    return _OcrModels(
      detector: detector,
      script: script,
      recognizers: recognizers,
      scriptGroups: groups,
      baseWindow: (metadata['rec_window'] as num?)?.toInt() ?? 1,
      vocabularies: {
        'base': _readVocab(metadata['vocab']),
        for (final group in ['cjk', 'rtl', 'world'])
          group: _readVocab(metadata['vocab_$group']),
      },
    );
  }

  List<String> _readVocab(Object? value) {
    if (value is! String) {
      throw const FormatException('Indra vocabulary missing.');
    }
    final decoded = jsonDecode(value) as Map<String, dynamic>;
    return List<String>.from(decoded['chars'] as List);
  }

  _GrayPage _decodeGray(Uint8List bytes, int rotationDegrees) {
    var decoded = img.decodeImage(bytes);
    if (decoded == null) {
      throw const FormatException('Could not decode scan image.');
    }
    final rotation = ((rotationDegrees % 360) + 360) % 360;
    if (rotation != 0) {
      decoded = img.copyRotate(decoded, angle: rotation);
    }
    final gray = img.grayscale(decoded);
    final pixels = Uint8List(gray.width * gray.height);
    for (var y = 0; y < gray.height; y++) {
      final rowOffset = y * gray.width;
      for (var x = 0; x < gray.width; x++) {
        pixels[rowOffset + x] = gray.getPixel(x, y).r.toInt();
      }
    }
    return _GrayPage(gray.width, gray.height, pixels);
  }

  Future<List<_TextBox>> _detect(OrtSession session, _GrayPage page) async {
    final scale = _detectorSide / math.max(page.width, page.height);
    final resizedWidth = math.max(1, (page.width * scale).round());
    final resizedHeight = math.max(1, (page.height * scale).round());
    final paddedWidth = _roundUp(resizedWidth, 32);
    final paddedHeight = _roundUp(resizedHeight, 32);
    final inputData = Float32List(paddedWidth * paddedHeight);
    for (var y = 0; y < resizedHeight; y++) {
      final sourceY = (y + 0.5) * page.height / resizedHeight - 0.5;
      for (var x = 0; x < resizedWidth; x++) {
        final sourceX = (x + 0.5) * page.width / resizedWidth - 0.5;
        final pixel = _bilinear(page, sourceX, sourceY);
        inputData[y * paddedWidth + x] = (255 - pixel) / 255.0;
      }
    }

    final input = await OrtValue.fromList(inputData, [
      1,
      1,
      paddedHeight,
      paddedWidth,
    ]);
    try {
      final outputs = await session.run({'x': input});
      try {
        final output = outputs['out'];
        if (output == null || output.shape.length != 4) {
          throw StateError('Unexpected Indra detector output shape.');
        }
        final flattened = await output.asFlattenedList();
        final channels = output.shape[1];
        final mapHeight = output.shape[2];
        final mapWidth = output.shape[3];
        if (channels < 3) {
          throw StateError('Indra detector output has fewer than 3 channels.');
        }
        return _decodeDetectorMap(
          flattened,
          mapWidth: mapWidth,
          mapHeight: mapHeight,
          pageScale: scale,
        );
      } finally {
        for (final value in outputs.values) {
          await value.dispose();
        }
      }
    } finally {
      await input.dispose();
    }
  }

  List<_TextBox> _decodeDetectorMap(
    List<dynamic> values, {
    required int mapWidth,
    required int mapHeight,
    required double pageScale,
  }) {
    final mapSize = mapWidth * mapHeight;
    final visited = Uint8List(mapSize);
    final queue = Int32List(mapSize);
    final boxes = <_TextBox>[];
    for (var start = 0; start < mapSize; start++) {
      if (visited[start] != 0 ||
          _sigmoid((values[start] as num).toDouble()) <= 0.5) {
        continue;
      }
      var head = 0;
      var tail = 0;
      queue[tail++] = start;
      visited[start] = 1;
      var minX = mapWidth;
      var maxX = -1;
      var count = 0;
      var sumTop = 0.0;
      var sumBottom = 0.0;

      while (head < tail) {
        final index = queue[head++];
        final x = index % mapWidth;
        final y = index ~/ mapWidth;
        count++;
        minX = math.min(minX, x);
        maxX = math.max(maxX, x);
        final inputY = (y + 0.5) * _detectorStride;
        sumTop += inputY - (values[mapSize + index] as num).toDouble();
        sumBottom += inputY + (values[2 * mapSize + index] as num).toDouble();

        if (x > 0) {
          tail = _enqueue(
            index - 1,
            mapWidth,
            mapHeight,
            values,
            visited,
            queue,
            tail,
          );
        }
        if (x + 1 < mapWidth) {
          tail = _enqueue(
            index + 1,
            mapWidth,
            mapHeight,
            values,
            visited,
            queue,
            tail,
          );
        }
        if (y > 0) {
          tail = _enqueue(
            index - mapWidth,
            mapWidth,
            mapHeight,
            values,
            visited,
            queue,
            tail,
          );
        }
        if (y + 1 < mapHeight) {
          tail = _enqueue(
            index + mapWidth,
            mapWidth,
            mapHeight,
            values,
            visited,
            queue,
            tail,
          );
        }
      }
      if (count < 2) continue;
      final top = sumTop / count;
      final bottom = sumBottom / count;
      final lineHeight = math.max(1.0, bottom - top);
      final expansion = math.min(_coreXMargin * lineHeight, 0.5 * lineHeight);
      boxes.add(
        _TextBox(
          left: (minX * _detectorStride - expansion) / pageScale,
          top: top / pageScale,
          right: ((maxX + 1) * _detectorStride + expansion) / pageScale,
          bottom: bottom / pageScale,
        ),
      );
    }
    boxes.sort((a, b) => a.top.compareTo(b.top));
    return boxes;
  }

  int _enqueue(
    int index,
    int width,
    int height,
    List<dynamic> values,
    Uint8List visited,
    Int32List queue,
    int tail,
  ) {
    if (visited[index] == 0 &&
        _sigmoid((values[index] as num).toDouble()) > 0.5) {
      visited[index] = 1;
      queue[tail++] = index;
    }
    return tail;
  }

  double _sigmoid(double x) {
    if (x >= 0) return 1 / (1 + math.exp(-x));
    final z = math.exp(x);
    return z / (1 + z);
  }

  double _bilinear(_GrayPage page, double x, double y) {
    final x0 = x.floor().clamp(0, page.width - 1);
    final y0 = y.floor().clamp(0, page.height - 1);
    final x1 = math.min(x0 + 1, page.width - 1);
    final y1 = math.min(y0 + 1, page.height - 1);
    final dx = (x - x.floor()).clamp(0.0, 1.0);
    final dy = (y - y.floor()).clamp(0.0, 1.0);
    final a = page.pixels[y0 * page.width + x0];
    final b = page.pixels[y0 * page.width + x1];
    final c = page.pixels[y1 * page.width + x0];
    final d = page.pixels[y1 * page.width + x1];
    return (a * (1 - dx) + b * dx) * (1 - dy) + (c * (1 - dx) + d * dx) * dy;
  }

  Future<List<List<double>>> _classifyScripts(
    _OcrModels models,
    List<_LineCrop> crops,
  ) async {
    final output = List<List<double>>.filled(crops.length, const []);
    for (final batch in _batches(crops)) {
      final batchCrops = [for (final index in batch) crops[index]];
      final outputs = await _runBatch(models.script, batchCrops, _lineHeight);
      try {
        final probabilities = await outputs['p']!.asFlattenedList();
        final count = batch.length;
        final groups = models.scriptGroups.length;
        for (var index = 0; index < count; index++) {
          output[batch[index]] = [
            for (var group = 0; group < groups; group++)
              (probabilities[index * groups + group] as num).toDouble(),
          ];
        }
      } finally {
        for (final value in outputs.values) {
          await value.dispose();
        }
      }
    }
    return output;
  }

  Future<List<_LineRecognition>> _recognizeBatch(
    OrtSession session,
    List<_LineCrop> crops,
    List<String> vocabulary,
  ) async {
    final outputs = await _runBatch(session, crops, crops.first.height);
    try {
      final ids = await outputs['ids']!.asFlattenedList();
      final lengths = await outputs['lengths']!.asFlattenedList();
      final logitsValue = outputs['logits']!;
      final logits = await logitsValue.asFlattenedList();
      final batchSize = logitsValue.shape[0];
      final timeSteps = logitsValue.shape[1];
      final vocabSize = logitsValue.shape[2];
      final results = <_LineRecognition>[];
      for (var batch = 0; batch < batchSize; batch++) {
        final validSteps = (lengths[batch] as num).toInt().clamp(0, timeSteps);
        final tokenIds = <int>[];
        var confidenceTotal = 0.0;
        var confidenceCount = 0;
        var previousId = -1;
        for (var step = 0; step < validSteps; step++) {
          final id = (ids[batch * timeSteps + step] as num).toInt();
          if (id > 0 && id != previousId && id - 1 < vocabulary.length) {
            tokenIds.add(id);
            confidenceTotal += _peakProbability(
              logits,
              start: (batch * timeSteps + step) * vocabSize,
              count: vocabSize,
            );
            confidenceCount++;
          }
          previousId = id;
        }
        final text = tokenIds.map((id) => vocabulary[id - 1]).join();
        results.add(
          _LineRecognition(
            text: text,
            confidence: confidenceCount == 0
                ? 0
                : confidenceTotal / confidenceCount,
          ),
        );
      }
      return results;
    } finally {
      for (final value in outputs.values) {
        await value.dispose();
      }
    }
  }

  double _peakProbability(
    List<dynamic> logits, {
    required int start,
    required int count,
  }) {
    var maxValue = double.negativeInfinity;
    for (var index = 0; index < count; index++) {
      maxValue = math.max(maxValue, (logits[start + index] as num).toDouble());
    }
    var sum = 0.0;
    for (var index = 0; index < count; index++) {
      sum += math.exp((logits[start + index] as num).toDouble() - maxValue);
    }
    return 1 / sum;
  }

  Future<Map<String, OrtValue>> _runBatch(
    OrtSession session,
    List<_LineCrop> crops,
    int targetHeight,
  ) async {
    final paddedWidth = _roundUp(
      math.max(32, crops.map((crop) => crop.width).reduce(math.max)),
      8,
    );
    final inputData = Float32List(crops.length * targetHeight * paddedWidth);
    final widths = Int64List(crops.length);
    for (var batch = 0; batch < crops.length; batch++) {
      final crop = crops[batch];
      widths[batch] = crop.width;
      final base = batch * targetHeight * paddedWidth;
      for (var y = 0; y < targetHeight; y++) {
        inputData.setRange(
          base + y * paddedWidth,
          base + y * paddedWidth + crop.width,
          crop.ink,
          y * crop.width,
        );
      }
    }
    final x = await OrtValue.fromList(inputData, [
      crops.length,
      1,
      targetHeight,
      paddedWidth,
    ]);
    final widthTensor = await OrtValue.fromList(widths, [crops.length]);
    try {
      return await session.run({'x': x, 'widths': widthTensor});
    } finally {
      await x.dispose();
      await widthTensor.dispose();
    }
  }

  _LineCrop _cropLine(_GrayPage page, _TextBox box, {required int window}) {
    final lineHeight = math.max(1.0, box.bottom - box.top);
    final padX = 0.3 * lineHeight;
    final padY = (window * (1 + 2 * 0.2) - 1) / 2 * lineHeight;
    final x0 = (box.left - padX).floor();
    final y0 = (box.top - padY).floor();
    final x1 = (box.right + padX).ceil();
    final y1 = (box.bottom + padY).ceil();
    final sourceWidth = math.max(1, x1 - x0);
    final sourceHeight = math.max(1, y1 - y0);
    final targetHeight = _lineHeight * window;
    final resizedWidth = math.max(
      8,
      (sourceWidth * targetHeight / sourceHeight).round(),
    );
    final ink = Float32List(resizedWidth * targetHeight);

    for (var y = 0; y < targetHeight; y++) {
      final sourceY = (y + 0.5) * sourceHeight / targetHeight - 0.5;
      for (var x = 0; x < resizedWidth; x++) {
        final sourceX = (x + 0.5) * sourceWidth / resizedWidth - 0.5;
        final gray = _cropBilinear(
          page,
          x0,
          y0,
          sourceWidth,
          sourceHeight,
          sourceX,
          sourceY,
        );
        ink[y * resizedWidth + x] = (255 - gray) / 255.0;
      }
    }
    return _LineCrop(ink: ink, width: resizedWidth, height: targetHeight);
  }

  double _cropBilinear(
    _GrayPage page,
    int left,
    int top,
    int width,
    int height,
    double x,
    double y,
  ) {
    final x0 = x.floor();
    final y0 = y.floor();
    final x1 = x0 + 1;
    final y1 = y0 + 1;
    final dx = x - x0;
    final dy = y - y0;

    double sample(int sx, int sy) {
      final px = left + sx;
      final py = top + sy;
      if (px < 0 || py < 0 || px >= page.width || py >= page.height) return 255;
      return page.pixels[py * page.width + px].toDouble();
    }

    final a = sample(
      x0.clamp(0, width - 1).toInt(),
      y0.clamp(0, height - 1).toInt(),
    );
    final b = sample(
      x1.clamp(0, width - 1).toInt(),
      y0.clamp(0, height - 1).toInt(),
    );
    final c = sample(
      x0.clamp(0, width - 1).toInt(),
      y1.clamp(0, height - 1).toInt(),
    );
    final d = sample(
      x1.clamp(0, width - 1).toInt(),
      y1.clamp(0, height - 1).toInt(),
    );
    return (a * (1 - dx) + b * dx) * (1 - dy) + (c * (1 - dx) + d * dx) * dy;
  }

  List<List<int>> _batches(List<_LineCrop> crops) {
    final sorted = List<int>.generate(crops.length, (index) => index)
      ..sort((a, b) => crops[a].width.compareTo(crops[b].width));
    final batches = <List<int>>[];
    var current = <int>[];
    var firstWidth = 0;
    for (final index in sorted) {
      final width = crops[index].width;
      final maxWidth = math.max(width, 64);
      final withinBatch =
          current.isEmpty ||
          (current.length < 8 &&
              maxWidth <= math.max(firstWidth, 64) * 1.5 &&
              (current.length + 1) * maxWidth <= 64 * 640);
      if (!withinBatch) {
        batches.add(current);
        current = <int>[];
      }
      if (current.isEmpty) firstWidth = width;
      current.add(index);
    }
    if (current.isNotEmpty) batches.add(current);
    return batches;
  }

  int _roundUp(int value, int multiple) =>
      ((value + multiple - 1) ~/ multiple) * multiple;
}

class _OcrModels {
  const _OcrModels({
    required this.detector,
    required this.script,
    required this.recognizers,
    required this.scriptGroups,
    required this.baseWindow,
    required this.vocabularies,
  });

  final OrtSession detector;
  final OrtSession script;
  final Map<String, OrtSession> recognizers;
  final List<String> scriptGroups;
  final int baseWindow;
  final Map<String, List<String>> vocabularies;
}

class _GrayPage {
  const _GrayPage(this.width, this.height, this.pixels);

  final int width;
  final int height;
  final Uint8List pixels;
}

class _TextBox {
  const _TextBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;
}

class _LineCrop {
  const _LineCrop({
    required this.ink,
    required this.width,
    required this.height,
  });

  final Float32List ink;
  final int width;
  final int height;
}

class _LineRecognition {
  const _LineRecognition({required this.text, required this.confidence});

  final String text;
  final double confidence;
}
