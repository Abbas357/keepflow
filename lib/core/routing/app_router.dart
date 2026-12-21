import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/models.dart';
import '../../state/ledger_controller.dart';
import '../../ui/accounts/accounts_page.dart';
import '../../ui/activity/activity_page.dart';
import '../../ui/backup/backup_page.dart';
import '../../ui/entry/entry_form_page.dart';
import '../../ui/home/account_screen.dart';
import '../../ui/navigation/app_shell.dart';
import '../../ui/parts.dart';
import '../../ui/settings/delete_account_page.dart';
import '../../ui/settings/settings_page.dart';
import '../../ui/sharing/join_page.dart';
import '../../ui/sharing/notifications_page.dart';
import '../../ui/sharing/sharing_hub_page.dart';
import '../../ui/transfer/transfer_page.dart';
import '../../ui/widgets/part.dart';
import '../utils/responsive.dart';

class Routes {
  Routes._();

  static const home = '/';
  static const cashIn = 'cash-in';
  static const cashOut = 'cash-out';
  static const insights = '/insights';
  static const accountSummary = '/account-summary';
  static const transactions = '/transactions';
  static const reports = '/reports';
  static const activity = '/activity';
  static const accounts = '/accounts';
  static const transfer = '/transfer';

  static String transferFrom(String accountId) => '$transfer?from=$accountId';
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

  static String account(String id) => '/account/$id';

  /// A report of an account type other than the cash book, as `typeReports` lists them.
  static String report(String name) => '/report/$name';

  static String newEntry(EntryType type, String accountId) =>
      '${account(accountId)}/${type.isIn ? cashIn : cashOut}';

  static bool carriesView(String path) => path == home || path.startsWith('/account/');

  static bool isLedger(String path) =>
      path == home || (path.startsWith('/account/') && path.split('/').length == 3);

  static String withQuery(String path, Map<String, String> query) =>
      query.isEmpty ? path : '$path?${Uri(queryParameters: query).query}';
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

GoRouter buildRouter(
  LedgerController ledger, {
  String initialLocation = Routes.home,
}) {
  // The Cash In and Cash Out popups sit on the root navigator, so their backdrop covers the whole window.
  final rootKey = GlobalKey<NavigatorState>(debugLabel: 'root');

  // Both popups share a key, so switching Cash In and Cash Out updates the address without reopening the form.
  const entryKey = ValueKey('new-entry');

  Page<void> entryPage(
    BuildContext context,
    GoRouterState state,
    EntryType type,
  ) {
    final form = EntryFormPage(type: type, routed: true);
    if (context.isPhone) {
      return MaterialPage(key: entryKey, name: state.uri.path, child: form);
    }
    return DialogPage(key: entryKey, name: state.uri.path, child: form);
  }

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

  // A fixed key, so switching accounts updates the page in place instead of animating a new one.
  Page<void> ledgerPage(GoRouterState state) =>
      MaterialPage(key: const ValueKey('ledger'), name: state.uri.path, child: const AccountScreen());

  String? homeRedirect(GoRouterState state) {
    if (state.uri.path != Routes.home) return null;
    final query = {...state.uri.queryParameters};
    final asked = query.remove('account');
    final id = ledger.accounts.any((a) => a.id == asked) ? asked! : ledger.current?.id;
    return id == null ? null : Routes.withQuery(Routes.account(id), query);
  }

  Future<String?> accountRedirect(GoRouterState state) async {
    final id = state.pathParameters['id'];
    final account = ledger.accounts.where((a) => a.id == id).firstOrNull;
    if (account == null) {
      final current = ledger.current;
      if (current == null) return null;
      final rest = state.uri.pathSegments.skip(2).map((s) => '/$s').join();
      return Routes.withQuery('${Routes.account(current.id)}$rest', state.uri.queryParameters);
    }
    if (account.id != ledger.current?.id) await ledger.selectAccount(account);
    final query = state.uri.queryParameters;
    final view = {for (final k in LedgerController.viewKeys) if (query.containsKey(k)) k: query[k]!};
    if (view.isNotEmpty && !mapEquals(view, ledger.viewQuery)) await ledger.applyQuery(query);
    return null;
  }

  return GoRouter(
    navigatorKey: rootKey,
    initialLocation: initialLocation,
    redirect: (_, state) => homeRedirect(state),
    onException: (_, _, router) => router.go(Routes.home),
    routes: [
      ShellRoute(
        builder: (_, state, child) =>
            AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(
            path: Routes.home,
            pageBuilder: (_, state) => ledgerPage(state),
            routes: [
              later(Routes.insights, reportsPart, insightsPage),
              later(Routes.accountSummary, reportsPart, accountSummaryPage),
              later(Routes.transactions, reportsPart, allTransactionsPage),
              later(Routes.reports, reportsPart, reportsPage),
              GoRoute(
                path: 'report/:name',
                pageBuilder: (_, state) {
                  final name = state.pathParameters['name']!;
                  return material(
                    state,
                    PartView(
                      typeReportPart,
                      () => typeReportPage(name),
                      frame: (body) => Scaffold(appBar: AppBar(), body: body),
                    ),
                  );
                },
              ),
              page(Routes.activity, () => const ActivityPage()),
              page(Routes.accounts, () => const AccountsPage()),
              GoRoute(
                path: Routes.transfer.substring(1),
                pageBuilder: (_, state) => material(state, TransferPage(from: state.uri.queryParameters['from'])),
              ),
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
          GoRoute(
            path: '/account/:id',
            redirect: (_, state) => accountRedirect(state),
            pageBuilder: (_, state) => ledgerPage(state),
            routes: [
              for (final type in EntryType.values)
                GoRoute(
                  path: type.isIn ? Routes.cashIn : Routes.cashOut,
                  parentNavigatorKey: rootKey,
                  // Viewers cannot add entries, even by typing the address.
                  redirect: (_, state) => ledger.canEdit
                      ? null
                      : Routes.withQuery(
                          Routes.account(state.pathParameters['id']!),
                          state.uri.queryParameters,
                        ),
                  pageBuilder: (context, state) =>
                      entryPage(context, state, type),
                ),
            ],
          ),
        ],
      ),
    ],
  );
}
