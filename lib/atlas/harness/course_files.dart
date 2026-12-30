import 'dart:math';
import 'dart:typed_data';

import 'package:saber/atlas/engine/board_store.dart';
import 'package:saber/atlas/harness/agent.dart';
import 'package:saber/atlas/harness/model.dart';

/// Something in the folder of a course: a note, a PDF, a board.
abstract class CourseDocument {
  /// Short, and always the same for this document.
  String get id;
  String get title;

  /// The folders it's in, inside the course's.
  String get place;

  /// What it is, in a word for the teacher.
  String get kind;

  /// What is typed or printed on each page. Handwriting has no text.
  Future<List<String>> read();

  /// The page as it looks, as a PNG. [page] counts from 1.
  Future<Uint8List> picture(int page);
}

/// The documents of the course of a board, for its teacher. Nothing here can
/// write in them, and nothing outside of the course is in it.
class CourseFiles {
  new({required this.course, required this.documents});

  final String course;

  /// Asked again every time: the student adds some during the lesson.
  final Future<List<CourseDocument>> Function() documents;

  /// The most characters of a reading: everything that's read is sent again
  /// with each message.
  static const mostRead = 14000;
  static const _mostFound = 12;

  Future<CourseDocument> _find(String id) async {
    for (final document in await documents()) {
      if (document.id == id) return document;
    }
    throw BoardRefusal(
      'Pas de document « $id » : « cours » sans rien les donne tous.',
    );
  }

  Future<String> list() async {
    final all = await documents();
    if (all.isEmpty) return '$course : aucun document dans son dossier.';
    all.sort(
      (a, b) => '${a.place}/${a.title}'.toLowerCase().compareTo(
        '${b.place}/${b.title}'.toLowerCase(),
      ),
    );
    return [
      '$course : ${all.length} document${all.length > 1 ? 's' : ''}',
      for (final document in all)
        '  ${document.id}  '
            '${document.place.isEmpty ? '' : '${document.place}/'}'
            '${document.title}  (${document.kind})',
    ].join('\n');
  }

  static String _plain(String text) =>
      BoardStore.idOf(text).replaceAll('-', ' ');

  /// The long ids of a page would be cut: every line apart.
  static String _plainText(String text) =>
      text.split('\n').expand(_pieces).map(_plain).join(' ');

  /// [BoardStore.idOf] keeps 60 letters.
  static Iterable<String> _pieces(String line) sync* {
    var piece = '';
    for (final word in line.split(RegExp(r'\s+'))) {
      if (piece.length + word.length > 50 && piece.isNotEmpty) {
        yield piece;
        piece = '';
      }
      piece = '$piece $word';
    }
    yield piece;
  }

  /// The pages with the most of the words of [query], in [id] or everywhere.
  Future<String> search(String query, {String? id}) async {
    final words = {
      for (final word in _plainText(query).split(' '))
        if (word.length > 4)
          word.replaceFirst(RegExp(r'[sx]$'), '')
        else if (word.length > 1)
          word,
    };
    if (words.isEmpty) throw const BoardRefusal('Chercher quoi ?');
    final found =
        <
          ({
            CourseDocument document,
            int page,
            int words,
            int times,
            String said,
          })
        >[];
    final unread = <String>[];
    for (final document in id == null ? await documents() : [await _find(id)]) {
      final List<String> pages;
      try {
        pages = await document.read();
      } catch (_) {
        unread.add(document.title);
        continue;
      }
      for (final (index, text) in pages.indexed) {
        final plain = _plainText(
          index == 0 ? '${document.title}\n$text' : text,
        );
        final here = words.where(plain.contains).toList();
        if (here.isEmpty) continue;
        found.add((
          document: document,
          page: index + 1,
          words: here.length,
          times: [
            for (final word in here) min(6, word.allMatches(plain).length),
          ].fold(0, (a, b) => a + b),
          said: _bestLine(text, here),
        ));
      }
    }
    final missing = unread.isEmpty
        ? ''
        : '\nIllisibles : ${unread.join(', ')}.';
    if (found.isEmpty) {
      return 'Rien sur « $query ». L’écriture à la main ne se cherche pas : '
          'regarde les pages avec « image ».$missing';
    }
    final most = found.map((hit) => hit.words).reduce(max);
    final best = found.where((hit) => hit.words == most).toList()
      ..sort((a, b) => b.times.compareTo(a.times));
    return [
          '${best.length} page${best.length > 1 ? 's' : ''}'
              '${most < words.length ? ' (pas avec tous les mots)' : ''} :',
          for (final hit in best.take(_mostFound))
            '  ${hit.document.id} p.${hit.page}  ${hit.document.title}'
                '${hit.said.isEmpty ? '' : ' : « ${hit.said} »'}',
          if (best.length > _mostFound)
            '  … et ${best.length - _mostFound} autres : ajoute un mot.',
        ].join('\n') +
        missing;
  }

