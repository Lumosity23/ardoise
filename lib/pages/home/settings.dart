import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/arrange_sheet.dart';
import 'package:saber/atlas/atelier/atelier_page.dart';
import 'package:saber/atlas/calc/inktex/local_reader_setting.dart';
import 'package:saber/atlas/hall/ardoise_actions.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/identity.dart';
import 'package:saber/atlas/places.dart';
import 'package:saber/atlas/prof/model_picker.dart';
import 'package:saber/atlas/ui/ardoise_theme.dart';
import 'package:saber/atlas/updates/app_update_card.dart';
import 'package:saber/atlas/updates/app_updates.dart';
import 'package:saber/components/settings/app_info.dart';
import 'package:saber/components/settings/nextcloud_profile.dart';
import 'package:saber/components/settings/settings_button.dart';
import 'package:saber/components/settings/settings_color.dart';
import 'package:saber/components/settings/settings_dropdown.dart';
import 'package:saber/components/settings/settings_group.dart';
import 'package:saber/components/settings/settings_selection.dart';
import 'package:saber/components/settings/settings_switch.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/components/theming/adaptive_toggle_buttons.dart';
import 'package:saber/components/theming/saber_theme.dart';
import 'package:saber/data/locales.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/home/more_settings.dart';
import 'package:stow/stow.dart';

class const SettingsPage({super.key}) extends StatefulWidget {
  @override
  State<SettingsPage> createState() => _SettingsPageState();

  static Future<bool?> showResetDialog({
    required BuildContext context,
    required Stow pref,
    required String prefTitle,
  }) async {
    if (pref.value == pref.defaultValue) return null;
    return await showDialog(
      context: context,
      builder: (context) => AdaptiveAlertDialog(
        title: Text(t.settings.reset.title),
        content: Text(prefTitle),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              Navigator.of(context).pop(false);
            },
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              pref.value = pref.defaultValue;
              Navigator.of(context).pop(true);
            },
            child: Text(t.settings.reset.button),
          ),
        ],
      ),
    );
  }
}

abstract class _SettingsStows {
  static final appTheme = TransformedStow(
    stows.appTheme,
    (ThemeMode value) => value.index,
    (int value) => ThemeMode.values[value],
  );
}

class _SettingsPageState extends State<SettingsPage> {
  late TargetPlatform platform;

  @override
  void initState() {
    stows.locale.addListener(onChanged);
    stows.ardoiseUrl.addListener(onChanged);
    ArdoiseHall.instance.addListener(onChanged);
    ArdoiseHall.instance.refresh();
    unawaited(AppUpdates.instance.check(now: true));
    super.initState();
  }

