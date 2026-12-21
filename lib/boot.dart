import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/config/cloud_config.dart';
import 'core/config/page_base_io.dart' if (dart.library.js_interop) 'core/config/page_base_web.dart';
import 'core/theme/app_theme.dart';
import 'core/utils/device_region.dart';
import 'core/utils/platform.dart';
import 'core/utils/responsive.dart';
import 'data/db/app_database.dart';
import 'data/models/models.dart';
import 'data/repositories/ledger_repository.dart';
import 'services/ads/ads.dart';
import 'services/cloud_sync.dart';
import 'services/due_sources.dart';
import 'services/goal_notices.dart' deferred as goal_notices;
import 'services/install_report.dart';
import 'services/notifier.dart';
import 'services/push.dart';
import 'services/reminders.dart';
import 'state/ledger_controller.dart';
import 'state/settings_controller.dart';
import 'ui/navigation/app_menu.dart';
import 'ui/navigation/app_shell.dart';
import 'ui/parts.dart';

class _Step {
  final String label;
  final double share;
  const _Step(this.label, this.share);
}

const _settings = _Step('Reading settings', 0.2);
const _dates = _Step('Preparing dates', 0.1);
const _signIn = _Step('Checking sign-in', 0.1);
const _database = _Step('Opening your books', 0.35);
const _accounts = _Step('Loading accounts', 0.25);
const _steps = [_settings, _dates, _signIn, _database, _accounts];

class BootApp extends StatefulWidget {
  final bool cloud;

  const BootApp({super.key, this.cloud = true});

  @override
  State<BootApp> createState() => _BootAppState();
}

class _BootAppState extends State<BootApp> {
  /// Where the page's own loading bar stops (web/flutter_bootstrap.js).
  static const _webStart = 0.85;

  final _done = <_Step>{};
  SettingsController? _prefs;
  bool _shown = false;
  bool _slow = false;
  Timer? _slowTimer;
  _Step? _failed;
  Object? _error;
  StackTrace? _stack;
  Widget? _app;

  @override
  void initState() {
    super.initState();
    // Nothing is drawn until the theme the person chose is known, so the wrong one never flashes.
    WidgetsBinding.instance.deferFirstFrame();
    _start();
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    super.dispose();
  }

  void _show() {
    if (_shown) return;
    _shown = true;
    WidgetsBinding.instance.allowFirstFrame();
    WidgetsBinding.instance.addPostFrameCallback((_) => pageMark('cashflow-frame'));
  }

  double get _progress {
    final done = _done.fold(0.0, (sum, step) => sum + step.share);
    return kIsWeb ? _webStart + (1 - _webStart) * done : 0.05 + 0.95 * done;
  }

  _Step? get _waitingOn => _steps.where((s) => !_done.contains(s)).firstOrNull;

  /// The steps run side by side, so each is started here and awaited where its result is needed.
  Future<T> _run<T>(_Step step, Future<T> Function() work) {
    final result = () async {
      try {
        final value = await work();
        if (mounted) setState(() => _done.add(step));
        return value;
      } catch (_) {
        _failed ??= step;
        rethrow;
      }
    }();
    // A step that fails before it is awaited is reported when it is awaited, not as a stray error.
    result.ignore();
    return result;
  }

