import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:saber/atlas/hall/ardoise_hall.dart';
import 'package:saber/atlas/hall/sidebar.dart';
import 'package:saber/components/navbar/bottom_navbar.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/routes.dart';
import 'package:saber/pages/home/home.dart';
import 'package:saber/pages/home/whiteboard.dart';
import 'package:stow_codecs/stow_codecs.dart';

/// What leads from a page of the home to the others: a bar at the bottom of a
/// phone, the courses beside the page where there's room.
class ResponsiveNavbar extends HookWidget {
  const new({
    super.key,
    required this.body,
    required this.subpage,
    this.folder,
  });

  final Widget body;
  final String subpage;

  /// The folder on the screen.
  final String? folder;

  static var isLargeScreen = true;

  Future<void> _go(BuildContext context, String location) async {
    // Atlas: the whiteboard is saved before one leaves it
    if (subpage == HomePage.whiteboardSubpage) {
      if (Whiteboard.savingState case .waitingToSave || .saving) {
        if (!await Whiteboard.save() || !context.mounted) return;
      }
    }
    context.go(location);
  }

  @override
  Widget build(BuildContext context) {
    useListenable(stows.locale); // update navbar text
    useListenable(ArdoiseHall.instance); // the teacher can be there or not
    final screenSize = MediaQuery.sizeOf(context);
    final layoutSize = useValueListenable(stows.layoutSize);
    isLargeScreen = switch (layoutSize) {
      .auto => screenSize.width >= 600,
      .phone => false,
      .tablet => true,
    };

    if (isLargeScreen) {
      final hasSidebar = screenSize.width >= 1000;
      final width = hasSidebar ? Sidebar.width : SideRail.width;
      return Scaffold(
        body: Row(
          crossAxisAlignment: .stretch,
          children: [
            if (hasSidebar)
              Sidebar(
                subpage: subpage,
                folder: folder,
                onGo: (location) => _go(context, location),
              )
            else
              SideRail(
                subpage: subpage,
                folder: folder,
                onGo: (location) => _go(context, location),
              ),
            Expanded(
              // the page has no more than that
              child: MediaQuery(
                data: MediaQuery.of(context)
                    .removePadding(removeLeft: true)
                    // this Scaffold is already above the keyboard
                    .removeViewInsets(removeBottom: true)
                    .copyWith(
                      size: Size(screenSize.width - width, screenSize.height),
                    ),
                child: body,
              ),
            ),
          ],
        ),
      );
    }

    final navbarClearance = BottomNavbar.clearanceHeightOf(context);
    final mediaQuery = MediaQuery.of(context);
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Stack(
        children: [
          MediaQuery(
            data: mediaQuery.copyWith(
              padding: mediaQuery.padding + .only(bottom: navbarClearance),
              viewPadding:
                  mediaQuery.viewPadding + .only(bottom: navbarClearance),
            ),
            child: body,
          ),
          PositionedDirectional(
            bottom: 0,
            end: 0,
            child: BottomNavbar(
              selectedIndex: HomePage.subpages.indexOf(subpage),
              onDestinationSelected: (index) =>
                  _go(context, HomeRoutes.routes[index].path),
            ),
          ),
        ],
      ),
    );
  }
}

enum LayoutSize {
  auto,
  phone,
  tablet;

  static const codec = EnumCodec(values);
}
