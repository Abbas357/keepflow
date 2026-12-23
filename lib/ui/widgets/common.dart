import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/responsive.dart';

class SectionCard extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const SectionCard({
    super.key,
    this.title,
    this.trailing,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null) ...[
              Row(
                children: [
                  Expanded(child: Text(title!, style: Theme.of(context).textTheme.titleMedium)),
                  ?trailing,
                ],
              ),
              const SizedBox(height: 12),
            ],
            child,
          ],
        ),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final Widget? action;

  const EmptyState({super.key, required this.icon, required this.title, required this.message, this.action});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    // Scrolls when space is short (a phone on its side, or with the keyboard up) instead of overflowing.
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32).clearOfSystemBars(context),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.1), shape: BoxShape.circle),
              child: Icon(icon, size: 34, color: scheme.primary),
            ),
            const SizedBox(height: 16),
            Text(title, style: t.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(
              message,
              style: t.bodyMedium?.copyWith(color: context.tone.muted),
              textAlign: TextAlign.center,
            ),
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Delete',
  bool destructive = true,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: AppTheme.errorColor,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(88, 44),
                )
              : FilledButton.styleFrom(minimumSize: const Size(88, 44)),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return ok ?? false;
}

Future<String?> promptText(
  BuildContext context, {
  required String title,
  String initial = '',
  String label = 'Name',
  String action = 'Save',
}) {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      void submit() {
        final v = ctrl.text.trim();
        if (v.isNotEmpty) Navigator.pop(ctx, v);
      }

      return AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 380,
          child: TextField(
            controller: ctrl,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: label),
            onSubmitted: (_) => submit(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(88, 44)),
            onPressed: submit,
            child: Text(action),
          ),
        ],
      );
    },
  );
}

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

Future<T?> openAdaptive<T>(BuildContext context, Widget page, {double width = 560, double height = 720}) {
  if (context.isPhone) {
    return Navigator.of(context).push<T>(MaterialPageRoute(builder: (_) => page));
  }
  return showDialog<T>(
    context: context,
    builder: (ctx) {
      final size = MediaQuery.sizeOf(ctx);
      return Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        child: SizedBox(width: width, height: height.clamp(0, size.height - 48), child: page),
      );
    },
  );
}

extension ClearOfSystemBars on EdgeInsets {
  /// Android draws the app behind its navigation bar, and a list given its own padding no longer leaves room for it.
  EdgeInsets clearOfSystemBars(BuildContext context) {
    final system = MediaQuery.paddingOf(context);
    return copyWith(left: left + system.left, right: right + system.right, bottom: bottom + system.bottom);
  }
}

class PageBody extends StatelessWidget {
  final List<Widget> children;
  final double maxWidth;

  const PageBody({super.key, required this.children, this.maxWidth = 820});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.symmetric(horizontal: context.isPhone ? 16 : 24, vertical: 16).clearOfSystemBars(context),
      children: [
        MaxWidth(
          maxWidth: maxWidth,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
        ),
      ],
    );
  }
}

/// A setting picked from a short list, at the end of its row, or under its words where the text is large.
class PickTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Map<int, String> choices;
  final int value;
  final ValueChanged<int> onPicked;

  const PickTile({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.choices,
    required this.value,
    required this.onPicked,
  });

  @override
  Widget build(BuildContext context) {
    final large = context.isPhone && context.textGrowth > 1.3;
    final pick = DropdownButton<int>(
      value: value,
      underline: const SizedBox.shrink(),
      items: [for (final MapEntry(:key, :value) in choices.entries) DropdownMenuItem(value: key, child: Text(value))],
      onChanged: (v) => v == null || v == value ? null : onPicked(v),
    );
    final words = subtitle == null ? null : Text(subtitle!);
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: large ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [?words, pick]) : words,
      trailing: large ? null : pick,
    );
  }
}

/// One fact in a Details dialog.
class DetailRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;

  const DetailRow(this.icon, this.label, this.value, {super.key});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final muted = context.tone.muted;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: muted),
          const SizedBox(width: 12),
          // Side by side, or one under the other where large text leaves no room.
          Expanded(
            child: Flex(
              direction: context.textGrowth > 1.3 ? Axis.vertical : Axis.horizontal,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: context.textGrowth > 1.3 ? null : 116,
                  child: Text(label, style: t.bodyMedium?.copyWith(color: muted)),
                ),
                Flexible(
                  flex: context.textGrowth > 1.3 ? 0 : 1,
                  child: Text(value, style: t.bodyMedium),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The height of a row in a three dot menu: shorter than a list tile, still easy to tap.
const menuRowHeight = 44.0;

/// What a mouse does to a tile or a card, for the keyboard while it has the focus: its menu, choosing it, and moving it
/// one place back or on.
class CardKeys extends StatelessWidget {
  final ValueChanged<Offset>? onMenu;
  final VoidCallback? onChoose;
  final ValueChanged<int>? onStep;
  final Widget child;

  const CardKeys({super.key, this.onMenu, this.onChoose, this.onStep, required this.child});

  @override
  Widget build(BuildContext context) {
    void menu() {
      final box = context.findRenderObject()! as RenderBox;
      onMenu!(box.localToGlobal(box.size.center(Offset.zero)));
    }

    // On and back as the cards are laid out: the other way round in a right to left layout.
    final on = Directionality.of(context) == TextDirection.ltr ? 1 : -1;
    return CallbackShortcuts(
      bindings: {
        if (onMenu != null) ...{
          const SingleActivator(LogicalKeyboardKey.contextMenu): menu,
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): menu,
        },
        const SingleActivator(LogicalKeyboardKey.space, control: true): ?onChoose,
        if (onStep case final step?) ...{
          const SingleActivator(LogicalKeyboardKey.arrowRight, control: true, shift: true): () => step(on),
          const SingleActivator(LogicalKeyboardKey.arrowLeft, control: true, shift: true): () => step(-on),
        },
      },
      child: child,
    );
  }
}

/// One name for a screen reader in place of all that is inside [child], which also says when the keyboard is on it.
class NamedButton extends StatefulWidget {
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? onLongPressHint;
  final Widget child;

  const NamedButton({
    super.key,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.onLongPressHint,
    required this.child,
  });

  @override
  State<NamedButton> createState() => _NamedButtonState();
}

class _NamedButtonState extends State<NamedButton> {
  final _inside = FocusNode(canRequestFocus: false, skipTraversal: true);
  bool _on = false;

  @override
  void dispose() {
    _inside.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: widget.label,
    focusable: true,
    focused: _on,
    onFocus: () => _inside.traversalDescendants.firstOrNull?.requestFocus(),
    onTap: widget.onTap,
    onLongPress: widget.onLongPress,
    onLongPressHint: widget.onLongPressHint,
    excludeSemantics: true,
    child: Focus(
      focusNode: _inside,
      onFocusChange: (on) => setState(() => _on = on),
      child: widget.child,
    ),
  );
}

/// Another person changed something here that this one has not seen yet.
class NewsDot extends StatelessWidget {
  final double size;

  const NewsDot({super.key, this.size = 12});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: scheme.primary,
        shape: BoxShape.circle,
        border: Border.all(color: scheme.surface, width: 2),
      ),
    );
  }
}

/// An icon and a label, the one look of a row in every three dot menu.
class MoreRow extends StatelessWidget {
  final Widget? leading;
  final Widget title;

  const MoreRow({super.key, this.leading, required this.title});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      if (leading != null) ...[
        IconTheme.merge(data: const IconThemeData(size: 20), child: leading!),
        const SizedBox(width: 12),
      ],
      Expanded(child: title),
    ],
  );
}
