import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../services/cloud_sync.dart';
import '../../state/settings_controller.dart';
import '../../state/shop_controller.dart';
import '../home/widgets/account_switcher.dart';
import '../navigation/app_menu.dart';
import '../sharing/invite_widgets.dart';
import '../sharing/notifications_page.dart';

const categoryColors = [
  0xFF0F766E,
  0xFF2563EB,
  0xFF7C3AED,
  0xFFDB2777,
  0xFFDC2626,
  0xFFEA580C,
  0xFFCA8A04,
  0xFF65A30D,
  0xFF0891B2,
  0xFF57534E,
];

Color tint(BuildContext context, int? color) {
  final c = Color(color ?? 0xFF6B7280);
  if (Theme.of(context).brightness == Brightness.light) return c;
  return Color.lerp(c, Colors.white, 0.28)!;
}

IconData payIcon(PayMethod? m) => switch (m) {
  PayMethod.cash => Icons.payments_outlined,
  PayMethod.card => Icons.credit_card_rounded,
  PayMethod.bank => Icons.account_balance_outlined,
  PayMethod.wallet => Icons.phone_iphone_rounded,
  null => Icons.schedule_rounded,
};

Color warnColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);

Color levelColor(BuildContext context, StockLevel level) => switch (level) {
  StockLevel.ok => context.cash.muted,
  StockLevel.low => warnColor(context),
  StockLevel.out => context.cash.outText,
};

String stockText(double q, ShopUnit unit) => '${qtyText(q)} ${unit.short}';

class ProductThumb extends StatelessWidget {
  final ShopProduct? product;
  final String name;
  final int? color;
  final double size;
  final double radius;

  const ProductThumb({super.key, this.product, required this.name, this.color, this.size = 44, this.radius = 10});

  static String initials(String name) {
    final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return '?';
    final first = String.fromCharCode(words.first.runes.first);
    final second = words.length > 1 ? String.fromCharCode(words[1].runes.first) : '';
    return (first + second).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final c = tint(context, color);
    final photo = product?.photo;
    if (photo != null && !kIsWeb) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(
          width: size,
          height: size,
          child: Image.file(File(photo), fit: BoxFit.cover, errorBuilder: (_, _, _) => _initials(context, c)),
        ),
      );
    }
    return _initials(context, c);
  }

  Widget _initials(BuildContext context, Color c) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: c.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(radius)),
    child: Text(
      initials(name),
      style: TextStyle(color: c, fontWeight: FontWeight.w800, fontSize: size * 0.34, letterSpacing: 0.5),
    ),
  );
}

class StockPill extends StatelessWidget {
  final double stock;
  final ShopUnit unit;
  final StockLevel level;
  final bool dense;

  const StockPill({super.key, required this.stock, required this.unit, required this.level, this.dense = false});

  @override
  Widget build(BuildContext context) {
    final color = levelColor(context, level);
    final text = switch (level) {
      StockLevel.out => 'Out',
      StockLevel.low => dense ? '${qtyText(stock)} left' : 'Low: ${stockText(stock, unit)}',
      StockLevel.ok => dense ? stockText(stock, unit) : '${stockText(stock, unit)} left',
    };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 6 : 8, vertical: 2),
      decoration: BoxDecoration(
        color: level == StockLevel.ok ? Colors.transparent : color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: dense ? 11 : 12,
          fontWeight: level == StockLevel.ok ? FontWeight.w500 : FontWeight.w700,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class Tag extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;

  const Tag(this.text, {super.key, required this.color, this.icon});

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(20)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 13, color: color), const SizedBox(width: 4)],
        Text(
          text,
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
        ),
      ],
    ),
  );
}

TextStyle moneyStyle(TextStyle? base, {Color? color, FontWeight weight = FontWeight.w700}) =>
    (base ?? const TextStyle()).copyWith(
      color: color,
      fontWeight: weight,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

double? readAmount(String text) => text.trim().isEmpty ? null : evaluateExpression(text);

final amountFormatter = FilteringTextInputFormatter.allow(RegExp(r'[0-9.+\-*/×÷−]'));
final qtyFormatter = FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'));

class AmountField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? helper;
  final String? error;
  final bool autofocus;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? action;
  final Widget? suffix;

  const AmountField({
    super.key,
    required this.controller,
    required this.label,
    this.helper,
    this.error,
    this.autofocus = false,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.action,
    this.suffix,
  });

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    focusNode: focusNode,
    autofocus: autofocus,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [amountFormatter],
    textInputAction: action,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
    style: moneyStyle(Theme.of(context).textTheme.titleMedium),
    decoration: InputDecoration(
      labelText: label,
      helperText: helper,
      errorText: error,
      prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency} ',
      suffixIcon: suffix,
    ),
  );
}