  void onChanged() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    platform = Theme.of(context).platform;
    final cupertino = platform.isCupertino;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) context.go(HomeRoutes.routes.first.path);
      },
      child: Scaffold(
        body: SamePlace(
          name: 'réglages',
          builder: (context, controller) => CustomScrollView(
            controller: controller,
            slivers: [
              SliverPadding(
                padding: const .only(bottom: 8),
                sliver: SliverAppBar(
                  collapsedHeight: kToolbarHeight,
                  expandedHeight: platform.isMaterialNative
                      ? ArdoiseTheme.headerHeight
                      : null,
                  pinned: true,
                  scrolledUnderElevation: 1,
                  flexibleSpace: FlexibleSpaceBar(
                    title: Text(
                      t.home.titles.settings,
                      style: TextStyle(color: colorScheme.onSurface),
                    ),
                    centerTitle: false,
                    titlePadding: const EdgeInsetsDirectional.only(
                      start: 16,
                      bottom: 16,
                    ),
                  ),
                ),
              ),
              SliverSafeArea(
                top: false,
                sliver: SliverToBoxAdapter(
                  child: SettingsGroups(
                    children: [
                      if (atlasNextcloudSyncEnabled) const NextcloudProfile(),
                      SettingsGroup(
                        children: [
                          const AtelierTile(),
                          if (!ArdoiseHall.instance.shares(.teacher))
                            ValueListenableBuilder(
                              valueListenable: stows.atlasTeacher,
                              builder: (context, _, _) => SettingsButton(
                                title: 'Ton prof',
                                subtitle: switch (TeacherChoice.current) {
                                  null => 'Choisis l’IA qui te fait cours',
                                  final choice =>
                                    '${choice.name} · ${choice.provider.title}',
                                },
                                icon: Icons.school_outlined,
                                onPressed: () =>
                                    context.push(RoutePaths.teacher()),
                              ),
                            ),
                          if (ArdoiseHall.instance.shares(.teacher))
                            SettingsButton(
                              title: 'Ton prof',
                              subtitle: ArdoiseHall.instance.isOnComputer
                                  ? 'Il enseigne depuis ton PC'
                                  : 'Claude Agent sur ton serveur, '
                                        '${Uri.parse(stows.ardoiseUrl.value).host}',
                              icon: Icons.school_outlined,
                              onPressed: () => context.push(RoutePaths.claude),
                            ),
                          if (ArdoiseHall.instance.shares(.teacher))
                            SettingsButton(
                              title: 'Comment j’aime avoir cours',
                              subtitle: 'Ce que le prof doit faire, ou éviter',
                              icon: Icons.favorite_outline,
                              onPressed: () => context.push(RoutePaths.soul),
                            ),
                          if (ArdoiseHall.instance.shares(.teacher))
                            SettingsButton(
                              title: 'Les consignes du prof',
                              subtitle: 'Tout ce qu’il lit avant de commencer',
                              icon: Icons.menu_book_outlined,
                              onPressed: () =>
                                  context.push(RoutePaths.instructions),
                            ),
                          if (ArdoiseHall.instance.hasWholeServer)
                            const QuestionModelSetting(),
                          SettingsButton(
                            title: 'Agendas',
                            subtitle: 'Ton horaire de cours, Google, Outlook…',
                            icon: Icons.calendar_month_outlined,
                            onPressed: () => context.push(RoutePaths.agendas),
                          ),
                          if (ArdoiseHall.instance.isJoined)
                            ListenableBuilder(
                              listenable: ArdoiseHall.instance,
                              builder: (context, _) =>
                                  ArdoiseHall.instance.state == .notPaired
                                  ? const SizedBox.shrink() // see AtelierTile
                                  : SettingsButton(
                                      title: 'Ajouter un appareil',
                                      subtitle: 'Un code à scanner, valable 10 minutes',
                                      icon: Icons.qr_code,
                                      onPressed: () => addDevice(context),
                                    ),
                            ),
                        ],
                      ),
                      SettingsGroup(
                        title: 'Apparence',
                        children: [
                          SettingsSelection(
                            title: t.settings.prefLabels.appTheme,
                            iconBuilder: (i) {
                              if (i == ThemeMode.system.index)
                                return Icons.brightness_auto;
                              if (i == ThemeMode.light.index)
                                return Icons.light_mode;
                              if (i == ThemeMode.dark.index)
                                return Icons.dark_mode;
                              return null;
                            },
                            pref: _SettingsStows.appTheme,
                            optionsWidth: 60,
                            options: [
                              ToggleButtonsOption(
                                ThemeMode.system.index,
                                Icon(
                                  Icons.brightness_auto,
                                  semanticLabel: t.settings.themeModes.system,
                                ),
                              ),
                              ToggleButtonsOption(
                                ThemeMode.light.index,
                                Icon(
                                  Icons.light_mode,
                                  semanticLabel: t.settings.themeModes.light,
                                ),
                              ),
                              ToggleButtonsOption(
                                ThemeMode.dark.index,
                                Icon(
                                  Icons.dark_mode,
                                  semanticLabel: t.settings.themeModes.dark,
                                ),
                              ),
                            ],
                          ),
                          SettingsColor(
                            title: t.settings.prefLabels.customAccentColor,
                            icon: Icons.colorize,
                            pref: stows.accentColor,
                          ),
                          SettingsSwitch(
                            title: t.settings.prefLabels.hyperlegibleFont,
                            subtitle:
                                t.settings.prefDescriptions.hyperlegibleFont,
                            iconBuilder: (b) {
                              if (b)
                                return cupertino
                                    ? CupertinoIcons.textformat
                                    : Icons.font_download;
                              return cupertino
                                  ? CupertinoIcons.textformat_alt
                                  : Icons.font_download_off;
                            },
                            pref: stows.hyperlegibleFont,
                          ),
                          SettingsButton(
                            title: 'Arranger l’accueil',
                            subtitle:
                                'Montrer ou cacher l’horaire, « À faire »…',
                            icon: Icons.dashboard_customize_outlined,
                            onPressed: () => showArrangeSheet(context),
                          ),
                          SettingsDropdown(
                            title: t.settings.prefLabels.locale,
                            icon: cupertino
                                ? CupertinoIcons.globe
                                : Icons.language,
                            pref: stows.locale,
                            options: [
                              ToggleButtonsOption(
                                '',
                                Text(t.settings.systemLanguage),
                              ),
                              ...AppLocaleUtils.supportedLocales.map((locale) {
                                final localeCode = locale.toLanguageTag();
                                final localeName = localeNames[localeCode];
                                assert(
                                  localeName != null,
                                  'Missing locale name for $localeCode',
                                );
                                return ToggleButtonsOption(
                                  localeCode,
                                  Text(localeName ?? localeCode),
                                );
                              }),
                            ],
                          ),
                        ],
                      ),
                      SettingsGroup(
                        title: 'Écrire',
                        children: [
                          SettingsButton(
                            title: 'Stylet',
                            subtitle: 'Ce que font ses boutons, et les essayer',
                            icon: Icons.draw_outlined,
                            onPressed: () => context.push(RoutePaths.pen),
                          ),
                          SettingsSwitch(
                            title: 'Signes dans l’écriture',
                            subtitle:
                                '# un titre, un cadre pour une formule, une case à '
                                'faire, ? une question',
                            icon: Icons.tag,
                            pref: stows.atlasSigns,
                          ),
                          SettingsSwitch(
                            title: 'Calculatrice',
                            subtitle:
                                'Écris « 12 + 5 = » à la main ou au clavier',
                            icon: Icons.calculate_outlined,
                            pref: stows.atlasCalculator,
                          ),
                          const LocalReaderSetting(),
                          SettingsSwitch(
                            title: 'Mini-carte',
                            subtitle: 'Toute la feuille infinie, dans un coin',
                            icon: Icons.map_outlined,
                            pref: stows.atlasMiniMap,
                          ),
                        ],
                      ),
                      SettingsGroup(
                        title: 'Réviser',
                        children: [
                          SettingsButton(
                            title: 'Cartes de révision',
                            subtitle: 'Celles de ton prof, les tiennes, ou à importer',
                            icon: Icons.filter_none,
                            onPressed: () => context.push(RoutePaths.cards),
                          ),
                          SettingsButton(
                            title: 'Rappels',
                            subtitle: 'Un message le soir si tu n’as pas ouvert l’app',
                            icon: Icons.notifications_outlined,
                            onPressed: () => context.push(RoutePaths.rappels),
                          ),
                        ],
                      ),
                      SettingsGroup(
                        children: [
                          SettingsButton(
                            title: 'Revoir la visite',
                            subtitle:
                                'Les notes, les signes, les calculs, le prof',
                            icon: Icons.explore_outlined,
                            onPressed: () => context.push(RoutePaths.tour),
                          ),
                          const AppUpdateTile(),
                          SettingsButton(
                            title: 'Plus de réglages',
                            subtitle:
                                'La barre d’outils, les images, les dossiers…',
                            icon: Icons.tune,
                            onPressed: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (context) => const MoreSettingsPage(),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const Center(child: AppInfo()),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    stows.locale.removeListener(onChanged);
    stows.ardoiseUrl.removeListener(onChanged);
    ArdoiseHall.instance.removeListener(onChanged);
    super.dispose();
  }
}
