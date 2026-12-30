import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/signs/ink_image.dart';
import 'package:saber/atlas/ui/dialogs.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';

/// What the user does with a thing to do, wherever it's shown.
abstract final class TodoActions {
  static Accueil get _accueil => Accueil.instance;

  static Future<void> rename(BuildContext context, Todo todo) async {
    final text = await askName(
      context,
      'Renommer',
      'Enregistrer',
      initial: todo.text,
    );
    if (text != null && text != todo.text) _accueil.editTodo(todo, text: text);
  }

  static Future<void> pickDay(BuildContext context, Todo todo) async {
    final now = _accueil.clock();
    final day = await showDatePicker(
      context: context,
      initialDate: todo.due ?? now,
      firstDate: now.subtract(const Duration(days: 365)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day != null) _accueil.editTodo(todo, due: () => day);
  }

  static void remove(BuildContext context, List<Todo> todos) {
    if (todos.isEmpty) return;
    for (final todo in todos) _accueil.deleteTodo(todo);
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            todos.length == 1
                ? 'Retiré de la liste'
                : '${todos.length} lignes effacées',
          ),
          action: SnackBarAction(
            label: 'Annuler',
            onPressed: () {
              for (final todo in todos) _accueil.restoreTodo(todo.id);
            },
          ),
          persist: false,
          duration: const Duration(seconds: 8),
        ),
      );
  }

  /// Shows the line in the note it was written in.
  static void open(BuildContext context, Todo todo) {
    final source = todo.source!;
    if (FileManager.doesFileExist(source.path + Editor.extension)) {
      context.push(RoutePaths.editAt(source.path, source.strokeId));
    } else {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Cette note n’est pas sur cet appareil')),
      );
    }
  }

  static Future<void> showMenu(
    BuildContext context,
    Offset position,
    Todo todo,
  ) => showActions(context, position, [
    if (todo.source != null)
      menuAction(
        'Ouvrir la note',
        Icons.open_in_full,
        () => open(context, todo),
      ),
    menuAction('Renommer', Icons.edit_outlined, () => rename(context, todo)),
    menuAction(
      'Choisir le jour',
      Icons.calendar_today_outlined,
      () => pickDay(context, todo),
    ),
    if (todo.due != null)
      menuAction(
        'Sans jour',
        Icons.event_busy_outlined,
        () => _accueil.editTodo(todo, due: () => null),
      ),
    menuAction(
      todo.isStarred ? 'Pas important' : 'Important',
      todo.isStarred ? Icons.star_outline : Icons.star,
      () => _accueil.editTodo(todo, isStarred: !todo.isStarred),
    ),
    null,
    menuAction(
      'Retirer',
      Icons.delete_outline,
      () => remove(context, [todo]),
      isDangerous: true,
    ),
  ]);

  /// Adds what was typed. A `*` before it makes it important, as in the notes.
  static void add(String typed, {DateTime? due}) {
    final text = typed.trim();
    final isStarred = text.startsWith('*');
    final what = isStarred ? text.substring(1).trim() : text;
    if (what.isNotEmpty) {
      _accueil.addTodo(what, isStarred: isStarred, due: due);
    }
  }
}

/// The things to do, from the notes, the user or the teacher. On paper or on
/// slate: it has the colours of what it's on.
class TodoBlock extends StatefulWidget {
  const new({
    super.key,
    this.folder,
    this.most = 6,
    this.selected,
    this.onSelect,
    this.after = const [],
  });

  /// Only what was written in the notes of this folder.
  final String? folder;

  /// How many are shown before one asks for the others.
  final int most;

  /// The one whose note is shown beside. Without [onSelect], a touch opens it.
  final Todo? selected;
  final void Function(Todo todo)? onSelect;

  /// Lines that aren't the user's, before the field.
  final List<Widget> after;

  /// What's on the list at [now]: what was done today can still be unticked.
  static List<Todo> shownAt(DateTime now, {String? folder}) => [
    for (final todo in Accueil.instance.todos)
      if (folder == null || (todo.source?.path.startsWith('$folder/') ?? false))
        if (!todo.isDone ||
            daysUntil(.fromMillisecondsSinceEpoch(todo.changed), now) == 0)
          todo,
  ];

  @override
  State<TodoBlock> createState() => _TodoBlockState();
}

