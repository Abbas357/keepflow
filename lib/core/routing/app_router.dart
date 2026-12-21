import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../ui/backup/backup_page.dart';
import '../../ui/home/place_page.dart';
import '../../ui/navigation/app_shell.dart';
import '../../ui/parts.dart';
import '../../ui/settings/delete_account_page.dart';
import '../../ui/settings/settings_page.dart';
import '../../ui/sharing/join_page.dart';
import '../../ui/sharing/notifications_page.dart';
import '../../ui/sharing/sharing_hub_page.dart';
import '../../ui/widgets/part.dart';

class Routes {
  Routes._();

  static const home = '/';
  static const backup = '/backup';
  static const settings = '/settings';

  /// Not `/delete-account`: that is the public page in `web/delete-account`, the address given to Google Play.
  static const deleteAccount = '/settings/delete-account';
  static const help = '/help';
  static const howToUse = '/how-to-use';
  // Not /privacy: that is the public HTML page (web/privacy/index.html).
  static const privacyPolicy = '/privacy-policy';
  static const sharing = '/sharing';
  static const notifications = '/notifications';

  static String join(String code) => '/join/$code';

  static String category(String accountId, [String? categoryId]) =>
      categoryId == null ? '/c/$accountId' : '/c/$accountId/$categoryId';

  static String place(Place p) => p.isHome ? home : category(p.accountId!, p.categoryId);

  /// Home or a category, the screens of tiles.
  static bool isPlace(String path) => path == home || path.startsWith('/c/');

  static Place placeOf(GoRouterState state) {
    final account = state.pathParameters['account'];
    final category = state.pathParameters['category'];
    if (account == null) return const Place.home();
    return category == null ? Place.top(account) : Place.sub(account, category);
  }
}

class DialogPage<T> extends Page<T> {
  final Widget child;
  final double width;
  final double height;

  const DialogPage({
    super.key,
    super.name,
    required this.child,
    this.width = 560,
    this.height = 640,
  });

  @override
  Route<T> createRoute(BuildContext context) => DialogRoute<T>(
    context: context,
    settings: this,
    builder: (ctx) {
      final size = MediaQuery.sizeOf(ctx);
      return Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(
          width: width,
          height: math.min(height, size.height - 48),
          child: child,
        ),
      );
    },
  );
}

GoRouter buildRouter(AppController app, {String initialLocation = Routes.home}) {
  // Explicit MaterialPages: go_router's own detection can miss and give pages with no transition.
  Page<void> material(GoRouterState state, Widget child) =>
      MaterialPage(key: state.pageKey, name: state.uri.path, child: child);

  GoRoute page(String path, Widget Function() build) => GoRoute(
    path: path.substring(1),
    pageBuilder: (_, state) => material(state, build()),
  );

  GoRoute later(String path, Part part, Widget Function() build) => page(
    path,
    () => PartView(part, build, frame: (body) => Scaffold(appBar: AppBar(), body: body)),
  );

  // A fixed key, so moving between categories changes the page in place instead of stacking a new one.
  Page<void> placePage(GoRouterState state) => MaterialPage(
    key: const ValueKey('place'),
    name: state.uri.path,
    child: PlacePage(place: Routes.placeOf(state)),
  );

  // A category that is gone (deleted, or no longer shared) opens the nearest one above it.
  String? placeRedirect(GoRouterState state) {
    final p = Routes.placeOf(state);
    final near = app.nearest(p);
    return near == p ? null : Routes.place(near);
  }

  return GoRouter(
    initialLocation: initialLocation,
    onException: (_, _, router) => router.go(Routes.home),
    routes: [
      ShellRoute(
        builder: (_, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: Routes.home,
            pageBuilder: (_, state) => placePage(state),
            routes: [
              page(Routes.backup, () => const BackupPage()),
              page(Routes.settings, () => const SettingsPage()),
              page(Routes.deleteAccount, () => const DeleteAccountPage()),
              later(Routes.help, helpPart, helpPage),
              later(Routes.howToUse, howToPart, howToUsePage),
              later(Routes.privacyPolicy, privacyPart, privacyPolicyPage),
              page(Routes.sharing, () => const SharingHubPage()),
              page(Routes.notifications, () => const NotificationsPage()),
              GoRoute(
                path: 'join/:code',
                pageBuilder: (_, state) => material(state, JoinPage(code: state.pathParameters['code']!)),
              ),
            ],
          ),
          // Siblings, not nested: each is the one page with the fixed key.
          GoRoute(
            path: '/c/:account',
            redirect: (_, state) => placeRedirect(state),
            pageBuilder: (_, state) => placePage(state),
          ),
          GoRoute(
            path: '/c/:account/:category',
            redirect: (_, state) => placeRedirect(state),
            pageBuilder: (_, state) => placePage(state),
          ),
        ],
      ),
    ],
  );
}
