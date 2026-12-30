import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/accueil/tour_scenes.dart';
import 'package:saber/atlas/calc/ink_reader.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/harness/teacher_choice.dart';
import 'package:saber/atlas/prof/teacher_doors.dart';
import 'package:saber/atlas/ui/paper.dart';
import 'package:saber/atlas/ui/step_view.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';

/// Shows the app to somebody who has just installed it: how to make a note,
/// what the signs do, the calculator, and who may teach. It can be left at any
/// time, and seen again from the settings.
class TourPage extends StatefulWidget {
  const new({super.key});

  /// Whether it's still to be shown. Somebody who already has notes knows.
  static bool get isDue =>
      !stows.atlasTourSeen.value && stows.recentFiles.value.isEmpty;

  @override
  State<TourPage> createState() => _TourPageState();
}

class _TourPageState extends State<TourPage> {
  static const _count = 6;
  final _pages = PageController();
  var _page = 0;

  bool get _isLast => _page == _count - 1;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _goTo(int page) {
    if (MediaQuery.disableAnimationsOf(context)) return _pages.jumpToPage(page);
    unawaited(
      _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _leave() {
    stows.atlasTourSeen.value = true;
    // it was opened from the settings, or it was the first page
    context.canPop() ? context.pop() : context.go(HomeRoutes.routes.first.path);
  }

  Future<void> _firstNote() async {
    final path = await FileManager.newFilePath();
    if (!mounted) return;
    final router = GoRouter.of(context);
    _leave();
    unawaited(router.push(RoutePaths.editFilePath(path)));
  }

  Future<void> _openDoor(TeacherDoor door) async {
    await context.push(RoutePaths.teacher(null, door));
    if (mounted) setState(() {});
  }

  /// Whether numbers written by hand need something large to be read here.
  static bool get _fetchesReader =>
      InkReader.instance == null && !ArdoiseHall.instance.hasWholeServer;

  /// Who teaches, when somebody does.
  String? get _teacher =>
      ArdoiseHall.instance.isPaired && ArdoiseHall.instance.shares(.teacher)
      ? ArdoiseHall.instance.isOnComputer
            ? 'Celui de ton PC'
            : 'Claude Agent, sur ton serveur'
      : TeacherChoice.current?.provider.title;

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _page == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) _goTo(_page - 1);
    },
    child: Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Align(
              alignment: .centerRight,
              child: Padding(
                padding: const .fromLTRB(16, 8, 16, 0),
                child: TextButton(
                  onPressed: _leave,
                  child: const Text('Passer'),
                ),
              ),
            ),
            Expanded(
              child: PageView(
                controller: _pages,
                onPageChanged: (page) => setState(() => _page = page),
                children: [
                  const StepView(
                    title: 'Bienvenue dans Ardoise',
                    text:
                        'Tes notes, tes cours, et un prof si tu en veux un. '
                        'Je te montre l’essentiel, en 5 écrans.',
                    scene: _Icon(),
                    beginsWithScene: true,
                  ),
                  const StepView(
                    title: 'Crée une note',
                    text:
                        'Touche « + », choisis « Note » et écris. Tout '
                        's’enregistre tout seul.',
                    scene: TourNewNote(),
                  ),
                  const StepView(
                    title: 'Fais le plan de ton cours',
                    text:
                        'Écris # devant un titre, ## devant un sous-titre, et '
                        'encadre une formule. Ils font le plan de ton cours : '
                        'touche-les, et tu retrouves l’endroit.',
                    scene: TourTitles(),
                  ),
                  const StepView(
                    title: 'Les signes à la main',
                    text:
                        'Un cadre autour : c’est une formule à retenir. Une '
                        'case devant : c’est à faire. Un « ? » à la fin : tu '
                        'peux demander au prof.',
                    scene: TourSheet(
                      lines: [
                        TourLine(
                          ink: 'pH + pOH = 14',
                          icon: Icons.functions,
                          result: 'Dans « Formules »',
                          isFramed: true,
                        ),
                        TourLine(
                          ink: '☐ Finir le labo',
                          icon: Icons.playlist_add_check_rounded,
                          result: 'Dans « À faire »',
                        ),
                        TourLine(
                          ink: 'C’est quoi le pH ?',
                          icon: Icons.school_outlined,
                          result: 'Demander',
                        ),
                      ],
                    ),
                  ),
                  StepView(
                    title: 'Calcule en écrivant',
                    text:
                        'Écris un calcul, puis « = ». Le résultat arrive à '
                        'côté.${_fetchesReader ? ' La première fois, l’app '
                                  'télécharge de quoi lire ton écriture '
                                  '(180 Mo${Platform.isAndroid ? ', en Wi-Fi' : ''}).' : ''}',
                    scene: const TourSheet(
                      lines: [
                        TourLine(
                          ink: '12,5 × 4 =',
                          icon: null,
                          result: '50',
                          isInline: true,
                        ),
                        TourLine(
                          ink: 'a = 7',
                          icon: Icons.push_pin_outlined,
                          result: 'Il s’en souvient',
                        ),
                        TourLine(
                          ink: 'a × 3 =',
                          icon: null,
                          result: '21',
                          isInline: true,
                        ),
                      ],
                    ),
                  ),
                  if (_teacher == null)
                    StepView(
                      title: 'Et ton prof ?',
                      text:
                          'C’est une IA qui te fait cours au tableau et '
                          'répond à tes « ? ». Tu peux aussi choisir plus '
                          'tard.',
                      scene: TeacherDoors(onOpen: _openDoor),
                    )
                  else
                    StepView(
                      title: 'Ton prof est prêt',
                      text:
                          'Pour l’appeler : « + », puis « Ardoise avec le '
                          'prof ».',
                      scene: _Ready(_teacher!),
                    ),
                ],
              ),
            ),
            _bottom(context),
          ],
        ),
      ),
    ),
  );

  Widget _bottom(BuildContext context) => Padding(
    padding: const .fromLTRB(24, 12, 24, 20),
    child: Column(
      spacing: 18,
      children: [
        StepDots(count: _count, current: _page),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: _isLast && _teacher == null
              // the choice above is what stands out
              ? OutlinedButton(
                  onPressed: _firstNote,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: const Text('Plus tard, je commence une note'),
                )
              : FilledButton(
                  onPressed: _isLast ? _firstNote : () => _goTo(_page + 1),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: Text(switch (_page) {
                    0 => 'C’est parti',
                    _ when _isLast => 'Créer ma première note',
                    _ => 'Suivant',
                  }),
                ),
        ),
      ],
    ),
  );
}

class const _Icon() extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Center(
    child: ClipRRect(
      borderRadius: const .all(.circular(40)),
      child: SvgPicture.asset('assets/icon/icon.svg', width: 176, height: 176),
    ),
  );
}

class const _Ready(final String teacher) extends StatelessWidget {
  @override
  Widget build(BuildContext context) => PaperCard(
    child: Row(
      spacing: 14,
      children: [
        Icon(
          Icons.check_circle,
          size: 30,
          color: ColorScheme.of(context).primary,
        ),
        Expanded(
          child: Text(teacher, style: TextTheme.of(context).titleMedium),
        ),
      ],
    ),
  );
}
