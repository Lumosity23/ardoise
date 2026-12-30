import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:saber/atlas/harness/claude_here.dart';

/// How a provider is spoken to.
enum Api {
  /// `POST /chat/completions`, what almost everyone understands.
  chat,

  /// `POST /responses`, OpenAI's own, also behind a ChatGPT subscription.
  responses,

  /// `POST /messages`, Claude's own.
  messages,
}

/// How a provider is told which conversation a request goes on with. It then
/// reads what it has already read from its cache, for a tenth of the price or
/// less. Those that need nothing find it by themselves.
enum CacheHint {
  none,

  /// The field `prompt_cache_key`.
  key,

  /// The field `session_id` of OpenRouter, which has many providers behind it.
  session,

  /// The header `x-grok-conv-id`.
  grok,
}

/// How the user proves who they are.
enum Access {
  /// With a key they paid for.
  key,

  /// Nothing to prove.
  open,

  /// With their ChatGPT account, on the page of OpenAI: see `ChatGpt`.
  chatGpt,

  /// With the Claude Code they installed and signed in to: see `ClaudeCode`.
  claudeCode,
}

/// Who runs the models. The list and its shape are those of A0 Lite.
class const Provider({
  required final String id,
  required final String title,

  /// What tells it apart from the others, in a few words for the user.
  required final String description,
  required final String url,
  final Api api = .chat,
  final CacheHint cache = .none,

  final Access access = .key,

  /// Whether the tools go together in one box: a ChatGPT plan wants it so.
  final bool boxesTools = false,

  /// Whether the user has to give the address: their own computer, mostly.
  final bool asksUrl = false,

  /// Where the user gets a key.
  final String? keyPage,
  final Map<String, String> headers = const {},
  final Map<String, Object?> body = const {},
}) {
  static final all = [
    Provider(
      id: 'chatgpt',
      title: 'ChatGPT',
      description: 'Avec ton abonnement ChatGPT',
      url: 'https://api.openai.com/v1',
      api: .responses,
      cache: .key,
      access: .chatGpt,
      boxesTools: true,
    ),
    Provider(
      id: 'claude-code',
      // not to be confused with the one of the user's server: see `Atelier`
      title: Platform.isAndroid
          ? 'Claude Agent sur cet appareil'
          : 'Claude Agent sur cet ordinateur',
      description: Platform.isAndroid
          ? 'Avec ton abonnement Claude. Sans ordinateur ni serveur'
          : 'Avec ton abonnement Claude. Pour cet ordinateur seulement',
      url: '',
      access: .claudeCode,
    ),
    Provider(
      id: 'openrouter',
      title: 'OpenRouter',
      description: 'Une seule clé pour presque tous les modèles',
      url: 'https://openrouter.ai/api/v1',
      keyPage: 'https://openrouter.ai/settings/keys',
      headers: {'X-Title': 'Ardoise'},
      cache: .session,
    ),
    Provider(
      id: 'anthropic',
      title: 'Anthropic',
      description: 'Les modèles Claude, payés à l’usage',
      url: 'https://api.anthropic.com/v1',
      api: .messages,
      keyPage: 'https://platform.claude.com/settings/keys',
      headers: {'anthropic-version': '2026-10-21'},
    ),
    Provider(
      id: 'openai',
      title: 'OpenAI',
      description: 'Les modèles GPT, payés à l’usage',
      url: 'https://api.openai.com/v1',
      api: .responses,
      cache: .key,
      keyPage: 'https://platform.openai.com/api-keys',
    ),
    Provider(
      id: 'mistral',
      title: 'Mistral',
      description: 'Des modèles européens, payés à l’usage',
      url: 'https://api.mistral.ai/v1',
      cache: .key,
      keyPage: 'https://console.mistral.ai/api-keys',
    ),
    Provider(
      id: 'deepseek',
      title: 'DeepSeek',
      description: 'Très peu cher ; données gardées en Chine',
      url: 'https://api.deepseek.com/v1',
      keyPage: 'https://platform.deepseek.com/api_keys',
    ),
    Provider(
      id: 'groq',
      title: 'Groq',
      description: 'Des modèles ouverts, très rapides',
      url: 'https://api.groq.com/openai/v1',
      keyPage: 'https://console.groq.com/keys',
    ),
    Provider(
      id: 'xai',
      title: 'xAI',
      description: 'Les modèles Grok, payés à l’usage',
      url: 'https://api.x.ai/v1',
      cache: .grok,
      keyPage: 'https://console.x.ai',
    ),
    Provider(
      id: 'ollama',
      title: 'Ollama',
      description: 'Des modèles sur ton propre ordinateur, gratuits',
      url: 'http://localhost:11434/v1',
      access: .open,
      asksUrl: true,
    ),
    Provider(
      id: 'custom',
      title: 'Autre',
      description: 'Une adresse compatible « chat completions »',
      url: '',
      asksUrl: true,
    ),
  ];

  static Provider? byId(String id) {
    for (final provider in all) {
      if (provider.id == id) return provider;
    }
    return null;
  }

  /// The ones that work on this device: an app of an iPhone can't start another
  /// program, and OpenAI hasn't said how its accounts work on an iPhone.
  static List<Provider> get here => [
    for (final provider in all)
      if (switch (provider.access) {
        .chatGpt => !Platform.isIOS,
        .claudeCode =>
          !Platform.isIOS && (!Platform.isAndroid || ClaudeHere.isPossible),
        _ => true,
      })
        provider,
  ];

  bool get isPlan => access == .chatGpt || access == .claudeCode;

  /// The header that carries the user's [key].
  Map<String, String> pass(String key) => switch (api) {
    _ when key.isEmpty => const {},
    .messages => {'x-api-key': key},
    _ => {'authorization': 'Bearer $key'},
  };

  Provider at(String url) => Provider(
    id: id,
    title: title,
    description: description,
    url: url,
    api: api,
    cache: cache,
    access: access,
    boxesTools: boxesTools,
    asksUrl: asksUrl,
    keyPage: keyPage,
    headers: headers,
    body: body,
  );
}

