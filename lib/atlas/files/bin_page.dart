import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:path/path.dart' as p;
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/files/file_actions.dart';
import 'package:saber/atlas/files/note_bin.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/atlas/ui/folder_cover.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/components/canvas/invert_widget.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

/// The notes that were deleted, from any device, and the way back.
class BinPage extends StatefulWidget {
  const new({super.key, this.clock = DateTime.now});

  final DateTime Function() clock;

  @override
  State<BinPage> createState() => _BinPageState();
}

class _BinPageState extends State<BinPage> {
  final _service = AtlasSyncService.instance;
  late final AppLifecycleListener _lifecycle;

  /// Null until they are read.
  List<DeletedNote>? _notes;

  /// Whether the server said which ones the other devices deleted.
  var _isWhole = true, _isAsking = false;
  final _comingBack = <DeletedNote>{};

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onShow: _read);
    unawaited(_read());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Those of this device are here at once, the others when the server says.
  Future<void> _read() async {
    if (_isAsking) return;
    setState(() => _isAsking = true);
    if (_notes == null) {
      final here = await NoteBin.instance.read();
      if (!mounted) return;
      if (here.isNotEmpty) setState(() => _notes = here);
    }
    final (:notes, :isWhole) = await _service.deletedNotes();
    if (!mounted) return;
    setState(() {
      _notes = notes;
      _isWhole = isWhole;
      _isAsking = false;
    });
  }

  Future<void> _restore(List<DeletedNote> notes) async {
    final router = GoRouter.of(context);
    setState(() => _comingBack.addAll(notes));
    await FileActions.restoreNotes(
      ScaffoldMessenger.of(context),
      notes,
      action: (path) => SnackBarAction(
        label: 'Ouvrir',
        onPressed: () => router.push(RoutePaths.editFilePath(path)),
      ),
    );
    if (!mounted) return;
    setState(() => _comingBack.removeAll(notes));
    await _read();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Corbeille'),
      bottom: PreferredSize(
        preferredSize: const .fromHeight(3),
        child: _isAsking && _notes != null
            ? const LinearProgressIndicator(minHeight: 3)
            : const SizedBox(height: 3),
      ),
    ),
    body: DottedPaper(
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: switch (_notes) {
              null => const Center(child: CircularProgressIndicator()),
              [] => PaperMessage(
                icon: Icons.delete_outline,
                text: _isWhole
                    ? 'La corbeille est vide.\n\n'
                          'Une note supprimée reste ici 30 jours.'
                    : 'Rien n’a été supprimé sur cet appareil.\n\n'
                          'Le serveur ne répond pas : les notes supprimées '
                          'ailleurs ne sont pas là.',
              ),
              final notes => _list(context, notes),
            },
          ),
        ),
      ),
    ),
  );

  Widget _list(BuildContext context, List<DeletedNote> notes) {
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    final now = widget.clock();
    final days = <DateTime, List<DeletedNote>>{};
    for (final note in notes) {
      (days[dayOf(note.deletedAt)] ??= []).add(note);
    }
    return ListView(
      padding: const .fromLTRB(16, 16, 16, 40),
      children: [
        Text('Une note supprimée reste ici 30 jours.', style: styles.bodyLarge),
        if (!_isWhole)
          Padding(
            padding: const .only(top: 12),
            child: Row(
              spacing: 10,
              children: [
                Icon(Icons.cloud_off_outlined, size: 20, color: colors.error),
                const Expanded(
                  child: Text(
                    'Le serveur ne répond pas. Voici seulement les notes '
                    'supprimées sur cet appareil.',
                  ),
                ),
              ],
            ),
          ),
        for (final MapEntry(key: day, value: notes) in days.entries) ...[
          Padding(
            padding: const .fromLTRB(4, 24, 0, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(_nameOf(day, now), style: styles.titleLarge),
                ),
                if (notes.length > 1)
                  TextButton(
                    onPressed: _comingBack.isEmpty
                        ? () => _restore(notes)
                        : null,
                    child: const Text('Tout remettre'),
                  ),
              ],
            ),
          ),
          for (final note in notes)
            _DeletedCard(
              key: ValueKey((note.noteId, note.deletedAt, note.path)),
              note: note,
              now: now,
              isComingBack: _comingBack.contains(note),
              onRestore: _comingBack.isEmpty ? () => _restore([note]) : null,
            ),
        ],
      ],
    );
  }

  static String _nameOf(DateTime day, DateTime now) =>
      switch (daysUntil(day, now)) {
        >= 0 => 'Aujourd’hui',
        -1 => 'Hier',
        _ => '${dayName(day)} ${monthName(day)}',
      };
}

class const _DeletedCard({
  super.key,
  required final DeletedNote note,
  required final DateTime now,
  required final bool isComingBack,
  required final VoidCallback? onRestore,
}) extends StatelessWidget {
  String get _left => switch (daysUntil(note.until, now)) {
    <= 0 => 'dernier jour',
    1 => 'encore 1 jour',
    final days => 'encore $days jours',
  };

  @override
  Widget build(BuildContext context) {
    final styles = TextTheme.of(context), colors = ColorScheme.of(context);
    final folder = p.dirname(note.path);
    final place = folder == '/'
        ? 'Hors des cours'
        : folder.substring(1).replaceAll('/', ' › ');
    return PaperCard(
      margin: const .only(bottom: 10),
      padding: const .fromLTRB(12, 10, 12, 10),
      child: Row(
        children: [
          _Picture(note),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(
                  p.basename(note.path),
                  maxLines: 2,
                  overflow: .ellipsis,
                  style: styles.bodyLarge!.copyWith(fontWeight: .w600),
                ),
                const SizedBox(height: 2),
                Row(
                  spacing: 7,
                  children: [
                    if (folder != '/')
                      CourseSwatch(CourseColor.of(folder).cover, size: 13),
                    Flexible(
                      child: Text(
                        place,
                        maxLines: 1,
                        overflow: .ellipsis,
                        style: styles.bodyMedium!.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  _left,
                  style: styles.bodyMedium!.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (isComingBack)
            const Padding(
              padding: .symmetric(horizontal: 32),
              child: SizedBox.square(
                dimension: 22,
                child: CircularProgressIndicator(strokeWidth: 2.5),
              ),
            )
          else
            OutlinedButton(onPressed: onRestore, child: const Text('Remettre')),
        ],
      ),
    );
  }
}

/// What was on its first page, if it's on this device.
class const _Picture(final DeletedNote note) extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = ColorScheme.of(context);
    final isDark = colors.brightness == .dark;
    return Container(
      width: 44,
      height: 58,
      clipBehavior: .antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const .all(.circular(5)),
        border: .all(color: colors.outlineVariant),
      ),
      child: switch (note.picture) {
        null => Icon(
          Icons.description_outlined,
          size: 22,
          color: colors.onSurfaceVariant,
        ),
        final picture => InvertWidget(
          invert: isDark && stows.editorAutoInvert.value,
          child: Image.file(
            picture,
            fit: .cover,
            alignment: .topCenter,
            cacheWidth: 132,
          ),
        ),
      },
    );
  }
}
