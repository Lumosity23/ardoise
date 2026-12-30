import 'dart:io';

import 'package:collapsible/collapsible.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/components/navbar/responsive_navbar.dart';
import 'package:saber/components/settings/settings_button.dart';
import 'package:saber/components/settings/settings_directory_selector.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/components/settings/settings_selection.dart';
import 'package:saber/components/settings/settings_sentry.dart';
import 'package:saber/components/settings/settings_switch.dart';
import 'package:saber/components/theming/adaptive_toggle_buttons.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/components/theming/uni_icon.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/is_this_a_test.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/data/sentry/sentry_init.dart';
import 'package:saber/data/tools/shape_pen.dart';
import 'package:saber/i18n/strings.g.dart';

/// The settings one changes once, or never.
class const MoreSettingsPage({super.key}) extends StatefulWidget {
  @override
  State<MoreSettingsPage> createState() => _MoreSettingsPageState();
}

abstract final class _Stows {
  static final platform = TransformedStow(
    stows.platform,
    (TargetPlatform value) => value.index,
    (int value) => TargetPlatform.values[value],
  );

  static final layoutSize = TransformedStow(
    stows.layoutSize,
    (LayoutSize value) => value.index,
    (int value) => LayoutSize.values[value],
  );

  static final editorToolbarAlignment = TransformedStow(
    stows.editorToolbarAlignment,
    (AxisDirection value) => value.index,
    (int value) => AxisDirection.values[value],
  );
}

class _MoreSettingsPageState extends State<MoreSettingsPage> {
  late TargetPlatform platform;

  // In tests, pretend the current platform is the defaultTargetPlatform
  bool get usesCupertinoByDefault =>
      switch (isThisATest ? platform : defaultTargetPlatform) {
        .iOS => true,
        .macOS => true,
        _ => false,
      };
  bool get usesYaruByDefault =>
      switch (isThisATest ? platform : defaultTargetPlatform) {
        .linux => true,
        _ => false,
      };
  bool get usesMaterialByDefault =>
      !usesCupertinoByDefault && !usesYaruByDefault;

  static const cupertinoDirectionIcons = [
    CupertinoIcons.arrow_up_to_line,
    CupertinoIcons.arrow_right_to_line,
    CupertinoIcons.arrow_down_to_line,
    CupertinoIcons.arrow_left_to_line,
  ];
  static const materialDirectionIcons = [
    Icons.north,
    Icons.east,
    Icons.south,
    Icons.west,
  ];

