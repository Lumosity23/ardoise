import 'dart:async';
import 'dart:io';

import 'package:args/args.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sharing_intent/flutter_sharing_intent.dart';
import 'package:flutter_sharing_intent/model/sharing_file.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path_to_regexp/path_to_regexp.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:printing/printing.dart';
import 'package:saber/atlas/accueil/agendas_page.dart';
import 'package:saber/atlas/accueil/course_page.dart';
import 'package:saber/atlas/accueil/day_page.dart';
import 'package:saber/atlas/accueil/roadbook_page.dart';
import 'package:saber/atlas/accueil/tour_page.dart';
import 'package:saber/atlas/atelier/atelier_page.dart';
import 'package:saber/atlas/atelier/host/atelier_host.dart';
import 'package:saber/atlas/atelier/host/background.dart';
import 'package:saber/atlas/atelier/host/host_page.dart';
import 'package:saber/atlas/atelier/host/only_one.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/cards/cards_page.dart';
import 'package:saber/atlas/cards/review_page.dart';
import 'package:saber/atlas/files/bin_page.dart';
import 'package:saber/atlas/files/file_actions.dart';
import 'package:saber/atlas/harness/teachers.dart';
import 'package:saber/atlas/identity.dart';
import 'package:saber/atlas/pen/pen_page.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/prof/ardoise_page.dart';
import 'package:saber/atlas/prof/board_copies.dart';
import 'package:saber/atlas/prof/claude_sessions_page.dart';
import 'package:saber/atlas/prof/instructions_page.dart';
import 'package:saber/atlas/prof/soul_page.dart';
import 'package:saber/atlas/prof/teacher_doors.dart';
import 'package:saber/atlas/prof/teacher_page.dart';
import 'package:saber/atlas/prof/work_page.dart';
import 'package:saber/atlas/rappels/rappels.dart';
import 'package:saber/atlas/rappels/rappels_page.dart';
import 'package:saber/atlas/sync/atlas_sync_service.dart';
import 'package:saber/atlas/tabs/notes_page.dart';
import 'package:saber/components/canvas/pencil_shader.dart';
import 'package:saber/components/theming/dynamic_material_app.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/flavor_config.dart';
import 'package:saber/data/nextcloud/nc_http_overrides.dart';
import 'package:saber/data/nextcloud/saber_syncer.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/sentry/sentry_init.dart';
import 'package:saber/data/tools/stroke_properties.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';
import 'package:saber/pages/home/home.dart';
import 'package:saber/pages/logs.dart';
import 'package:saber/pages/user/login.dart';
import 'package:window_manager/window_manager.dart';
import 'package:worker_manager/worker_manager.dart';
import 'package:workmanager/workmanager.dart';
import 'package:yaru/yaru.dart';

Future<void> main(List<String> args) async {
  /// To set the flavor config e.g. for the Play Store, use:
  /// flutter build \
  ///   --dart-define=FLAVOR="Google Play" \
  ///   --dart-define=APP_STORE="Google Play" \
  ///   --dart-define=UPDATE_CHECK="false"
  FlavorConfig.setupFromEnvironment();

  await initSentry(() => appRunner(args));
}

