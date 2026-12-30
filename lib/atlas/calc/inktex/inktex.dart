import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:saber/atlas/calc/inktex/ink_features.dart';
import 'package:saber/atlas/calc/inktex/onnx.dart';

/// What was read, how sure the whole is and how sure its weakest sign is.
typedef InkTexReading = ({String latex, double confidence, double weakest});

/// InkTeX v2, which reads handwritten formulas as LaTeX.
class InkTex {
  factory open(String folder, {String? library}) {
    final manifest =
        jsonDecode(File('$folder/manifest.json').readAsStringSync()) as Map;
    final onnx = Onnx.open(library);
    final models = <String, OnnxModel>{};
    try {
      for (final name in modelNames) {
        final file = manifest['files'][name]['file'] as String;
        models[name] = onnx.load('$folder/$file');
      }
    } catch (_) {
      for (final model in models.values) {
        model.dispose();
      }
      rethrow;
    }
    return InkTex._(onnx, models, manifest);
  }

  new _(this._onnx, this._models, this._manifest);

  static const modelNames = [
    'stroke_encoder',
    'vision_encoder',
    'fusion_memproj',
    'decoder_step',
  ];
  static const _longest = 160;

  final Onnx _onnx;
  final Map<String, OnnxModel> _models;
  final Map _manifest;
  late final _tokens = (_manifest['tokens'] as List).cast<String>();

  void dispose() {
    for (final model in _models.values) {
      model.dispose();
    }
    Onnx.trim();
  }

  InkTexReading read(List<Xy> strokes) {
    final open = <OnnxTensor>[];
    T keep<T extends Object>(T made) {
      switch (made) {
        case final OnnxTensor tensor:
          open.add(tensor);
        case final List<OnnxTensor> tensors:
          open.addAll(tensors);
      }
      return made;
    }

    try {
      final ink = InkFeatures.of(strokes);
      final mask = keep(_onnx.bytes(ink.mask, [1, ink.count]));
      // Room for what it could learn from one person's writing: nothing yet.
      final learned = _manifest['personalization'] as Map;
      final layers = (learned['lora_layers'] as List).length;
      final rank = learned['lora_rank'] as int;
      final width = learned['stroke_dim'] as int;
      final style = learned['style_dim'] as int;
      final blank = Float32List(layers * 3 * rank * width);
      final [strokeMemory] = keep(
        _models['stroke_encoder']!.run(
          {
            'chunk_points': keep(
              _onnx.floats(ink.points, [
                1,
                ink.count,
                InkFeatures.size,
                InkFeatures.pointWidth,
              ]),
            ),
            'chunk_point_mask': keep(
              _onnx.bytes(ink.pointMask, [1, ink.count, InkFeatures.size]),
            ),
            'chunk_meta': keep(
              _onnx.floats(ink.meta, [1, ink.count, InkFeatures.metaWidth]),
            ),
            'chunk_mask': mask,
            'writer_style': keep(_onnx.floats(Float32List(style), [1, style])),
            'lora_a': keep(_onnx.floats(blank, [layers, 3, rank, width])),
            'lora_b': keep(_onnx.floats(blank, [layers, 3, width, rank])),
          },
          const ['stroke_memory'],
        ),
      );

      final strip = InkStrip.of(strokes);
      final [visionMemory, visionMask] = keep(
        _models['vision_encoder']!.run(
          {
            'images': keep(
              _onnx.floats(strip.pixels, [1, 2, InkStrip.height, strip.width]),
            ),
            'image_widths': keep(_onnx.integers([strip.usedWidth], const [1])),
          },
          const ['vision_memory', 'vision_mask'],
        ),
      );
      final [memoryMask, mk, mv] = keep(
        _models['fusion_memproj']!.run(
          {
            'stroke_memory': strokeMemory,
            'stroke_mask': mask,
            'vision_memory': visionMemory,
            'vision_mask': visionMask,
          },
          const ['memory_mask', 'mk', 'mv'],
        ),
      );
      return _write(memoryMask, mk, mv);
    } finally {
      for (final tensor in open) {
        tensor.dispose();
      }
    }
  }

