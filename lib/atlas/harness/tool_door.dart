import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:saber/atlas/harness/agent.dart';

/// Lends the tools of a teacher to a program of this computer, with the
/// protocol made for it (https://modelcontextprotocol.io). It's only open
/// during a turn, only from this computer, and only with its password.
class ToolDoor {
  new _(this._server, this.tools) {
    _server.listen((request) => unawaited(_onRequest(request)));
  }

  static Future<ToolDoor> open(List<Tool> tools) async =>
      ToolDoor._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), tools);

  final HttpServer _server;
  final List<Tool> tools;

  static const name = 'ardoise';
  final _password = [
    for (var i = 0; i < 8; i++)
      Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ].join();

  /// A page of a course may take a while to be drawn.
  static const patience = Duration(minutes: 10);

  /// How Claude Code is told where it is. The tools are few and always of use:
  /// it doesn't have to look for them.
  Map<String, Object?> get config => {
    'mcpServers': {
      name: {
        'type': 'http',
        'url': 'http://127.0.0.1:${_server.port}/',
        'headers': {'Authorization': 'Bearer $_password'},
        'timeout': patience.inMilliseconds,
        'alwaysLoad': true,
      },
    },
  };

  Future<void> close() => _server.close(force: true);

  Future<void> _onRequest(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.headers.value('authorization') != 'Bearer $_password') {
        response.statusCode = HttpStatus.unauthorized;
      } else if (request.method != 'POST') {
        // it never speaks first
        response.statusCode = HttpStatus.methodNotAllowed;
      } else {
        final asked = jsonDecode(await utf8.decodeStream(request)) as Map;
        if (asked['id'] == null) {
          response.statusCode = HttpStatus.accepted;
        } else {
          final result = await _answer(asked);
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': asked['id'],
              if (result != null)
                'result': result
              else
                'error': {'code': -32601, 'message': 'Method not found'},
            }),
          );
        }
      }
    } on Object {
      try {
        response.statusCode = HttpStatus.badRequest;
      } on Object {
        // it had already begun to answer
      }
    }
    try {
      await response.close();
    } on Object {
      // nobody listens any more: the turn was stopped
    }
  }

  Future<Object?> _answer(Map<dynamic, dynamic> asked) async {
    final parameters = asked['params'] as Map? ?? const {};
    switch (asked['method']) {
      case 'initialize':
        return {
          'protocolVersion': parameters['protocolVersion'],
          'capabilities': {'tools': <String, Object?>{}},
          'serverInfo': {'name': name, 'version': '1'},
        };
      case 'ping':
        return const <String, Object?>{};
      case 'tools/list':
        return {
          'tools': [
            for (final tool in tools)
              {
                'name': tool.spec.name,
                'description': tool.spec.description,
                'inputSchema': tool.spec.parameters,
              },
          ],
        };
      case 'tools/call':
        final result = await runTool(
          tools,
          '${parameters['name']}',
          () => Map<String, dynamic>.from(
            parameters['arguments'] as Map? ?? const {},
          ),
        );
        return {
          'content': [
            {'type': 'text', 'text': result.text},
            for (final image in result.images)
              {
                'type': 'image',
                'data': base64Encode(image),
                'mimeType': 'image/png',
              },
          ],
        };
      default:
        return null;
    }
  }
}
