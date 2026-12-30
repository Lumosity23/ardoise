import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/tabs/open_notes.dart';
import 'package:saber/data/routes.dart';

/// The note that was opened from its card. Such a page grows out of the card and
/// has no address, so the system can't bring it back when it closed the app to
/// make room: it's opened again here, over the page it was opened from.
class const NoteAgain({
  super.key,
  required final GoRouter router,
  required final Widget child,
}) extends StatefulWidget {
  /// The note in use on a page without an address, if there's one.
  static set path(String? path) {
    final state = _state;
    if (state == null || !state.mounted) return;
    // it may be said while the page goes away
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!state.mounted) return;
      state._path.value = path;
      // it's sent to the system after a frame
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  static _NoteAgainState? _state;

  @override
  State<NoteAgain> createState() => _NoteAgainState();
}

class _NoteAgainState extends State<NoteAgain> with RestorationMixin {
  final _path = RestorableStringN(null);

  @override
  String get restorationId => 'note';

  @override
  void initState() {
    super.initState();
    NoteAgain._state = this;
  }

  @override
  void restoreState(RestorationBucket? oldBucket, bool initialRestore) {
    registerForRestoration(_path, 'path');
    final path = _path.value;
    if (path == null || !initialRestore) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _path.value = null; // the page it's on now has an address
      if (!OpenNotes.exists(path)) return;
      widget.router.push(RoutePaths.editFilePath(path));
    });
  }

  @override
  void dispose() {
    if (NoteAgain._state == this) NoteAgain._state = null;
    _path.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
