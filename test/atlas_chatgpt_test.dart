import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/harness/chatgpt.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';

// a pair of keys made for this test, and used nowhere else
final _modulus = BigInt.parse(
  'ef718e503de3ae2caebaf8b493781924d1129b9e898147ef24afa99dea74266281e2'
  '74cd118ac4d79667d4547ba932ac2c0aae129e482d92238fa4e855dda46e73711ea9'
  '2b2203e185984f1eda05da8c73c7a6fc406ca86d571ccb2049f558e7d524cabe9af2'
  '17420a4752751c3dde1806e90f7ca7da71341ef342537a078ab831e35e4857e5bf23'
  'a1a4407cb3a7f9a89b0c260e78873fe131fd68cb24223d1bd77d38a10ddde738e1b3'
  'a35868c04b2cd2c6994c4281149a066703efbdcbbda3085989b5e83da646ef9f5f35'
  '80491694e9ad4591b67a491ed7a0af6dbc4e7318664d1f2d60b595d050bc24bdfb44'
  'd9705f6eda1c13ce566c442490119214e177',
  radix: 16,
);
final _private = BigInt.parse(
  '31606ec332aab64aeb3d634c2ef24a926d0adea1dd7940d19a9f1ee5e7134cac6e5c'
  '64a4654458934750e20309fd3a4086ff2cd114bd8da83542749f4a15b572e6c62257'
  '2b0338b453a30a5887b297fef40bed4382303b60a63629d7debdd98cf5474107f801'
  '345ff4a955e265e5dc3182e5f76b9d5c4e913ba603bcc87805ad7ad37638f577fc80'
  '845bf6c4f68e36b32000c039f0acc18600730fb89af17c81eb2fce95428ffbf580c8'
  '1ce0771008c8159f18f7fd52cbf7bd1591d077156b8cccb07e6535ed3d746e94c5e4'
  '420783c480818229b4403a40c14f54729f04fd70305cf602dbeefbc060da2f885058'
  '6690fa447d3bc1889742c8e50fb08a1ccf1',
  radix: 16,
);

String _base64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
List<int> _bytes(BigInt number, int length) => [
  for (var i = length - 1; i >= 0; i--)
    ((number >> (8 * i)) & BigInt.from(255)).toInt(),
];

/// OpenAI's side: signs, counts and refuses.
class _OpenAi {
  var scope =
      'openid email offline_access resource.invoke '
      'chatgpt.tokens.use.direct';
  var subject = 'moi';
  var expires = 3600;
  Map<String, Object?> lies = const {};
  var algorithm = 'RS256';
  var isForged = false;
  final asked = <(String, Map<String, String>)>[];
  http.Response? Function(String path, Map<String, String> fields)? answer;
  var _count = 0;
  String? nonce, challenge;

  String _sign(Map<String, Object?> claims) {
    final head = {'alg': algorithm, 'kid': 'k', 'typ': 'JWT'};
    final text = [
      for (final part in [head, claims]) _base64(utf8.encode(jsonEncode(part))),
    ].join('.');
    const mark = '3031300d060960864801650304020105000420';
    final hash = '${sha256.convert(utf8.encode(text))}';
    final end = '$mark$hash';
    final block = '0001${'ff' * (256 - 3 - end.length ~/ 2)}00$end';
    final signed = BigInt.parse(block, radix: 16).modPow(_private, _modulus);
    final signature = _bytes(signed, 256);
    if (isForged) signature[9] ^= 1;
    return '$text.${_base64(signature)}';
  }

  late final client = MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('jwks.json')) {
      return http.Response(
        jsonEncode({
          'keys': [
            {'kid': 'k', 'n': _base64(_bytes(_modulus, 256)), 'e': 'AQAB'},
          ],
        }),
        200,
      );
    }
    final fields = request.bodyFields;
    asked.add((path.split('/').last, fields));
    if (answer?.call(path, fields) case final said?) return said;
    if (path.endsWith('revoke')) return http.Response('', 200);
    if (fields['code_verifier'] case final verifier?) {
      expect(_base64(sha256.convert(ascii.encode(verifier)).bytes), challenge);
    }
    _count++;
    return http.Response(
      jsonEncode({
        'access_token': 'passe$_count',
        'refresh_token': 'suite$_count',
        'expires_in': expires,
        'scope': scope,
        'id_token': _sign({
          'iss': 'https://auth.openai.com',
          'aud': [fields['client_id']],
          'sub': subject,
          'email': 'lea@ecole.test',
          'nonce': nonce,
          'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 600,
          ...lies,
        }),
      }),
      200,
    );
  });

  /// The browser: the user says yes, and it goes back to the app.
  Future<void> open(Uri page) async {
    final asked = page.queryParameters;
    opened.add(asked);
    nonce = asked['nonce'];
    challenge = asked['code_challenge'];
    final back = Uri.parse(asked['redirect_uri']!);
    // somebody else on this computer tries first
    expect((await http.get(back.replace(path: '/'))).statusCode, 404);
    final stranger = back.replace(queryParameters: {'code': 'x', 'state': 'y'});
    expect((await http.get(stranger)).statusCode, 404);
    final browser = http.Request(
      'GET',
      back.replace(
        queryParameters: {
          'state': asked['state'],
          if (isRefused)
            'error': 'access_denied'
          else ...{
            'code': 'code',
            if (asked['client_id'] == 'dynamic_agent_client')
              'client_id': 'oaiapp_1',
          },
        },
      ),
    )..followRedirects = false;
    final shown = await http.Response.fromStream(await browser.send());
    if (shown.headers['location'] case final next?) {
      return open(Uri.parse(next));
    }
    expect(shown.body, contains('reviens dans Ardoise'));
    lastPage = shown.body;
  }

  final opened = <Map<String, String>>[];
  var isRefused = false;
  String? lastPage;
}

