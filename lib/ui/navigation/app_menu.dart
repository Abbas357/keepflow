import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/account_type.dart';
import '../../services/cloud_sync.dart';
import '../../state/ledger_controller.dart';
import '../../state/settings_controller.dart';
import 'menu_button.dart';
import 'menu_items.dart';
import 'menu_search.dart';
import 'profile_footer.dart';

export 'menu_button.dart';
export 'profile_footer.dart';

class BrandMark extends StatelessWidget {
  /// Compiled when the app is built (pubspec.yaml), so no SVG is read while it runs.
  static const svg = 'assets/brand/logo.svg';

  /// For what cannot draw SVG: the PDF report.
  static const png = 'assets/brand/app_icon.png';

  static PictureInfo? _drawn;

  /// Before the first frame: the page's own loading screen shows the logo, and it must not blink away while the file is read.
  static Future<void> preload() async => _drawn ??= await vg.loadPicture(const AssetBytesLoader(svg), null);

  final double size;
  const BrandMark({super.key, this.size = 30});

  @override
  Widget build(BuildContext context) {
    final drawn = _drawn;
    if (drawn == null) {
      return createCompatVectorGraphic(
        loader: const AssetBytesLoader(svg),
        width: size,
        height: size,
        semanticsLabel: 'Cash Flow',
      );
    }
    return Semantics(
      label: 'Cash Flow',
      image: true,
      child: CustomPaint(size: Size.square(size), painter: _MarkPainter(drawn)),
    );
  }
}

class _MarkPainter extends CustomPainter {
  final PictureInfo mark;

  const _MarkPainter(this.mark);

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..scale(size.width / mark.size.width, size.height / mark.size.height)
      ..drawPicture(mark.picture);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.mark != mark;
}

