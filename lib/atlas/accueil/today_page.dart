import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/accueil_view.dart';
import 'package:saber/atlas/accueil/day_page.dart';
import 'package:saber/atlas/accueil/day_timeline.dart';
import 'package:saber/atlas/accueil/todo_slate.dart';
import 'package:saber/atlas/cards/cards.dart';
import 'package:saber/atlas/files/cover_note.dart';
import 'package:saber/atlas/files/file_card.dart';
import 'package:saber/atlas/files/new_button.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/folders.dart';
import 'package:saber/atlas/hall/presence_pill.dart';
import 'package:saber/atlas/hall/search_dialog.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/updates/app_update_card.dart';
import 'package:saber/atlas/updates/app_updates.dart';
import 'package:saber/components/home/syncing_button.dart';
import 'package:saber/components/navbar/responsive_navbar.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/home/browse.dart';

/// The home: the day at the left, and beside it what to do, the courses and
/// the last notes.
class const TodayPage({super.key}) extends StatefulWidget {
  @override
  State<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends State<TodayPage> {
  /// How many of the last notes are shown.
  static const _recent = 8;
  final _selection = FileSelection();
  final _column = GlobalKey();

  /// The last ones known are there at once: the page has its length when one
  /// comes back to it.
  static List<String> _lastNotes = const [];
  List<String> _notes = _lastNotes;
  StreamSubscription<FileOperation>? _writes;

  /// "In 12 minutes" has to stay true.
  late final Timer _minute;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _writes = FileManager.fileWriteStream.stream.listen(
      (_) => unawaited(_readNotes()),
    );
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      _redraw();
      _announce();
      // what is done on the computer doesn't wait for the app to open again
      if (ArdoiseHall.instance.isOnComputer) {
        unawaited(Accueil.instance.refresh());
      }
    });
    AppUpdates.instance.addListener(_announce);
    _lifecycle = AppLifecycleListener(onResume: _refresh);
    ArdoiseHall.instance
      ..addListener(_redraw)
      ..refresh();
    Folders.instance.addListener(_redraw);
    Accueil.instance.addListener(_redraw);
    unawaited(_readNotes());
    unawaited(Folders.instance.read());
    unawaited(CoverNote.convertOld());
    _refresh();
  }

  @override
  void dispose() {
    _writes?.cancel();
    _minute.cancel();
    _lifecycle.dispose();
    ArdoiseHall.instance.removeListener(_redraw);
    Folders.instance.removeListener(_redraw);
    Accueil.instance.removeListener(_redraw);
    AppUpdates.instance.removeListener(_announce);
    _selection.dispose();
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  void _refresh() {
    unawaited(Accueil.instance.refresh());
    unawaited(AppUpdates.instance.check());
  }

  /// A new version is said here only: never over a note or a board.
  var _isAnnouncing = false;
  Future<void> _announce() async {
    if (_isAnnouncing || !mounted || !AppUpdates.instance.isAnnounced) return;
    if (!(ModalRoute.isCurrentOf(context) ?? true)) return;
    _isAnnouncing = true;
    await showAppUpdate(context);
    _isAnnouncing = false;
  }

  Future<void> _readNotes() async {
    final notes = await FileManager.getRecentlyAccessed();
    _lastNotes = notes.take(_recent).toList();
    if (mounted) setState(() => _notes = _lastNotes);
  }

  /// The boards worked on lately, each before the first older note.
  List<(int, Ardoise)> get _boards {
    final boards = [
      for (final board in ArdoiseHall.instance.boards)
        if (board.lastWorked != null) board,
    ]..sort((a, b) => b.lastWorked!.compareTo(a.lastWorked!));
    if (boards.isEmpty) return const [];
    final dates = [
      for (final path in _notes)
        FileManager.lastModified(path + Editor.extension),
    ];
    return [
      for (final board in boards.take(3))
        (
          switch (dates.indexWhere(board.lastWorked!.isAfter)) {
            -1 => dates.length,
            final index => index,
          },
          board,
        ),
    ];
  }

  void _openDay(DateTime day, [CalendarEvent? event]) {
    final box = _column.currentContext?.findRenderObject() as RenderBox?;
    unawaited(
      showDay(
        context,
        day,
        from: box == null ? null : box.localToGlobal(.zero) & box.size,
        event: event,
      ),
    );
  }

  bool get _showsDay => Accueil.instance.shows(.next);

  @override
  Widget build(BuildContext context) {
    final now = Accueil.instance.clock();
    final size = MediaQuery.sizeOf(context);
    final isWide = ResponsiveNavbar.isLargeScreen && size.width >= 520;
    final margin = isWide ? 26.0 : 16.0;
    // a phone lying down has no room for hours from top to bottom, and half a
    // tablet has none for the rest beside them
    final hasColumn = isWide && size.height >= 480 && size.width >= 720;
    final boards = _boards;

    Widget box(Widget child, {double top = 0}) => SliverPadding(
      padding: .fromLTRB(margin, top, margin, 0),
      sliver: SliverToBoxAdapter(child: child),
    );

    final page = SamePlace(
      name: 'accueil',
      builder: (context, controller) => CustomScrollView(
        controller: controller,
        slivers: [
          if (isWide)
            // level with the day, which is under the clock of the tablet
            const SliverSafeArea(
              bottom: false,
              sliver: SliverToBoxAdapter(child: SizedBox(height: 24)),
            )
          else ...[
            const SliverSafeArea(
              bottom: false,
              sliver: SliverToBoxAdapter(child: _PhoneHeader()),
            ),
            if (ArdoiseHall.instance.state == .ready)
              const SliverToBoxAdapter(child: PresencePill(hidesAbsence: true)),
          ],
          if (!hasColumn && _showsDay)
            box(DayCard(now: now, onOpen: ([event]) => _openDay(now, event))),
          if (Accueil.instance.shows(.todo))
            box(
              TodoSlate(
                now: now,
                lastNote: _notes.firstOrNull,
                onExam: (exam) => _openDay(exam.start, exam),
              ),
              top: hasColumn ? 0 : 14,
            ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: Accueil.instance.shows(.todo) || _showsDay && !hasColumn
                  ? 22
                  : 0,
            ),
          ),
          if (Folders.instance.isRead)
            CourseGrid(
              courses: [
                for (final course in Folders.instance.root.folders) course.path,
              ],
              padding: .symmetric(horizontal: margin),
            ),
          if (_notes.isNotEmpty || boards.isNotEmpty) ...[
            box(
              Padding(
                padding: const .only(bottom: 14),
                child: Text(
                  'Reprendre',
                  style: TextTheme.of(context).titleLarge
                      ?.copyWith(fontSize: 20),
                ),
              ),
              top: 4,
            ),
            FileGrid(
              notes: _notes,
              boards: boards,
              selection: _selection,
              showsCourse: true,
              padding: .symmetric(horizontal: margin),
            ),
          ],
          box(const AccueilView(), top: 14),
          const SliverSafeArea(
            top: false,
            sliver: SliverToBoxAdapter(child: SizedBox(height: 88)),
          ),
        ],
      ),
    );

    final home = Scaffold(
      body: !hasColumn || !_showsDay
          ? page
          : Row(
              crossAxisAlignment: .stretch,
              children: [
                SafeArea(
                  right: false,
                  child: Padding(
                    padding: .fromLTRB(margin, 24, 0, 24),
                    child: SizedBox(
                      key: _column,
                      width: DayColumn.width,
                      child: DayColumn(
                        now: now,
                        onOpen: ([event]) => _openDay(now, event),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  // the margin between the two widgets is smaller
                  child: Transform.translate(
                    offset: const Offset(-6, 0),
                    child: page,
                  ),
                ),
              ],
            ),
      floatingActionButtonLocation: .centerFloat,
      floatingActionButton: FilesBottomBar(
        selection: _selection,
        folder: null,
        hasButton: MediaQuery.sizeOf(context).width < 1000 - 236,
      ),
    );
    // the back button lets go of what is chosen before it leaves the app
    return ListenableBuilder(
      listenable: _selection,
      builder: (context, child) => PopScope(
        canPop: _selection.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _selection.clear();
        },
        child: child!,
      ),
      child: home,
    );
  }
}

/// The top of the home on a phone, where nothing is beside the page.
class const _PhoneHeader() extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Padding(
    padding: const .fromLTRB(18, 10, 8, 10),
    child: Row(
      children: [
        Expanded(
          child: Text(
            'Ardoise',
            style: TextTheme.of(context).headlineMedium?.copyWith(fontSize: 24),
          ),
        ),
        IconButton(
          tooltip: 'Chercher',
          onPressed: () => showFileSearch(context),
          icon: const Icon(Icons.search),
        ),
        IconButton(
          tooltip: 'Cartes',
          onPressed: () => context.push(RoutePaths.cards),
          icon: ListenableBuilder(
            listenable: Cards.instance,
            builder: (context, _) => Badge.count(
              count: Cards.instance.due,
              isLabelVisible: Cards.instance.due > 0,
              child: const Icon(Icons.filter_none, size: 21),
            ),
          ),
        ),
        const SyncingButton(),
        if (ArdoiseHall.instance.isPaired &&
            ArdoiseHall.instance.shares(.teacher))
          IconButton(
            tooltip: 'Le prof',
            onPressed: () => context.push(RoutePaths.claude),
            icon: const Icon(Icons.school_outlined),
          ),
      ],
    ),
  );
}

/// The day on a phone: only as high as what there is on it.
class const DayCard({
  super.key,
  required final DateTime now,
  required final void Function([CalendarEvent? event]) onOpen,
}) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Material(
    color: ArdoiseTheme.slate,
    borderRadius: const .all(.circular(16)),
    clipBehavior: .antiAlias,
    child: InkWell(
      onTap: onOpen,
      child: DayList(now: now, onTap: onOpen),
    ),
  );
}
