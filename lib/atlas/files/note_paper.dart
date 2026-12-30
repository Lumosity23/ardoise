import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/components/canvas/invert_widget.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/is_this_a_test.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/pages/editor/editor.dart';

/// The picture of the note at [path], or null when there's none.
ImageProvider? pictureOf(String path) {
  final file = FileManager.getFile('$path${Editor.extension}.p');
  if (!file.existsSync()) return null;
  // FileImage reads outside of the time of a test
  return isThisATest
      ? MemoryImage(file.readAsBytesSync())
      : FileImage(file) as ImageProvider;
}

/// A sheet of paper put on the slate: the start of a note, its name and what
/// there is to say about it.
class const NotePaper({
  super.key,
  required final String note,
  required final String detail,
  required final VoidCallback onTap,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final isDark =
        stows.appTheme.value == .dark ||
        stows.appTheme.value == .system &&
            MediaQuery.platformBrightnessOf(context) == .dark;
    final inverts = isDark && stows.editorAutoInvert.value;
    final paper = inverts ? ArdoiseTheme.slatePaper : const Color(0xFFFCFCFA);
    final ink = inverts ? ArdoiseTheme.chalk : const Color(0xFF1F2227);
    final picture = pictureOf(note);
    return Theme(
      data: ArdoiseTheme.of(
        inverts ? .dark : .light,
        Theme.of(context).platform,
      ),
      child: Material(
        color: paper,
        borderRadius: const .all(.circular(8)),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: .stretch,
            children: [
              Expanded(
                child: picture == null
                    ? const DottedPaper(child: SizedBox.expand())
                    : Ink(
                        child: InvertWidget(
                          invert: inverts,
                          child: Image(
                            image: picture,
                            fit: .cover,
                            alignment: .topCenter,
                            errorBuilder: (_, _, _) => const SizedBox.expand(),
                          ),
                        ),
                      ),
              ),
              Padding(
                padding: const .fromLTRB(16, 9, 16, 11),
                child: Row(
                  spacing: 10,
                  children: [
                    Expanded(
                      child: Text(
                        p.basename(note),
                        maxLines: 1,
                        overflow: .ellipsis,
                        style: TextStyle(
                          color: ink,
                          fontSize: 16,
                          height: 1.25,
                          fontWeight: .w600,
                        ),
                      ),
                    ),
                    Text(
                      detail,
                      style: TextStyle(
                        color: ink.withValues(alpha: .7),
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
