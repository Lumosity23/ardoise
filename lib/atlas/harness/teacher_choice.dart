import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/chatgpt.dart';
import 'package:saber/atlas/harness/claude_code.dart';
import 'package:saber/atlas/harness/model.dart';
import 'package:saber/atlas/harness/provider.dart';
import 'package:saber/data/prefs.dart';

/// Which model teaches, and who runs it.
@immutable
class const TeacherChoice({
  required final Provider provider,
  required final String model,

  /// Its name for people, if it has another one.
  final String? title,

  /// What the provider says of the model, null when it doesn't.
  final int? context,
  final bool? seesImages,

  /// From how many tokens on a summary takes the place of the conversation.
  final int longest = usualLongest,
}) {
  /// All that was said is read again with each message, for less when the
  /// provider still has it in its cache: longer remembers more and costs more.
  static const usualLongest = 200000;
  static const lengths = {
    100000: 'Courte',
    usualLongest: 'Moyenne',
    400000: 'Longue',
  };

  String get name =>
      title ?? (model.isEmpty ? 'Celui de ton abonnement' : model);

  static TeacherChoice? parse(String text) {
    if (text.isEmpty) return null;
    try {
      final json = jsonDecode(text) as Map<String, dynamic>;
      final provider = Provider.byId(json['provider'] as String);
      if (provider == null) return null;
      return TeacherChoice(
        provider: provider.at(json['url'] as String? ?? provider.url),
        model: json['model'] as String,
        title: json['title'] as String?,
        context: json['context'] as int?,
        seesImages: json['seesImages'] as bool?,
        longest: json['longest'] as int? ?? usualLongest,
      );
    } on Object {
      return null; // of a version that wrote it otherwise
    }
  }

  @override
  String toString() => jsonEncode({
    'provider': provider.id,
    if (provider.asksUrl) 'url': provider.url,
    'model': model,
    'title': ?title,
    'context': ?context,
    'seesImages': ?seesImages,
    'longest': longest,
  });

  TeacherChoice copyWith({bool? seesImages, int? longest}) => TeacherChoice(
    provider: provider,
    model: model,
    title: title,
    context: context,
    seesImages: seesImages ?? this.seesImages,
    longest: longest ?? this.longest,
  );

  @override
  bool operator ==(Object other) =>
      other is TeacherChoice && '$other' == '$this';
  @override
  int get hashCode => '$this'.hashCode;

  Model open({http.Client? client}) => Model(
    clientOf(provider, client: client),
    model,
    seesImages: seesImages,
    context: context,
  );

  /// Somebody who thinks with it: about the board kept in this [folder], or
  /// about one question only. [open] is another way to a model, for the tests.
  Mind think({
    required String system,
    List<Tool> tools = const [],
    Directory? folder,
    Model Function(TeacherChoice choice)? open,
  }) => provider.access == .claudeCode
      ? ClaudeCodeMind(
          system: system,
          tools: tools,
          model: model,
          kept: folder == null ? null : File('${folder.path}/prof-claude.json'),
          folder: _emptyFolder,
          longest: longest,
        )
      : Agent(
          system: system,
          tools: tools,
          model: open?.call(this) ?? this.open(),
          file: folder == null ? null : File('${folder.path}/prof.jsonl'),
          preferred: longest,
        );

  static Future<Directory> _emptyFolder() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/claude-code')
          .create(recursive: true);

  static ProviderClient clientOf(Provider provider, {http.Client? client}) {
    final isChatGpt = provider.access == .chatGpt;
    return ProviderClient(
      provider,
      pass: isChatGpt
          ? chatGpt.pass
          : () async => provider.pass(await TeacherKeys.of(provider)),
      renew: isChatGpt ? chatGpt.renew : null,
      client: client,
    );
  }

  /// The user's ChatGPT account, for the whole app: only one may renew it.
  static ChatGpt chatGpt = ChatGpt(
    read: () => TeacherKeys.read(_chatGptName),
    write: (text) => TeacherKeys.write(_chatGptName, text),
  );
  static const _chatGptName = 'ardoise-chatgpt';

  static TeacherChoice? get current => parse(stows.atlasTeacher.value);
  static set current(TeacherChoice? choice) =>
      stows.atlasTeacher.value = choice == null ? '' : '$choice';
}

/// The keys of the providers, in the safe of the system. They are never in the
/// settings, nor in what is synchronised.
abstract final class TeacherKeys {
  // the other keychain is for apps with a developer account
  static const _safe = FlutterSecureStorage(
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  static String _name(Provider provider) => 'ardoise-prof-${provider.id}';

  static Future<String?> read(String name) => _safe.read(key: name);
  static Future<void> write(String name, String text) =>
      _safe.write(key: name, value: text);

  static Future<String> of(Provider provider) async =>
      await read(_name(provider)) ?? '';

  static Future<void> keep(Provider provider, String key) => key.isEmpty
      ? _safe.delete(key: _name(provider))
      : _safe.write(key: _name(provider), value: key);
}
