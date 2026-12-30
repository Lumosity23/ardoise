import 'dart:async';

import 'package:http/http.dart' as http;

/// The slowest network a file is still sent on, in bytes per second.
const _slowest = 25000;

/// Sends [request] and reads the whole answer, however long that takes: the
/// PDF of a course needs minutes on a slow network. A [TimeoutException] says
/// that nothing came for [silence], once the body had the time to leave.
Future<http.Response> sendPatiently(
  http.Client client,
  http.Request request, {
  Duration silence = const Duration(seconds: 60),
}) async {
  final leaving = Duration(
    milliseconds: request.bodyBytes.length * 1000 ~/ _slowest,
  );
  final response = await client.send(request).timeout(silence + leaving);
  return http.Response.fromStream(
    http.StreamedResponse(
      response.stream.timeout(silence),
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    ),
  );
}
