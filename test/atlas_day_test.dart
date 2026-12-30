import 'package:flutter_test/flutter_test.dart';
import 'package:saber/atlas/accueil/accueil.dart';
import 'package:saber/atlas/accueil/course_match.dart';
import 'package:saber/atlas/accueil/day_events.dart';
import 'package:saber/atlas/accueil/exam_line.dart';
import 'package:saber/atlas/ui/course_color.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/prefs.dart';

import 'utils/test_mock_channel_handlers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupMockPathProvider();
  FlavorConfig.setup();
  final day = DateTime(2027, 1, 7);
  CalendarEvent event(
    String title,
    double from,
    double to, {
    EventKind kind = .course,
    bool allDay = false,
  }) => CalendarEvent(
    id: '$title$from$kind',
    title: title,
    start: day.add(Duration(minutes: (from * 60).round())),
    end: day.add(Duration(minutes: (to * 60).round())),
    kind: kind,
    allDay: allDay,
  );

  test('a day has what is on it, once', () {
    final events = DayEvents.of([
      event('Physique', 13.5, 15.5, kind: .other),
      event('Physique 2', 13.5, 15.5, kind: .exam),
      event('Chimie', 8, 10),
      event('Demain', 32, 34),
      event('Hier', -5, -3),
      event('Zoé', 0, 0, kind: .birthday),
      event('Congé', 0, 24, kind: .other, allDay: true),
    ], day);
    expect(events.timed.map((e) => e.title), ['Chimie', 'Physique 2']);
    expect(events.timed.last.kind, EventKind.exam, reason: 'the one of school');
    expect(events.whole.map((e) => e.title), ['Zoé', 'Congé']);
    DateTime at(int hour) => day.add(Duration(hours: hour));
    expect(events.currentAt(at(9))!.title, 'Chimie');
    expect(events.currentAt(at(11))!.title, 'Physique 2');
    expect(events.currentAt(at(20))!.title, 'Physique 2');
  });

  test('what overlaps is side by side, the rest has the width', () {
    final events = DayEvents.of([
      event('A', 8, 11),
      event('B', 9, 10),
      event('C', 10, 12),
      event('D', 13, 14),
    ], day);
    final scale = DayScale(events, 600);
    expect(scale.lanes, [(0, 2), (1, 2), (1, 2), (0, 1)]);
    for (var i = 1; i < 4; i++) {
      expect(scale.topOf(i), greaterThan(scale.topOf(i - 1)));
    }
    expect(scale.topOf(3) + scale.heightOf(3), lessThan(scale.height));
    // a long day scrolls rather than being too small to be read
    final long = DayScale(DayEvents.of([event('A', 6, 23)], day), 300);
    expect(long.height, greaterThan(600));
  });

  test('a calendar and a folder name the same course differently', () {
    for (final (title, name, isSame) in [
      ('Electromagn. 2', 'Électromagnétisme', true),
      ('Chimie organique et du vivant', 'Chimie', true),
      ('Laboratoire d’électronique', 'Électronique', true),
      ('Électronique', 'Électricité', false),
      ('Physique', 'Ondes et optique', false),
      ('RM', 'RM', true),
      ('RM', 'IA', false),
    ]) {
      expect(isAboutCourse(title, name), isSame, reason: '$title / $name');
    }
  });

  test('a course has the colour that fits it, or the one chosen', () {
    stows.atlasCourseColors.value = [];
    expect(CourseColor.of('/Chimie organique/Labos'), CourseColor.coral);
    expect(CourseColor.of('/Électronique'), isNot(CourseColor.of('/Physique')));
    expect(CourseColor.of('/Zoologie'), CourseColor.of('/Zoologie/Notes'));
    CourseColor.choose('/Chimie organique', .teal);
    expect(CourseColor.of('/Chimie organique/Labos'), CourseColor.teal);
    Accueil.instance.renameCourse('/Chimie organique', '/Chimie');
    expect(CourseColor.of('/Chimie'), CourseColor.teal);
  });

  test('the names of the exams never touch', () {
    const names = [
      'Chimie organique', 'Électromagnétisme', 'Physique', //
      'Électronique', 'RM',
    ];
    for (final width in [460.0, 620.0, 900.0]) {
      for (final days in [
        [14, 25, 27, 29],
        [0, 1, 2, 3, 4],
        [3, 60],
        [40],
        [1, 30, 31, 32, 33],
      ]) {
        final layout = ExamLayout(
          exams: [for (final (i, d) in days.indexed) (names[i], d)],
          now: DateTime(2026, 12, 24),
          width: width,
        );
        for (final row in layout.labels.map((label) => label.$3).toSet()) {
          final places = [
            for (final (text, x, y) in layout.labels)
              if (y == row) (x, x + text.width),
          ]..sort((a, b) => a.$1.compareTo(b.$1));
          expect(places.first.$1, greaterThanOrEqualTo(0));
          expect(places.last.$2, lessThanOrEqualTo(width + 1));
          for (var i = 1; i < places.length; i++) {
            expect(
              places[i].$1,
              greaterThan(places[i - 1].$2),
              reason: '$days in $width',
            );
          }
        }
      }
    }
  });
}
