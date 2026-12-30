import 'dart:async';

import 'package:flutter/material.dart';
import 'package:saber/atlas/signs/questions.dart';
import 'package:saber/components/canvas/image/editor_image.dart';
import 'package:saber/data/editor/editor_core_info.dart';
import 'package:saber/data/editor/page.dart';

/// Where a text was found: on [page], at [area].
typedef NoteHit = ({int pageIndex, EditorPage page, Rect area});

/// [text] without accents, capitals nor small digits, and for each of its
/// characters its place in [text].
@visibleForTesting
(String, List<int>) plainText(String text) {
  const from = 'àâäáãçéèêëíîïìñóôöòõúùûüýÿ’‘₀₁₂₃₄₅₆₇₈₉\n\t\u00a0\u202f';
  const to = "aaaaaceeeeiiiinooooouuuuyy''0123456789    ";
  final plain = StringBuffer();
  final places = <int>[];
  for (var i = 0; i < text.length; i++) {
    final letter = text[i].toLowerCase();
    final index = from.indexOf(letter);
    final letters = switch (letter) {
      'œ' => 'oe',
      'æ' => 'ae',
      _ => index < 0 ? letter : to[index],
    };
    // several spaces are one
    if (letters == ' ' && (places.isEmpty || plain.toString().endsWith(' '))) {
      continue;
    }
    plain.write(letters);
    for (var j = 0; j < letters.length; j++) {
      places.add(i);
    }
  }
  return (plain.toString(), places);
}

/// Where each [query] begins and ends in [text].
@visibleForTesting
Iterable<(int, int)> placesOf(String query, String text) sync* {
  final sought = plainText(query).$1.trim();
  if (sought.isEmpty) return;
  final (plain, places) = plainText(text);
  for (
    var at = plain.indexOf(sought);
    at >= 0;
    at = plain.indexOf(sought, at + sought.length)
  ) {
    yield (places[at], places[at + sought.length - 1] + 1);
  }
}

/// Finds what is typed in [note], what its PDFs say, the questions that were
/// asked and their answers. Handwriting can't be searched: nobody read it.
Future<List<NoteHit>> findInNote(EditorCoreInfo note, String query) async {
  final hits = <NoteHit>[];
  await Questions.instance.load();
  for (final (index, page) in [...note.pages].indexed) {
    void add(Rect area) => hits.add((pageIndex: index, page: page, area: area));

    if (page.tile == null) {
      final height = note.lineHeight.toDouble();
      final text = page.quill.controller.document.toPlainText();
      for (final (start, _) in placesOf(query, text)) {
        final line = '\n'.allMatches(text.substring(0, start)).length;
        add(
          Rect.fromLTWH(
            height * .5,
            height * (1.2 + line),
            page.size.width - height,
            height,
          ),
        );
      }
    }
    for (final image in [?page.backgroundImage, ...page.images]) {
      if (image is! PdfEditorImage) continue;
      final (:text, :areaOf) = await image.readText();
      final frame = image == page.backgroundImage
          ? Alignment.center.inscribe(
              applyBoxFit(
                image.backgroundFit,
                image.naturalSize,
                page.size,
              ).destination,
              Offset.zero & page.size,
            )
          : image.dstRect;
      for (final (start, end) in placesOf(query, text)) {
        final area = areaOf(start, end);
        add(
          Rect.fromLTRB(
            frame.left + area.left * frame.width,
            frame.top + area.top * frame.height,
            frame.left + area.right * frame.width,
            frame.top + area.bottom * frame.height,
          ),
        );
      }
    }
    for (final stroke in page.strokes) {
      final question = Questions.instance[stroke.id];
      if (question == null || stroke.isEmpty) continue;
      if (placesOf(
        query,
        '${question.text}\n${question.answer ?? ''}',
      ).isEmpty) {
        continue;
      }
      var area = stroke.path.first & Size.zero;
      for (final point in stroke.path) {
        area = area.expandToInclude(point & Size.zero);
      }
      add(area);
    }
  }
  int order(NoteHit a, NoteHit b) => a.pageIndex != b.pageIndex
      ? a.pageIndex.compareTo(b.pageIndex)
      : a.area.top.compareTo(b.area.top);
  return hits..sort(order);
}

/// The place that was found, shown on its page.
class NoteSearchMark extends StatelessWidget {
  const new({super.key, required this.page});
  final EditorPage page;

  static final hit = ValueNotifier<NoteHit?>(null);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: hit,
    builder: (context, hit, _) => hit == null || hit.page != page
        ? const SizedBox.shrink()
        : Stack(
            children: [
              Positioned.fromRect(
                rect: hit.area.inflate(4),
                child: const IgnorePointer(
                  child: DecoratedBox(
                    key: ValueKey('found'),
                    decoration: BoxDecoration(
                      color: Color(0x33FFC400),
                      border: Border.fromBorderSide(
                        BorderSide(color: Color(0xFFDD7A0C), width: 2),
                      ),
                      borderRadius: .all(.circular(6)),
                    ),
                  ),
                ),
              ),
            ],
          ),
  );
}

/// Ctrl+F in a note.
class NoteSearchBar extends StatefulWidget {
  const new({
    super.key,
    required this.note,
    required this.onShow,
    required this.onClose,
  });

  final EditorCoreInfo note;
  final void Function(NoteHit hit) onShow;
  final VoidCallback onClose;

  @override
  State<NoteSearchBar> createState() => _NoteSearchBarState();
}

class _NoteSearchBarState extends State<NoteSearchBar> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  List<NoteHit>? _hits;
  var _index = 0;
  var _turn = 0;

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    // the canvas is being built or thrown away
    scheduleMicrotask(() => NoteSearchMark.hit.value = null);
    super.dispose();
  }

  Future<void> _search() async {
    final turn = ++_turn;
    final query = _query.text;
    final hits = query.trim().isEmpty
        ? null
        : await findInNote(widget.note, query);
    if (!mounted || turn != _turn) return;
    setState(() {
      _hits = hits;
      _index = 0;
    });
    _show();
  }

  void _show() {
    final hit = _hits?.elementAtOrNull(_index);
    NoteSearchMark.hit.value = hit;
    if (hit != null) widget.onShow(hit);
  }

  void _step(int by) {
    final hits = _hits;
    if (hits == null || hits.isEmpty) return;
    setState(() => _index = (_index + by) % hits.length);
    _show();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final hits = _hits;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(.escape): widget.onClose,
        const SingleActivator(.enter, shift: true): () => _step(-1),
      },
      child: Material(
        color: colors.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: colors.outline),
          borderRadius: .circular(14),
        ),
        child: Padding(
          padding: const .only(left: 14, right: 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _query,
                  focusNode: _focus,
                  autofocus: true,
                  textInputAction: .search,
                  decoration: const InputDecoration(
                    hintText: 'Chercher dans cette note',
                    border: InputBorder.none,
                    filled: false,
                  ),
                  onChanged: (_) => _search(),
                  onSubmitted: (_) => _step(1),
                ),
              ),
              if (hits != null)
                Text(
                  hits.isEmpty
                      ? 'Rien trouvé'
                      : '${_index + 1} / ${hits.length}',
                ),
              IconButton(
                tooltip: 'Précédent',
                onPressed: () => _step(-1),
                icon: const Icon(Icons.keyboard_arrow_up),
              ),
              IconButton(
                tooltip: 'Suivant',
                onPressed: () => _step(1),
                icon: const Icon(Icons.keyboard_arrow_down),
              ),
              IconButton(
                tooltip: 'Fermer',
                onPressed: widget.onClose,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
