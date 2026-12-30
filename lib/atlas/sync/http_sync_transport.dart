import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fixnum/fixnum.dart';
import 'package:http/http.dart' as http;
import 'package:saber/atlas/canvas/tile.dart';
import 'package:saber/atlas/sync/patient_request.dart';
import 'package:saber/atlas/sync/sync_transport.dart';

/// The tokens of the account and where to keep them.
class AtlasSession {
  new({
    required this.baseUrl,
    this.accessToken,
    this.refreshToken,
    this.onTokens,
  });

  /// The server, without a trailing slash (`https://…`).
  final String baseUrl;
  String? accessToken;
  String? refreshToken;

  /// Called with the new tokens each time they change, to keep them.
  Future<void> Function(String access, String refresh)? onTokens;

  bool get isLoggedIn => refreshToken != null && refreshToken!.isNotEmpty;

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl$path').replace(queryParameters: query);
}

/// The server's login: a link sent by email, then a pair of tokens.
class AtlasLogin {
  const new(this.client);

  final http.Client client;

  Future<void> requestLink(String baseUrl, String email) async {
    final response = await _guard(
      () => client.post(
        Uri.parse('$baseUrl/auth/magic-link'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'email': email}),
      ),
    );
    if (response.statusCode != 202) throw _error(response);
  }

  /// [linkOrToken] is the link of the email as it was received, or its token.
  Future<AtlasSession> verify(String baseUrl, String linkOrToken) async {
    final text = linkOrToken.trim();
    final token = Uri.tryParse(text)?.queryParameters['token'] ?? text;
    final response = await _guard(
      () => client.post(
        Uri.parse('$baseUrl/auth/verify'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'token': token}),
      ),
    );
    if (response.statusCode != 200) throw _error(response);
    final tokens = jsonDecode(response.body) as Map<String, dynamic>;
    return AtlasSession(
      baseUrl: baseUrl,
      accessToken: tokens['access_token'] as String,
      refreshToken: tokens['refresh_token'] as String,
    );
  }
}

/// Sends one request and gives the answer back, whatever its status.
typedef SyncExchange = Future<http.Response> Function(
  String method,
  String path, {
  Map<String, String>? query,
  List<int>? body,
  String contentType,
});

/// Talks to `/notes` on the user's server. Every failure, network or answer,
/// is a [SyncException]: the editor never sees anything else.
class HttpSyncTransport implements SyncTransport {
  new({
    required AtlasSession this.session,
    http.Client? client,
    this.timeout = const Duration(seconds: 60),
  }) : _client = client ?? http.Client(),
       _exchange = null;

  /// Through a server that already knows this device and holds the account.
  /// How long to wait is up to that exchange.
  new through(SyncExchange this._exchange)
    : session = null,
      timeout = const Duration(seconds: 60),
      _client = http.Client();

  final AtlasSession? session;
  final SyncExchange? _exchange;
  final http.Client _client;

  /// How long the server may stay silent.
  final Duration timeout;

  @override
  Future<Map<String, MetaField>> push(String noteId, PushBatch batch) async {
    final response = await _send(
      'POST',
      '/notes/$noteId/sync',
      body: jsonEncode({
        'ops': [
          for (final op in batch.ops)
            {
              'id': op['id'],
              'ts': _int(op['t']),
              'device': op['d'] ?? '',
              'kind': op['o'],
              'stroke_id': op['s'],
              'page_id': TileCoord.fromId(op['g'])?.uuid ?? op['g'],
            },
        ],
        'strokes': [
          for (final entry in batch.strokes.entries)
            {'id': entry.key, 'payload': base64Encode(entry.value)},
        ],
        'meta': {
          for (final entry in batch.meta.entries)
            entry.key: entry.value.toJson(),
        },
      }),
    );
    return _meta((jsonDecode(response.body) as Map)['meta']);
  }

  @override
  Future<PullPage> pull(
    String noteId, {
    required int since,
    int limit = 500,
  }) async {
    final response = await _send(
      'GET',
      '/notes/$noteId/sync',
      query: {'since': '$since', 'limit': '$limit'},
    );
    final json = jsonDecode(response.body) as Map<String, dynamic>;
    return PullPage(
      ops: [
        for (final op in (json['ops'] as List).cast<Map<String, dynamic>>())
          {
            'id': op['id'],
            't': op['ts'],
            'd': op['device'],
            'o': op['kind'],
            's': op['stroke_id'],
            'p': 0,
            'g': ?(TileCoord.fromUuid(op['page_id'])?.id ?? op['page_id']),
          },
      ],
      strokes: {
        for (final entry in (json['strokes'] as Map).entries)
          entry.key as String: base64Decode(entry.value as String),
      },
      meta: _meta(json['meta']),
      cursor: json['cursor'] as int,
      hasMore: json['has_more'] as bool,
    );
  }

