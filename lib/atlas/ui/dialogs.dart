import 'dart:async';

import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/folder_cover.dart';

/// Asks for a name. [refuse] says why one can't be used, or null.
Future<String?> askName(
  BuildContext context,
  String title,
  String action, {
  String initial = '',
  String? Function(String name)? refuse,
}) => showDialog<String>(
  context: context,
  builder: (_) => _NameDialog(title, action, initial, refuse),
);

class const _NameDialog(
  final String title,
  final String action,
  final String initial,
  final String? Function(String name)? refuse,
) extends StatefulWidget {
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial)
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial.length,
    );
  String? _problem;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final problem = name == widget.initial ? null : widget.refuse?.call(name);
    if (problem != null) return setState(() => _problem = problem);
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 340,
      child: TextField(
        controller: _name,
        autofocus: true,
        maxLength: 80,
        decoration: InputDecoration(
          hintText: 'Nom',
          counterText: '',
          errorText: _problem,
        ),
        onChanged: (_) {
          if (_problem != null) setState(() => _problem = null);
        },
        onSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.action)),
    ],
  );
}

/// Asks before something that can't be undone.
Future<bool> confirmDelete(
  BuildContext context,
  String title,
  String explanation,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) {
        final colors = ColorScheme.of(context);
        return AlertDialog(
          title: Text(title),
          content: SizedBox(width: 340, child: Text(explanation)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuler'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Supprimer'),
            ),
          ],
        );
      },
    ) ??
    false;

/// Lets the user choose one of their folders. `/` is none of them.
Future<String?> pickFolder(
  BuildContext context,
  String title, {
  required String current,
}) async {
  if (!Folders.instance.isRead) await Folders.instance.read();
  if (!context.mounted) return null;
  return showDialog<String>(
    context: context,
    builder: (context) => _FolderDialog(title, current),
  );
}

class const _FolderDialog(final String title, final String current)
    extends StatelessWidget {
  Iterable<Widget> _rows(
    BuildContext context,
    FolderNode node,
    int depth,
  ) sync* {
    final colors = ColorScheme.of(context);
    final path = node.path.isEmpty ? '/' : node.path;
    final isHere = path == current;
    yield InkWell(
      borderRadius: const .all(.circular(10)),
      onTap: isHere ? null : () => Navigator.pop(context, path),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: .only(left: 12 + 22.0 * (depth - 1).clamp(0, 9), right: 12),
        child: Row(
          spacing: 12,
          children: [
            if (depth == 1)
              CourseSwatch(CourseColor.of(path).cover)
            else
              Icon(
                depth == 0 ? Icons.home_outlined : Icons.folder_outlined,
                size: 18,
                color: depth == 0
                    ? colors.onSurfaceVariant
                    : CourseColor.of(path).mark(colors.brightness),
              ),
            Expanded(
              child: Text(
                depth == 0 ? 'Hors des cours' : node.name,
                maxLines: 1,
                overflow: .ellipsis,
                style: TextTheme.of(context).bodyLarge?.copyWith(
                  fontWeight: depth <= 1 ? .w600 : null,
                  color: isHere ? colors.onSurfaceVariant : null,
                ),
              ),
            ),
            if (isHere)
              Text('ici', style: TextStyle(color: colors.onSurfaceVariant)),
          ],
        ),
      ),
    );
    for (final folder in node.folders) {
      yield* _rows(context, folder, depth + 1);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(title),
    contentPadding: const .fromLTRB(12, 16, 12, 0),
    content: SizedBox(
      width: 360,
      child: ListView(
        shrinkWrap: true,
        children: [..._rows(context, Folders.instance.root, 0)],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annuler'),
      ),
    ],
  );
}

/// One thing that can be done, in a menu.
typedef MenuAction = ({
  String label,
  IconData icon,
  VoidCallback run,
  bool isDangerous,
});

MenuAction menuAction(
  String label,
  IconData icon,
  VoidCallback run, {
  bool isDangerous = false,
}) => (label: label, icon: icon, run: run, isDangerous: isDangerous);

