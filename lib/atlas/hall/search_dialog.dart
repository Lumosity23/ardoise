import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/files/note_files.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/plain_text.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';

/// Finds a note, a folder or a board by its name.
Future<void> showFileSearch(BuildContext context) => showDialog<void>(
  context: context,
  builder: (dialog) => _SearchDialog(
    onGo: (location, {required isPage}) {
      Navigator.pop(dialog);
      isPage ? context.push(location) : context.go(location);
    },
  ),
);

typedef _Found = ({
  String name,
  String folder,
  IconData icon,
  String location,
  bool isPage,
});

class const _SearchDialog({
  required final void Function(String location, {required bool isPage}) onGo,
}) extends StatefulWidget {
  @override
  State<_SearchDialog> createState() => _SearchDialogState();
}

class _SearchDialogState extends State<_SearchDialog> {
  static const _most = 40;
  final _all = <_Found>[];
  var _isRead = false;
  var _asked = '';

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    final notes = await NoteFiles.notesIn('/');
    final folders = await _foldersIn('');
    if (!mounted) return;
    setState(() {
      _isRead = true;
      _all
        ..addAll([
          for (final folder in folders)
            (
              name: p.basename(folder),
              folder: p.dirname(folder),
              icon: Icons.folder_outlined,
              location: HomeRoutes.browseFilePath(folder),
              isPage: false,
            ),
          for (final note in notes)
            (
              name: p.basename(note),
              folder: p.dirname(note),
              icon: Icons.article_outlined,
              location: RoutePaths.editFilePath(note),
              isPage: true,
            ),
          for (final board in ArdoiseHall.instance.boards)
            (
              name: board.name,
              folder: board.folder,
              icon: Icons.school_outlined,
              location: RoutePaths.board(board.id),
              isPage: true,
            ),
        ])
        ..sort((a, b) => plainText(a.name).compareTo(plainText(b.name)));
    });
  }

  static Future<List<String>> _foldersIn(String path) async {
    final children = await FileManager.getChildrenOfDirectory('$path/');
    return [
      for (final name in children?.directories ?? const <String>[]) ...[
        '$path/$name',
        ...await _foldersIn('$path/$name'),
      ],
    ];
  }

  /// What has every word asked for, in its name or in its folders. What starts
  /// with them comes first.
  List<_Found> get _found {
    final words = plainText(_asked).split(' ').where((word) => word != '');
    if (words.isEmpty) return const [];
    final found = [
      for (final file in _all)
        if (words.every(plainText('${file.folder} ${file.name}').contains))
          file,
    ];
    int rank(_Found file) {
      final name = plainText(file.name);
      return name.startsWith(words.first)
          ? 0
          : name.contains(words.first)
          ? 1
          : 2;
    }

    return [
      for (var i = 0; i < 3; i++)
        for (final file in found)
          if (rank(file) == i) file,
    ].take(_most).toList();
  }

  void _open(_Found file) => widget.onGo(file.location, isPage: file.isPage);

  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context), styles = TextTheme.of(context);
    final found = _found;
    return Dialog(
      alignment: const Alignment(0, -.6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: .min,
          children: [
            Padding(
              padding: const .all(16),
              child: TextField(
                autofocus: true,
                textInputAction: .go,
                decoration: const InputDecoration(
                  hintText: 'Chercher une note ou un cours',
                  prefixIcon: Icon(Icons.search),
                ),
                onChanged: (text) => setState(() => _asked = text),
                onSubmitted: (_) {
                  if (found.isNotEmpty) _open(found.first);
                },
              ),
            ),
            if (_isRead && _asked.trim().isNotEmpty && found.isEmpty)
              Padding(
                padding: const .fromLTRB(16, 4, 16, 24),
                child: Text(
                  'Rien avec ce nom',
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            if (found.isNotEmpty)
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const .fromLTRB(8, 0, 8, 12),
                  itemCount: found.length,
                  itemBuilder: (context, index) {
                    final file = found[index];
                    final hasCourse = CourseColor.courseOf(file.folder) != null;
                    return ListTile(
                      shape: const RoundedRectangleBorder(
                        borderRadius: .all(.circular(10)),
                      ),
                      leading: Icon(
                        file.icon,
                        color: hasCourse
                            ? CourseColor.of(file.folder)
                                  .mark(colors.brightness)
                            : colors.onSurfaceVariant,
                      ),
                      title: Text(
                        file.name,
                        maxLines: 1,
                        overflow: .ellipsis,
                        style: styles.titleSmall,
                      ),
                      subtitle: hasCourse
                          ? Text(
                              file.folder.substring(1).replaceAll('/', ' › '),
                            )
                          : null,
                      onTap: () => _open(file),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