class MenuRow extends StatelessWidget {
  /// None for a page under a group.
  final IconData? icon;
  final IconData? selectedIcon;
  final String label;
  final String? badge;
  final Widget? trailing;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  const MenuRow({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.selectedIcon,
    this.badge,
    this.trailing,
    this.selected = false,
    this.collapsed = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = selected ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.82);
    final mark = Icon(selected ? selectedIcon ?? icon : icon, size: 20, color: selected ? scheme.primary : fg);

    final body = Material(
      color: selected ? scheme.primary.withValues(alpha: dark ? 0.18 : 0.12) : Colors.transparent,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        hoverColor: scheme.onSurface.withValues(alpha: 0.05),
        onTap: onTap,
        child: SizedBox(
          height: icon == null ? 36 : 40,
          width: collapsed ? 40 : null,
          child: collapsed
              ? mark
              : Row(
                  children: [
                    const SizedBox(width: 12),
                    if (icon != null) ...[mark, const SizedBox(width: 12)],
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodyMedium?.copyWith(
                          color: fg,
                          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                    if (badge != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(badge!, style: t.labelSmall?.copyWith(color: scheme.primary)),
                      ),
                    ?trailing,
                    const SizedBox(width: 10),
                  ],
                ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: collapsed
          ? Tooltip(message: label, preferBelow: false, waitDuration: const Duration(milliseconds: 300), child: body)
          : body,
    );
  }
}

class HomeLink extends StatelessWidget {
  final TextStyle? style;
  final double size;
  final VoidCallback? onOpen;

  const HomeLink({super.key, required this.style, this.size = 30, this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Home',
      waitDuration: const Duration(milliseconds: 600),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () {
          onOpen?.call();
          context.go(Routes.home);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              BrandMark(size: size),
              const SizedBox(width: 10),
              Flexible(child: Text('Cash Flow', style: style, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      ),
    );
  }
}

class MenuList extends StatelessWidget {
  final String location;
  final bool collapsed;
  final VoidCallback? onOpen;

  const MenuList({super.key, required this.location, this.collapsed = false, this.onOpen});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final line = Divider(height: 1, color: context.cash.hairline);
    final cloud = context.watch<CloudSync?>();
    final settings = context.read<SettingsController>();
    // Before sync exists (the frame at start-up), whoever signed in last time is taken to be signed in still.
    final signedIn = cloud?.signedIn ?? settings.cloudUserId != null;
    final waiting = cloud?.invitations.length ?? 0;
    // And before the ledger is read, the account open last time is taken to be open still.
    final type = context.select<LedgerController?, AccountType?>(
      (l) => l?.current == null ? AccountType.fromCode(settings.lastTypeCode) : l!.current!.type,
    );

    void go(MenuItem item) {
      onOpen?.call();
      context.go(item.path);
    }

    Widget row(MenuNode node) => switch (node) {
      MenuItem() => MenuRow(
        icon: node.icon,
        selectedIcon: node.selectedIcon,
        label: node.label,
        badge: node.path == Routes.sharing && waiting > 0 ? '$waiting' : null,
        collapsed: collapsed,
        selected: node.isCurrent(location),
        onTap: () => go(node),
      ),
      MenuGroup() when collapsed => _RailGroup(group: node, location: location),
      MenuGroup() => _GroupRows(group: node, location: location, onGo: go),
    };

    return Column(
      crossAxisAlignment: collapsed ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
      children: [
        for (final (i, section) in menuFor(type).indexed) ...[
          if (collapsed && i > 0)
            Padding(padding: const EdgeInsets.symmetric(vertical: 9), child: SizedBox(width: 24, child: line)),
          if (!collapsed) ...[
            if (i > 0) Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 0), child: line),
            Padding(
              padding: EdgeInsets.fromLTRB(12, i == 0 ? 6 : 16, 12, 6),
              child: Text(
                section.title.toUpperCase(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.labelSmall?.copyWith(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8),
              ),
            ),
          ],
          for (final node in section.nodes)
            if (signedIn || node is! MenuItem || !node.signedInOnly) row(node),
        ],
      ],
    );
  }
}

class _GroupRows extends StatefulWidget {
  final MenuGroup group;
  final String location;
  final ValueChanged<MenuItem> onGo;

  const _GroupRows({required this.group, required this.location, required this.onGo});

  @override
  State<_GroupRows> createState() => _GroupRowsState();
}

class _GroupRowsState extends State<_GroupRows> {
  /// The page the group was closed on: folding the sidebar and opening it again builds this anew, and must not open the group there again.
  static String? _closedOn;

  late final SettingsController _settings = context.read<SettingsController>();
  late bool _open = _settings.menuGroupOpen || _opensItself;

  bool get _opensItself => widget.group.isCurrent(widget.location) && widget.location != _closedOn;

  @override
  void didUpdateWidget(_GroupRows old) {
    super.didUpdateWidget(old);
    if (widget.location == old.location) return;
    _closedOn = null;
    if (_opensItself) _open = true;
  }

  /// Only what the person chose is remembered, not the group opening itself.
  void _toggle() {
    setState(() => _open = !_open);
    _settings.saveMenuGroupOpen(_open);
    _closedOn = !_open && widget.group.isCurrent(widget.location) ? widget.location : null;
  }

  @override
  Widget build(BuildContext context) {
    final group = widget.group;
    final still = MediaQuery.disableAnimationsOf(context);
    final time = still ? Duration.zero : const Duration(milliseconds: 160);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MenuRow(
          icon: group.icon,
          selectedIcon: group.selectedIcon,
          label: group.label,
          selected: !_open && group.isCurrent(widget.location),
          onTap: _toggle,
          trailing: AnimatedRotation(
            turns: _open ? 0.5 : 0,
            duration: time,
            child: Icon(Icons.expand_more_rounded, size: 20, color: context.cash.muted),
          ),
        ),
        AnimatedSize(
          duration: time,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !_open
              ? const SizedBox(width: double.infinity)
              : Container(
                  margin: const EdgeInsets.only(left: 21),
                  padding: const EdgeInsets.only(left: 10),
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: Theme.of(context).colorScheme.outline))),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final item in group.items)
                        MenuRow(
                          label: item.label,
                          selected: item.isCurrent(widget.location),
                          onTap: () => widget.onGo(item),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _RailGroup extends StatelessWidget {
  final MenuGroup group;
  final String location;

  const _RailGroup({required this.group, required this.location});

  Future<void> _pages(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(Offset.zero, ancestor: overlay);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    // Taken now: Ctrl+B can fold the rail away while its menu is still open.
    final router = GoRouter.of(context);
    final item = await showMenu<MenuItem>(
      context: context,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(at.dx + box.size.width + 10, at.dy, 0, 0),
        Offset.zero & overlay.size,
      ),
      constraints: const BoxConstraints(minWidth: 220),
      items: [
        PopupMenuItem(enabled: false, height: 32, child: Text(group.label.toUpperCase(), style: t.labelSmall)),
        for (final item in group.items)
          PopupMenuItem(
            value: item,
            height: 40,
            child: Row(
              children: [
                Icon(
                  item.isCurrent(location) ? item.selectedIcon : item.icon,
                  size: 20,
                  color: item.isCurrent(location) ? scheme.primary : null,
                ),
                const SizedBox(width: 12),
                Text(
                  item.label,
                  style: t.bodyMedium?.copyWith(fontWeight: item.isCurrent(location) ? FontWeight.w600 : null),
                ),
              ],
            ),
          ),
      ],
    );
    if (item != null) router.go(item.path);
  }

  @override
  Widget build(BuildContext context) => MenuRow(
    icon: group.icon,
    selectedIcon: group.selectedIcon,
    label: group.label,
    collapsed: true,
    selected: group.isCurrent(location),
    onTap: () => _pages(context),
  );
}

class AppMenu extends StatelessWidget {
  final bool permanent;

  /// Given by the frame drawn at start-up, where there is no router to ask.
  final String? location;
  final bool footer;

  const AppMenu({super.key, this.permanent = false, this.location, this.footer = true});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final c = context.cash;
    final location = this.location ?? GoRouterState.of(context).uri.path;
    void close() {
      if (!permanent) Navigator.of(context).pop();
    }

    final body = SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 8),
            child: Row(
              children: [
                Expanded(child: HomeLink(style: t.titleLarge, onOpen: close)),
                IconButton(
                  tooltip: 'Search menu',
                  icon: Icon(Icons.search_rounded, color: c.muted),
                  onPressed: () => showMenuSearch(context),
                ),
                if (!permanent)
                  IconButton(tooltip: 'Close menu', icon: SidebarIcon(color: c.muted), onPressed: close),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: MenuList(location: location, onOpen: close),
            ),
          ),
          if (footer) ...[
            Divider(height: 1, color: c.hairline),
            Padding(
              padding: const EdgeInsets.all(8),
              child: ProfileFooter(onOpen: close),
            ),
          ],
        ],
      ),
    );

    if (permanent) return Material(color: scheme.surface, child: body);
    return Drawer(width: 304, child: body);
  }
}
