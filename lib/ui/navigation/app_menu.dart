import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

import '../../core/routing/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';
import '../../services/cloud_sync.dart';
import '../../state/settings_controller.dart';
import 'menu_button.dart';
import 'menu_items.dart';
import 'menu_tree.dart';
import 'search_keys.dart';
import 'profile_footer.dart';

export 'menu_button.dart';
export 'profile_footer.dart';

class BrandMark extends StatelessWidget {
  /// Compiled when the app is built (pubspec.yaml), so no SVG is read while it runs.
  static const svg = 'assets/brand/logo.svg';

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
        semanticsLabel: 'KeepFlow',
      );
    }
    return Semantics(
      label: 'KeepFlow',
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
          height: collapsed ? 40 : context.rowOf(icon == null ? 36 : 40),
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
              Flexible(
                child: FittedBox(fit: BoxFit.scaleDown, child: Text('KeepFlow', style: style)),
              ),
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
    final line = Divider(height: 1, color: context.tone.hairline);
    final cloud = context.watch<CloudSync?>();
    final settings = context.read<SettingsController>();
    // Before sync exists (the frame at start-up), whoever signed in last time is taken to be signed in still.
    final signedIn = cloud?.signedIn ?? settings.cloudUserId != null;
    final waiting = cloud?.invitations.length ?? 0;

    void go(MenuItem item) {
      onOpen?.call();
      context.go(item.path);
    }

    Widget row(MenuItem item) => MenuRow(
      icon: item.icon,
      selectedIcon: item.selectedIcon,
      label: item.label,
      badge: item.path == Routes.sharing && waiting > 0 ? '$waiting' : null,
      collapsed: collapsed,
      // With the tree under it, Home is marked only on Home: the tree marks the category.
      selected: item.path == Routes.home && !collapsed ? location == Routes.home : item.isCurrent(location),
      onTap: () => go(item),
    );

    return Column(
      crossAxisAlignment: collapsed ? CrossAxisAlignment.center : CrossAxisAlignment.stretch,
      children: [
        for (final (i, section) in menu.indexed) ...[
          if (collapsed && i > 0)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: SizedBox(width: 24, child: line),
            ),
          if (!collapsed) ...[
            if (i > 0) Padding(padding: const EdgeInsets.fromLTRB(12, 10, 12, 0), child: line),
            if (section.title case final title?)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
                child: Text(
                  title.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.labelSmall?.copyWith(fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: 0.8),
                ),
              )
            else
              const SizedBox(height: 6),
          ],
          for (final item in section.items)
            if (signedIn || !item.signedInOnly) ...[
              row(item),
              if (item.path == Routes.home && !collapsed) MenuTree(location: location, onOpen: onOpen),
            ],
        ],
      ],
    );
  }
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
    final c = context.tone;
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
                Expanded(
                  child: HomeLink(style: t.titleLarge, onOpen: close),
                ),
                IconButton(
                  tooltip: 'Search',
                  icon: Icon(Icons.search_rounded, color: c.muted),
                  onPressed: () {
                    close();
                    openSearch(context);
                  },
                ),
                if (!permanent)
                  IconButton(
                    tooltip: 'Close menu',
                    icon: SidebarIcon(color: c.muted),
                    onPressed: close,
                  ),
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
