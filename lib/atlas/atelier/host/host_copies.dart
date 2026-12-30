import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:saber/atlas/engine/board_server.dart';

/// What another device keeps, to open and write on the boards while this
/// computer is off: the page of a board and its files, and a copy of every
/// board. The page `/copies` brings them up to date, see `BoardCopies`.
class HostCopies {
  new(this.boards, {Future<List<String>> Function()? list})
    : _list = list ?? _ownList;

  final BoardServer boards;
  final Future<List<String>> Function() _list;

  static const _folder = 'assets/ardoise/';
  static Future<List<String>> _ownList() async => [
    for (final path in (await AssetManifest.loadFromAssetBundle(
      rootBundle,
    )).listAssets())
      if (path.startsWith('${_folder}web/')) path.substring(_folder.length),
  ];

  /// The scripts, the styles and the fonts of the page.
  late final Future<List<String>> _shell = () async {
    final own = RegExp(r'^web/(sw|entrer|copies|hall)\.');
    final kept = RegExp(r'\.(m?js|css|woff2)$');
    return [
      for (final path in await _list())
        if (kept.hasMatch(path) && !own.hasMatch(path)) path,
    ]..sort();
  }();

  /// It changes with the app: a device then takes the new page.
  late final Future<String> version = () async {
    final sink = _Digests();
    final hash = sha256.startChunkedConversion(sink);
    for (final path in await _shell) {
      hash
        ..add(utf8.encode(path))
        ..add(await boards.asset(path) ?? const []);
    }
    hash.close();
    return 'v-${'${sink.value}'.substring(0, 12)}';
  }();

  static final _versioned = RegExp(r'^/web/(v-[0-9a-f]{12})/');

  Future<void> sendAsset(
    HttpResponse response,
    String path, {
    int status = 200,
  }) async {
    final given = _versioned.firstMatch(path)?[1];
    final isKept = given != null && given == await version;
    final name = given == null ? path : path.replaceFirst('$given/', '');
    final bytes = name.contains('..')
        ? null
        : await boards.asset(name.substring(1));
    if (bytes == null) {
      return BoardServer.reply(response, 'Introuvable', status: 404);
    }
    if (isKept) {
      response.headers.set(
        'cache-control',
        'public, max-age=31536000, immutable',
      );
    }
    final isPage = name.endsWith('.html');
    await BoardServer.reply(
      response,
      isPage ? versionedPage(utf8.decode(bytes), await version) : bytes,
      status: status,
      type: name.split('.').last,
    );
  }

  /// The [page], whose files say which version they are.
  static String versionedPage(String page, String version) =>
      page.replaceAllMapped(
        RegExp(r'"/web/([^"]+\.(?:js|css))"'),
        (match) => '"/web/$version/${match[1]}"',
      );

  Future<void> sendWorker(HttpResponse response, Uri address) async {
    final version = await this.version;
    final source = utf8.decode((await boards.asset('web/sw.js'))!);
    final shell = [
      for (final path in await _shell)
        path.replaceFirst('web/', '/web/$version/'),
    ];
    await BoardServer.reply(
      response,
      source
          .replaceFirst('__VERSION__', version)
          .replaceFirst('__REGLE__', BoardServer.policyFor(address))
          .replaceFirst('__COQUE__', jsonEncode(shell)),
      type: 'js',
    );
  }

  static String _policy(Uri address) {
    final host = address.authority;
    return "default-src 'none'; script-src $host/web/; "
        'connect-src $host/copies/ $host/fichiers/; worker-src $host/sw.js; '
        "frame-ancestors 'none'; form-action 'none'; base-uri 'none'";
  }

  Future<void> answer(HttpRequest request, Uri address) async {
    final response = request.response, store = boards.store;
    switch (request.uri.path) {
      case '/copies':
        response.headers.set('content-security-policy', _policy(address));
        return sendAsset(response, '/web/copies.html');
      case '/copies/liste':
        return BoardServer.json(request, [
          for (final id in store.ids)
            if (_sheet(id) case final sheet)
              {
                'id': id,
                'n': store.board(id).journal.length,
                'sceau': BoardServer.seal(store.board(id).journal),
                'f': _print(sheet),
                'vu': store.board(id).lastWorked ?? 0,
              },
        ]);
      case '/copies/une':
        final id = request.uri.queryParameters['id'];
        if (!store.exists(id)) {
          return BoardServer.reply(
            response,
            'Cette Ardoise n’existe plus.',
            status: 404,
          );
        }
        final journal = store.board(id!).journal, sheet = _sheet(id);
        final there = BoardServer.alreadyThere(
          request.uri.queryParameters['garde'],
          id,
          journal,
        );
        return BoardServer.json(request, {
          'la': there,
          'n': journal.length,
          'sceau': BoardServer.seal(journal),
          'f': _print(sheet),
          'fiche': sheet,
          'journal': journal.sublist(there),
        });
    }
    return BoardServer.reply(response, 'Introuvable', status: 404);
  }

  static String _print(Object sheet) =>
      '${sha256.convert(utf8.encode(jsonEncode(sheet)))}'.substring(0, 16);

  static final _picture = RegExp(
    r'\.(png|jpe?g|webp|gif|svg)$',
    caseSensitive: false,
  );

  /// All that a board needs beside its journal.
  Map<String, Object?> _sheet(String id) {
    final board = boards.store.board(id), course = boards.store.courseOf(id);
    final files = Directory('${board.folder.path}/fichiers');
    return {
      'seance': board.name,
      'tailles': const <String, Object?>{},
      'avances': board.steps,
      'programme': boards.programmeOf?.call(board),
      'cours': {'nom': course.name, 'dossier': course.course},
      'images': [
        if (files.existsSync())
          for (final file in files.listSync().whereType<File>())
            if (file.uri.pathSegments.last case final name
                when _picture.hasMatch(name) && file.lengthSync() < 6000000)
              name,
      ],
    };
  }
}

class _Digests implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