  InkTexReading _write(OnnxTensor memoryMask, OnnxTensor mk, OnnxTensor mv) {
    final shape = [
      _manifest['decoder_layers'] as int,
      1,
      _manifest['attention_heads'] as int,
      _manifest['static_kv_len'] as int,
      _manifest['head_dim'] as int,
    ];
    final blank = Float32List(shape.reduce((a, b) => a * b));
    var pastK = _onnx.floats(blank, shape);
    var pastV = _onnx.floats(blank, shape);
    var token = _manifest['bos_l2r_id'] as int;
    final written = <int>[];
    var sum = .0, weakest = 1.0, isDone = false;
    try {
      for (var i = 0; i < _longest && !isDone; i++) {
        final word = _onnx.integers([token], const [1, 1]);
        final position = _onnx.integers([i], const [1]);
        final [logits, k, v] = _models['decoder_step']!.run(
          {
            'token': word,
            'cache_pos': position,
            'past_k': pastK,
            'past_v': pastV,
            'mk': mk,
            'mv': mv,
            'memory_mask': memoryMask,
          },
          const ['logits', 'new_k', 'new_v'],
        );
        for (final old in [word, position, pastK, pastV]) {
          old.dispose();
        }
        pastK = k;
        pastV = v;
        final scores = logits.floats(_tokens.length);
        token = 0;
        for (var j = 1; j < scores.length; j++) {
          if (scores[j] > scores[token]) token = j;
        }
        var all = .0;
        for (final score in scores) {
          all += math.exp(score - scores[token]);
        }
        logits.dispose();
        sum -= math.log(all);
        weakest = math.min(weakest, 1 / all);
        isDone = token == _manifest['eos_id'];
        if (!isDone) written.add(token);
      }
    } finally {
      pastK.dispose();
      pastV.dispose();
    }
    return (
      latex: _join(written),
      confidence: math.exp(sum / (written.length + 1)),
      weakest: isDone ? weakest : 0,
    );
  }

  /// `\times` and `x` need a space between them, `\times` and `2` don't.
  String _join(List<int> written) {
    final latex = StringBuffer();
    var last = '';
    for (final id in written) {
      if (id < 4) continue; // not a sign
      final token = _tokens[id];
      if (_command.hasMatch(last) && _letter.hasMatch(token)) latex.write(' ');
      latex.write(last = token);
    }
    return latex.toString();
  }

  static final _command = RegExp(r'^\\[A-Za-z]+$');
  static final _letter = RegExp(r'^\p{L}', unicode: true);
}

/// Keeps [InkTex] on its own thread, so that writing stays smooth. It's let go
/// when it isn't used: it takes about 250 MB.
class InkTexWorker {
  new(this.folder, {this.library, this.patience = const Duration(minutes: 2)});
  final String folder;
  final String? library;
  final Duration patience;

  Future<SendPort>? _starting;
  Timer? _timer;
  var _busy = 0;

  Future<InkTexReading> read(List<Xy> strokes) async {
    _timer?.cancel();
    _busy++;
    try {
      final port = await (_starting ??= _start());
      final reply = ReceivePort();
      port.send((strokes, reply.sendPort));
      final answer = await reply.first;
      if (answer is InkTexReading) return answer;
      throw StateError('$answer');
    } catch (_) {
      stop();
      rethrow;
    } finally {
      _busy--;
      if (_busy == 0) _timer = Timer(patience, stop);
    }
  }

  Future<SendPort> _start() async {
    final ready = ReceivePort();
    await Isolate.spawn(
      _serve,
      (folder, library, ready.sendPort),
      errorsAreFatal: false,
      debugName: 'InkTeX',
    );
    final port = await ready.first;
    if (port is SendPort) return port;
    throw StateError('$port');
  }

  /// Lets the model go, once it has finished what it's doing.
  void stop() {
    _timer?.cancel();
    final starting = _starting;
    _starting = null;
    unawaited(starting?.then((port) => port.send(null), onError: (_) {}));
  }

  static void _serve((String, String?, SendPort) start) {
    final (folder, library, ready) = start;
    final InkTex model;
    try {
      model = InkTex.open(folder, library: library);
    } catch (e) {
      ready.send('$e');
      return;
    }
    final port = ReceivePort();
    port.listen((message) {
      if (message case (final List<Xy> strokes, final SendPort reply)) {
        try {
          reply.send(model.read(strokes));
        } catch (e) {
          reply.send('$e');
        }
      } else {
        model.dispose();
        port.close();
      }
    });
    ready.send(port.sendPort);
  }
}
