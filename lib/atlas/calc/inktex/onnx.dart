import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef _Ptr = Pointer<Void>;
typedef _Out = Pointer<_Ptr>;

/// The few functions of ONNX Runtime the reader needs.
///
/// Its C interface is a table of functions whose order never changes: they are
/// called by their place in it.
class Onnx {
  new _(this._table);

  /// Throws if this device has no ONNX Runtime.
  factory open([String? path]) {
    final library = DynamicLibrary.open(path ?? _libraryPath);
    final base = library.lookupFunction<_Out Function(), _Out Function()>(
      'OrtGetApiBase',
    )();
    final table = base[0]
        .cast<NativeFunction<_Out Function(Uint32)>>()
        .asFunction<_Out Function(int)>()(_version);
    if (table == nullptr) throw StateError('ONNX Runtime is too old');
    return Onnx._(table);
  }

  /// Of the interface, not of the library: a newer library has it too.
  static const _version = 21;

  static String get _libraryPath {
    if (Platform.isAndroid) return 'libonnxruntime.so';
    final app = File(Platform.resolvedExecutable).parent;
    // The whole path: Windows has an older one of its own.
    if (Platform.isWindows) return '${app.path}\\onnxruntime.dll';
    if (Platform.isMacOS) {
      return '${app.parent.path}/Frameworks/libonnxruntime.1.23.2.dylib';
    }
    return '${app.path}/lib/libonnxruntime.so.1.23.2';
  }

  final _Out _table;

  late final _errorMessage = _table[2]
      .cast<NativeFunction<Pointer<Utf8> Function(_Ptr)>>()
      .asFunction<Pointer<Utf8> Function(_Ptr)>();
  late final _createEnv = _table[3]
      .cast<NativeFunction<_Ptr Function(Int32, Pointer<Utf8>, _Out)>>()
      .asFunction<_Ptr Function(int, Pointer<Utf8>, _Out)>();
  late final _createSession = _table[7]
      .cast<NativeFunction<_Ptr Function(_Ptr, Pointer<Utf8>, _Ptr, _Out)>>()
      .asFunction<_Ptr Function(_Ptr, Pointer<Utf8>, _Ptr, _Out)>();
  late final _run = _table[9]
      .cast<
        NativeFunction<
          _Ptr Function(
            _Ptr,
            _Ptr,
            Pointer<Pointer<Utf8>>,
            _Out,
            Size,
            Pointer<Pointer<Utf8>>,
            Size,
            _Out,
          )
        >
      >()
      .asFunction<
        _Ptr Function(
          _Ptr,
          _Ptr,
          Pointer<Pointer<Utf8>>,
          _Out,
          int,
          Pointer<Pointer<Utf8>>,
          int,
          _Out,
        )
      >();
  late final _createOptions = _table[10]
      .cast<NativeFunction<_Ptr Function(_Out)>>()
      .asFunction<_Ptr Function(_Out)>();
  _Ptr Function(_Ptr) _setting(int place) =>
      _table[place].cast<NativeFunction<_Ptr Function(_Ptr)>>().asFunction();
  _Ptr Function(_Ptr, int) _numberSetting(int place) => _table[place]
      .cast<NativeFunction<_Ptr Function(_Ptr, Int32)>>()
      .asFunction();
  late final _setConfig = _table[130]
      .cast<NativeFunction<_Ptr Function(_Ptr, Pointer<Utf8>, Pointer<Utf8>)>>()
      .asFunction<_Ptr Function(_Ptr, Pointer<Utf8>, Pointer<Utf8>)>();
  late final _createTensor = _table[49]
      .cast<
        NativeFunction<
          _Ptr Function(_Ptr, _Ptr, Size, Pointer<Int64>, Size, Int32, _Out)
        >
      >()
      .asFunction<
        _Ptr Function(_Ptr, _Ptr, int, Pointer<Int64>, int, int, _Out)
      >();
  late final _tensorData = _table[51]
      .cast<NativeFunction<_Ptr Function(_Ptr, _Out)>>()
      .asFunction<_Ptr Function(_Ptr, _Out)>();
  late final _createMemoryInfo = _table[69]
      .cast<NativeFunction<_Ptr Function(Int32, Int32, _Out)>>()
      .asFunction<_Ptr Function(int, int, _Out)>();
  void Function(_Ptr) _release(int place) =>
      _table[place].cast<NativeFunction<Void Function(_Ptr)>>().asFunction();
  late final _releaseStatus = _release(93);
  late final _releaseSession = _release(95);
  late final _releaseValue = _release(96);
  late final _releaseOptions = _release(100);

  late final _Ptr _env = using(
    (arena) => _make(
      (out) => _createEnv(3, 'ardoise'.toNativeUtf8(allocator: arena), out),
    ),
  );
  late final _Ptr _memory = _make((out) => _createMemoryInfo(1, 0, out));

  void _check(_Ptr status) {
    if (status == nullptr) return;
    final message = _errorMessage(status).toDartString();
    _releaseStatus(status);
    throw StateError(message);
  }

  _Ptr _make(_Ptr Function(_Out) create) => using((arena) {
    final out = arena<_Ptr>();
    _check(create(out));
    return out.value;
  });