  @override
  Future<Map<String, Map<String, MetaField>>> listNotes() async {
    final response = await _send('GET', '/notes');
    return {
      for (final note
          in ((jsonDecode(response.body) as Map)['notes'] as List)
              .cast<Map<String, dynamic>>())
        note['id'] as String: _meta(note['meta']),
    };
  }

  @override
  Future<void> putAsset(String noteId, String sha256, Uint8List bytes) async {
    await _send(
      'PUT',
      '/notes/$noteId/assets/$sha256',
      bytes: bytes,
      contentType: 'application/octet-stream',
    );
  }

  @override
  Future<Uint8List> getAsset(String noteId, String sha256) async =>
      (await _send('GET', '/notes/$noteId/assets/$sha256')).bodyBytes;

  static Map<String, MetaField> _meta(Object? json) => {
    for (final entry in (json as Map).entries)
      entry.key as String: MetaField.fromJson(
        (entry.value as Map).cast<String, dynamic>(),
      ),
  };

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, String>? query,
    String? body,
    Uint8List? bytes,
    String contentType = 'application/json',
  }) async {
    if (_exchange case final exchange?) {
      final response = await _guard(
        () => exchange(
          method,
          path,
          query: query,
          body: bytes ?? (body == null ? null : utf8.encode(body)),
          contentType: contentType,
        ),
      );
      if (response.statusCode >= 400) throw _error(response);
      return response;
    }
    final session = this.session!;
    Future<http.Response> attempt() => _guard(() async {
      final request = http.Request(method, session.uri(path, query))
        ..headers['Content-Type'] = contentType
        ..headers['Authorization'] = 'Bearer ${session.accessToken ?? ''}';
      if (body != null) request.body = body;
      if (bytes != null) request.bodyBytes = bytes;
      return sendPatiently(_client, request, silence: timeout);
    });

    var response = await attempt();
    if (response.statusCode == 401 && await _refresh()) {
      response = await attempt();
    }
    if (response.statusCode >= 400) throw _error(response);
    return response;
  }

  /// The refresh token is used once: the server replaces it each time.
  Future<bool> _refresh() async {
    final session = this.session!;
    final refresh = session.refreshToken;
    if (refresh == null || refresh.isEmpty) return false;
    final response = await _guard(
      () => _client.post(
        Uri.parse('${session.baseUrl}/auth/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refresh_token': refresh}),
      ),
    );
    if (response.statusCode != 200) return false;
    final tokens = jsonDecode(response.body) as Map<String, dynamic>;
    session
      ..accessToken = tokens['access_token'] as String
      ..refreshToken = tokens['refresh_token'] as String;
    await session.onTokens?.call(session.accessToken!, session.refreshToken!);
    return true;
  }
}

Future<T> _guard<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on TimeoutException {
    throw const SyncException('Le serveur ne répond pas.');
  } on SocketException catch (error) {
    throw SyncException('Serveur injoignable : ${error.message}');
  } on http.ClientException catch (error) {
    throw SyncException('Serveur injoignable : ${error.message}');
  } on HandshakeException {
    throw const SyncException('Connexion sécurisée refusée.');
  }
}

SyncException _error(http.Response response) {
  var detail = response.reasonPhrase ?? '';
  try {
    final json = jsonDecode(response.body);
    switch (json) {
      case {'detail': final String text}:
        detail = text;
      // which field is wrong, and why
      case {
        'detail': [{'loc': final List place, 'msg': final String why}, ...],
      }:
        detail = '${place.join('.')} : $why';
    }
  } on FormatException {
    // the board's server answers with a sentence
    if (response.statusCode == 422) detail = utf8.decode(response.bodyBytes);
  }
  return SyncException(detail, statusCode: response.statusCode);
}

/// A number read from a note: BSON hands back `Int64` for what does not fit 32 bits.
int _int(Object? value) =>
    value is Int64 ? value.toInt() : (value as num).toInt();
