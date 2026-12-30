import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_to_regexp/path_to_regexp.dart';
import 'package:saber/atlas/prof/teacher_doors.dart';
import 'package:saber/components/theming/adaptive_icon.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/home.dart';

// workaround to assign strings as enum values
abstract class RoutePaths {
  static const home = '$prefixOfHome/:subpage';
  static const edit = '/edit';
  static const login = '/login';
  static const logs = '/logs';

  /// Atlas: `ardoise:///entrer?lien=…`, on the page a phone opens when it scans the
  /// QR code of an atelier.
  static const pairing = '/entrer';

  /// Atlas: a board of the teacher.
  static const boardRoute = '/ardoise';
  static String board([String? id]) => Uri(
    path: boardRoute,
    queryParameters: id == null ? null : {'id': id},
  ).toString();

  /// Atlas: the sessions of the teacher on the server.
  static const claude = '/claude';

  /// Atlas: who teaches on the boards of this device; [id] is the one it's over.
  static const teacherRoute = '/prof';
  static String teacher([String? board, TeacherDoor? door]) => Uri(
    path: teacherRoute,
    queryParameters: board == null && door == null
        ? null
        : {'tableau': ?board, 'par': ?door?.name},
  ).toString();

  /// Atlas: the app shown to somebody who has just installed it.
  static const tour = '/bienvenue';

  /// Atlas: all that the teacher did in one session, or which ones there are.
  static const workRoute = '/prof/suivi';
  static String work([String? session]) => Uri(
    path: workRoute,
    queryParameters: session == null ? null : {'session': session},
  ).toString();

  /// Atlas: [claude] over the board [id]: it's still there afterwards.
  static String claudeOver(String id) =>
      Uri(path: claude, queryParameters: {'tableau': id}).toString();

  /// Atlas: how the user likes to be taught.
  static const soul = '/soul';

  /// Atlas: what Claude is told before it works.
  static const instructions = '/consignes';

  /// Atlas: the user's own server; [link] is the one that authorises this device.
  static const atelierRoute = '/atelier';
  static String atelier([String? link]) => Uri(
    path: atelierRoute,
    queryParameters: link == null ? null : {'lien': link},
  ).toString();

  /// Atlas: the notes that were deleted and can come back.
  static const bin = '/corbeille';

  /// Atlas: the revision cards, and where those of a course are asked.
  static const cards = '/cartes';
  static const reviewRoute = '/cartes/reviser';
  static String review([String? course]) => Uri(
    path: reviewRoute,
    queryParameters: course == null ? null : {'cours': course},
  ).toString();

  /// Atlas: the calendars of the home page, and what is prepared each morning.
  static const agendas = '/agendas';

  /// Atlas: the pen, and what its buttons do.
  static const pen = '/stylet';

  /// Atlas: what the phone reminds the user of.
  static const rappels = '/rappels';

  /// Atlas: where the user stands in a course.
  static const roadbookRoute = '/roadbook';
  static String roadbook(String id) =>
      Uri(path: roadbookRoute, queryParameters: {'id': id}).toString();

  /// Atlas: everything about the course in the folder [path].
  static const courseRoute = '/cours';
  static String course(String path) =>
      Uri(path: courseRoute, queryParameters: {'path': path}).toString();

  /// Atlas: the note at [filePath], where the stroke [strokeId] is.
  static String editAt(String filePath, String strokeId) =>
      '${editFilePath(filePath)}&at=${Uri.encodeQueryComponent(strokeId)}';

  /// Atlas: the infinite sheet at [filePath], where the lesson of [day] is.
  static String editOn(String filePath, DateTime day) => editAt(
    filePath,
    '$dayPrefix${DateTime(day.year, day.month, day.day).toIso8601String()}',
  );
  static const dayPrefix = 'jour:';

  static const prefixOfHome = '/home';

  static String editFilePath(String filePath) {
    return '$edit?path=${Uri.encodeQueryComponent(filePath)}';
  }

  /// Atlas: a new infinite sheet at [filePath].
  static String editNewCanvas(String filePath) =>
      '${editFilePath(filePath)}&layout=canvas';
}

abstract class HomeRoutes {
  static String browseFilePath(String? filePath) {
    var path = routes[1].path;
    if (filePath != '/' && filePath != '' && filePath != null) {
      path += '?path=${Uri.encodeQueryComponent(filePath)}';
    }
    return path;
  }

  static final PathFunction _homeFunction = pathToFunction(RoutePaths.home);

  static final whiteboard = _homeFunction({
    'subpage': HomePage.whiteboardSubpage,
  });

  static List<HomeRoute> get routes => <HomeRoute>[
    HomeRoute._(
      _homeFunction({'subpage': HomePage.recentSubpage}),
      destination: NavigationDestination(
        label: t.home.tabs.home,
        icon: const AdaptiveIcon(
          icon: Icons.home,
          cupertinoIcon: CupertinoIcons.house_fill,
        ),
      ),
    ),
    HomeRoute._(
      _homeFunction({'subpage': HomePage.browseSubpage}),
      destination: NavigationDestination(
        label: t.home.tabs.browse,
        icon: const AdaptiveIcon(
          icon: Icons.folder,
          cupertinoIcon: CupertinoIcons.folder_fill,
        ),
      ),
    ),
    HomeRoute._(
      _homeFunction({'subpage': HomePage.whiteboardSubpage}),
      destination: NavigationDestination(
        label: t.home.tabs.whiteboard,
        icon: const AdaptiveIcon(
          icon: Icons.draw,
          cupertinoIcon: CupertinoIcons.pencil_outline,
        ),
      ),
    ),
    HomeRoute._(
      _homeFunction({'subpage': HomePage.settingsSubpage}),
      destination: NavigationDestination(
        label: t.home.tabs.settings,
        icon: const AdaptiveIcon(
          icon: Icons.settings,
          cupertinoIcon: CupertinoIcons.settings_solid,
        ),
      ),
    ),
  ];
}

class const HomeRoute._(
  final String path, {
  required final NavigationDestination destination,
});
