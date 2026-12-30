import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:saber/atlas/hall/ardoise_hall.dart';

/// Where the new versions of the app come from.
abstract class UpdateSource {
  const new();

  /// Everybody has those of the project's page. A version made for the server
  /// of one person (see `Stows.ardoiseUrl`) has those of that server.
  static UpdateSource get usual => const bool.hasEnvironment('ARDOISE_SERVER')
      ? const ServerUpdates()
      : GitHubUpdates();

  /// What there is to know of the newest version, for [AppUpdate.read]. Null
  /// when this source has nothing for this device.
  Future<Map<String, dynamic>?> newest();

  /// The bytes of the version [json] describes, from the byte [from] on.
  Future<Stream<List<int>>> open(Map<String, dynamic> json, {int from = 0});
}

/// Those that the user's own server has for its Android devices.
class const ServerUpdates() extends UpdateSource {
  @override
  Future<Map<String, dynamic>?> newest() async {
    if (!Platform.isAndroid && !_isTest) return null;
    final hall = ArdoiseHall.instance;
    if (!hall.hasWholeServer) return null;
    return await hall.call('/app/version') as Map<String, dynamic>;
  }

  static final _isTest = Platform.environment.containsKey('FLUTTER_TEST');

  @override
  Future<Stream<List<int>>> open(Map<String, dynamic> json, {int from = 0}) =>
      ArdoiseHall.instance.download('/app/apk/${json['numero']}', from: from);
}

/// Those of the project's page. `version.json` is written beside the files by
/// `scripts/version.py` when they are made. Nothing is sent but the request.
class GitHubUpdates extends UpdateSource {
  new({http.Client? client, String? system, String page = _page})
    : _client = client ?? http.Client(),
      _system = system ?? Platform.operatingSystem,
      _releases = page;

  static const _page = String.fromEnvironment(
    'ARDOISE_VERSIONS',
    defaultValue: 'https://github.com/Lumosity23/ardoise/releases',
  );
  static const _timeout = Duration(seconds: 20);

  final http.Client _client;
  final String _system, _releases;

  @override
  Future<Map<String, dynamic>?> newest() async {
    final http.Response response;
    try {
      response = await _client
          .get(Uri.parse('$_releases/latest/download/version.json'))
          .timeout(_timeout);
    } on Exception {
      throw const ArdoiseOffline();
    }
    if (response.statusCode != 200) {
      throw ArdoiseException('GitHub a répondu ${response.statusCode}');
    }
    final json =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final file = (json['fichiers'] as Map)[_system] as Map<String, dynamic>?;
    return file == null ? null : {...json, ...file};
  }

  @override
  Future<Stream<List<int>>> open(
    Map<String, dynamic> json, {
    int from = 0,
  }) async {
    final request = http.Request(
      'GET',
      Uri.parse('$_releases/download/v${json['nom']}/${json['fichier']}'),
    );
    if (from > 0) request.headers['range'] = 'bytes=$from-';
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(_timeout);
    } on Exception {
      throw const ArdoiseOffline();
    }
    return switch (response.statusCode) {
      200 when from == 0 => response.stream,
      206 when from > 0 => response.stream,
      final code => throw ArdoiseException('GitHub a répondu $code'),
    };
  }
}
