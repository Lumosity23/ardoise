import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' show ByteStream, Client, Request;
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/calc/ink_lines.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/calc/inktex/ink_features.dart';
import 'package:saber/atlas/calc/inktex/inktex.dart';
import 'package:saber/atlas/calc/inktex/onnx.dart';
import 'package:saber/atlas/calc/latex_text.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/data/prefs.dart';

/// The files of InkTeX on this device. They come once, from the user's own
/// server or from InkTeX's own releases; then handwriting is read without a
/// network.
class InkTexFiles extends ChangeNotifier {
  @visibleForTesting
  new({
    this._directory,
    this._client,
    this._release = _inkTeX,
    this._isCounted = _asksSystem,
  });
  static var instance = InkTexFiles();
  static final _log = Logger('InkTexFiles');

  /// What InkTeX's author gives to everybody, and what it has to be.
  static const _inkTeX = (
    url:
        'https://github.com/Wosca/inktex/releases/download/v0.2.0-models/'
        'inktex-v2-ipad-bundle-fp16.zip',
    sha256: '062f72cf8fcfa69c4890bf177495873178840bab2a0f25017f7063159c1720f3',
    bytes: 181372804,
  );

  final Directory? _directory;
  final Client? _client;
  final ({String url, String sha256, int bytes}) _release;
  final Future<bool> Function() _isCounted;

  /// Whether the network of this device is paid by what goes through it.
  static Future<bool> _asksSystem() async {
    if (!Platform.isAndroid) return false;
    const app = MethodChannel('ardoise/app');
    try {
      return await app.invokeMethod<bool>('reseauCompte') ?? true;
    } catch (e, st) {
      _log.warning('Unknown network', e, st);
      return true;
    }
  }

  /// Gets the files because something was written, and not because the user
  /// asked: never on a network that is counted.
  Future<void> fetchAlone() async {
    if (_fetching != null || await _isCounted()) return;
    await fetch();
  }

  /// From 0 to 1 while the files are coming.
  double? progress;
  String? problem;
  var isReady = false;
  Future<void>? _loading, _fetching;

  Future<Directory> get folder async =>
      _directory ??
      Directory('${(await getApplicationSupportDirectory()).path}/inktex');

  /// Looks for the files on the disk. The manifest comes last, so it's only
  /// there with all the others.
  Future<void> load() => _loading ??= () async {
    try {
      final file = File('${(await folder).path}/manifest.json');
      isReady = file.existsSync();
    } catch (e, st) {
      _log.warning('InkTeX not found', e, st);
    }
    notifyListeners();
  }();

  /// Gets what's missing. Never throws: see [problem].
  Future<void> fetch() => _fetching ??= _fetch().whenComplete(() {
    _fetching = null;
    progress = null;
    notifyListeners();
  });

  Future<void> _fetch() async {
    await load();
    if (isReady) return;
    problem = null;
    progress = 0;
    notifyListeners();
    try {
      final path = (await (await folder).create(recursive: true)).path;
      if (!ArdoiseHall.instance.hasWholeServer) {
        await _fetchRelease(path);
        isReady = true;
        return;
      }
      final manifest = await _get('manifest.json');
      final text = utf8.decode(await manifest.toBytes());
      final files = (jsonDecode(text) as Map)['files'] as Map;
      final wanted = [for (final name in InkTex.modelNames) files[name] as Map];
      final total = wanted.fold(0, (sum, file) => sum + (file['bytes'] as int));
      var done = 0;
      for (final {'file': String name, 'bytes': int size, 'sha256': String sum}
          in wanted.cast<Map<String, dynamic>>()) {
        final file = File('$path/$name');
        if (!file.existsSync() || file.lengthSync() != size) {
          final part = File('${file.path}.part');
          final sink = part.openWrite();
          try {
            await for (final bytes in await _get(name)) {
              if (!_isWanted) throw const _Stopped();
              sink.add(bytes);
              done += bytes.length;
              _tell(done / total);
            }
          } finally {
            await sink.close();
          }
          if ('${await sha256.bind(part.openRead()).first}' != sum) {
            await part.delete();
            throw const ArdoiseException('Un fichier est arrivé abîmé');
          }
          await part.rename(file.path);
        } else {
          done += size;
        }
      }
      final last = File('$path/manifest.json.part');
      await last.writeAsString(text);
      if (!_isWanted) throw const _Stopped();
      await last.rename('$path/manifest.json');
      isReady = true;
    } on _Stopped {
      await _delete();
    } on ArdoiseException catch (e) {
      problem = e.message;
    } catch (e, st) {
      _log.info('InkTeX not fetched', e, st);
      problem = 'La connexion s’est coupée';
    }
  }

  static Future<ByteStream> _get(String name) =>
      ArdoiseHall.instance.download('/lire/modele/$name');

  /// Puts the files of the release in the folder at [path].
  Future<void> _fetchRelease(String path) async {
    final zip = File('$path/inktex.zip.part');
    final client = _client ?? Client();
    try {
      final reply = await client.send(Request('GET', Uri.parse(_release.url)));
      if (reply.statusCode != 200) {
        throw ArdoiseException('InkTeX n’est pas là (${reply.statusCode})');
      }
      final sink = zip.openWrite();
      try {
        var done = 0;
        await for (final bytes in reply.stream) {
          if (!_isWanted) throw const _Stopped();
          sink.add(bytes);
          // what's left is for opening it
          _tell((done += bytes.length) / _release.bytes * .97);
        }
      } finally {
        await sink.close();
      }
      if ('${await sha256.bind(zip.openRead()).first}' != _release.sha256) {
        throw const ArdoiseException('Un fichier est arrivé abîmé');
      }
      await _open(zip.path, path);
      if (!_isWanted) throw const _Stopped();
      await File('$path/manifest.json.part').rename('$path/manifest.json');
    } finally {
      if (_client == null) client.close();
      if (zip.existsSync()) await zip.delete();
    }
  }

