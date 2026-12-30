import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/presence_pill.dart';
import 'package:saber/data/flavor_config.dart';

void main() {
  FlavorConfig.setup();

  testWidgets('follows the teacher, and leads to the page that calls them', (
    tester,
  ) async {
    var answer = <String, Object?>{
      'etat': 'attend',
      'phrase': '',
      'id': 'ohm',
      'seance': 'Électronique',
    };
    var online = true;
    final before = ArdoiseHall.instance;
    addTearDown(() => ArdoiseHall.instance = before);
    ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient((request) async {
        expect(request.url.path, '/presence');
        if (!online) return http.Response('', 502);
        return http.Response.bytes(utf8.encode(jsonEncode(answer)), 200);
      }),
    );
    String? opened;
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: PresencePill()),
        ),
        GoRoute(
          path: '/claude',
          builder: (_, state) {
            opened = state.uri.toString();
            return const Scaffold();
          },
        ),
        GoRoute(
          path: '/ardoise',
          builder: (_, state) {
            opened = state.uri.toString();
            return const Scaffold();
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.textContaining('Claude est prêt'), findsOneWidget);
    expect(find.textContaining('Électronique'), findsOneWidget);

    answer = {...answer, 'etat': 'prepare', 'phrase': 'Claude dessine'};
    await tester.pump(PresencePill.interval);
    await tester.pumpAndSettle();
    expect(find.textContaining('Claude dessine'), findsOneWidget);

    await tester.tap(find.byType(InkWell));
    await tester.pumpAndSettle();
    expect(opened, contains('ohm'));
    router.pop();
    await tester.pumpAndSettle();

    answer = {...answer, 'etat': 'absent', 'phrase': ''};
    await tester.pump(PresencePill.interval);
    await tester.pumpAndSettle();
    expect(find.textContaining('n’est pas là'), findsOneWidget);
    await tester.tap(find.byType(InkWell));
    await tester.pumpAndSettle();
    expect(Uri.decodeFull(opened!), contains('/claude'));
    router.pop();
    await tester.pumpAndSettle();

    online = false;
    await tester.pump(PresencePill.interval);
    await tester.pumpAndSettle();
    expect(find.byType(InkWell), findsNothing, reason: 'nobody can tell');
  });
}