  Future<void> _start() async {
    setState(() {
      _error = null;
      _stack = null;
      _failed = null;
      _slow = false;
      _done.clear();
    });
    _slowTimer?.cancel();
    _slowTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _slow = true);
    });
    try {
      // Opening the books takes longest, so it starts first and everything else runs beside it.
      final database = _run(_database, AppDatabase.open);
      final dates = _run(_dates, () => initializeDateFormatting('en'));
      final logo = BrandMark.preload().timeout(const Duration(seconds: 2)).catchError((_) {});
      final settings = SettingsController(await _run(_settings, SharedPreferences.getInstance));
      await logo;
      setState(() => _prefs = settings);
      _show();

      final signIn = widget.cloud && CloudConfig.enabled
          ? _run(
              _signIn,
              () => Supabase.initialize(
                url: CloudConfig.url,
                publishableKey: CloudConfig.publishableKey,
                // Desktop apps never get a sign-in link back.
                authOptions: FlutterAuthClientOptions(
                  detectSessionInUri: CloudConfig.signInSupported,
                ),
              ),
            )
          : _run(_signIn, () async {});
      final country = widget.cloud && settings.country == null ? _findCountry(settings) : null;
      if (!kIsWeb) await warmParts();

      await dates;
      await signIn;
      final repo = LedgerRepository(await database, Actor(settings.userId, settings.displayName));
      final ledger = LedgerController(repo, settings);
      await _run(_accounts, ledger.load);
      // On the very first run the country sets the currency: worth a moment, never a long wait.
      await country?.timeout(const Duration(milliseconds: 800), onTimeout: () {});
      _slowTimer?.cancel();
      final cloud = CloudSync(ledger, settings);
      if (!mounted) return;
      setState(() {
        _app = MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: ledger),
            ChangeNotifierProvider.value(value: cloud),
          ],
          child: const CashFlowApp(),
        );
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => _afterFirstScreen(settings, ledger, cloud));
    } catch (error, stack) {
      _slowTimer?.cancel();
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'cash_flow startup',
          context: ErrorDescription(
            'while ${_failed?.label.toLowerCase() ?? 'starting'}',
          ),
        ),
      );
      if (mounted) {
        setState(() {
          _error = error;
          _stack = stack;
        });
      }
      _show();
    }
  }

  Future<void> _findCountry(SettingsController settings) async {
    try {
      final country = await DeviceRegion.detect();
      if (country != null && settings.country == null) await settings.setCountry(country);
    } catch (_) {
      // The currency can be chosen in Settings.
    }
  }

  /// What the first screen does not need: it is on screen before any of this starts.
  Future<void> _afterFirstScreen(SettingsController settings, LedgerController ledger, CloudSync cloud) async {
    pageMark('cashflow-ready');
    if (!widget.cloud) return;
    unawaited(_loadItalic());
    // Sync registers the phone for pushes, so Firebase comes before it.
    await Push.initialize();
    unawaited(Notifier.prepare());
    unawaited(cloud.start());
    if (CloudConfig.enabled) InstallReport(settings).start();
    Reminders(ledger, settings, dueSources).start();
    _watchGoals(ledger, settings);
    unawaited(Ads.start());
  }

  /// Italic is drawn in one place, so a deploy leaves it out of the fonts fetched before the first frame (tool/web_cache_bust.dart). Web only: a phone has it already, and there a font loaded this way would stand in for the whole family.
  static Future<void> _loadItalic() async {
    if (!kIsWeb) return;
    try {
      final italic = FontLoader('Roboto')..addFont(rootBundle.load('assets/fonts/roboto-italic.ttf'));
      await italic.load();
    } catch (_) {
      // Slanted by the engine until the next start.
    }
  }

  /// Milestone notices only matter once there is a Savings Goal account; on the web their code is fetched then.
  void _watchGoals(LedgerController ledger, SettingsController settings) {
    void check() {
      if (ledger.loading || !ledger.accounts.any((a) => a.type == AccountType.savings)) return;
      ledger.removeListener(check);
      unawaited(() async {
        try {
          await goal_notices.loadLibrary();
          goal_notices.GoalNotices(ledger, settings).start();
        } catch (_) {
          ledger.addListener(check);
        }
      }());
    }

    ledger.addListener(check);
    check();
  }

  @override
  Widget build(BuildContext context) {
    final failed = _error == null
        ? null
        : _Failed(step: _failed?.label, error: _error!, stack: _stack, onRetry: _start);
    final settings = _prefs;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 150),
        child:
            _app ??
            _BootShell(
              key: const ValueKey('boot'),
              settings: settings,
              child: settings == null
                  ? failed ?? const SizedBox.shrink()
                  : _Frame(
                      settings: settings,
                      child: failed ?? _Loading(progress: _progress, waitingOn: _slow ? _waitingOn?.label : null),
                    ),
            ),
      ),
    );
  }
}

/// No MaterialApp here: its Navigator would tell the browser it is at `/` and overwrite the address before the real router reads it.
class _BootShell extends StatefulWidget {
  final SettingsController? settings;
  final Widget child;

  const _BootShell({super.key, required this.settings, required this.child});

  @override
  State<_BootShell> createState() => _BootShellState();
}

class _BootShellState extends State<_BootShell> {
  /// The menu's tooltips need an Overlay, which a Navigator would have brought.
  late final _entry = OverlayEntry(builder: (_) => widget.child);

  @override
  void didUpdateWidget(_BootShell old) {
    super.didUpdateWidget(old);
    _entry.markNeedsBuild();
  }