/// Shows what can be done at a [position] of the screen. A null separates.
Future<void> showActions(
  BuildContext context,
  Offset position,
  List<MenuAction?> actions,
) async {
  final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
  final at = overlay.globalToLocal(position);
  final colors = ColorScheme.of(context);
  final chosen = await showMenu<VoidCallback>(
    context: context,
    color: colors.surfaceContainer,
    elevation: 3,
    shape: RoundedRectangleBorder(
      borderRadius: const .all(.circular(14)),
      side: BorderSide(color: colors.outlineVariant),
    ),
    position: RelativeRect.fromLTRB(
      at.dx,
      at.dy,
      overlay.size.width - at.dx,
      overlay.size.height - at.dy,
    ),
    items: [
      for (final action in actions)
        if (action == null)
          const PopupMenuDivider(height: 9)
        else
          PopupMenuItem(
            value: action.run,
            height: 44,
            child: IconTheme.merge(
              data: IconThemeData(
                size: 20,
                color: action.isDangerous
                    ? colors.error
                    : colors.onSurfaceVariant,
              ),
              child: Row(
                spacing: 14,
                children: [
                  Icon(action.icon),
                  Flexible(
                    child: Text(
                      action.label,
                      style: action.isDangerous
                          ? TextStyle(color: colors.error)
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
    ],
  );
  chosen?.call();
}

/// The place under a button, for the menu it opens.
Offset underneath(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(box.size.bottomLeft(Offset.zero));
}

/// Runs what may take a while: a slate says so, and nothing else can be
/// touched until it's done.
Future<T> showingWork<T>(
  BuildContext context,
  String label,
  Future<T> Function(ValueNotifier<String> label) work,
) async {
  final text = ValueNotifier(label);
  final entry = OverlayEntry(builder: (context) => _Working(text));
  // also when there's no page yet around the context
  Navigator.of(context, rootNavigator: true).overlay!.insert(entry);
  try {
    return await work(text);
  } finally {
    entry
      ..remove()
      ..dispose();
    text.dispose();
  }
}

class const _Working(final ValueNotifier<String> label) extends StatefulWidget {
  @override
  State<_Working> createState() => _WorkingState();
}

class _WorkingState extends State<_Working> {
  var _isLong = false;
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    // most are done before there's anything to say
    _timer = Timer(
      const Duration(milliseconds: 250),
      () => setState(() => _isLong = true),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      const ModalBarrier(dismissible: false),
      if (_isLong)
        Align(
          alignment: const Alignment(0, .86),
          child: Material(
            color: ArdoiseTheme.slate,
            borderRadius: const .all(.circular(14)),
            child: Padding(
              padding: const .symmetric(horizontal: 20, vertical: 14),
              child: Row(
                mainAxisSize: .min,
                spacing: 14,
                children: [
                  const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: ArdoiseTheme.chalk,
                    ),
                  ),
                  Flexible(
                    child: ValueListenableBuilder(
                      valueListenable: widget.label,
                      builder: (context, label, _) => Text(
                        label,
                        style: const TextStyle(color: ArdoiseTheme.chalk),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
    ],
  );
}

/// Lets the user choose the colour of the course at [path], the same on every
/// device.
Future<void> showCourseColors(BuildContext context, String path) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(path.substring(path.lastIndexOf('/') + 1)),
        content: SizedBox(
          width: 280,
          child: Wrap(
            alignment: .center,
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final color in CourseColor.values)
                IconButton(
                  tooltip: color.label,
                  isSelected: color == CourseColor.of(path),
                  onPressed: () {
                    Accueil.instance.chooseColor(path, color);
                    Navigator.pop(context);
                  },
                  icon: CircleAvatar(
                    radius: 24,
                    backgroundColor: color.cover,
                    child: color == CourseColor.of(path)
                        ? const Icon(Icons.check, color: ArdoiseTheme.chalk)
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