  /// Takes the files out of [zip], beside the screen: it's a few seconds.
  static Future<void> _open(String zip, String path) => Isolate.run(() async {
    final input = InputFileStream(zip);
    try {
      for (final file in ZipDecoder().decodeStream(input)) {
        // made on Windows: « ipad-bundle-v2\manifest.json »
        final name = file.name.split(RegExp(r'[/\\]')).last;
        if (!file.isFile || name.isEmpty) continue;
        // it says that all is there: it gets its name at the very end
        final isManifest = name == 'manifest.json';
        final output = OutputFileStream(
          '$path/$name${isManifest ? '.part' : ''}',
        );
        file.writeContent(output);
        await output.close();
      }
    } finally {
      await input.close();
    }
  });

  bool get _isWanted => stows.atlasLocalReader.value;

  void _tell(double value) {
    if (value - (progress ?? 0) < .01 && value < 1) return;
    progress = value;
    notifyListeners();
  }

  /// Gives the room back. If the files are coming, [fetch] stops and does it.
  Future<void> remove() async {
    problem = null;
    if (_fetching == null) await _delete();
    notifyListeners();
  }

  Future<void> _delete() async {
    isReady = false;
    final directory = await folder;
    if (directory.existsSync()) await directory.delete(recursive: true);
  }
}

class _Stopped implements Exception {
  const new();
}

/// Reads formulas on this device if InkTeX is there, or else asks the server.
class LocalFormulaReader implements FormulaReader {
  new({required this.server, this._files, this.library});
  static final _log = Logger('LocalFormulaReader');

  final FormulaReader server;
  final InkTexFiles? _files;
  final String? library;
  InkTexFiles get files => _files ?? InkTexFiles.instance;

  /// What was read, by [_keyOf] its strokes. It's kept on the disk too: a sheet
  /// may have a year of formulas, which take minutes to read.
  final _cache = <String, String?>{};
  Future<void>? _loading;
  Future<void> _writing = Future.value();
  InkTexWorker? _worker;
  var _isBroken = false;

  /// Goes away with InkTeX: another version may read better.
  Future<File> get _readings async =>
      File('${(await files.folder).path}/readings.jsonl');

  /// Strokes that change get a new id.
  static String _keyOf(List<InkStroke> strokes) =>
      '${sha1.convert(utf8.encode(strokes.map((s) => s.id).join(' ')))}';

  Future<void> _load() async {
    try {
      final file = await _readings;
      if (!file.existsSync()) return;
      for (final line in await file.readAsLines()) {
        try {
          final [key as String, text as String?] = jsonDecode(line) as List;
          _cache[key] = text;
        } catch (_) {
          // The app was closed while writing this line.
        }
      }
    } catch (e, st) {
      _log.warning('Readings not found', e, st);
    }
  }

  Future<void> _keep(String key, String? text) =>
      _writing = _writing.then((_) async {
        try {
          final line = jsonEncode([key, text]);
          await (await _readings).writeAsString('$line\n', mode: .append);
        } catch (e, st) {
          _log.warning('Reading not saved', e, st);
        }
      });

  @override
  Future<bool> knows(List<InkStroke> strokes) async {
    await (_loading ??= _load());
    return _cache.containsKey(_keyOf(strokes)) || await server.knows(strokes);
  }

  @override
  Future<String?> read(List<InkStroke> strokes) async {
    if (!stows.atlasLocalReader.value || _isBroken) return server.read(strokes);
    if (!files.isReady) await files.load();
    if (!files.isReady) {
      if (files.problem == null) {
        try {
          Onnx.open(library);
          unawaited(files.fetchAlone());
        } catch (e) {
          _log.info('No reader on this system, nothing to fetch', e);
          _isBroken = true;
        }
      }
      return server.read(strokes);
    }
    await (_loading ??= _load());
    final key = _keyOf(strokes);
    if (_cache.containsKey(key)) return _cache[key];
    final reading = await _read(strokes);
    if (reading == null) return server.read(strokes);
    final text = reading.confidence > .85 && reading.weakest > .45
        ? calculationFromLatex(reading.latex)
        : null;
    unawaited(_keep(key, text));
    return _cache[key] = text;
  }

  /// What InkTeX sees in [strokes], sure or not, or null if it isn't on this
  /// device.
  Future<InkTexReading?> readLatex(List<InkStroke> strokes) async {
    if (!stows.atlasLocalReader.value || _isBroken) return null;
    await files.load();
    return files.isReady ? _read(strokes) : null;
  }

  Future<InkTexReading?> _read(List<InkStroke> strokes) async {
    final time = Stopwatch()..start();
    try {
      final worker = _worker ??= InkTexWorker(
        (await files.folder).path,
        library: library,
      );
      final reading = await worker.read([
        for (final stroke in strokes)
          Xy.fromList([
            for (final point in stroke.points) ...[point.dx, point.dy],
          ]),
      ]);
      _log.info(
        'Read in ${time.elapsedMilliseconds} ms, '
        'sure at ${reading.confidence.toStringAsFixed(2)}',
      );
      return reading;
    } catch (e, st) {
      _log.warning('InkTeX can’t read here', e, st);
      _isBroken = true; // until the app starts again
      return null;
    }
  }
}