Future<void> appRunner(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final parser = ArgParser(allowTrailingOptions: true)
    ..addFlag('verbose', abbr: 'v', negatable: false)
    ..addFlag('arriere-plan', negatable: false); // Atlas: see Background
  final parsedArgs = parser.parse(args);

  Logger.root.level = (kDebugMode || parsedArgs.flag('verbose'))
      ? Level.INFO
      : Level.WARNING;
  Logger.root.onRecord.listen((record) {
    logsHistory.add(record);

    if (!isSentryEnabled) {
      // ignore: avoid_print
      print('${record.level.name}: ${record.loggerName}: ${record.message}');
    }
  });

  // For some reason, logging errors breaks hot reload while debugging.
  if (!kDebugMode && !isSentryEnabled) {
    final errorLogger = Logger('ErrorLogger');
    FlutterError.onError = (details) {
      errorLogger.severe(
        details.exceptionAsString(),
        details.exception,
        details.stack,
      );
      FlutterError.presentError(details);
    };
    PlatformDispatcher.instance.onError = (error, stackTrace) {
      errorLogger.severe(error, stackTrace);
      // Returns false in debug mode so the error is printed to stderr
      return !kDebugMode;
    };
  }

  // Atlas: opened again, it brings back the one that is there
  if ((Platform.isWindows || Platform.isLinux || Platform.isMacOS) &&
      !await OnlyOne.begin(
        await getApplicationSupportDirectory(),
        isQuiet: parsedArgs.flag('arriere-plan'),
        onOpened: () => unawaited(Background.show()),
      )) {
    exit(0);
  }

  StrokeOptionsExtension.setDefaults();
  Stows.markAsOnMainIsolate();

  await Future.wait([
    stows.customDataDir.waitUntilRead().then((_) => FileManager.init()),
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
      windowManager.ensureInitialized(),
    workerManager.init(
      // Fewer isolates in debug mode to avoid slowing down hot reload
      isolatesCount: kDebugMode ? 1 : 2,
    ),
    if (DynamicMaterialApp.useYaruTitlebar)
      YaruWindowTitleBar.ensureInitialized(),
    stows.locale.waitUntilRead(),
    stows.atlasTourSeen.waitUntilRead(), // Atlas
    stows.recentFiles.waitUntilRead(), // Atlas
    stows.url.waitUntilRead(),
    stows.allowInsecureConnections.waitUntilRead(),
    PencilShader.init(),
    Printing.info().then((info) {
      Editor.canRasterPdf = info.canRaster;
    }),
    Places.instance.load(), // Atlas
  ]);

  setLocale();
  stows.locale.addListener(setLocale);
  stows.customDataDir.addListener(FileManager.migrateDataDir);
  pdfrxFlutterInitialize();
  Teachers.prepare(); // Atlas

  LicenseRegistry.addLicense(() async* {
    for (final (package, file) in const [
      ('google_fonts', 'google_fonts/Atkinson_Hyperlegible_Next/OFL.txt'),
      ('google_fonts', 'google_fonts/Dekko/OFL.txt'),
      ('google_fonts', 'google_fonts/Fira_Mono/OFL.txt'),
      ('google_fonts', 'google_fonts/Neucha/OFL.txt'),
      // Atlas: what the board and the teacher are made with
      ('A0 Lite', 'licences/a0lite.txt'),
      ('InkTeX', 'licences/inktex.txt'),
      ('ONNX Runtime', 'licences/onnxruntime.txt'),
      ('PRoot', 'licences/proot.txt'),
      ('RDKit', 'licences/rdkit.txt'),
      ('models.dev', 'licences/models-dev.txt'),
      ('Mobile Harness', 'licences/mobile-harness.txt'),
      ('libandroid-shmem', 'licences/libandroid-shmem.txt'),
      ('talloc', 'licences/talloc.txt'),
      ('perfect-freehand', 'licences/perfect-freehand.txt'),
      ('KaTeX', 'ardoise/web/vendor/katex/LICENSE'),
      ('Shantell Sans', 'ardoise/web/vendor/polices/LICENSE'),
    ]) {
      final license = await rootBundle.loadString('assets/$file');
      yield LicenseEntryWithLineBreaks([package], license);
    }
  });

  HttpOverrides.global = NcHttpOverrides();
  runApp(SentryWidget(child: TranslationProvider(child: const App())));
  if (atlasNextcloudSyncEnabled) {
    startSyncAfterLoaded();
    setupBackgroundSync();
  }
  // Atlas: the notes of the other devices, once the account's tokens are read
  Future.wait([
    stows.atlasServerUrl.waitUntilRead(),
    stows.atlasRefreshToken.waitUntilRead(),
  ]).then((_) => AtlasSyncService.instance.start());

  // Atlas: this computer may be the atelier of the other devices
  Background.onAtelier = App.openAtelier;
  Future.wait([
    stows.ardoiseUrl.waitUntilRead(),
    stows.atlasHosts.waitUntilRead(),
    stows.atlasStartsWithComputer.waitUntilRead(),
    stows.atlasTeacher.waitUntilRead(),
  ]).then((_) => AtelierHost.instance.resume());

  // Atlas: the boards open without a network
  BoardCopies.instance.start();

  // Atlas: what's planned, when the app isn't opened
  Rappels.instance.start(openDay: App.openDay);

  // Atlas: get the handwriting model early, to calculate offline later
  stows.atlasCalculator.waitUntilRead().then((_) {
    if (stows.atlasCalculator.value) InkReader.instance?.prepare();
  });
}

void startSyncAfterLoaded() async {
  await stows.username.waitUntilRead();
  await stows.encPassword.waitUntilRead();

  stows.username.removeListener(startSyncAfterLoaded);
  stows.encPassword.removeListener(startSyncAfterLoaded);
  if (!stows.loggedIn) {
    // try again when logged in
    stows.username.addListener(startSyncAfterLoaded);
    stows.encPassword.addListener(startSyncAfterLoaded);
    return;
  }

  // wait for other prefs to load
  await Future.delayed(const Duration(milliseconds: 100));

  // start syncing
  syncer.downloader.refresh();
  syncer.uploader.refresh();
}