class _TodoBlockState extends State<TodoBlock> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  var _showsAll = false;

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _add() {
    TodoActions.add(_text.text);
    _text.clear();
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Accueil.instance,
    builder: (context, _) {
      final now = Accueil.instance.clock();
      final todos = TodoBlock.shownAt(now, folder: widget.folder);
      final colors = ColorScheme.of(context);
      return Column(
        crossAxisAlignment: .stretch,
        spacing: 2,
        children: [
          for (final todo in _showsAll ? todos : todos.take(widget.most))
            TodoRow(
              key: ValueKey(todo.id),
              todo: todo,
              now: now,
              isSelected: todo.id == widget.selected?.id,
              onTap: switch (widget.onSelect) {
                final onSelect? => () => onSelect(todo),
                null when todo.source != null => () => TodoActions.open(
                  context,
                  todo,
                ),
                null => () => TodoActions.rename(context, todo),
              },
            ),
          if (todos.length > widget.most)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () => setState(() => _showsAll = !_showsAll),
                child: Text(
                  _showsAll ? 'Voir moins' : 'Voir les ${todos.length}',
                ),
              ),
            ),
          if (widget.folder != null && todos.isEmpty)
            const Text(
              'Dessine une case carrée devant une ligne de tes notes.',
            ),
          ...widget.after,
          if (widget.folder == null)
            TextField(
              controller: _text,
              focusNode: _focus,
              onSubmitted: (_) => _add(),
              textInputAction: .done,
              style: TextStyle(color: colors.onSurface, fontSize: 16),
              decoration: InputDecoration(
                hintText: 'Ajouter…',
                hintStyle: TextStyle(color: colors.onSurfaceVariant),
                filled: false,
                border: InputBorder.none,
                contentPadding: const .symmetric(vertical: 14),
                prefixIconConstraints: const BoxConstraints.tightFor(
                  width: 52,
                  height: 44,
                ),
                prefixIcon: IconButton(
                  tooltip: 'Ajouter',
                  onPressed: _add,
                  icon: Icon(Icons.add, color: colors.onSurfaceVariant),
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// A line of the list: a box to tick, what was written, and where it's from.
class const TodoRow({
  super.key,
  required final Todo todo,
  required final DateTime now,
  required final VoidCallback onTap,
  final bool isSelected = false,

  /// Whether to say where it was written.
  final bool showsSource = true,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final due = todo.isDone ? null : todo.due;
    final isLate = due != null && daysUntil(due, now) < 0;
    final ink = todo.isDone ? colors.outline : colors.onSurface;
    void showMenu(Offset position) =>
        TodoActions.showMenu(context, position, todo);

    final Widget? tag;
    if (due != null) {
      tag = _Tag(
        Icons.calendar_today_outlined,
        isLate ? 'en retard' : inDays(due, now),
        isLate ? colors.error : colors.onSurfaceVariant,
      );
    } else if (todo.source != null && showsSource) {
      tag = _Tag(Icons.article_outlined, 'Note', colors.onSurfaceVariant);
    } else {
      tag = null;
    }

    return Material(
      color: isSelected ? colors.surfaceContainerHigh : Colors.transparent,
      borderRadius: const .all(.circular(10)),
      clipBehavior: .antiAlias,
      child: GestureDetector(
        onSecondaryTapUp: (tap) => showMenu(tap.globalPosition),
        onLongPressStart: (press) => showMenu(press.globalPosition),
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const .fromLTRB(4, 6, 10, 6),
            child: Row(
              children: [
                DrawnBox(
                  isTicked: todo.isDone,
                  color: ink,
                  label: todo.text,
                  onChanged: (isDone) =>
                      Accueil.instance.editTodo(todo, isDone: isDone),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _WithDetails(
                    details: [?tag],
                    // Their own handwriting, unless they typed something else.
                    child:
                        !todo.hasOwnText &&
                            (todo.source?.ink.isNotEmpty ?? false)
                        ? InkView(
                            todo.source!.strokes,
                            color: ink,
                            maxHeight: 34,
                            label: todo.text,
                          )
                        : Text(
                            todo.text,
                            maxLines: 3,
                            overflow: .ellipsis,
                            style: TextStyle(
                              color: ink,
                              fontSize: 16,
                              height: 1.35,
                              decoration: todo.isDone ? .lineThrough : null,
                            ),
                          ),
                  ),
                ),
                if (todo.isStarred)
                  Padding(
                    padding: const .symmetric(horizontal: 6),
                    child: Icon(
                      Icons.star_rounded,
                      size: 20,
                      color: colors.tertiary,
                      semanticLabel: 'Important',
                    ),
                  ),
                Builder(
                  builder: (context) => IconButton(
                    tooltip: 'Modifier',
                    iconSize: 18,
                    color: colors.onSurfaceVariant,
                    constraints: const BoxConstraints.tightFor(
                      width: 32,
                      height: 40,
                    ),
                    padding: .zero,
                    style: const ButtonStyle(tapTargetSize: .shrinkWrap),
                    onPressed: () => showMenu(underneath(context)),
                    icon: const Icon(Icons.more_horiz),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What a line says, and a word or two about it: beside, or underneath where
/// that would leave it no room.
class const _WithDetails({
  required final List<Widget> details,
  required final Widget child,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, room) {
      final letters = MediaQuery.textScalerOf(context).scale(1);
      if (details.isEmpty) return Align(alignment: .centerLeft, child: child);
      if (room.maxWidth < 250 * letters) {
        return Column(
          crossAxisAlignment: .start,
          mainAxisSize: .min,
          spacing: 2,
          children: [
            child,
            Wrap(spacing: 8, runSpacing: 2, children: details),
          ],
        );
      }
      return Row(
        spacing: 10,
        children: [
          Expanded(
            child: Align(alignment: .centerLeft, child: child),
          ),
          ...details,
        ],
      );
    },
  );
}

class const _Tag(final IconData icon, final String text, final Color color)
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: .min,
    spacing: 7,
    children: [
      Icon(icon, size: 15, color: color),
      // with large letters, it may not hold on one line
      Flexible(
        child: Text(text, style: TextStyle(color: color, fontSize: 14)),
      ),
    ],
  );
}

/// A line of the list that isn't a thing to do yet: something to prepare, or
/// cards to go over again.
class const SlateRow({
  super.key,
  required final IconData icon,
  required final Color iconColor,
  required final String title,
  required final String detail,
  required final VoidCallback onTap,
  final Widget? action,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    return Material(
      type: .transparency,
      child: InkWell(
        borderRadius: const .all(.circular(10)),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          padding: const .fromLTRB(4, 6, 10, 6),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                child: Icon(icon, size: 20, color: iconColor),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: _WithDetails(
                  details: [
                    Text(
                      detail,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 14,
                      ),
                    ),
                  ],
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: .ellipsis,
                    style: TextStyle(color: colors.onSurface, fontSize: 16),
                  ),
                ),
              ),
              action ?? const SizedBox(width: 10),
            ],
          ),
        ),
      ),
    );
  }
}

/// A box as one draws it by hand.
class const DrawnBox({
  super.key,
  required final bool isTicked,
  required final Color color,
  required final String label,
  required final void Function(bool isTicked) onChanged,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Semantics(
    checked: isTicked,
    label: label,
    child: InkResponse(
      radius: 24,
      onTap: () => onChanged(!isTicked),
      child: SizedBox.square(
        dimension: 44,
        child: Center(
          child: CustomPaint(
            size: const Size.square(22),
            painter: _BoxPainter(isTicked, color),
          ),
        ),
      ),
    ),
  );
}

class const _BoxPainter(final bool isTicked, final Color color)
    extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final line = Paint()
      ..color = color
      ..style = .stroke
      ..strokeWidth = 2
      ..strokeCap = .round
      ..strokeJoin = .round;
    canvas.drawPath(
      Path()
        ..moveTo(3.4, 3)
        ..quadraticBezierTo(3, 12, 3.6, 21)
        ..quadraticBezierTo(12, 20.4, 20.8, 20.8)
        ..quadraticBezierTo(21.3, 12, 20.7, 3.2)
        ..quadraticBezierTo(12, 2.7, 2.8, 3.4),
      line,
    );
    if (!isTicked) return;
    canvas.drawPath(
      Path()
        ..moveTo(7, 12.4)
        ..quadraticBezierTo(9.4, 14.6, 10.8, 17)
        ..quadraticBezierTo(14.6, 9, 22.6, 2.4),
      line..strokeWidth = 2.6,
    );
  }

  @override
  bool shouldRepaint(_BoxPainter old) =>
      old.isTicked != isTicked || old.color != color;
}
