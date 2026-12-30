import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:saber/atlas/harness/provider.dart';
import 'package:uuid/uuid.dart';

/// A ChatGPT account the user signed in to once. OpenAI gives each one its own
/// [client], which every later sign-in uses again.
class const ChatGptAccount({
  required final String client,

  /// Who it is for OpenAI. An address may have several accounts.
  required final String subject,
  required final String email,
}) {
  factory fromJson(Map<String, dynamic> json) => ChatGptAccount(
    client: json['client'] as String,
    subject: json['subject'] as String,
    email: json['email'] as String,
  );

  Map<String, String> toJson() => {
    'client': client,
    'subject': subject,
    'email': email,
  };
}

/// What the browser came back with, and the page it waits for.
typedef _Back = (Map<String, String> said, HttpResponse response);

/// The user closed the sign-in, or it took too long.
class SignInStopped implements Exception {
  const new();
}

/// They signed in, but didn't let the app use their plan.
class PlanNotShared extends ProviderRefusal {
  const new(this.account)
    : super(
        'Ardoise n’a pas le droit d’utiliser ton abonnement ChatGPT. Touche '
        'ton compte et accepte, ou ajoute une clé d’API.',
      );
  final ChatGptAccount account;

  @override
  bool get isAboutPlan => true;
}

/// The user's ChatGPT plan, as OpenAI lets open-source apps use it
/// (https://developers.openai.com/siwc/token-sharing-open-source).
///
/// They sign in on OpenAI's page in their own browser: the app sees neither
/// their password nor their conversations. What it's given stays in the safe of
/// the system and only goes to OpenAI.
class ChatGpt {
  new({
    required this.read,
    required this.write,
    http.Client? client,
    DateTime Function()? now,
    this._pause = const Duration(seconds: 1),
  }) : _client = client ?? http.Client(),
       _now = now ?? DateTime.now;

  /// The safe of the system.
  final Future<String?> Function() read;
  final Future<void> Function(String text) write;
  final http.Client _client;
  final DateTime Function() _now;
  final Duration _pause;

  static const issuer = 'https://auth.openai.com';
  static final _authorize = Uri.parse('$issuer/api/accounts/authorize');
  static final _token = Uri.parse('$issuer/api/accounts/oauth/token');
  static final _revoke = Uri.parse('$issuer/api/accounts/oauth/revoke');
  static final _keys = Uri.parse('$issuer/.well-known/jwks.json');
  static const _resource = 'https://api.openai.com/v1';
  static const _newcomer = 'dynamic_agent_client';
  static const _usesPlan = 'chatgpt.tokens.use.direct';
  static const _scopes =
      'openid profile email offline_access resource.invoke $_usesPlan';

  /// Where the user sees and limits what the app uses.
  static final usagePage = Uri.parse('https://chatgpt.com/settings/usage');

  /// Some are long to find their password.
  static const patience = Duration(minutes: 15);

  /// `host`, `accounts`, `hints` (a proof of who signed in, by account) and
  /// `session` (the tokens of the account in use).
  Map<String, dynamic>? _kept;

  Future<Map<String, dynamic>> _load() async {
    if (_kept case final kept?) return kept;
    try {
      final text = await read();
      if (text != null && text.isNotEmpty) {
        return _kept ??= jsonDecode(text) as Map<String, dynamic>;
      }
    } on FormatException {
      // cut in the middle: they sign in again
    }
    return _kept ??= {};
  }

  Future<void> _save() => write(jsonEncode(_kept));

  /// The accounts of this device, the last one used first.
  Future<List<ChatGptAccount>> get accounts async => [
    for (final account in (await _load())['accounts'] as List? ?? const [])
      ChatGptAccount.fromJson(account as Map<String, dynamic>),
  ];

  /// The one whose plan is used now.
  Future<ChatGptAccount?> get active async {
    final client = ((await _load())['session'] as Map?)?['client'];
    for (final account in await accounts) {
      if (account.client == client) return account;
    }
    return null;
  }

  // ---------------------------------------------------------------- signing in