  @override
  void dispose() {
    _entry
      ..remove()
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final system = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final dark = switch (widget.settings?.themeMode ?? ThemeMode.system) {
      ThemeMode.dark => true,
      ThemeMode.light => false,
      ThemeMode.system => system,
    };
    return Localizations(
      locale: const Locale('en'),
      delegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate,
      ],
      child: Theme(
        data: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
        child: ScaffoldMessenger(child: Overlay(initialEntries: [_entry])),
      ),
    );
  }
}

/// The app's own frame, drawn from settings alone: the menu or the top bar where the app will put them, and [child] where the page will be. web/index.html draws the same before Flutter is there.
class _Frame extends StatelessWidget {
  final SettingsController settings;
  final Widget child;

  const _Frame({required this.settings, required this.child});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final page = Scaffold(body: child);
    // Where the router will start, so the menu already marks that page.
    final location = Uri.parse(WidgetsBinding.instance.platformDispatcher.defaultRouteName).path;
    if (context.width < Breakpoints.desktop) {
      return Scaffold(
        appBar: AppBar(automaticallyImplyLeading: false, leading: const Center(child: SidebarIcon())),
        body: child,
      );
    }
    // Looked at, not used: nothing in it can be pressed before the router is there.
    Widget still(Widget menu) => ChangeNotifierProvider.value(
      value: settings,
      child: IgnorePointer(child: ExcludeSemantics(child: menu)),
    );
    if (!isDesktopLike) {
      return Row(
        children: [
          SizedBox(width: 288, child: still(AppMenu(permanent: true, location: location, footer: false))),
          VerticalDivider(width: 1, color: context.cash.hairline),
          Expanded(child: page),
        ],
      );
    }
    final collapsed = settings.sidebarCollapsed;
    return ColoredBox(
      color: scheme.surface,
      child: Row(
        children: [
          SizedBox(
            width: SidebarSize.of(settings),
            child: Material(
              color: scheme.surface,
              child: still(AppSidebar(location: location, collapsed: collapsed, onToggle: () {}, footer: false)),
            ),
          ),
          SizedBox(
            width: SidebarSize.edge,
            child: Center(child: Container(width: 1, color: context.cash.hairline)),
          ),
          Expanded(child: page),
        ],
      ),
    );
  }
}

class _Loading extends StatelessWidget {
  final double progress;
  final String? waitingOn;

  const _Loading({required this.progress, this.waitingOn});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final track = dark ? const Color(0xFF26302B) : const Color(0xFFDCE5E0);
    final fill = Theme.of(context).colorScheme.primary;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BrandMark(size: 96),
            const SizedBox(height: 28),
            Semantics(
              label: 'Loading Cash Flow',
              value: '${(progress * 100).round()}%',
              child: Container(
                width: 140,
                height: 4,
                decoration: BoxDecoration(
                  color: track,
                  borderRadius: BorderRadius.circular(2),
                ),
                alignment: Alignment.centerLeft,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: progress),
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 400),
                  curve: Curves.easeOut,
                  builder: (_, value, _) => FractionallySizedBox(
                    widthFactor: value.clamp(0, 1),
                    child: Container(
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 0,
              child: OverflowBox(
                maxHeight: 60,
                alignment: Alignment.topCenter,
                child: AnimatedOpacity(
                  opacity: waitingOn == null ? 0 : 1,
                  duration: const Duration(milliseconds: 300),
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16),
                    child: Text(
                      waitingOn == null ? '' : '$waitingOn…',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Failed extends StatelessWidget {
  final String? step;
  final Object error;
  final StackTrace? stack;
  final VoidCallback onRetry;

  const _Failed({
    required this.step,
    required this.error,
    required this.stack,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final details =
        'Cash Flow could not start'
        '${step == null ? '' : ' while ${step!.toLowerCase()}'}.\n\n$error\n\n$stack';

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(24),
              children: [
                const Center(child: BrandMark(size: 72)),
                const SizedBox(height: 20),
                Text(
                  'Cash Flow could not start',
                  style: t.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  step == null
                      ? 'Something went wrong while starting.'
                      : 'Something went wrong while ${step!.toLowerCase()}.',
                  style: t.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(AppTheme.radius),
                  ),
                  child: Text(
                    '$error',
                    style: t.bodySmall?.copyWith(fontFamily: 'monospace'),
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                ),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: details));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Details copied')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy details'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
