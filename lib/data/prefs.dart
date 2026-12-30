import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:logging/logging.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/atlas/pen/pen_inputs.dart';
import 'package:saber/components/home/sort_button.dart';
import 'package:saber/components/navbar/responsive_navbar.dart';
import 'package:saber/data/codecs/base64_codec.dart';
import 'package:saber/data/quota.dart';
import 'package:saber/data/sentry/sentry_consent.dart';
import 'package:saber/data/tools/highlighter.dart';
import 'package:saber/data/tools/pen.dart';
import 'package:sbn/canvas_background_pattern.dart';
import 'package:sbn/tool_id.dart';
import 'package:stow/stow.dart';
import 'package:stow_codecs/stow_codecs.dart';
import 'package:stow_plain/stow_plain.dart';
import 'package:stow_secure/stow_secure.dart';

/// If false, all stows are stuck at their default values.
var _isOnMainIsolate = false;

final stows = Stows();

class Stows {
  new() {
    recentColorsLength.addListener(() {
      // truncate if needed
      while (recentColorsLength.value < recentColorsPositioned.value.length) {
        // remove oldest color
        final removed = recentColorsChronological.value.removeAt(0);
        recentColorsPositioned.value.remove(removed);
      }
    });
  }

  /// Call this before [runApp] to set [_isOnMainIsolate] to true.
  static void markAsOnMainIsolate() {
    _isOnMainIsolate = true;
  }

  final log = Logger('Stows');

