import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:saber/atlas/accueil/french_dates.dart';
import 'package:saber/atlas/canvas/sheet_days.dart';
import 'package:saber/atlas/signs/ink_image.dart';
import 'package:saber/atlas/signs/ink_signs.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';

/// The contents of an infinite sheet, on a slate under its button: each day,
/// with its titles. Gives the place to go to.
Future<Offset?> showSheetContents(
  BuildContext context, {
  required SheetDays sheet,
  required Offset under,
}) => showDialog<Offset>(
  context: context,
  barrierColor: Colors.transparent,
  builder: (context) {
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(360.0, screen.width - 24);
    return Stack(
      children: [
        Positioned(
          top: under.dy + 6,
          // under the button, but never out of the window
          left: (under.dx - width + 48).clamp(12, screen.width - width - 12),
          width: width,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: math.max(200, screen.height - under.dy - 24),
            ),
            child: Theme(
              data: ArdoiseTheme.slateTheme(Theme.of(context).platform),
              child: _Contents(sheet),
            ),
          ),
        ),
      ],
    );
  },
);

class const _Contents(final SheetDays sheet) extends StatefulWidget {
  @override
  State<_Contents> createState() => _ContentsState();
}

class _ContentsState extends State<_Contents> {
  late var _days = widget.sheet.days();
  var _isLooking = true;

  @override
  void initState() {
    super.initState();
    unawaited(_findTitles());
  }

  Future<void> _findTitles() async {
    final titles = await widget.sheet.findTitles();
    if (!mounted) return;
    setState(() {
      _days = widget.sheet.days(titles);
      _isLooking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final days = _days;
    final now = DateTime.now();
    final hasTitles = days.any((day) => day.titles.isNotEmpty);
    return Material(
      color: ArdoiseTheme.slate,
      elevation: 8,
      borderRadius: const .all(.circular(16)),
      clipBehavior: .antiAlias,
      child: ListView(
        shrinkWrap: true,
        padding: const .symmetric(vertical: 10),
        children: [
          // the last lesson is the one that is looked for the most
          for (final day in days.reversed) ...[
            _DayRow(day, now),
            for (final title in day.titles) _TitleRow(title),
          ],
          if (days.isEmpty || !hasTitles && !_isLooking)
            Padding(
              padding: const .fromLTRB(20, 10, 20, 10),
              child: Text(
                days.isEmpty
                    ? 'Rien d’écrit encore. Chaque jour de cours arrivera ici.'
                    : 'Écris # devant un titre : il arrive ici.',
                style: const TextStyle(
                  color: ArdoiseTheme.dimChalk,
                  fontSize: 15,
                  height: 1.4,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class const _DayRow(final SheetDay day, final DateTime now)
    extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final year = day.day.year == now.year ? '' : ' ${day.day.year}';
    return InkWell(
      onTap: () => Navigator.pop(context, day.place),
      child: Padding(
        padding: const .symmetric(horizontal: 20, vertical: 12),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Text(
                '${dayName(day.day)} ${monthName(day.day)}$year',
                style: const TextStyle(
                  color: ArdoiseTheme.chalk,
                  fontSize: 17,
                  fontWeight: .w600,
                ),
              ),
            ),
            Text(
              inDays(day.day, now),
              style: const TextStyle(
                color: ArdoiseTheme.dimChalk,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class const _TitleRow(final InkTitle title) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => Navigator.pop(context, title.sign.topLeft),
    child: Padding(
      padding: .fromLTRB(20 + title.level * 14, 7, 20, 7),
      child: Align(
        alignment: .centerLeft,
        child: InkView(
          [for (final stroke in title.strokes) stroke.points],
          color: title.level == 1 ? ArdoiseTheme.chalk : ArdoiseTheme.dimChalk,
          maxHeight: title.level == 1 ? 32 : 26,
          label: 'Titre de niveau ${title.level}',
        ),
      ),
    ),
  );
}