  static String _random() =>
      _base64(List.generate(32, (_) => Random.secure().nextInt(256)));
  static String _base64(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
  static List<int> _bytes(String text) =>
      base64Url.decode(base64Url.normalize(text));

  Completer<_Back>? _waiting;
  void stopSigningIn() {
    if (_waiting case final waiting? when !waiting.isCompleted) {
      waiting.completeError(const SignInStopped());
    }
  }

  /// [open] shows OpenAI's page. The [account] is one that was used before; a
  /// new one otherwise. [asksAgain] shows once more what the app may do.
  Future<ChatGptAccount> signIn({
    required Future<void> Function(Uri page) open,
    ChatGptAccount? account,
    bool asksAgain = false,
  }) async {
    stopSigningIn();
    final kept = await _load();
    if (kept['host'] == null) {
      kept['host'] = 'urn:uuid:${const Uuid().v4()}';
      await _save(); // before anything goes out
    }
    final hint = (kept['hints'] as Map?)?[account?.client] as String?;
    var state = '';
    Completer<_Back>? waiting;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final back = 'http://127.0.0.1:${server.port}/auth/callback';
    server.listen((request) => _onBack(request, state, waiting));
    var client = account?.client, isSecond = false;
    HttpResponse? shown;
    Future<void>? opening;
    try {
      while (true) {
        state = _random();
        final nonce = _random(), verifier = _random();
        final next = waiting = _waiting = Completer();
        // whoever stops it may do so before anyone listens
        unawaited(next.future.then((_) {}, onError: (_) {}));
        final page = _authorize.replace(
          queryParameters: {
            'client_id': client ?? _newcomer,
            if (client == null) 'agent_name_hint': 'Ardoise',
            'ext_agent_host_id': kept['host'] as String,
            'id_token_hint': ?hint,
            'login_hint': ?account?.email,
            if (asksAgain) 'prompt': 'consent',
            'response_type': 'code',
            'redirect_uri': back,
            'scope': _scopes,
            'resource': _resource,
            'state': state,
            'nonce': nonce,
            'code_challenge_method': 'S256',
            'code_challenge': _base64(
              sha256.convert(ascii.encode(verifier)).bytes,
            ),
          },
        );
        if (shown == null) {
          opening = open(page);
          unawaited(
            opening.then(
              (_) {},
              onError: (Object e, StackTrace st) {
                if (!next.isCompleted) next.completeError(e, st);
              },
            ),
          );
        } else {
          // the browser is still there, and the app can't bring it back
          final last = shown;
          shown = null;
          unawaited(last.redirect(page).then((_) {}, onError: (_) {}));
        }
        final Map<String, String> said;
        (said, shown) = await next.future.timeout(
          patience,
          onTimeout: () => throw const SignInStopped(),
        );
        try {
          final entered = await _enter(
            said,
            account: account,
            known: client,
            back: back,
            verifier: verifier,
            nonce: nonce,
          );
          _finish(shown, 'C’est bon.');
          shown = null;
          await opening;
          return entered;
        } on ProviderRefusal catch (e) {
          if (e.code != 'invalid_grant') rethrow;
          if (isSecond) {
            throw const ProviderRefusal(
              'ChatGPT a refusé deux fois de finir la connexion '
              '(invalid_grant). Réessaie plus tard, ou ajoute une clé d’API.',
            );
          }
          // the first one may be: OpenAI asks to begin again with the client
          // it just gave, not as a newcomer
          isSecond = true;
          client ??= said['client_id'];
        }
      }
    } on PlanNotShared {
      if (shown != null) _finish(shown, 'Il reste une étape.');
      rethrow;
    } on Object {
      if (shown != null) _finish(shown, 'Tu n’es pas connecté.');
      rethrow;
    } finally {
      if (identical(_waiting, waiting)) _waiting = null;
      await server.close(); // the page it shows goes out first
    }
  }

  static void _onBack(
    HttpRequest request,
    String state,
    Completer<_Back>? waiting,
  ) {
    final said = request.uri.queryParameters;
    final response = request.response;
    // anything of this computer can knock here: only OpenAI's page knows it
    final isOurs =
        request.method == 'GET' &&
        request.uri.path == '/auth/callback' &&
        said['state'] == state &&
        (said['iss'] ?? issuer) == issuer;
    if (!isOurs || waiting == null) {
      response.statusCode = HttpStatus.notFound;
      unawaited(response.close());
      return;
    }
    // asked for twice: the first one has the answer
    if (waiting.isCompleted) return _finish(response, 'Un instant…');
    waiting.complete((said, response));
  }

  /// The last page of the browser.
  static void _finish(HttpResponse response, String title) {
    response.headers
      ..contentType = ContentType.html
      ..set('cache-control', 'no-store')
      ..set('referrer-policy', 'no-referrer')
      ..set(
        'content-security-policy',
        "default-src 'none'; "
            "style-src 'unsafe-inline'",
      );
    response.write(
      '<!doctype html><html lang="fr"><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width">'
      '<title>Ardoise</title><body style="font:22px/1.5 system-ui;'
      'text-align:center;margin:20vh 24px;color:#222;background:#fff">'
      '<p><b>$title</b></p>'
      '<p>Ferme cette page et reviens dans Ardoise.</p>',
    );
    // the browser may be gone
    unawaited(response.close().then((_) {}, onError: (_) {}));
  }

  Future<ChatGptAccount> _enter(
    Map<String, String> said, {
    required ChatGptAccount? account,
    required String? known,
    required String back,
    required String verifier,
    required String nonce,
  }) async {
    final code = said['code'];
    if (code == null) {
      if (said['error'] == 'access_denied') throw const SignInStopped();
      throw ProviderRefusal(
        'ChatGPT : ${said['error_description'] ?? said['error']}',
      );
    }
    final client = known ?? said['client_id'];
    if (client == null ||
        client == _newcomer ||
        (said['client_id'] ?? client) != client) {
      throw const ProviderRefusal(
        'ChatGPT n’a pas fini de te connecter. Recommence.',
      );
    }
    // what is missing is easier to find with this; nothing in it is secret
    debugPrint(
      'ChatGPT: back with ${said.keys.join(', ')}; scope: ${said['scope']}',
    );
    final json = await _post(_token, {
      'grant_type': 'authorization_code',
      'client_id': client,
      'code': code,
      'code_verifier': verifier,
      'redirect_uri': back,
      'resource': _resource,
    });
    final proof = json['id_token'] as String;
    final claims = await _check(proof, client: client, nonce: nonce);
    final entered = ChatGptAccount(
      client: client,
      subject: claims['sub'] as String,
      email: claims['email'] as String? ?? 'Mon compte',
    );
    if (account != null && account.subject != entered.subject) {
      throw ProviderRefusal(
        'Tu t’es connecté avec un autre compte que ${account.email}. Pour en '
        'changer, choisis « Un autre compte ».',
      );
    }
    final kept = await _load();
    kept['accounts'] = [
      entered.toJson(),
      for (final other in await accounts)
        if (other.client != client) other.toJson(),
    ];
    (kept['hints'] ??= <String, dynamic>{})[client] = proof;
    final isShared = '${json['scope']}'.split(' ').contains(_usesPlan);
    if (isShared) kept['session'] = _session(client, json);
    await _save();
    if (!isShared) throw PlanNotShared(entered);
    return entered;
  }

  Map<String, dynamic> _session(String client, Map<String, dynamic> json) => {
    'client': client,
    'access': json['access_token'],
    'refresh': json['refresh_token'],
    'until': _now()
        .add(Duration(seconds: json['expires_in'] as int? ?? 3600))
        .millisecondsSinceEpoch,
  };

  /// What [proof] says of the user, once it's sure that OpenAI wrote it, for
  /// this app and for this sign-in.
  Future<Map<String, dynamic>> _check(
    String proof, {
    required String client,
    required String nonce,
  }) async {
    Never refuse() => throw const ProviderRefusal(
      'La réponse de ChatGPT n’est pas sûre. Vérifie l’heure de ton appareil '
      'et recommence.',
    );
    final parts = proof.split('.');
    if (parts.length != 3) refuse();
    Map<String, dynamic> object(String part) =>
        jsonDecode(utf8.decode(_bytes(part))) as Map<String, dynamic>;
    final head = object(parts[0]), claims = object(parts[1]);
    if (head['alg'] != 'RS256') refuse();
    final keys = (await _get(_keys))['keys'] as List;
    final key = keys.where((key) => key['kid'] == head['kid']).firstOrNull;
    if (key == null ||
        !_isSigned('${parts[0]}.${parts[1]}', _bytes(parts[2]), key as Map)) {
      refuse();
    }
    final audience = claims['aud'], until = claims['exp'];
    final now = _now().millisecondsSinceEpoch ~/ 1000;
    final isGood =
        claims['iss'] == issuer &&
        (audience == client ||
            audience is List &&
                audience.contains(client) &&
                (audience.length == 1 || claims['azp'] == client)) &&
        claims['nonce'] == nonce &&
        claims['sub'] is String &&
        until is num &&
        until > now - 60;
    return isGood ? claims : refuse();
  }

  /// RSASSA-PKCS1-v1_5 with SHA-256: the whole block is made again and
  /// compared, so nothing in it can be anything else.
  static bool _isSigned(
    String text,
    List<int> signature,
    Map<dynamic, dynamic> key,
  ) {
    BigInt number(List<int> bytes) =>
        bytes.fold(.zero, (sum, byte) => (sum << 8) | BigInt.from(byte));
    final modulus = number(_bytes(key['n'] as String));
    final length = (modulus.bitLength + 7) ~/ 8;
    if (modulus.bitLength < 2048 || signature.length != length) return false;
    const sha256Mark = [
      0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, //
      0x04, 0x02, 0x01, 0x05, 0x00, 0x04, 0x20,
    ];
    final end = [...sha256Mark, ...sha256.convert(utf8.encode(text)).bytes];
    final whole = [
      0, 1, ...List.filled(length - end.length - 3, 0xff), 0, ...end, //
    ];
    final signed = number(signature);
    return signed < modulus &&
        signed.modPow(number(_bytes(key['e'] as String)), modulus) ==
            number(whole);
  }

  // ------------------------------------------------------------- while it's used

  /// The header of a request. The pass lasts an hour, and is renewed before.
  Future<Map<String, String>> pass() async {
    final session = (await _load())['session'] as Map?;
    if (session == null) _signInAgain();
    final left = (session['until'] as int) - _now().millisecondsSinceEpoch;
    if (left < const Duration(minutes: 3).inMilliseconds) await renew();
    return {'authorization': 'Bearer ${_kept!['session']['access']}'};
  }

  static Never _signInAgain() => throw const ProviderRefusal(
    'Ta connexion à ChatGPT est finie : reconnecte-toi.',
    status: 401,
  );

  Future<void>? _renewing;

  /// One at a time: what renews it is only good once.
  Future<void> renew() =>
      _renewing ??= _renew().whenComplete(() => _renewing = null);

  Future<void> _renew() async {
    final kept = await _load(), session = kept['session'] as Map?;
    if (session == null) _signInAgain();
    final client = session['client'] as String;
    try {
      final json = await _post(_token, {
        'grant_type': 'refresh_token',
        'client_id': client,
        'refresh_token': '${session['refresh']}',
        'resource': _resource,
      });
      // signed out meanwhile
      if (!identical(kept['session'], session)) _signInAgain();
      kept['session'] = _session(client, {
        ...json,
        'refresh_token': json['refresh_token'] ?? session['refresh'],
      });
      await _save();
    } on ProviderAway {
      rethrow; // the connection is still good
    } on ProviderRefusal catch (e) {
      const isOver = {
        'invalid_grant',
        'invalid_refresh_token',
        'token_expired',
        'refresh_token_expired',
        'refresh_token_invalidated',
        'refresh_token_reused',
      };
      if (!isOver.contains(e.code)) rethrow;
      if (identical(kept['session'], session)) {
        kept.remove('session');
        await _save();
      }
      _signInAgain();
    }
  }

  /// Forgets the tokens, here and at OpenAI's. False when OpenAI couldn't be
  /// told: the user can then cut the app off in ChatGPT.
  Future<bool> signOut() async {
    stopSigningIn();
    final kept = await _load();
    final session = kept.remove('session') as Map?;
    if (session == null) return true;
    (kept['hints'] as Map?)?.remove(session['client']);
    await _save();
    for (var tries = 0; tries < 3; tries++) {
      try {
        await _post(_revoke, {
          'token': '${session['refresh']}',
          'token_type_hint': 'refresh_token',
          'client_id': session['client'] as String,
        });
        return true;
      } on ProviderAway {
        await Future<void>.delayed(_pause * (tries + 1));
      } on ProviderRefusal {
        return false;
      }
    }
    return false;
  }

  Future<Map<String, dynamic>> _post(Uri url, Map<String, String> fields) =>
      _ask(() => _client.post(url, body: fields));
  Future<Map<String, dynamic>> _get(Uri url) => _ask(() => _client.get(url));

  static Future<Map<String, dynamic>> _ask(
    Future<http.Response> Function() ask,
  ) async {
    final http.Response response;
    try {
      response = await ask().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw const ProviderAway('ChatGPT ne répond pas.');
    } on Exception {
      // of the network, whatever its name; it may hold what was sent
      throw const ProviderAway('ChatGPT ne répond pas. Vérifie le réseau.');
    }
    Map<String, dynamic> json;
    try {
      json = response.body.trim().isEmpty
          ? {}
          : jsonDecode(response.body) as Map<String, dynamic>;
    } on Object {
      json = {};
    }
    final status = response.statusCode;
    if (status == 200) return json;
    final error = json['error'];
    final code = '${error is Map ? error['code'] ?? error['type'] : error}';
    final why = error is Map ? error['message'] : json['error_description'];
    // some only have a code: whoever gets stuck can then tell us which
    final message =
        'ChatGPT : ${why ?? 'erreur $status${error == null ? '' : ' ($code)'}'}';
    debugPrint('ChatGPT: ${response.request?.url.path} $status $code');
    throw status == 429 || status >= 500
        ? ProviderAway(message, status: status, code: code)
        : ProviderRefusal(message, status: status, code: code);
  }
}