  /// Loads a model. These settings keep it in a quarter of the memory it would
  /// take, and it isn't slower.
  OnnxModel load(String path, {int threads = 3}) => _inPlainNumbers(() {
    return _load(path, threads);
  });

  /// ONNX Runtime reads the numbers of a model as the system writes them: on a
  /// computer in French, it would stop at the point of `0.5` without a word.
  static T _inPlainNumbers<T>(T Function() action) {
    if (!Platform.isLinux) return action();
    final c = DynamicLibrary.process();
    final use = c.lookupFunction<_Ptr Function(_Ptr), _Ptr Function(_Ptr)>(
      'uselocale',
    );
    final make = c
        .lookupFunction<
          _Ptr Function(Int, Pointer<Utf8>, _Ptr),
          _Ptr Function(int, Pointer<Utf8>, _Ptr)
        >('newlocale');
    final free = c.lookupFunction<Void Function(_Ptr), void Function(_Ptr)>(
      'freelocale',
    );
    // For this thread only: 2 is the way numbers are written.
    final plain = using(
      (arena) => make(2, 'C'.toNativeUtf8(allocator: arena), nullptr),
    );
    if (plain == nullptr) return action();
    final before = use(plain);
    try {
      return action();
    } finally {
      use(before);
      free(plain);
    }
  }

  OnnxModel _load(String path, int threads) => using((arena) {
    final options = _make(_createOptions);
    try {
      _check(_setting(17)(options)); // no memory pattern
      _check(_setting(19)(options)); // no arena
      _check(_numberSetting(23)(options, 2)); // extended optimisations
      _check(_numberSetting(24)(options, threads));
      _check(
        _setConfig(
          options,
          'session.disable_prepacking'.toNativeUtf8(allocator: arena),
          '1'.toNativeUtf8(allocator: arena),
        ),
      );
      // Windows writes paths with two bytes for each letter.
      final Pointer<Utf8> file = Platform.isWindows
          ? path.toNativeUtf16(allocator: arena).cast()
          : path.toNativeUtf8(allocator: arena);
      return OnnxModel._(
        this,
        _make((out) => _createSession(_env, file, options, out)),
      );
    } finally {
      _releaseOptions(options);
    }
  });

  /// Gives freed memory back to the system: Linux would keep it for later.
  static void trim() {
    if (!Platform.isLinux) return;
    DynamicLibrary.process()
        .lookupFunction<Int Function(Size), int Function(int)>('malloc_trim')(
      0,
    );
  }

  OnnxTensor _tensor(TypedData data, List<int> shape, int type) {
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final memory = malloc<Uint8>(bytes.length);
    memory.asTypedList(bytes.length).setAll(0, bytes);
    try {
      final value = using((arena) {
        final sizes = arena<Int64>(shape.length);
        sizes.asTypedList(shape.length).setAll(0, shape);
        return _make(
          (out) => _createTensor(
            _memory,
            memory.cast(),
            bytes.length,
            sizes,
            shape.length,
            type,
            out,
          ),
        );
      });
      return OnnxTensor._(this, value, memory);
    } catch (_) {
      malloc.free(memory);
      rethrow;
    }
  }

  OnnxTensor floats(Float32List data, List<int> shape) =>
      _tensor(data, shape, 1);
  OnnxTensor bytes(Uint8List data, List<int> shape) => _tensor(data, shape, 2);
  OnnxTensor integers(List<int> data, List<int> shape) =>
      _tensor(Int64List.fromList(data), shape, 7);
}

class OnnxTensor {
  new _(this._onnx, this._value, [this._memory]);
  final Onnx _onnx;
  final _Ptr _value;

  /// What it was made from, if it was made here.
  final Pointer<Uint8>? _memory;

  /// A view on its first [length] numbers, until it's disposed.
  Float32List floats(int length) => _onnx
      ._make((out) => _onnx._tensorData(_value, out))
      .cast<Float>()
      .asTypedList(length);

  void dispose() {
    _onnx._releaseValue(_value);
    if (_memory case final memory?) malloc.free(memory);
  }
}

class OnnxModel {
  new _(this._onnx, this._session);
  final Onnx _onnx;
  final _Ptr _session;

  /// The caller disposes of what comes out.
  List<OnnxTensor> run(Map<String, OnnxTensor> inputs, List<String> outputs) =>
      using((arena) {
        final inputNames = arena<Pointer<Utf8>>(inputs.length);
        final values = arena<_Ptr>(inputs.length);
        for (final (i, MapEntry(:key, :value)) in inputs.entries.indexed) {
          inputNames[i] = key.toNativeUtf8(allocator: arena);
          values[i] = value._value;
        }
        final outputNames = arena<Pointer<Utf8>>(outputs.length);
        final results = arena<_Ptr>(outputs.length);
        for (final (i, name) in outputs.indexed) {
          outputNames[i] = name.toNativeUtf8(allocator: arena);
          results[i] = nullptr;
        }
        _onnx._check(
          _onnx._run(
            _session,
            nullptr,
            inputNames,
            values,
            inputs.length,
            outputNames,
            outputs.length,
            results,
          ),
        );
        return [
          for (var i = 0; i < outputs.length; i++)
            OnnxTensor._(_onnx, results[i]),
        ];
      });

  void dispose() => _onnx._releaseSession(_session);
}