enum ShopTab {
  sell('Sell', Icons.point_of_sale_rounded),
  products('Products', Icons.inventory_2_outlined),
  sales('Sales', Icons.receipt_long_outlined),
  customers('Customers', Icons.people_alt_outlined),
  overview('Overview', Icons.insights_outlined),
  cashBook('Cash book', Icons.menu_book_outlined);

  final String label;
  final IconData icon;
  const ShopTab(this.label, this.icon);
}

class ShopTabBar extends StatelessWidget implements PreferredSizeWidget {
  final TabController controller;

  const ShopTabBar({super.key, required this.controller});

  @override
  Size get preferredSize => const Size.fromHeight(46);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final phone = context.isPhone;
    return Align(
      alignment: Alignment.centerLeft,
      child: TabBar(
        controller: controller,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        padding: EdgeInsets.symmetric(horizontal: phone ? 4 : 12),
        labelPadding: const EdgeInsets.symmetric(horizontal: 14),
        indicatorSize: TabBarIndicatorSize.label,
        indicatorWeight: 3,
        indicatorColor: scheme.primary,
        labelColor: scheme.primary,
        unselectedLabelColor: context.cash.muted,
        dividerColor: context.cash.hairline,
        labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
        tabs: [
          for (final t in ShopTab.values)
            Tab(
              height: 44,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!phone) ...[Icon(t.icon, size: 18), const SizedBox(width: 8)],
                  Text(t.label),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class ShopScaffold extends StatelessWidget {
  final PreferredSizeWidget tabs;
  final List<Widget> actions;
  final Widget body;
  final Widget? title;
  final Widget? fab;

  const ShopScaffold({
    super.key,
    required this.tabs,
    required this.body,
    this.actions = const [],
    this.title,
    this.fab,
  });

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsController>();
    final dark = settings.isDark(context);
    final menuButton = MediaQuery.sizeOf(context).width < Breakpoints.desktop;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: menuButton ? const MenuButton() : null,
        titleSpacing: menuButton ? 0 : 20,
        title: title ?? const AccountTitle(),
        actions: [
          ...actions,
          if (context.watch<CloudSync?>()?.signedIn ?? false) const NotificationBell(),
          IconButton(
            tooltip: dark ? 'Light mode' : 'Dark mode',
            icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: () => settings.toggleDark(context),
          ),
          const SizedBox(width: 4),
        ],
        bottom: tabs,
      ),
      drawer: menuButton ? const AppMenu() : null,
      floatingActionButton: fab,
      body: Column(
        children: [
          const InvitationBanner(),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class ViewOnlyNote extends StatelessWidget {
  const ViewOnlyNote({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.cash;
    return Container(
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.visibility_outlined, size: 18, color: c.muted),
          const SizedBox(width: 8),
          Text('View only: shared with you', style: TextStyle(color: c.muted)),
        ],
      ),
    );
  }
}

ShopController shopOf(BuildContext context) => context.read<ShopController>();

class Kpi extends StatelessWidget {
  final String label;
  final String value;
  final String? note;
  final Color? color;
  final IconData? icon;
  final VoidCallback? onTap;

  const Kpi({super.key, required this.label, required this.value, this.note, this.color, this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radius),
        side: BorderSide(color: c.hairline),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (icon != null) ...[Icon(icon, size: 16, color: c.muted), const SizedBox(width: 6)],
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.labelMedium?.copyWith(color: c.muted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  value,
                  style: moneyStyle(t.titleLarge, color: color, weight: FontWeight.w800),
                ),
              ),
              if (note != null) ...[
                const SizedBox(height: 2),
                Text(
                  note!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodySmall?.copyWith(color: c.muted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
