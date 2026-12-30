// Un faux modèle, qui récite sa leçon : pour essayer l'app sans rien payer.
import 'dart:convert';
import 'dart:io';

/// faux_prof <dossier du journal> <leçon.json>
///   La leçon : une liste d'outils à appeler ([{"joue": "t.titre('…')"}, {"voir": null}]) et de textes.
Future<void> main(List<String> a) async {
  final recite = jsonDecode(File(a[1]).readAsStringSync()) as List;
  final s = await HttpServer.bind('127.0.0.1', 11434);
  var n = 0, images = 0;
  final log = File('${a[0]}/modele.log').openWrite();
  await for (final r in s) {
    final corps = await utf8.decoder.bind(r).join();
    if (r.method == 'GET') {
      r.response
        ..headers.contentType = ContentType.json
        ..write(
          jsonEncode({
            'data': [
              {'id': 'faux-prof', 'context_length': 200000},
            ],
          }),
        );
      await r.response.close();
      continue;
    }
    final j = jsonDecode(corps) as Map;
    final ms = j['messages'] as List;
    log.writeln('--- appel, ${ms.length} messages, ${corps.length} octets');
    for (final p
        in (ms.last['content'] is List
            ? ms.last['content'] as List
            : [
                {'text': ms.last['content']},
              ])) {
      if (p['image_url'] != null) {
        images++;
        File('${a[0]}/vu$images.png').writeAsBytesSync(
          base64.decode((p['image_url']['url'] as String).split(',').last),
        );
        log.writeln('[image $images]');
      } else {
        final t = '${p['text']}';
        log.writeln(
          '${ms.last['role']}: ${t.length > 1500 ? t.substring(0, 1500) : t}',
        );
      }
    }
    await log.flush();
    Object dit;
    if (j['tools'] == null) {
      dit = 'chimie';
    } else {
      dit = n < recite.length ? recite[n++] as Object : '.';
    }
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final Map delta = dit is String
        ? {'content': dit}
        : {
            'tool_calls': [
              {
                'index': 0,
                'id': 'c$n',
                'function': {
                  'name': (dit as Map).keys.first,
                  'arguments': jsonEncode({'code': ?dit.values.first}),
                },
              },
            ],
          };
    r.response.headers.contentType = ContentType(
      'text',
      'event-stream',
      charset: 'utf-8',
    );
    r.response.write(
      'data: ${jsonEncode({
        'choices': [
          {'delta': delta, 'finish_reason': dit is String ? 'stop' : 'tool_calls'},
        ],
      })}\n\ndata: ${jsonEncode({
        'choices': [],
        'usage': {
          'prompt_tokens': 1000,
          'completion_tokens': 50,
          'prompt_tokens_details': {'cached_tokens': 800},
        },
      })}\n\ndata: [DONE]\n\n',
    );
    await r.response.close();
  }
}
