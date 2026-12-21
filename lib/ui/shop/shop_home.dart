import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/routing/app_router.dart';

import '../../state/ledger_controller.dart';
import '../../state/shop_controller.dart';
import '../home/home_page.dart';
import 'customers_view.dart';
import 'overview_view.dart';
import 'products_view.dart';
import 'sales_view.dart';
import 'sell_view.dart';
import 'shop_widgets.dart';

// Its reports come in the same download as the type (lib/ui/parts.dart).
export 'shop_reports.dart' show shopReport;

/// Goes to the shop on [tab], from a page outside it such as a report.
void openShopTab(BuildContext context, String accountId, ShopTab tab) {
  _ShopTabsState._last[accountId] = tab.index;
  final w = _ShopTabsState._wanted.value;
  _ShopTabsState._wanted.value = (accountId, tab.index, (w?.$3 ?? 0) + 1);
  context.go(Routes.home);
}

class ShopHome extends StatelessWidget {
  const ShopHome({super.key});

  @override
  Widget build(BuildContext context) {
    final id = context.select<LedgerController, String?>((l) => l.current?.id);
    return ChangeNotifierProvider(
      key: ValueKey(id),
      create: (_) => ShopController(context.read<LedgerController>())..load(),
      child: _ShopTabs(key: ValueKey('tabs-$id'), accountId: id ?? ''),
    );
  }
}

class _ShopTabs extends StatefulWidget {
  final String accountId;

  const _ShopTabs({super.key, required this.accountId});

  @override
  State<_ShopTabs> createState() => _ShopTabsState();
}

class _ShopTabsState extends State<_ShopTabs> with SingleTickerProviderStateMixin {
  static final _last = <String, int>{};

  // The shop may still be open under the page that asks, so it is told as well as remembered; the count makes a repeat ask a change.
  static final _wanted = ValueNotifier<(String, int, int)?>(null);

  late final TabController _tabs = TabController(
    length: ShopTab.values.length,
    initialIndex: _last[widget.accountId] ?? 0,
    vsync: this,
  )..addListener(_changed);

  int _lowStock = 0;

  @override
  void initState() {
    super.initState();
    _wanted.addListener(_want);
  }

  void _want() {
    final w = _wanted.value;
    if (w != null && w.$1 == widget.accountId && w.$2 != _tabs.index) _tabs.animateTo(w.$2);
  }

  void _changed() {
    _last[widget.accountId] = _tabs.index;
    setState(() {});
  }

  void _showLowStock() {
    setState(() => _lowStock++);
    _tabs.animateTo(ShopTab.products.index);
  }

  @override
  void dispose() {
    _wanted.removeListener(_want);
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bar = ShopTabBar(controller: _tabs);
    return switch (ShopTab.values[_tabs.index]) {
      ShopTab.sell => SellView(tabs: bar, onLowStock: _showLowStock),
      ShopTab.products => ProductsView(tabs: bar, lowStock: _lowStock),
      ShopTab.sales => SalesView(tabs: bar),
      ShopTab.customers => CustomersView(tabs: bar),
      ShopTab.overview => OverviewView(tabs: bar, onLowStock: _showLowStock),
      ShopTab.cashBook => HomePage(bottom: bar),
    };
  }
}
