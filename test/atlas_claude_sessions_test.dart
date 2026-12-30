import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/prof/claude_sessions_page.dart';
import 'package:saber/data/flavor_config.dart';

void main() {
  FlavorConfig.setup();

  testWidgets('launches, follows, closes and deletes a session', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var state = 'absent';
    var sessions = <Map<String, Object?>>[];
    final asked = <String>[];
    final before = ArdoiseHall.instance;
    addTearDown(() => ArdoiseHall.instance = before);
    ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient((request) async {
        final path = request.url.path;
        if (request.method == 'POST') asked.add('$path ${request.body}');
        switch (path) {
          case '/claude/sessions':
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'presence': {'etat': state, 'id': 'ohm', 'seance': 'Élec'},
                  'branche': true,
                  'connecte': true,
                  'sessions': sessions,
                }),
              ),
              200,
            );
          case '/claude/modeles':
            return http.Response.bytes(
              utf8.encode(
                jsonEncode([
                  {'valeur': 'opus', 'nom': 'Opus 5.6', 'ancien': false},
                  {'valeur': 'haiku', 'nom': 'Haiku 5.5', 'ancien': false},
                  {
                    'valeur': 'claude-opus-5-5',
                    'nom': 'Opus 5.5',
                    'ancien': true,
                  },
                ]),
              ),
              200,
            );
          case '/hall/donnees':
            return http.Response('', 502);
          case '/claude/lancer':
            await Future<void>.delayed(const Duration(milliseconds: 300));
            sessions = [
              {
                'cours': 'ohm',
                'marche': true,
                'depuis': DateTime.now()
                    .subtract(const Duration(seconds: 5))
                    .millisecondsSinceEpoch,
                'modele': 'Haiku',
              },
            ];
          case '/claude/fermer':
            sessions = [
              {...sessions.single, 'marche': false, 'depuis': null},
            ];
            state = 'absent';
          case '/claude/supprimer':
            sessions = [];
        }
        return http.Response('{}', 200);
      }),
    );
    final router = GoRouter(
      initialLocation: '/claude',
      routes: [
        GoRoute(path: '/claude', builder: (_, _) => const ClaudeSessionsPage()),
        GoRoute(path: '/ardoise', builder: (_, _) => const Text('tableau')),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Aucune session'), findsOneWidget);

    // nothing starts before a model is chosen
    await tester.tap(find.text('Lancer sur « Élec »'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('Quel modèle ?'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(asked.where((request) => request.contains('lancer')), isEmpty);

    await tester.tap(find.text('Lancer sur « Élec »'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('Opus 5.5'), findsNothing);
    await tester.tap(find.text('Haiku 5.5'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Je démarre la session…'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(asked, [
      startsWith('/hall/action'),
      '/claude/lancer {"modele":"haiku"}',
    ]);
    expect(find.textContaining('Claude arrive'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Haiku'), findsOneWidget);

    state = 'attend';
    sessions = [
      {
        ...sessions.single,
        'utilise': 60400,
        'taille': 200000,
        'modele': 'Haiku 5.5',
      },
    ];
    await tester.pump(ClaudeSessionsPage.interval);
    await tester.pump();
    expect(find.text('Prêt, il t’écoute'), findsOneWidget);
    expect(find.text('Haiku 5.5'), findsOneWidget);
    expect(find.textContaining('Ouverte depuis'), findsOneWidget);
    expect(find.textContaining('30 %'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(find.text('Fermée'), findsOneWidget);

    // it goes on with the model it has, or begins again with another one
    await tester.tap(find.text('Reprendre'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Quel modèle ?'), findsNothing);
    state = 'attend';
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(asked.last, '/claude/lancer {}');
    await tester.tap(find.text('Repartir de zéro'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    await tester.tap(find.widgetWithText(FilledButton, 'Nouvelle session'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    await tester.tap(find.text('Versions d’avant'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    await tester.tap(find.text('Opus 5.5'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(asked.last, '/claude/relancer {"modele":"claude-opus-5-5"}');
    await tester.tap(find.text('Fermer'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));

    await tester.tap(find.byTooltip('Supprimer'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    await tester.tap(find.widgetWithText(FilledButton, 'Supprimer'));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    expect(asked.last, contains('ohm'));
    expect(find.textContaining('Aucune session'), findsOneWidget);
  });

  testWidgets('says when the teacher listens from elsewhere', (tester) async {
    final before = ArdoiseHall.instance;
    addTearDown(() => ArdoiseHall.instance = before);
    ArdoiseHall.instance = ArdoiseHall(
      readCookie: () async => 'k=1',
      client: MockClient(
        (request) async => http.Response(
          jsonEncode({
            'presence': {'etat': 'attend', 'id': 'ohm', 'seance': 'Elec'},
            'branche': true,
            'connecte': true,
            'sessions': <Object>[],
          }),
          request.url.path == '/claude/sessions' ? 200 : 502,
        ),
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: ClaudeSessionsPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('ouverte ailleurs'), findsOneWidget);
  });
}