  /// Atlas: identifies this installation in the stroke journal,
  /// see `atlasDeviceId()`.
  final atlasDeviceId = PlainStow(
    'atlasDeviceId',
    '',
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the server the notes are synchronised with, and the tokens
  /// of the account, see `AtlasSyncService`.
  final atlasServerUrl = PlainStow(
    'atlasServerUrl',
    '',
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the server of the teacher's boards. Empty: they are kept on this
  /// device, see `BoardEngine`. Someone who builds the app for their own server
  /// gives it with `--dart-define=ARDOISE_SERVER=https://…`.
  final ardoiseUrl = PlainStow(
    'ardoiseUrl',
    const String.fromEnvironment('ARDOISE_SERVER'),
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether that server is another computer of the user with the app
  /// open, see `AtelierHost`: it has the teacher, the boards and the notes, but
  /// the rest stays on each device.
  final atlasServerIsApp = PlainStow(
    'atlasServerIsApp',
    false,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether this computer is the atelier of the user's other devices,
  /// see `AtelierHost`, and starts with the computer.
  final atlasHosts = PlainStow(
    'atlasHosts',
    false,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: what doesn't go from one device to the other, see `Share`.
  final atlasNotShared = PlainStow(
    'atlasNotShared',
    <String>[],
    volatile: !_isOnMainIsolate,
  );
  final atlasStartsWithComputer = PlainStow(
    'atlasStartsWithComputer',
    false,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether a handwritten `12 + 5 =` gets its result.
  final atlasCalculator = PlainStow(
    'atlasCalculator',
    true,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether `#`, `?` and boxes mean something in the handwriting.
  final atlasSigns = PlainStow('atlasSigns', true, volatile: !_isOnMainIsolate);

  /// Atlas: which model answers a `?` written in a note, a `ClaudeModel.id`.
  final atlasQuestionModel = PlainStow(
    'atlasQuestionModelId',
    'haiku',
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: who teaches on the boards of this device, a `TeacherChoice` as
  /// JSON. The key isn't in it: it's in the safe of the system.
  final atlasTeacher = PlainStow(
    'atlasTeacher',
    '',
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether the user has gone round the app, see `TourPage`.
  final atlasTourSeen = PlainStow(
    'atlasTourSeen',
    false,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether the teacher answers as soon as the student sends something.
  /// Otherwise they have to be called every time.
  final atlasTeacherAnswers = PlainStow(
    'atlasTeacherAnswers',
    true,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether formulas are read on this device, see `InkTexFiles`. Its
  /// files are large: on a phone, they wait for a network that isn't counted.
  final atlasLocalReader = PlainStow(
    'atlasLocalReader',
    !Platform.isIOS,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the colours the user chose for their courses, as
  /// `name<tab>colour`.
  final atlasCourseColors = PlainStow(
    'atlasCourseColors',
    <String>[],
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the folder of what the calendars call otherwise, as
  /// `title<tab>path`.
  final atlasEventCourses = PlainStow(
    'atlasEventCourses',
    <String>[],
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether the whole sheet is shown in the corner of the screen.
  final atlasMiniMap = PlainStow(
    'atlasMiniMap',
    true,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: where the tools are along their side, from -1 to 1.
  final atlasToolbarPlace = PlainStow(
    'atlasToolbarPlace',
    0.0,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the notes that have a tab, see `OpenNotes`.
  final atlasOpenNotes = PlainStow(
    'atlasOpenNotes',
    <String>[],
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the version of the app the user put off, see `AppUpdates`.
  final atlasUpdateLater = PlainStow(
    'atlasUpdateLater',
    0,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the two notes that were side by side, see `OpenNotes.pair`.
  final atlasNotePair = PlainStow(
    'atlasNotePair',
    <String>[],
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether keeping the pen still makes a neat shape of the stroke.
  final atlasHoldToShape = PlainStow(
    'atlasHoldToShape',
    true,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: what each button and gesture of the pen does.
  late final atlasPen = {
    for (final (input, action) in const [
      (PenInput.button1, PenAction.eraser),
      (PenInput.button2, PenAction.move),
      (PenInput.button3, PenAction.nothing),
      (PenInput.tail, PenAction.eraser),
      (PenInput.doubleTap, PenAction.eraser),
      (PenInput.squeeze, PenAction.undo),
    ])
      input: PlainStow(
        // the double tap was there first
        input == .doubleTap ? 'atlasDoubleTap' : 'atlasPen_${input.name}',
        action,
        codec: const EnumCodec(PenAction.values),
        volatile: !_isOnMainIsolate,
      ),
  };

  /// Atlas: the [PenInput]s that were pressed at least once on this device.
  final atlasPenHeard = PlainStow(
    'atlasPenHeard',
    <String>[],
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: the pen the user says they have, or '' for the one of the device.
  final atlasPenKind = PlainStow(
    'atlasPenKind',
    '',
    volatile: !_isOnMainIsolate,
  );
  final atlasAccessToken = SecureStow(
    'atlasAccessToken',
    '',
    volatile: !_isOnMainIsolate,
  );
  final atlasRefreshToken = SecureStow(
    'atlasRefreshToken',
    '',
    volatile: !_isOnMainIsolate,
  );

  final customDataDir = PlainStow<String?>(
    'customDataDir',
    null,
    volatile: !_isOnMainIsolate,
  );

  final allowInsecureConnections = SecureStow.bool(
    'allowInsecureConnections',
    false,
    volatile: !_isOnMainIsolate,
  );
  final url = SecureStow('url', '', volatile: !_isOnMainIsolate);
  final username = SecureStow('username', '', volatile: !_isOnMainIsolate);

  /// the password used to login to Nextcloud
  final ncPassword = SecureStow('ncPassword', '', volatile: !_isOnMainIsolate);

  /// the password used to encrypt/decrypt notes
  final encPassword = SecureStow(
    'encPassword',
    '',
    volatile: !_isOnMainIsolate,
  );

  /// Whether the user is logged in and has provided both passwords.
  /// Please ensure that the relevant Prefs are loaded before using this.
  bool get loggedIn =>
      username.value.isNotEmpty &&
      ncPassword.value.isNotEmpty &&
      encPassword.value.isNotEmpty;

  final key = SecureStow('key', '', volatile: !_isOnMainIsolate);
  final iv = SecureStow('iv', '', volatile: !_isOnMainIsolate);

  final pfp = PlainStow<Uint8List?>(
    'pfp',
    null,
    codec: const Base64StowCodec(),
    volatile: !_isOnMainIsolate,
  );
  final syncInBackground = PlainStow(
    'syncInBackground',
    true,
    volatile: !_isOnMainIsolate,
  );

  final appTheme = PlainStow(
    'appTheme',
    ThemeMode.system,
    codec: const EnumCodec(ThemeMode.values),
    volatile: !_isOnMainIsolate,
  );

  /// The type of platform to theme. Default value is [defaultTargetPlatform].
  final platform = PlainStow(
    'platform',
    defaultTargetPlatform,
    codec: const EnumCodec(TargetPlatform.values),
    volatile: !_isOnMainIsolate,
  );
  final layoutSize = PlainStow(
    'layoutSize',
    LayoutSize.auto,
    codec: LayoutSize.codec,
    volatile: !_isOnMainIsolate,
  );

  /// The accent color of the app. If 0, the system accent color will be used.
  final accentColor = PlainStow<Color?>(
    'accentColor',
    null,
    codec: const ColorCodec(),
    volatile: !_isOnMainIsolate,
  );
  final hyperlegibleFont = PlainStow(
    'hyperlegibleFont',
    true,
    volatile: !_isOnMainIsolate,
  );

  final editorToolbarAlignment = PlainStow(
    'editorToolbarAlignment',
    AxisDirection.down,
    codec: const EnumCodec(AxisDirection.values),
    volatile: !_isOnMainIsolate,
  );
  final editorToolbarShowInFullscreen = PlainStow(
    'editorToolbarShowInFullscreen',
    true,
    volatile: !_isOnMainIsolate,
  );
  final editorFingerDrawing = PlainStow(
    'editorFingerDrawing',
    true,
    volatile: !_isOnMainIsolate,
  );

  /// Atlas: whether the finger was set to move the sheet on a phone, see
  /// `letPhoneRead`.
  final phoneReads = PlainStow(
    'phoneReads',
    false,
    volatile: !_isOnMainIsolate,
  );
  final editorAutoInvert = PlainStow(
    'editorAutoInvert',
    true,
    volatile: !_isOnMainIsolate,
  );
  final preferGreyscale = PlainStow(
    'preferGreyscale',
    false,
    volatile: !_isOnMainIsolate,
  );
  final editorPromptRename = PlainStow(
    'editorPromptRename',
    isDesktop,
    volatile: !_isOnMainIsolate,
  );
  final autosaveDelay = PlainStow(
    'autosaveDelay',
    10000,
    volatile: !_isOnMainIsolate,
  );
  final shapeRecognitionDelay = PlainStow(
    'shapeRecognitionDelay',
    500,
    volatile: !_isOnMainIsolate,
  );
  final autoStraightenLines = PlainStow(
    'autoStraightenLines',
    true,
    volatile: !_isOnMainIsolate,
  );

  final printPageIndicators = PlainStow(
    'printPageIndicators',
    false,
    volatile: !_isOnMainIsolate,
  );

  final maxImageSize = PlainStow<double>(
    'maxImageSize',
    1000,
    volatile: !_isOnMainIsolate,
  );

  final autoClearWhiteboardOnExit = PlainStow(
    'autoClearWhiteboardOnExit',
    false,
    volatile: !_isOnMainIsolate,
  );

  final disableEraserAfterUse = PlainStow(
    'disableEraserAfterUse',
    false,
    volatile: !_isOnMainIsolate,
  );
  final hideFingerDrawingToggle = PlainStow(
    'hideFingerDrawingToggle',
    false,
    volatile: !_isOnMainIsolate,
  );

  /// People don't know to turn off finger drawing when using a stylus,
  /// so we can do it automatically.
  final autoDisableFingerDrawingWhenStylusDetected = PlainStow(
    'autoDisableFingerDrawingWhenStylusDetected',
    true,
    volatile: !_isOnMainIsolate,
  );

  final recentColorsChronological = PlainStow(
    'recentColorsChronological',
    <String>[],
    volatile: !_isOnMainIsolate,
  );
  final recentColorsPositioned = PlainStow(
    'recentColorsPositioned',
    <String>[],
    volatile: !_isOnMainIsolate,
  );
  final pinnedColors = PlainStow(
    'pinnedColors',
    <String>[],
    volatile: !_isOnMainIsolate,
  );
  final recentColorsDontSavePresets = PlainStow(
    'dontSavePresetColors',
    false,
    volatile: !_isOnMainIsolate,
  );
  final recentColorsLength = PlainStow(
    'recentColorsLength',
    5,
    volatile: !_isOnMainIsolate,
  );

  final lastTool = PlainStow(
    'lastTool',
    ToolId.fountainPen,
    codec: ToolId.codec,
    volatile: !_isOnMainIsolate,
  );
  static StrokeOptions _strokeOptionsFromJson(Object json) =>
      StrokeOptions.fromJson(json as Map<String, dynamic>);
  final lastFountainPenOptions = PlainStow.json(
        'lastFountainPenProperties',
        Pen.fountainPenOptions,
        fromJson: _strokeOptionsFromJson,
        volatile: !_isOnMainIsolate,
      ),
      lastBallpointPenOptions = PlainStow.json(
        'lastBallpointPenProperties',
        Pen.ballpointPenOptions,
        fromJson: _strokeOptionsFromJson,
        volatile: !_isOnMainIsolate,
      ),
      lastHighlighterOptions = PlainStow.json(
        'lastHighlighterProperties',
        Pen.highlighterOptions,
        fromJson: _strokeOptionsFromJson,
        volatile: !_isOnMainIsolate,
      ),
      lastPencilOptions = PlainStow.json(
        'lastPencilProperties',
        Pen.pencilOptions,
        fromJson: _strokeOptionsFromJson,
        volatile: !_isOnMainIsolate,
      ),
      lastShapePenOptions = PlainStow.json(
        'lastShapePenProperties',
        Pen.shapePenOptions,
        fromJson: _strokeOptionsFromJson,
        volatile: !_isOnMainIsolate,
      );
  final lastFountainPenColor = PlainStow(
        'lastFountainPenColor',
        Colors.black.toARGB32(),
        volatile: !_isOnMainIsolate,
      ),
      lastBallpointPenColor = PlainStow(
        'lastBallpointPenColor',
        Colors.black.toARGB32(),
        volatile: !_isOnMainIsolate,
      ),
      lastHighlighterColor = PlainStow(
        'lastHighlighterColor',
        Colors.yellow.withAlpha(Highlighter.alpha).toARGB32(),
        volatile: !_isOnMainIsolate,
      ),
      lastPencilColor = PlainStow(
        'lastPencilColor',
        Colors.black.toARGB32(),
        volatile: !_isOnMainIsolate,
      ),
      lastShapePenColor = PlainStow(
        'lastShapePenColor',
        Colors.black.toARGB32(),
        volatile: !_isOnMainIsolate,
      );
  final lastBackgroundPattern = PlainStow(
    'lastBackgroundPattern',
    CanvasBackgroundPattern.none,
    codec: const EnumCodec(CanvasBackgroundPattern.values),
    volatile: !_isOnMainIsolate,
  );
  static const defaultLineHeight = 40;
  static const defaultLineThickness = 3;
  final lastLineHeight = PlainStow(
    'lastLineHeight',
    defaultLineHeight,
    volatile: !_isOnMainIsolate,
  );
  final lastLineThickness = PlainStow(
    'lastLineThickness',
    defaultLineThickness,
    volatile: !_isOnMainIsolate,
  );
  final lastZoomLock = PlainStow(
        'lastZoomLock',
        false,
        volatile: !_isOnMainIsolate,
      ),
      lastSingleFingerPanLock = PlainStow(
        'lastSingleFingerPanLock',
        false,
        volatile: !_isOnMainIsolate,
      ),
      lastAxisAlignedPanLock = PlainStow(
        'lastAxisAlignedPanLock',
        false,
        volatile: !_isOnMainIsolate,
      );

  final browseSortMetric = PlainStow(
    'browseSortMetric',
    SortMetric.nameAToZ,
    codec: SortMetric.codec,
    volatile: !_isOnMainIsolate,
  );
  final recentFiles = PlainStow(
    'recentFiles',
    <String>[],
    volatile: !_isOnMainIsolate,
  );

  /// File paths that have been deleted locally
  final fileSyncAlreadyDeleted = PlainStow(
    'fileSyncAlreadyDeleted',
    <String>{},
    volatile: !_isOnMainIsolate,
  );

  /// File paths that are known to be corrupted on Nextcloud
  final fileSyncCorruptFiles = PlainStow(
    'fileSyncCorruptFiles',
    <String>{},
    volatile: !_isOnMainIsolate,
  );

  /// Set when we want to resync everything.
  /// Files on the server older than this date will be
  /// reuploaded with the local version.
  /// By default, we resync everything uploaded before v0.18.4, since uploads before then resulted in 0B files.
  final fileSyncResyncEverythingDate = PlainStow(
    'fileSyncResyncEverythingDate',
    DateTime.parse('2023-12-10T10:06:31.000Z'),
    codec: const DateTimeCodec(),
    volatile: !_isOnMainIsolate,
  );

  /// The last storage quota that was fetched from Nextcloud
  final lastStorageQuota = PlainStow<Quota?>(
    'lastStorageQuota',
    null,
    codec: const QuotaCodec(),
    volatile: !_isOnMainIsolate,
  );

  final shouldCheckForUpdates = PlainStow(
    'shouldCheckForUpdates',
    false, // those would be Saber's versions
    volatile: !_isOnMainIsolate,
  );
  final shouldAlwaysAlertForUpdates = PlainStow(
    'shouldAlwaysAlertForUpdates',
    kDebugMode ? true : false,
    volatile: !_isOnMainIsolate,
  );

  final locale = PlainStow('locale', 'fr', volatile: !_isOnMainIsolate);

  final sentryConsent = PlainStow(
    'sentryConsent',
    SentryConsent.unknown,
    codec: SentryConsent.codec,
    volatile: !_isOnMainIsolate,
  );

  @pragma('vm:platform-const')
  static final isDesktop =
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;
}

/// An [Stow] that transforms the value of another [Stow].
class TransformedStow<T_in, T_out> extends Stow<dynamic, T_out, dynamic> {
  final Stow<dynamic, T_in, dynamic> parent;
  final T_out Function(T_in) transform;
  final T_in Function(T_out) reverseTransform;

  @override
  T_out get value => transform(parent.value);

  @override
  set value(T_out value) => parent.value = reverseTransform(value);

  new(this.parent, this.transform, this.reverseTransform)
    : super(parent.key, transform(parent.defaultValue), volatile: true) {
    parent.addListener(notifyListeners);
  }

  @override
  Future<dynamic> protectedRead() async => null;

  @override
  Future<void> protectedWrite(dynamic value) async {}

  @override
  String toString() {
    return 'TransformedPref<$T_in, $T_out>(from ${parent.key}, $value)';
  }

  @override
  void dispose() {
    parent.removeListener(notifyListeners);
    super.dispose();
  }
}