  static String _bestLine(String text, List<String> words) {
    var best = '', most = 0;
    for (final line in text.split('\n')) {
      final plain = _plainText(line);
      final count = words.where(plain.contains).length;
      if (count > most) (best, most) = (line, count);
    }
    best = best.replaceAll(RegExp(r'\s+'), ' ').trim();
    return best.length > 170 ? '${best.substring(0, 170)}…' : best;
  }

  Future<String> read(String id, {int from = 1, int? to}) async {
    final document = await _find(id);
    final pages = await document.read();
    final last = min(to ?? from, pages.length);
    if (from < 1 || from > pages.length || last < from) {
      throw BoardRefusal('Pages de 1 à ${pages.length}.');
    }
    final text = StringBuffer('${document.title} (${document.kind})');
    for (var page = from; page <= last; page++) {
      final said = pages[page - 1].trim();
      text.write('\n— p. $page sur ${pages.length} —\n');
      final room = mostRead - text.length;
      if (said.length > room) {
        text.write('${said.substring(0, max(0, room))}\n(coupé ici)');
        break;
      }
      text.write(
        said.isEmpty
            ? '(pas de texte : une image ou de l’écriture à la main, '
                  'regarde-la avec « image »)'
            : said,
      );
    }
    return '$text';
  }

  Future<ToolResult> picture(String id, int page) async {
    final document = await _find(id);
    return ToolResult(
      '${document.title}, p. $page',
      images: [await document.picture(page)],
    );
  }

  /// One tool for all of it: each tool is read with every message.
  late final tool = Tool(
    ToolSpec(
      name: 'cours',
      description:
          'Documents of the course « $course ». Nothing: list them. cherche: '
          'pages about these words. id + pages: their text (2 or 3 pages). '
          'id + image: a page as a picture (drawings, handwriting).',
      parameters: const {
        'type': 'object',
        'properties': {
          'cherche': {'type': 'string'},
          'id': {'type': 'string'},
          'pages': {'type': 'string', 'description': '3 or 3-5'},
          'image': {'type': 'integer'},
        },
      },
    ),
    answer,
  );

  Future<ToolResult> answer(Map<String, dynamic> asked) async {
    final id = _orNull(asked['id']), words = _orNull(asked['cherche']);
    if (words != null) return ToolResult(await search(words, id: id));
    if (id == null) return ToolResult(await list());
    if (asked['image'] case final num page when page >= 1) {
      return picture(id, page.toInt());
    }
    final pages = RegExp(r'^(\d+)(?:\s*-\s*(\d+))?$')
        .firstMatch('${asked['pages'] ?? 1}'.trim());
    if (pages == null) throw const BoardRefusal('Pages : « 3 » ou « 3-5 ».');
    return ToolResult(
      await read(
        id,
        from: int.parse(pages[1]!),
        to: int.tryParse(pages[2] ?? ''),
      ),
    );
  }

  /// Models fill in what isn't asked with nothing.
  static String? _orNull(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}
