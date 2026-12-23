import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/models.dart';
import '../../state/app_controller.dart';
import '../../ui/backup/backup_page.dart';
import '../../ui/capture/capture_page.dart';
import '../../ui/home/place_page.dart';
import '../../ui/navigation/app_shell.dart';
import '../../ui/notes/all_notes_page.dart';
import '../../ui/notes/archive_page.dart';
import '../../ui/notes/templates_page.dart';
import '../../ui/notes/trash_page.dart';
import '../../ui/parts.dart';
import '../../ui/reminders/reminders_page.dart';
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
  static const transfer = '/transfer';
  static const settings = '/settings';

  /// Not `/delete-account`: that is the public page in `web/delete-account`, the address given to Google Play.
  static const deleteAccount = '/settings/delete-account';
  static const room = '/settings/room';
  static const lock = '/settings/lock';
  static const help = '/help';
  static const howToUse = '/how-to-use';

  /// What another app shared, to be put in a note.
  static const capture = '/capture';
  static const shortcuts = '/shortcuts';
  // Not /privacy: that is the public HTML page (web/privacy/index.html).
  static const privacyPolicy = '/privacy-policy';
  static const sharing = '/sharing';
  static const notifications = '/notifications';
  static const reminders = '/reminders';
  static const notes = '/notes';
  static const templates = '/templates';
  static const archive = '/archive';
  static const trash = '/trash';

  static String join(String code) => '/join/$code';

  /// What a note said before each change.
  static String history(String noteId) => '/history/$noteId';

  /// Who did what in a shared top category.
  static String activity(String accountId) => '/activity/$accountId';

  static String category(String accountId, [String? categoryId]) =>
      categoryId == null ? '/c/$accountId' : '/c/$accountId/$categoryId';

  /// A place, the page of its notes and the note open in it.
  static String place(Place p, {int page = 1, String? note}) =>
      withNotes(p.isHome ? home : category(p.accountId!, p.categoryId), page: page, note: note);

  /// [path] with the page and the open note, as `?page=2&note=<id>`.
  static String withNotes(String path, {int page = 1, String? note}) {
    final query = {if (page > 1) 'page': '$page', 'note': ?note};
    return query.isEmpty ? path : Uri(path: path, queryParameters: query).toString();
  }

  /// Where the app opens for a shortcut ('note', 'list') or for something shared ('share').
  static String forCapture(String? what) => switch (what) {
    'share' => capture,
    'note' || 'list' => '$home?new=$what',
    _ => home,
  };

  /// Pages with a list of notes that one opens over, besides the places.
  static bool hasNotes(String path) => const {notes, templates, archive, trash, reminders}.contains(path);

  /// Note [id] opened from a link in the one that is open in [uri], or in its "Linked from": Back goes back there.
  static String linked(Uri uri, String id) {
    final trail = [..._trail(uri), ?noteIn(uri)];
    return _withTrail(uri, id, trail.length > _most ? trail.sublist(trail.length - _most) : trail);
  }

  /// The note that the open one was opened from, by a link. Null when it was opened from the list.
  static String? before(Uri uri) {
    final trail = _trail(uri);
    return trail.isEmpty ? null : _withTrail(uri, trail.last, trail.sublist(0, trail.length - 1));
  }

  static const _most = 20;

  static List<String> _trail(Uri uri) => [
    for (final id in (uri.queryParameters['from'] ?? '').split('.'))
      if (id.isNotEmpty) id,
  ];

  static String _withTrail(Uri uri, String id, List<String> trail) => Uri(
    path: uri.path,
    queryParameters: {
      if (pageIn(uri) > 1) 'page': '${pageIn(uri)}',
      'note': id,
      if (trail.isNotEmpty) 'from': trail.join('.'),
    },
  ).toString();

  /// A note opened from its reminder, at [line].
  static String reminder(String note, [String? line]) =>
      Uri(path: reminders, queryParameters: {'note': note, 'line': ?line}).toString();

  static int pageOf(GoRouterState state) => pageIn(state.uri);
  static int pageIn(Uri uri) => math.max(1, int.tryParse(uri.queryParameters['page'] ?? '') ?? 1);

  static String? noteOf(GoRouterState state) => noteIn(state.uri);
  static String? noteIn(Uri uri) => uri.queryParameters['note'];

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