  @override
  Widget build(BuildContext context) {
    platform = Theme.of(context).platform;
    final cupertino = platform.isCupertino;

    final materialIcon = switch (defaultTargetPlatform) {
      .windows => FontAwesomeIcons.windows,
      _ => Icons.android,
    };

    return Scaffold(
      appBar: AppBar(title: const Text('Plus de réglages')),
      body: SingleChildScrollView(
        child: SafeArea(
          top: false,
          child: SettingsGroups(
            children: [
              SettingsGroup(
                title: t.settings.prefCategories.writing,
                children: [
                  SettingsSwitch(
                    title: t.settings.prefLabels.disableEraserAfterUse,
                    subtitle: t.settings.prefDescriptions.disableEraserAfterUse,
                    icon: FontAwesomeIcons.eraser,
                    pref: stows.disableEraserAfterUse,
                  ),
                  ValueListenableBuilder(
                    valueListenable: stows.hideFingerDrawingToggle,
                    builder: (context, _, _) {
                      return SettingsSwitch(
                        title: t.settings.prefLabels.hideFingerDrawingToggle,
                        subtitle: () {
                          if (!stows.hideFingerDrawingToggle.value) {
                            return t
                                .settings
                                .prefDescriptions
                                .hideFingerDrawing
                                .shown;
                          } else if (stows.editorFingerDrawing.value) {
                            return t
                                .settings
                                .prefDescriptions
                                .hideFingerDrawing
                                .fixedOn;
                          } else {
                            return t
                                .settings
                                .prefDescriptions
                                .hideFingerDrawing
                                .fixedOff;
                          }
                        }(),
                        icon: CupertinoIcons.hand_draw_fill,
                        pref: stows.hideFingerDrawingToggle,
                      );
                    },
                  ),
                  ValueListenableBuilder(
                    valueListenable: stows.hideFingerDrawingToggle,
                    builder: (context, hideFingerDrawing, _) {
                      return Collapsible(
                        collapsed: hideFingerDrawing,
                        axis: CollapsibleAxis.vertical,
                        child: SettingsSwitch(
                          title: t
                              .settings
                              .prefLabels
                              .autoDisableFingerDrawingWhenStylusDetected,
                          subtitle: t
                              .settings
                              .prefDescriptions
                              .autoDisableFingerDrawingWhenStylusDetected,
                          icon: CupertinoIcons.pencil,
                          pref:
                              stows.autoDisableFingerDrawingWhenStylusDetected,
                        ),
                      );
                    },
                  ),
                  SettingsSelection(
                    title: t.settings.prefLabels.shapeRecognitionDelay,
                    subtitle: t.settings.prefDescriptions.shapeRecognitionDelay,
                    icon: FontAwesomeIcons.shapes,
                    pref: stows.shapeRecognitionDelay,
                    options: [
                      const ToggleButtonsOption(500, Text('0.5s')),
                      const ToggleButtonsOption(1000, Text('1s')),
                      ToggleButtonsOption(
                        -1,
                        Text(t.settings.shapeRecognitionDisabled),
                      ),
                    ],
                    afterChange: (ms) {
                      ShapePen.debounceDuration =
                          ShapePen.getDebounceFromPref();
                    },
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.autoStraightenLines,
                    subtitle: t.settings.prefDescriptions.autoStraightenLines,
                    icon: Icons.straighten,
                    pref: stows.autoStraightenLines,
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.autoClearWhiteboardOnExit,
                    subtitle:
                        t.settings.prefDescriptions.autoClearWhiteboardOnExit,
                    icon: Icons.cleaning_services,
                    pref: stows.autoClearWhiteboardOnExit,
                  ),
                ],
              ),
              SettingsGroup(
                title: t.settings.prefCategories.editor,
                children: [
                  SettingsSelection(
                    title: t.settings.prefLabels.editorToolbarAlignment,
                    subtitle: t
                        .settings
                        .axisDirections[_Stows.editorToolbarAlignment.value],
                    iconBuilder: (num i) {
                      if (i is! int || i >= materialDirectionIcons.length)
                        return null;
                      return cupertino
                          ? cupertinoDirectionIcons[i]
                          : materialDirectionIcons[i];
                    },
                    pref: _Stows.editorToolbarAlignment,
                    optionsWidth: 60,
                    options: [
                      for (final AxisDirection direction
                          in AxisDirection.values)
                        ToggleButtonsOption(
                          direction.index,
                          Icon(
                            cupertino
                                ? cupertinoDirectionIcons[direction.index]
                                : materialDirectionIcons[direction.index],
                            semanticLabel:
                                t.settings.axisDirections[direction.index],
                          ),
                        ),
                    ],
                    afterChange: (_) => setState(() {}),
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.editorToolbarShowInFullscreen,
                    icon: cupertino
                        ? CupertinoIcons.fullscreen
                        : Icons.fullscreen,
                    pref: stows.editorToolbarShowInFullscreen,
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.editorPromptRename,
                    subtitle: t.settings.prefDescriptions.editorPromptRename,
                    iconBuilder: (b) {
                      if (b)
                        return cupertino
                            ? CupertinoIcons.keyboard
                            : Icons.keyboard;
                      return cupertino
                          ? CupertinoIcons.keyboard_chevron_compact_down
                          : Icons.keyboard_hide;
                    },
                    pref: stows.editorPromptRename,
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.printPageIndicators,
                    subtitle: t.settings.prefDescriptions.printPageIndicators,
                    icon: Icons.numbers,
                    pref: stows.printPageIndicators,
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.editorAutoInvert,
                    iconBuilder: (b) {
                      return b
                          ? Icons.invert_colors_on
                          : Icons.invert_colors_off;
                    },
                    pref: stows.editorAutoInvert,
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.preferGreyscale,
                    subtitle: t.settings.prefDescriptions.preferGreyscale,
                    iconBuilder: (b) {
                      return b
                          ? Icons.monochrome_photos
                          : Icons.enhance_photo_translate;
                    },
                    pref: stows.preferGreyscale,
                  ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.recentColorsDontSavePresets,
                    icon: Icons.palette,
                    pref: stows.recentColorsDontSavePresets,
                  ),
                  SettingsSelection(
                    title: t.settings.prefLabels.recentColorsLength,
                    icon: Icons.history,
                    pref: stows.recentColorsLength,
                    options: const [
                      ToggleButtonsOption(5, Text('5')),
                      ToggleButtonsOption(10, Text('10')),
                    ],
                  ),
                ],
              ),
              SettingsGroup(
                title: t.settings.prefCategories.performance,
                children: [
                  SettingsSelection(
                    title: t.settings.prefLabels.maxImageSize,
                    subtitle: t.settings.prefDescriptions.maxImageSize,
                    icon: Icons.photo_size_select_large,
                    pref: stows.maxImageSize,
                    options: const <ToggleButtonsOption<double>>[
                      ToggleButtonsOption(500, Text('500')),
                      ToggleButtonsOption(1000, Text('1000')),
                      ToggleButtonsOption(2000, Text('2000')),
                    ],
                  ),
                  SettingsSelection(
                    title: t.settings.prefLabels.autosave,
                    subtitle: t.settings.prefDescriptions.autosave,
                    icon: Icons.save,
                    pref: stows.autosaveDelay,
                    options: [
                      const ToggleButtonsOption(5000, Text('5s')),
                      const ToggleButtonsOption(10000, Text('10s')),
                      ToggleButtonsOption(
                        -1,
                        Text(t.settings.autosaveDisabled),
                      ),
                    ],
                  ),
                ],
              ),
              SettingsGroup(
                title: t.settings.prefCategories.advanced,
                children: [
                  SettingsSelection(
                    title: t.settings.prefLabels.platform,
                    iconBuilder: (i) => switch (stows.platform.value) {
                      .iOS || .macOS => Icons.apple,
                      .linux => FontAwesomeIcons.ubuntu,
                      _ => materialIcon,
                    },
                    pref: _Stows.platform,
                    optionsWidth: 60,
                    options: [
                      ToggleButtonsOption(() {
                        if (usesMaterialByDefault)
                          return defaultTargetPlatform.index;
                        return TargetPlatform.android.index;
                      }(), UniIcon(materialIcon, semanticLabel: 'Material')),
                      ToggleButtonsOption(() {
                        // Hack to allow screenshot golden tests
                        if (kDebugMode && stows.platform.value.isCupertino)
                          return stows.platform.value.index;
                        if (usesCupertinoByDefault)
                          return defaultTargetPlatform.index;
                        return TargetPlatform.iOS.index;
                      }(), const Icon(Icons.apple, semanticLabel: 'Cupertino')),
                      ToggleButtonsOption(
                        () {
                          if (usesYaruByDefault)
                            return defaultTargetPlatform.index;
                          return TargetPlatform.linux.index;
                        }(),
                        const UniIcon(
                          FontAwesomeIcons.ubuntu,
                          semanticLabel: 'Yaru',
                        ),
                      ),
                    ],
                  ),
                  SettingsSelection(
                    title: t.settings.prefLabels.layoutSize,
                    subtitle: switch (stows.layoutSize.value) {
                      .auto => t.settings.layoutSizes.auto,
                      .phone => t.settings.layoutSizes.phone,
                      .tablet => t.settings.layoutSizes.tablet,
                    },
                    afterChange: (_) => setState(() {}),
                    iconBuilder: (i) => switch (LayoutSize.values[i]) {
                      .auto => Icons.aspect_ratio,
                      .phone => Icons.smartphone,
                      .tablet => Icons.tablet,
                    },
                    pref: _Stows.layoutSize,
                    optionsWidth: 60,
                    options: [
                      ToggleButtonsOption(
                        LayoutSize.auto.index,
                        Icon(
                          Icons.aspect_ratio,
                          semanticLabel: t.settings.layoutSizes.auto,
                        ),
                      ),
                      ToggleButtonsOption(
                        LayoutSize.phone.index,
                        Icon(
                          Icons.smartphone,
                          semanticLabel: t.settings.layoutSizes.phone,
                        ),
                      ),
                      ToggleButtonsOption(
                        LayoutSize.tablet.index,
                        Icon(
                          Icons.tablet,
                          semanticLabel: t.settings.layoutSizes.tablet,
                        ),
                      ),
                    ],
                  ),
                  if (isSentryAvailable) const SettingsSentryConsent(),
                  if (Platform.isAndroid)
                    SettingsDirectorySelector(
                      title: t.settings.prefLabels.customDataDir,
                      icon: Icons.folder,
                    ),
                  if (Platform.isWindows ||
                      Platform.isLinux ||
                      Platform.isMacOS)
                    SettingsButton(
                      title: t.settings.openDataDir,
                      icon: Icons.folder_open,
                      onPressed: () {
                        if (Platform.isWindows) {
                          Process.run('explorer', [
                            FileManager.documentsDirectory,
                          ]);
                        } else if (Platform.isLinux) {
                          Process.run('xdg-open', [
                            FileManager.documentsDirectory,
                          ]);
                        } else if (Platform.isMacOS) {
                          Process.run('open', [FileManager.documentsDirectory]);
                        }
                      },
                    ),
                  SettingsSwitch(
                    title: t.settings.prefLabels.allowInsecureConnections,
                    subtitle:
                        t.settings.prefDescriptions.allowInsecureConnections,
                    icon: Icons.private_connectivity,
                    pref: stows.allowInsecureConnections,
                  ),
                  SettingsButton(
                    title: t.logs.viewLogs,
                    subtitle: t.logs.debuggingInfo,
                    icon: Icons.receipt_long,
                    onPressed: () => context.push(RoutePaths.logs),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
