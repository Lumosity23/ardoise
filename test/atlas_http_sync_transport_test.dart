import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/sync/http_sync_transport.dart';
import 'package:saber/atlas/sync/sync_transport.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  test('push sends the journal in the server format', () async {
    late http.Request seen;
    final transport = HttpSyncTransport(
      session: AtlasSession(baseUrl: 'https://s', accessToken: 'a'),
      client: MockClient((request) async {
        seen = request;
        return _json({
          'created_ops': 1,
          'created_strokes': 1,
          'meta': {
            'title': {'v': 'Maths', 't': 5},
          },
        });
      }),
    );

    final meta = await transport.push(
      'n1',
      PushBatch(
        ops: [
          {
            'id': 'o1',
            't': 7,
            'd': 'tablette',
            'o': 'add',
            's': 's1',
            'g': 'p1',
          },
        ],
        strokes: {
          's1': Uint8List.fromList([1, 2, 3]),
        },
        meta: const {'title': MetaField('Maths', 5)},
      ),
    );

    expect(seen.url.toString(), 'https://s/notes/n1/sync');
    expect(seen.headers['Authorization'], 'Bearer a');
    final body = jsonDecode(seen.body) as Map;
    expect(body['ops'], [
      {
        'id': 'o1',
        'ts': 7,
        'device': 'tablette',
        'kind': 'add',
        'stroke_id': 's1',
        'page_id': 'p1',
      },
    ]);
    expect(body['strokes'], [
      {
        'id': 's1',
        'payload': base64Encode([1, 2, 3]),
      },
    ]);
    expect(meta['title']!.value, 'Maths');
    expect(meta['title']!.timestamp, 5);
  });

  test('the tiles of a canvas travel as UUIDs and come back', () async {
    final uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');
    const tiles = ['t:0:0', 't:0:-1', 't:-7:12', 't:2147483647:-2147483648'];
    late List<dynamic> sent;
    final transport = HttpSyncTransport(
      session: AtlasSession(baseUrl: 'https://s', accessToken: 'a'),
      client: MockClient((request) async {
        if (request.method == 'POST') {
          sent = (jsonDecode(request.body) as Map)['ops'] as List;
          return _json({'meta': <String, dynamic>{}});
        }
        return _json({
          'ops': sent,
          'strokes': <String, dynamic>{},
          'meta': <String, dynamic>{},
          'cursor': 1,
          'has_more': false,
        });
      }),
    );
    await transport.push(
      'n1',
      PushBatch(
        ops: [
          for (final tile in tiles)
            {'id': tile, 't': 1, 'd': 'd', 'o': 'add', 's': 's', 'g': tile},
        ],
      ),
    );
    final ids = {for (final op in sent) op['page_id'] as String};
    expect(ids, hasLength(tiles.length));
    expect(ids, everyElement(matches(uuid)));
    final page = await transport.pull('n1', since: 0);
    expect([for (final op in page.ops) op['g']], tiles);
  });

  test('says which field the server refused', () async {
    final transport = HttpSyncTransport(
      session: AtlasSession(baseUrl: 'https://s', accessToken: 'a'),
      client: MockClient(
        (_) async => _json({
          'detail': [
            {
              'loc': ['body', 'ops', 0],
              'msg': 'bad',
            },
          ],
        }, 422),
      ),
    );
    expect(
      transport.listNotes(),
      throwsA(
        isA<SyncException>().having(
          (e) => e.message,
          'why',
          'body.ops.0 : bad',
        ),
      ),
    );
  });

  test('pull gives the operations back in the journal format', () async {
    final transport = HttpSyncTransport(
      session: AtlasSession(baseUrl: 'https://s', accessToken: 'a'),
      client: MockClient((request) async {
        expect(request.url.queryParameters, {'since': '3', 'limit': '500'});
        return _json({
          'ops': [
            {
              'id': 'o1',
              'ts': 7,
              'device': 'd',
              'kind': 'erase',
              'stroke_id': 's1',
              'page_id': null,
              'sync_seq': 4,
            },
          ],
          'strokes': {
            's1': base64Encode([9]),
          },
          'meta': <String, dynamic>{},
          'cursor': 4,
          'has_more': false,
        });
      }),
    );

    final page = await transport.pull('n1', since: 3);

    expect(page.ops.single, {
      'id': 'o1',
      't': 7,
      'd': 'd',
      'o': 'erase',
      's': 's1',
      'p': 0,
    });
    expect(page.strokes['s1'], [9]);
    expect(page.cursor, 4);
    expect(page.hasMore, isFalse);
  });

  test('an expired token is refreshed once, then the call is repeated', () async {
    final calls = <String>[];
    String? kept;
    final session = AtlasSession(
      baseUrl: 'https://s',
      accessToken: 'old',
      refreshToken: 'r1',
      onTokens: (access, refresh) async => kept = '$access/$refresh',
    );
    final transport = HttpSyncTransport(
      session: session,
      client: MockClient((request) async {
        calls.add(
          '${request.method} ${request.url.path} ${request.headers['Authorization']}',
        );
        if (request.url.path == '/auth/refresh') {
          expect(jsonDecode(request.body), {'refresh_token': 'r1'});
          return _json({
            'access_token': 'new',
            'refresh_token': 'r2',
            'token_type': 'bearer',
          });
        }
        if (request.headers['Authorization'] == 'Bearer old') {
          return _json({'detail': 'Jeton invalide ou expiré.'}, 401);
        }
        return _json({'notes': <dynamic>[]});
      }),
    );

    expect(await transport.listNotes(), isEmpty);
    expect(calls, [
      'GET /notes Bearer old',
      'POST /auth/refresh null',
      'GET /notes Bearer new',
    ]);
    expect(kept, 'new/r2');
  });

  test('every failure reaches the caller as a SyncException', () async {
    HttpSyncTransport with_(MockClient client) => HttpSyncTransport(
      session: AtlasSession(baseUrl: 'https://s', accessToken: 'a'),
      client: client,
    );

    await expectLater(
      with_(MockClient((_) async => throw http.ClientException('coupé')))
          .listNotes(),
      throwsA(isA<SyncException>()),
    );
    await expectLater(
      with_(
        MockClient(
          (_) async => _json({
            'detail': 'Cette note appartient à un autre compte.',
          }, 403),
        ),
      ).push('n', const PushBatch()),
      throwsA(
        isA<SyncException>()
            .having((e) => e.statusCode, 'status', 403)
            .having((e) => e.message, 'message', contains('autre compte')),
      ),
    );
  });

  group('on a slow network', () {
    HttpSyncTransport over(http.Client client) => HttpSyncTransport(
      session: AtlasSession(baseUrl: 'https://s', accessToken: 'a'),
      client: client,
      timeout: const Duration(milliseconds: 100),
    );
    Future<void> wait(int milliseconds) =>
        Future<void>.delayed(Duration(milliseconds: milliseconds));

    test('a large file has the time to leave', () async {
      final transport = over(
        MockClient((_) async {
          await wait(400);
          return _json({});
        }),
      );
      await transport.putAsset('n', 'sha', Uint8List(50000));
      await expectLater(
        transport.putAsset('n', 'sha', Uint8List(10)),
        throwsA(isA<SyncException>()),
      );
    });

    test('a large file is received as long as it keeps coming', () async {
      http.Client sending(int pause) => MockClient.streaming(
        (_, _) async => http.StreamedResponse(() async* {
          for (var i = 0; i < 8; i++) {
            await wait(pause);
            yield [i];
          }
        }(), 200),
      );
      expect(await over(sending(40)).getAsset('n', 'sha'), hasLength(8));
      await expectLater(
        over(sending(400)).getAsset('n', 'sha'),
        throwsA(isA<SyncException>()),
      );
    });
  });

  test('login takes the link of the email or its token', () async {
    final tokens = <String>[];
    final login = AtlasLogin(
      MockClient((request) async {
        tokens.add((jsonDecode(request.body) as Map)['token'] as String);
        return _json({
          'access_token': 'a',
          'refresh_token': 'r',
          'token_type': 'bearer',
        });
      }),
    );

    final session = await login.verify(
      'https://s',
      '  https://app.example/verify?token=abc123  ',
    );
    await login.verify('https://s', 'xyz');

    expect(tokens, ['abc123', 'xyz']);
    expect(session.isLoggedIn, isTrue);
    expect(session.accessToken, 'a');
  });
}