void setLocale() {
  if (stows.locale.value.isNotEmpty &&
      AppLocaleUtils.supportedLocalesRaw.contains(stows.locale.value)) {
    LocaleSettings.setLocaleRaw(stows.locale.value);
  } else {
    LocaleSettings.useDeviceLocale();
  }
}

void setupBackgroundSync() {
  if (!Platform.isAndroid && !Platform.isIOS) return;
  if (!stows.syncInBackground.loaded) {
    return stows.syncInBackground.addListener(setupBackgroundSync);
  } else {
    stows.syncInBackground.removeListener(setupBackgroundSync);
  }
  if (!stows.syncInBackground.value) return;

  Workmanager().initialize(doBackgroundSync);
  const uniqueName = 'background-sync';
  const initialDelay = Duration(hours: 12);
  final constraints = Constraints(
    networkType: NetworkType.unmetered,
    requiresBatteryNotLow: true,
    requiresCharging: false,
    requiresDeviceIdle: true,
    requiresStorageNotLow: true,
  );

  if (Platform.isAndroid)
    Workmanager().registerPeriodicTask(
      uniqueName,
      uniqueName,
      frequency: initialDelay,
      initialDelay: initialDelay,
      constraints: constraints,
    );
  else if (Platform.isIOS)
    Workmanager().registerOneOffTask(
      uniqueName,
      uniqueName,
      initialDelay: initialDelay,
      constraints: constraints,
    );
}

@pragma('vm:entry-point')
void doBackgroundSync() {
  Workmanager().executeTask((_, _) async {
    FlavorConfig.setupFromEnvironment();
    StrokeOptionsExtension.setDefaults();
    Editor.canRasterPdf = false;

    await Future.wait([
      FileManager.init(),
      workerManager.init(
        // Fewer isolates in debug mode to avoid slowing down hot reload
        isolatesCount: kDebugMode ? 1 : 2,
      ),
      stows.url.waitUntilRead(),
      stows.allowInsecureConnections.waitUntilRead(),
    ]);

    /// Only sync a few files to avoid using too much data/battery
    const maxFilesSynced = 10;
    var filesSynced = 0;
    final completer = Completer<bool>();
    late final StreamSubscription<SaberSyncFile> transferSubscription;
    void transferListener([_]) {
      filesSynced++;
      if (filesSynced >= maxFilesSynced ||
          syncer.downloader.numPending <= 0 ||
          completer.isCompleted) {
        transferSubscription.cancel();
        if (!completer.isCompleted) completer.complete(filesSynced > 0);
      }
    }

    transferSubscription = syncer.downloader.transferStream.listen(
      transferListener,
    );
    return completer.future;
  });
}

class const App({super.key}) extends StatefulWidget {
  static final log = Logger('App');

