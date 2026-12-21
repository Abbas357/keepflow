import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/platform.dart';
import '../../core/utils/responsive.dart';
import '../../state/settings_controller.dart';
import '../notes/new_note.dart';
import 'app_menu.dart';
import 'menu_search.dart';

class AppShell extends StatelessWidget {
  final String location;
  final Widget child;

  const AppShell({super.key, required this.location, required this.child});

  @override
  Widget build(BuildContext context) => NewNoteKeys(child: _layout(context));

  Widget _layout(BuildContext context) {
    if (context.width < Breakpoints.desktop) return child;
    if (!isDesktopLike) {
      return Row(
        children: [
          const SizedBox(width: 288, child: AppMenu(permanent: true)),
          VerticalDivider(width: 1, color: context.tone.hairline),
          Expanded(child: child),
        ],
      );
    }
    return _Sidebared(location: location, child: child);
  }
}

/// Also read by the frame drawn at start-up (lib/boot.dart) and by web/index.html, so the menu is already where it will be.
class SidebarSize {
  SidebarSize._();

  static const normal = 272.0;
  static const min = 220.0;
  static const max = 420.0;
  static const rail = 60.0;
  static const edge = 9.0;

  static double open(SettingsController s) => (s.sidebarWidth ?? normal).clamp(min, max);

  static double of(SettingsController s) => s.sidebarCollapsed ? rail : open(s);
}

class _Sidebared extends StatefulWidget {
  final String location;
  final Widget child;

  const _Sidebared({required this.location, required this.child});

  @override
  State<_Sidebared> createState() => _SidebaredState();
}

class _SidebaredState extends State<_Sidebared> {
  static const _snapToRail = 170.0;

  late final SettingsController _settings = context.read<SettingsController>();
  late double _width = SidebarSize.open(_settings);
  late bool _collapsed = _settings.sidebarCollapsed;
  bool _dragging = false;
  bool _hoverEdge = false;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Listened to globally so the shortcuts work whatever has focus.
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    final ctrl =
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (!ctrl || !mounted) return false;
    if (e.logicalKey == LogicalKeyboardKey.keyK) {
      // Only when no popup is already open over the page.
      if (ModalRoute.of(context)?.isCurrent ?? true) showMenuSearch(context);
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.keyB) {
      _toggle();
      return true;
    }
    return false;
  }

  void _save() => _settings.saveSidebar(width: _width, collapsed: _collapsed);

  void _toggle() {
    setState(() => _collapsed = !_collapsed);
    _save();
  }

  void _dragStart(DragStartDetails d) {
    setState(() => _dragging = true);
    _follow(d.globalPosition);
  }

  void _dragUpdate(DragUpdateDetails d) => _follow(d.globalPosition);

  void _follow(Offset global) {
    final box = context.findRenderObject()! as RenderBox;
    final x = box.globalToLocal(global).dx - SidebarSize.edge / 2;
    setState(() {
      if (x < _snapToRail) {
        _collapsed = true;
      } else {
        _collapsed = false;
        _width = x.clamp(SidebarSize.min, SidebarSize.max);
      }
    });
  }

  void _dragEnd([DragEndDetails? _]) {
    setState(() => _dragging = false);
    _save();
  }

  void _reset() {
    setState(() {
      _width = SidebarSize.normal;
      _collapsed = false;
    });
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = context.tone;
    final width = _collapsed ? SidebarSize.rail : _width;
    final edgeActive = _dragging || _hoverEdge;

    // Painted, so the resize edge never shows the bare window through.
    return ColoredBox(
      color: scheme.surface,
      child: Row(
        children: [
          AnimatedContainer(
            duration: _dragging
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            width: width,
            child: Material(
              color: scheme.surface,
              child: AppSidebar(
                location: widget.location,
                collapsed: _collapsed,
                onToggle: _toggle,
              ),
            ),
          ),
          MouseRegion(
            cursor: SystemMouseCursors.resizeColumn,
            onEnter: (_) => setState(() => _hoverEdge = true),
            onExit: (_) => setState(() => _hoverEdge = false),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: _dragStart,
              onHorizontalDragUpdate: _dragUpdate,
              onHorizontalDragEnd: _dragEnd,
              onHorizontalDragCancel: _dragEnd,
              onDoubleTap: _reset,
              child: Tooltip(
                message: 'Drag to resize, double-click to reset',
                waitDuration: const Duration(milliseconds: 800),
                child: SizedBox(
                  width: SidebarSize.edge,
                  child: Center(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 120),
                      width: edgeActive ? 3 : 1,
                      color: edgeActive
                          ? scheme.primary.withValues(alpha: 0.6)
                          : c.hairline,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(child: widget.child),
        ],
      ),
    );
  }
}

class AppSidebar extends StatelessWidget {
  final String location;
  final bool collapsed;
  final VoidCallback onToggle;

  /// Off in the frame drawn at start-up, where who is signed in is not known yet.
  final bool footer;

  const AppSidebar({
    super.key,
    required this.location,
    required this.collapsed,
    required this.onToggle,
    this.footer = true,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.tone;
    final line = Divider(height: 1, color: c.hairline);

    final search = IconButton(
      tooltip: 'Search (Ctrl+K)',
      icon: Icon(Icons.search_rounded, color: c.muted),
      onPressed: () => showMenuSearch(context),
    );

    // While the width animates between rail and full, the full layout would overflow; switch layouts only when there is room.
    return LayoutBuilder(
      builder: (context, box) {
        final rail = collapsed || box.maxWidth < 200;
        if (rail) {
          return SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 10),
                _LogoButton(onOpen: onToggle),
                search,
                const SizedBox(height: 6),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: MenuList(location: location, collapsed: true),
                  ),
                ),
                if (footer) ...[
                  SizedBox(width: 24, child: line),
                  const SizedBox(height: 6),
                  const ProfileFooter(collapsed: true),
                ],
                const SizedBox(height: 8),
              ],
            ),
          );
        }
        return SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 6, 6),
                child: Row(
                  children: [
                    Expanded(child: HomeLink(size: 26, style: t.titleMedium)),
                    search,
                    IconButton(
                      tooltip: 'Close sidebar (Ctrl+B)',
                      icon: SidebarIcon(color: c.muted),
                      onPressed: onToggle,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: MenuList(location: location),
                ),
              ),
              if (footer) ...[
                line,
                const Padding(padding: EdgeInsets.all(8), child: ProfileFooter()),
              ],
            ],
          ),
        );
      },
    );
  }
}

/// The top of the rail: the logo, which gives way to the sidebar button under the pointer or the keyboard.
class _LogoButton extends StatefulWidget {
  final VoidCallback onOpen;

  const _LogoButton({required this.onOpen});

  @override
  State<_LogoButton> createState() => _LogoButtonState();
}

class _LogoButtonState extends State<_LogoButton> {
  bool _hover = false;
  bool _focus = false;

  @override
  Widget build(BuildContext context) {
    final button = _hover || _focus;
    final time = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 120);
    return Tooltip(
      message: 'Open sidebar (Ctrl+B)',
      child: Semantics(
        button: true,
        label: 'Open sidebar',
        onTap: widget.onOpen,
        excludeSemantics: true,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: widget.onOpen,
          onHover: (over) => setState(() => _hover = over),
          onFocusChange: (on) => setState(() => _focus = on),
          child: SizedBox.square(
            dimension: 40,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedOpacity(opacity: button ? 0 : 1, duration: time, child: const BrandMark(size: 26)),
                AnimatedOpacity(
                  opacity: button ? 1 : 0,
                  duration: time,
                  child: SidebarIcon(color: context.tone.muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
