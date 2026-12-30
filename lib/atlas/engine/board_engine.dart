import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/engine/board_server.dart';
import 'package:saber/atlas/engine/board_store.dart';

/// The boards of someone who has no server: kept and answered on this device.
/// It starts when it's first needed.
class BoardEngine {
  @visibleForTesting
  new({Future<Directory> Function()? folder}) : _folder = folder ?? _ownFolder;

  static var instance = BoardEngine();

  /// The teachers come to the boards when these are first needed.
  static void Function(BoardServer server, BoardEngine engine)? onStart;

  final Future<Directory> Function() _folder;
  Future<BoardServer>? _starting;

  Future<BoardServer> get server =>
      _starting ??= _start().onError((Object e, st) {
        _starting = null; // the next one tries again
        Error.throwWithStackTrace(e, st);
      });

  static Future<Directory> _ownFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/ardoises');

  Future<BoardServer> _start() async {
    final folder = await (await _folder()).create(recursive: true);
    final server = BoardServer(store: BoardStore(folder), asset: _asset);
    await server.start();
    onStart?.call(server, this);
    return server;
  }

  /// The page of the board [id], for a web view.
  Future<Uri> page(String id) async {
    final server = await this.server;
    return server.address.replace(
      path: '/',
      queryParameters: {'cle': server.boardKey, 'a': id},
    );
  }

  /// The same page on a screen nobody sees, where scripts are rehearsed.
  Future<Uri> get backstage async {
    final server = await this.server;
    return server.address.replace(
      path: '/',
      queryParameters: {'cle': server.boardKey, 'coulisse': '1'},
    );
  }

  static Future<Uint8List?> _asset(String path) async {
    try {
      final data = await rootBundle.load('assets/ardoise/$path');
      return Uint8List.sublistView(data);
    } on FlutterError {
      return null; // there's no such file
    }
  }
}