/// [shell]: the navigator of the pages beside the menu, which has the sheets and the menus over them.
GoRouter buildRouter(
  AppController app, {
  String initialLocation = Routes.home,
  GlobalKey<NavigatorState>? shell,
}) {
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

  // A fixed key, so moving between categories changes the page in place instead of stacking a new one. Under a
  // page of its own (/archive?note=...), Home is only behind it: the page and the note are that page's.
  Page<void> placePage(GoRouterState state) {
    final mine = state.uri.path == state.matchedLocation;
    return MaterialPage(
      key: const ValueKey('place'),
      name: state.uri.path,
      child: PlacePage(
        place: Routes.placeOf(state),
        page: mine ? Routes.pageOf(state) : 1,
        noteId: mine ? Routes.noteOf(state) : null,
      ),
    );
  }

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
      // Outside the shell: the app itself is not opened for it.
      GoRoute(
        path: Routes.capture,
        pageBuilder: (_, state) => NoTransitionPage(key: state.pageKey, child: const CapturePage()),
      ),
      ShellRoute(
        navigatorKey: shell,
        builder: (_, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: Routes.home,
            // The shortcuts of the icon and the browser's share sheet open these (web/manifest.json).
            redirect: (_, state) {
              final asked = state.uri.queryParameters;
              if (state.uri.path != Routes.home) return null;
              if (asked['shared'] != null) return Routes.capture;
              final what = asked['new'];
              if (what == null) return null;
              return app.newNotePlace == null
                  ? Routes.home
                  : Routes.withNotes(Routes.home, note: app.startNote(list: what == 'list'));
            },
            pageBuilder: (_, state) => placePage(state),
            routes: [
              page(Routes.backup, () => const BackupPage()),
              later(Routes.transfer, transferPart, transferPage),
              page(Routes.settings, () => const SettingsPage()),
              page(Routes.deleteAccount, () => const DeleteAccountPage()),
              later(Routes.room, roomPart, roomPage),
              later(Routes.lock, lockPart, lockPage),
              later(Routes.help, helpPart, helpPage),
              later(Routes.howToUse, howToPart, howToUsePage),
              later(Routes.shortcuts, shortcutsPart, shortcutsPage),
              later(Routes.privacyPolicy, privacyPart, privacyPolicyPage),
              page(Routes.sharing, () => const SharingHubPage()),
              page(Routes.notifications, () => const NotificationsPage()),
              GoRoute(
                path: Routes.reminders.substring(1),
                pageBuilder: (_, state) => material(
                  state,
                  RemindersPage(noteId: Routes.noteOf(state), line: state.uri.queryParameters['line']),
                ),
              ),
              GoRoute(
                path: Routes.notes.substring(1),
                pageBuilder: (_, state) =>
                    material(state, AllNotesPage(page: Routes.pageOf(state), noteId: Routes.noteOf(state))),
              ),
              GoRoute(
                path: Routes.templates.substring(1),
                pageBuilder: (_, state) =>
                    material(state, TemplatesPage(page: Routes.pageOf(state), noteId: Routes.noteOf(state))),
              ),
              GoRoute(
                path: Routes.archive.substring(1),
                pageBuilder: (_, state) =>
                    material(state, ArchivePage(page: Routes.pageOf(state), noteId: Routes.noteOf(state))),
              ),
              GoRoute(
                path: Routes.trash.substring(1),
                pageBuilder: (_, state) =>
                    material(state, TrashPage(page: Routes.pageOf(state), noteId: Routes.noteOf(state))),
              ),
              GoRoute(
                path: 'history/:note',
                pageBuilder: (_, state) => material(
                  state,
                  PartView(
                    historyPart,
                    () => historyPage(state.pathParameters['note']!),
                    frame: (body) => Scaffold(appBar: AppBar(), body: body),
                  ),
                ),
              ),
              GoRoute(
                path: 'activity/:account',
                pageBuilder: (_, state) => material(
                  state,
                  PartView(
                    activityPart,
                    () => activityPage(state.pathParameters['account']!),
                    frame: (body) => Scaffold(appBar: AppBar(), body: body),
                  ),
                ),
              ),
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