void main() {
  late _OpenAi openAi;
  String? safe;
  var now = DateTime(2026, 12, 29);
  ChatGpt account() => ChatGpt(
    read: () async => safe,
    write: (text) async => safe = text,
    client: openAi.client,
    now: () => now,
    pause: Duration.zero,
  );
  setUp(() {
    openAi = _OpenAi();
    safe = null;
    now = DateTime.now();
  });

  test('signs in once, and is known the next time', () async {
    final entered = await account().signIn(open: openAi.open);
    expect((entered.client, entered.email), ('oaiapp_1', 'lea@ecole.test'));
    final first = openAi.opened.single;
    expect(first['client_id'], 'dynamic_agent_client');
    expect(first['agent_name_hint'], 'Ardoise');
    expect(first['ext_agent_host_id'], startsWith('urn:uuid:'));
    expect(
      first['redirect_uri'],
      matches(r'^http://127\.0\.0\.1:\d+/auth/cal'),
    );
    expect(first['code_challenge_method'], 'S256');
    expect(first['resource'], 'https://api.openai.com/v1');
    expect(first['scope'], contains('chatgpt.tokens.use.direct'));
    expect(openAi.asked.single.$2['client_id'], 'oaiapp_1');

    // the app is opened again
    final later = account();
    expect(await later.pass(), {'authorization': 'Bearer passe1'});
    expect((await later.active)!.email, 'lea@ecole.test');
    await later.signIn(open: openAi.open, account: entered);
    final second = openAi.opened.last;
    expect(second['client_id'], 'oaiapp_1');
    expect(second.containsKey('agent_name_hint'), isFalse);
    expect(second['ext_agent_host_id'], first['ext_agent_host_id']);
    expect(second['state'], isNot(first['state']));
    expect(second['id_token_hint'], isNotNull);
    expect(await later.accounts, hasLength(1));
  });

  test(
    'a first code that is refused: once more, with its own client',
    () async {
      var refused = 0;
      openAi.answer = (path, _) => path.endsWith('token') && refused++ == 0
          ? http.Response('{"error":"invalid_grant"}', 400)
          : null;
      var pages = 0;
      final entered = await account().signIn(
        open: (page) {
          pages++;
          return openAi.open(page);
        },
      );
      expect(entered.client, 'oaiapp_1');
      expect(pages, 1, reason: 'it goes on in the same page');
      final [first, second] = openAi.opened;
      expect(first['client_id'], 'dynamic_agent_client');
      expect(second['client_id'], 'oaiapp_1');
      expect(second.containsKey('agent_name_hint'), isFalse);
      expect(second['ext_agent_host_id'], first['ext_agent_host_id']);
      expect(second['redirect_uri'], first['redirect_uri']);
      for (final changes in ['state', 'nonce', 'code_challenge']) {
        expect(second[changes], isNot(first[changes]));
      }
      expect(openAi.lastPage, contains('C’est bon'));

      // twice: it says so, and doesn't go round in circles
      openAi = _OpenAi()
        ..answer = (_, _) => http.Response('{"error":"invalid_grant"}', 400);
      safe = null;
      await expectLater(
        account().signIn(open: openAi.open),
        throwsA(
          isA<ProviderRefusal>().having((e) => '$e', 'said', contains('deux')),
        ),
      );
      expect(openAi.opened, hasLength(2));
      expect(openAi.lastPage, contains('pas connecté'));
    },
  );

  test('a pass is renewed before it ends, once for everybody', () async {
    final chatGpt = account();
    await chatGpt.signIn(open: openAi.open);
    now = now.add(const Duration(minutes: 58));
    final passes = await Future.wait([chatGpt.pass(), chatGpt.pass()]);
    expect(
      passes.map((p) => p['authorization']),
      everyElement('Bearer passe2'),
    );
    final (_, renewed) = openAi.asked.last;
    expect(openAi.asked, hasLength(2));
    expect(renewed['refresh_token'], 'suite1');
    expect(renewed.containsKey('scope'), isFalse);
    expect(safe, contains('suite2'));

    // no network: the connection is still good
    now = now.add(const Duration(hours: 1));
    openAi.answer = (_, _) => http.Response('', 503);
    await expectLater(chatGpt.pass(), throwsA(isA<ProviderAway>()));
    openAi.answer = null;
    expect(await chatGpt.pass(), {'authorization': 'Bearer passe3'});

    // the user cut it in ChatGPT
    now = now.add(const Duration(hours: 1));
    openAi.answer = (_, _) => http.Response('{"error":"invalid_grant"}', 400);
    await expectLater(
      chatGpt.pass(),
      throwsA(
        isA<ProviderRefusal>().having((e) => '$e', 'said', contains('reconn')),
      ),
    );
    expect(safe, isNot(contains('suite')));
    expect(await account().accounts, hasLength(1), reason: 'to sign in again');
  });

  test('what isn’t surely from OpenAI is refused', () async {
    final wrong = <void Function(_OpenAi)>[
      (o) => o.isForged = true,
      (o) => o.algorithm = 'none',
      (o) => o.lies = {'nonce': 'autre'},
      (o) => o.lies = {'iss': 'https://ailleurs.test'},
      (o) => o.lies = {'aud': 'autre'},
      (o) => o.lies = {'exp': 1000},
    ];
    for (final change in wrong) {
      openAi = _OpenAi();
      change(openAi);
      safe = null;
      await expectLater(
        account().signIn(open: openAi.open),
        throwsA(
          isA<ProviderRefusal>().having((e) => '$e', '', contains('pas sûre')),
        ),
      );
      expect(safe, isNot(contains('passe')));
    }
  });

  test('another account doesn’t take the place of the one chosen', () async {
    final chatGpt = account();
    final entered = await chatGpt.signIn(open: openAi.open);
    openAi.subject = 'quelqu’un';
    await expectLater(
      chatGpt.signIn(open: openAi.open, account: entered),
      throwsA(isA<ProviderRefusal>()),
    );
    expect(await chatGpt.pass(), {'authorization': 'Bearer passe1'});
  });

  test('refused, stopped, or without the plan', () async {
    openAi.isRefused = true;
    await expectLater(
      account().signIn(open: openAi.open),
      throwsA(isA<SignInStopped>()),
    );
    openAi.isRefused = false;

    final chatGpt = account();
    await expectLater(
      chatGpt.signIn(open: (_) async => chatGpt.stopSigningIn()),
      throwsA(isA<SignInStopped>()),
    );

    openAi.scope = 'openid email';
    ChatGptAccount? refusing;
    try {
      await chatGpt.signIn(open: openAi.open);
    } on PlanNotShared catch (e) {
      refusing = e.account;
    }
    expect(refusing!.client, 'oaiapp_1');
    await expectLater(chatGpt.pass(), throwsA(isA<ProviderRefusal>()));
    openAi.scope = _OpenAi().scope;
    await chatGpt.signIn(open: openAi.open, account: refusing, asksAgain: true);
    expect(openAi.opened.last['prompt'], 'consent');
    expect(openAi.opened.last['client_id'], 'oaiapp_1');
    expect(await chatGpt.pass(), isNotEmpty);
  });

  test('signing out tells OpenAI', () async {
    final chatGpt = account();
    await chatGpt.signIn(open: openAi.open);
    var tries = 0;
    openAi.answer = (_, _) => tries++ == 0 ? http.Response('', 500) : null;
    expect(await chatGpt.signOut(), isTrue);
    expect(openAi.asked.last.$1, 'revoke');
    expect(openAi.asked.last.$2['token'], 'suite1');
    expect(safe, allOf(isNot(contains('passe')), isNot(contains('suite1'))));

    await chatGpt.signIn(open: openAi.open);
    openAi.answer = (_, _) => http.Response('', 500);
    expect(await chatGpt.signOut(), isFalse);
    expect(safe, isNot(contains('passe')));
  });

  group('a request with the plan', () {
    late ChatGpt chatGpt;
    final bodies = <Map<String, dynamic>>[], passes = <String?>[];
    late List<http.Response> answers;
    setUp(() async {
      bodies.clear();
      passes.clear();
      chatGpt = account();
      await chatGpt.signIn(open: openAi.open);
    });
    ProviderClient client() => ProviderClient(
      Provider.byId('chatgpt')!,
      pass: chatGpt.pass,
      renew: chatGpt.renew,
      client: MockClient((request) async {
        passes.add(request.headers['authorization']);
        if (request.body.isNotEmpty)
          bodies.add(jsonDecode(request.body) as Map<String, dynamic>);
        return answers.removeAt(0);
      }),
    );
    http.Response events(List<Object> events) => http.Response(
      [for (final event in events) 'data: ${jsonEncode(event)}\n\n'].join(),
      200,
    );

    test('has nothing that a plan refuses', () async {
      final done = {
        'type': 'response.completed',
        'response': {
          'usage': {'input_tokens': 9, 'output_tokens': 1},
        },
      };
      answers = [
        http.Response('{"detail":"no"}', 401),
        events([
          {
            'type': 'response.output_item.done',
            'item': {
              'type': 'function_call',
              'namespace': 'ardoise',
              'name': 'joue',
              'call_id': 'c1',
              'arguments': '{"code":"1"}',
            },
          },
          done,
        ]),
        events([done]),
      ];
      final model = Model(client(), 'gpt');
      const tools = [
        ToolSpec(
          name: 'joue',
          description: 'd',
          parameters: {'type': 'object'},
        ),
      ];
      final asked = <Message>[
        {'role': 'system', 'content': 'guide'},
        {'role': 'user', 'content': 'bonjour'},
      ];
      final reply = await model.complete(
        asked,
        tools: tools,
        conversation: 'c',
      );
      expect(passes, ['Bearer passe1', 'Bearer passe2']);
      await model.complete([
        ...asked,
        reply.message,
        {'role': 'tool', 'tool_call_id': 'c1', 'content': 'joué'},
      ], tools: tools);
      final body = bodies[1];
      expect((body['store'], body['stream']), (false, true));
      expect(body['instructions'], 'guide');
      expect((body['tools'] as List).single['type'], 'namespace');
      expect((body['tools'] as List).single['tools'], hasLength(1));
      expect(
        body.keys.toSet().intersection({
          'max_output_tokens', 'metadata', 'temperature', 'top_p', 'user', //
          'previous_response_id', 'truncation', 'prompt_cache_retention',
        }),
        isEmpty,
      );
      final input = bodies.last['input'] as List;
      expect(input.map((item) => item['role']), isNot(contains('system')));
      expect(input[1]['namespace'], 'ardoise');
    });

    test('says when the plan is used up, and doesn’t insist', () async {
      const code = 'subscription_sharing_usage_limit_exceeded';
      answers = [
        http.Response('{"error":{"code":"$code","message":"m"}}', 429),
        events([
          {
            'type': 'response.failed',
            'response': {
              'error': {'code': code, 'message': 'm'},
            },
          },
        ]),
        http.Response(
          '{"error":{"code":"subscription_sharing_usage_unavailable"}}',
          503,
        ),
      ];
      final model = Model(client(), 'gpt');
      for (var i = 0; i < 2; i++) {
        await expectLater(
          model.complete([]),
          throwsA(
            allOf(
              isNot(isA<ProviderAway>()),
              isA<ProviderRefusal>().having(
                (e) => '$e',
                '',
                contains('limite de ton abonn'),
              ),
            ),
          ),
        );
      }
      await expectLater(model.complete([]), throwsA(isA<ProviderAway>()));
    });

    test('says that an account has no plan, whatever the refusal', () async {
      answers = [
        http.Response(
          '{"error":{"code":"subscription_sharing_user_not_eligible"}}',
          403,
        ),
        http.Response('{"detail":"Not allowed."}', 403),
      ];
      while (answers.isNotEmpty) {
        await expectLater(
          Model(client(), 'gpt').answers(),
          throwsA(
            isA<ProviderRefusal>()
                .having((e) => '$e', '', contains('Tu n’as pas d’abonnement'))
                .having((e) => e.isAboutPlan, 'isAboutPlan', isTrue),
          ),
        );
      }
      // the same status of a provider with a key is about something else
      expect(
        ProviderRefusal.of(
          Provider.byId('openrouter')!,
          'no',
          status: 403,
        ).isAboutPlan,
        isFalse,
      );
    });

    test('shows the models of the plan, in their order', () async {
      answers = [
        http.Response(
          jsonEncode({
            'models': [
              {'slug': 'z', 'display_name': 'Zed', 'visibility': 'list'},
              {'slug': 'b', 'display_name': 'B', 'visibility': 'hide'},
              {'slug': 'a', 'display_name': 'A', 'visibility': 'list'},
            ],
          }),
          200,
        ),
      ];
      final models = await client().models();
      expect(models.map((m) => (m.id, m.title)), [('z', 'Zed'), ('a', 'A')]);
    });
  });
}