  static String initialLocation = pathToFunction(RoutePaths.home)({
    'subpage': HomePage.recentSubpage,
  });
  static final _router = GoRouter(
    initialLocation: initialLocation,
    // Atlas: a phone closes the apps it doesn't show, and the user comes back
    restorationScopeId: 'pages',
    // Atlas: an address from elsewhere that isn't a page
    onException: (context, state, router) => router.go(initialLocation),
    routes: <GoRoute>[
      GoRoute(path: '/', redirect: (context, state) => initialLocation),
      GoRoute(
        path: RoutePaths.tour,
        builder: (context, state) => const TourPage(),
      ),
      GoRoute(
        path: RoutePaths.home,
        redirect: (context, state) => TourPage.isDue ? RoutePaths.tour : null,
        builder: (context, state) => HomePage(
          subpage: state.pathParameters['subpage'] ?? HomePage.recentSubpage,
          path: state.uri.queryParameters['path'],
        ),
      ),
      GoRoute(
        path: RoutePaths.boardRoute,
        builder: (context, state) => ArdoisePage(
          key: ValueKey(state.uri),
          id: state.uri.queryParameters['id'],
          code: state.uri.queryParameters['code'],
        ),
      ),
      GoRoute(
        path: RoutePaths.claude,
        builder: (context, state) =>
            ClaudeSessionsPage(boardId: state.uri.queryParameters['tableau']),
      ),
      GoRoute(
        path: RoutePaths.teacherRoute,
        builder: (context, state) => TeacherPage(
          board: state.uri.queryParameters['tableau'],
          door: TeacherDoor.values
              .asNameMap()[state.uri.queryParameters['par']],
        ),
      ),
      GoRoute(
        path: RoutePaths.workRoute,
        builder: (context, state) =>
            WorkPage(session: state.uri.queryParameters['session']),
      ),
      GoRoute(
        path: RoutePaths.atelierRoute,
        builder: (context, state) =>
            AtelierPage(link: state.uri.queryParameters['lien']),
      ),
      GoRoute(
        path: HostPage.path,
        builder: (context, state) => const HostPage(),
      ),
      GoRoute(
        path: RoutePaths.soul,
        builder: (context, state) => const SoulPage(),
      ),
      GoRoute(
        path: RoutePaths.instructions,
        builder: (context, state) => const InstructionsPage(),
      ),
      GoRoute(
        path: RoutePaths.bin,
        builder: (context, state) => const BinPage(),
      ),
      GoRoute(
        path: RoutePaths.cards,
        builder: (context, state) => const CardsPage(),
      ),
      GoRoute(
        path: RoutePaths.reviewRoute,
        builder: (context, state) =>
            ReviewPage(courseId: state.uri.queryParameters['cours']),
      ),
      GoRoute(
        path: RoutePaths.rappels,
        builder: (context, state) => const RappelsPage(),
      ),
      GoRoute(
        path: RoutePaths.pen,
        builder: (context, state) => const PenPage(),
      ),
      GoRoute(
        path: RoutePaths.agendas,
        builder: (context, state) => const AgendasPage(),
      ),
      GoRoute(
        path: RoutePaths.roadbookRoute,
        builder: (context, state) =>
            RoadbookPage(id: state.uri.queryParameters['id'] ?? ''),
      ),
      GoRoute(
        path: RoutePaths.courseRoute,
        builder: (context, state) =>
            CoursePage(path: state.uri.queryParameters['path'] ?? '/'),
      ),
      GoRoute(
        path: RoutePaths.pairing,
        // the page of the server gives its whole link, for this app to join it
        redirect: (context, state) =>
            RoutePaths.atelier(state.uri.queryParameters['lien']),
      ),
      GoRoute(
        path: RoutePaths.edit,
        builder: (context, state) => notePageOf(
          state.uri.queryParameters['path'],
          newNoteLayout: .fromName(state.uri.queryParameters['layout']),
          at: state.uri.queryParameters['at'],
        ),
      ),
      GoRoute(
        path: RoutePaths.login,
        redirect: (context, state) =>
            atlasNextcloudSyncEnabled ? null : initialLocation,
        builder: (context, state) => const NcLoginPage(),
      ),
      GoRoute(path: '/profile', redirect: (context, state) => RoutePaths.login),
      GoRoute(
        path: RoutePaths.logs,
        builder: (context, state) => const LogsPage(),
      ),
    ],
  );

  /// Atlas: from the icon near the clock.
  static Future<void> openAtelier() async {
    final context = await _whenShown();
    if (context.mounted) unawaited(context.push(RoutePaths.atelier()));
  }

  /// Atlas: opens the day of a reminder.
  static Future<void> openDay(DateTime day) async =>
      showDay(await _whenShown(), day, from: null);

  /// Atlas: makes notes of the files that another app gives to this one.
  static Future<void> openFiles(List<SharedFile> files) async {
    if (files.isEmpty) return;
    await FileActions.importShared(await _whenShown(), files);
  }

  /// Once there is a page to be over. What was open is asked to the system
  /// first, so it may take more than one frame.
  static Future<BuildContext> _whenShown() async {
    while (true) {
      final context = _router.routerDelegate.navigatorKey.currentContext;
      if (context != null && context.mounted) return context;
      await WidgetsBinding.instance.endOfFrame;
    }
  }

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> {
  StreamSubscription? _intentDataStreamSubscription;

  @override
  void initState() {
    setupSharingIntent();
    super.initState();
  }

  void setupSharingIntent() {
    if (Platform.isAndroid || Platform.isIOS) {
      // for files opened while the app is closed
      unawaited(
        FlutterSharingIntent.instance.getInitialSharing().then(App.openFiles),
      );

      // for files opened while the app is open
      _intentDataStreamSubscription = FlutterSharingIntent.instance
          .getMediaStream()
          .listen(App.openFiles);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = DynamicMaterialApp(title: 'Ardoise', router: App._router);
    return app;
  }

  @override
  void dispose() {
    _intentDataStreamSubscription?.cancel();
    super.dispose();
  }
}