/// A model, and what its provider says of it. Not all of them say it: then
/// it's null, and found out while using it.
class const ModelInfo({
  required final String id,

  /// Its name for people, if it has another one.
  final String? title,

  /// How many tokens it can read at once.
  final int? context,
  final bool? seesImages,
  final bool? takesTools,

  /// Dollars for a million tokens it reads, and that it writes.
  final (double, double)? price,

  /// When it came out, in seconds.
  final int created = 0,
}) {
  /// The names differ: OpenRouter, Mistral, Groq, Anthropic.
  factory fromJson(Map<String, dynamic> json) {
    final inputs =
        ((json['architecture'] as Map?) ?? json)['input_modalities'] as List?;
    final can = json['capabilities'] as Map?;
    final parameters = json['supported_parameters'] as List?;
    final price = json['pricing'];
    double? million(String what) => switch (price) {
      {'prompt': _} => switch (double.tryParse('${price[what]}')) {
        final dollars? when dollars >= 0 => dollars * 1e6,
        _ => null,
      },
      _ => null,
    };
    final context =
        json['context_length'] ??
        json['max_context_length'] ??
        json['context_window'] ??
        json['max_input_tokens'];
    final sight = can?['vision'] ?? (can?['image_input'] as Map?)?['supported'];
    return ModelInfo(
      id: (json['id'] ?? json['slug']) as String,
      title: json['display_name'] as String?,
      context: (context as num?)?.toInt(),
      seesImages: inputs?.contains('image') ?? sight as bool?,
      takesTools:
          parameters?.contains('tools') ?? can?['function_calling'] as bool?,
      price: switch ((million('prompt'), million('completion'))) {
        (final read?, final written?) => (read, written),
        _ => null,
      },
      created: (json['created'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The provider said no, and will say it again.
class ProviderRefusal implements Exception {
  const new(this.message, {this.status, this.code});
  final String message;
  final int? status;

  /// What the provider calls it.
  final String? code;

  /// What [provider] answered instead of what was asked.
  factory of(Provider provider, String message, {int? status, String? code}) {
    final said =
        _plan[code] ??
        (provider.access == .chatGpt ? _chatGptSays[status] : null) ??
        '${provider.title} : $message';
    final isAway =
        code != planIsUsedUp &&
        (_busy.contains(code) ||
            status == 408 ||
            status == 429 ||
            status != null && status >= 500);
    return isAway
        ? ProviderAway(said, status: status, code: code)
        : ProviderRefusal(said, status: status, code: code);
  }

  static const _busy = {
    'server_error',
    'server_is_overloaded',
    'service_unavailable_error',
    'rate_limit_exceeded',
    'subscription_sharing_usage_unavailable',
    'subscription_sharing_user_unavailable',
    // Anthropic
    'overloaded_error',
    'api_error',
    'rate_limit_error',
  };

  static const planIsUsedUp = 'subscription_sharing_usage_limit_exceeded';

  /// What a ChatGPT plan refuses, in words for the student.
  static const _plan = {
    planIsUsedUp:
        'Tu es à la limite de ton abonnement ChatGPT. Attends un peu, ou '
        'ajoute une clé d’API.',
    'subscription_sharing_user_not_eligible': _noPlan,
    'chatpass_v2_scope_not_authorized': _noPlan,
    'chatpass_v2_invalid_authorization_context': _noPlan,
    'subscription_sharing_invalid_user': _signInAgain,
  };

  /// OpenAI doesn't say why, nor for sure which accounts it lets in.
  static const _noPlan =
      'Tu n’as pas d’abonnement ChatGPT qui permet d’utiliser le prof dans '
      'Ardoise. Prends un abonnement, ou ajoute une clé d’API.';
  static const _signInAgain =
      'ChatGPT ne reconnaît plus ta connexion : reconnecte-toi.';

  /// Before a request begins it may refuse with a sentence in English only.
  static const _chatGptSays = {401: _signInAgain, 403: _noPlan};

  /// The account is known, but has nothing to teach with: the user needs
  /// another one, or a key.
  const factory noPlan() = _NoPlan;

  /// The same for a Claude account.
  static const noClaudePlan = ProviderRefusal(
    'Tu n’as pas d’abonnement Claude qui permet d’utiliser le prof dans '
    'Ardoise. Prends un abonnement, ou ajoute une clé d’API.',
    status: 403,
  );

  bool get isAboutPlan => pageAbout(message) != null;

  /// Where one gets the plan that [problem] is about, or sees its limit.
  static ({String title, Uri page})? pageAbout(String? problem) =>
      switch (problem) {
        _noPlan => (
          title: 'Voir les abonnements',
          page: Uri.parse('https://chatgpt.com/pricing'),
        ),
        _ when problem == noClaudePlan.message => (
          title: 'Voir les abonnements',
          page: Uri.parse('https://claude.com/pricing'),
        ),
        _ when problem == _plan[planIsUsedUp] => (
          title: 'Voir ma limite',
          page: Uri.parse('https://chatgpt.com/settings/usage'),
        ),
        _ => null,
      };

  /// It can't look at the pictures it was sent.
  bool get isAboutPictures =>
      const {400, 404, 415, 422}.contains(status) &&
      RegExp(
        'image|vision|multi-?modal|modalit',
        caseSensitive: false,
      ).hasMatch(message);

  /// It was sent more than it can read.
  bool get isTooLong =>
      status == 413 ||
      const {400, 422}.contains(status) &&
          RegExp(
            'context.{0,20}(length|window|limit)|too long|too large|'
            'maximum.{0,30}tokens|too many tokens',
            caseSensitive: false,
          ).hasMatch(message);

  @override
  String toString() => message;
}

class _NoPlan extends ProviderRefusal {
  const new() : super(ProviderRefusal._noPlan);
}

/// It didn't answer, but may later: no network, too many requests, a failure
/// on their side, or an answer that broke off.
class ProviderAway extends ProviderRefusal {
  const new(super.message, {super.status, super.code});
}

/// Requests to a [provider], with what proves who the user is.
class ProviderClient {
  new(this.provider, {required this.pass, this.renew, http.Client? client})
    : _client = client ?? http.Client();

  final Provider provider;

  /// The headers with the key. Asked for every time: a subscription renews it.
  final Future<Map<String, String>> Function() pass;

  /// Has [pass] give something else, when what it gave is refused.
  final Future<void> Function()? renew;
  final http.Client _client;

  /// A model may think for minutes, but it says something meanwhile.
  static const silence = Duration(minutes: 5);

  Uri _at(String path) =>
      Uri.parse(provider.url.replaceAll(RegExp(r'/+$'), '') + path);

  Future<http.StreamedResponse> _send(
    http.Request Function() asked, {
    bool isAgain = false,
  }) async {
    final request = asked();
    request.headers.addAll({
      'content-type': 'application/json',
      ...provider.headers,
      ...await pass(),
    });
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(silence);
    } on http.ClientException catch (e) {
      throw ProviderAway('${provider.title} ne répond pas (${e.message}).');
    } on TimeoutException {
      throw ProviderAway('${provider.title} ne répond pas');
    }
    final status = response.statusCode;
    if (status == 200) return response;
    final text = utf8.decode(
      await response.stream.toBytes(),
      allowMalformed: true,
    );
    if (status == 401 && renew != null && !isAgain) {
      await renew!();
      return _send(asked, isAgain: true);
    }
    final (why, code) = _reason(text);
    throw ProviderRefusal.of(provider, why, status: status, code: code);
  }

  /// What a refusal says, whatever its shape, and what they call it.
  static (String, String?) _reason(String text) {
    String? code;
    try {
      final json = jsonDecode(text);
      final error = json is Map ? json['error'] ?? json : json;
      final message = error is Map
          ? error['message'] ?? error['detail']
          : error;
      if (error is Map) code = '${error['code'] ?? error['type'] ?? ''}';
      if (message is String && message.isNotEmpty) return (message, code);
    } on FormatException {
      // not JSON: a page of some proxy
    }
    final plain = text.trim();
    return (plain.length > 300 ? '${plain.substring(0, 300)}…' : plain, code);
  }

  Future<List<ModelInfo>> models() async {
    // Anthropic gives them by twenty otherwise
    final path = provider.api == .messages ? '/models?limit=1000' : '/models';
    final response = await _send(() => http.Request('GET', _at(path)));
    final json = jsonDecode(
      utf8.decode(await response.stream.toBytes(), allowMalformed: true),
    );
    // those of a ChatGPT plan, the best ones first
    if (json['models'] case final List<dynamic> plan) {
      return [
        for (final model in plan)
          if (model['visibility'] == 'list')
            ModelInfo.fromJson(model as Map<String, dynamic>),
      ];
    }
    return [
      for (final model in json['data'] as List)
        // those answer the day after
        if (!'${model['id']}'.endsWith(':batch'))
          ModelInfo.fromJson(model as Map<String, dynamic>),
    ]..sort((a, b) => a.id.compareTo(b.id));
  }

  /// The events of an answer as they come. Whoever stops listening ends it.
  Stream<Map<String, dynamic>> events(
    String path,
    Map<String, Object?> body, {
    Map<String, String> headers = const {},
  }) async* {
    final text = jsonEncode(body);
    final response = await _send(
      () => http.Request('POST', _at(path))
        ..body = text
        ..headers.addAll(headers),
    );
    final lines = response.stream
        .timeout(silence)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    try {
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data.isEmpty || data == '[DONE]') continue;
        yield jsonDecode(data) as Map<String, dynamic>;
      }
    } on http.ClientException {
      throw ProviderAway('${provider.title} : la réponse a été coupée');
    } on TimeoutException {
      throw ProviderAway('${provider.title} ne répond plus');
    }
  }
}
