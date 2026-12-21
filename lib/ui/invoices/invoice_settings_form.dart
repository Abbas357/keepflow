import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/calculator.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/responsive.dart';
import '../../data/models/models.dart';
import '../../state/invoice_controller.dart';
import '../widgets/common.dart';

Future<void> openInvoiceSettings(BuildContext context) {
  final c = context.read<InvoiceController>();
  return openAdaptive<void>(
    context,
    ChangeNotifierProvider.value(value: c, child: const InvoiceSettingsPage()),
    width: 600,
    height: 900,
  );
}

Future<void> openSavedItems(BuildContext context) {
  final c = context.read<InvoiceController>();
  return openAdaptive<void>(context, ChangeNotifierProvider.value(value: c, child: const SavedItemsPage()), height: 760);
}

class InvoiceSettingsPage extends StatefulWidget {
  const InvoiceSettingsPage({super.key});

  @override
  State<InvoiceSettingsPage> createState() => _InvoiceSettingsPageState();
}

class _InvoiceSettingsPageState extends State<InvoiceSettingsPage> {
  late final InvoiceSettings _s = context.read<InvoiceController>().book.settings;
  late final _name = TextEditingController(text: _s.name);
  late final _address = TextEditingController(text: _s.address);
  late final _phone = TextEditingController(text: _s.phone);
  late final _taxNumber = TextEditingController(text: _s.taxNumber);
  late final _footer = TextEditingController(text: _s.footer);
  late final _prefix = TextEditingController(text: _s.prefix);
  late final _next = TextEditingController(text: '${context.read<InvoiceController>().book.nextNumber}');
  late final _days = TextEditingController(text: '${_s.dueDays}');
  late final _tax = TextEditingController(text: _s.taxPercent > 0 ? qtyText(_s.taxPercent) : '');
  String? _nextError;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _address, _phone, _taxNumber, _footer, _prefix, _next, _days, _tax]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final c = context.read<InvoiceController>();
    final next = int.tryParse(_next.text.trim()) ?? 0;
    final used = c.book.invoices.fold(0, (top, i) => (i.invoice.number ?? 0) > top ? i.invoice.number! : top) + 1;
    setState(() {
      _nextError = next < 1
          ? 'Enter a number, such as 1001'
          : next < used
          ? 'Numbers up to ${used - 1} are already given'
          : null;
    });
    if (_nextError != null) return;
    setState(() => _saving = true);
    try {
      await c.saveSettings(
        _s.copyWith(
          name: _name.text,
          address: _address.text,
          phone: _phone.text,
          taxNumber: _taxNumber.text,
          footer: _footer.text,
          prefix: _prefix.text,
          startNumber: next,
          dueDays: int.tryParse(_days.text.trim()) ?? 0,
          taxPercent: (evaluateExpression(_tax.text) ?? 0).clamp(0, 100).toDouble(),
        ),
      );
      if (mounted) Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    final t = Theme.of(context).textTheme;
    final side = context.isPhone ? 16.0 : 24.0;
    Widget section(String title) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 10),
      child: Text(title, style: t.titleSmall?.copyWith(color: context.cash.muted)),
    );
    Widget field(TextEditingController ctl, String label, {String? hint, int lines = 1, TextInputType? type, String? helper}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: ctl,
        minLines: lines,
        maxLines: lines == 1 ? 1 : lines + 2,
        keyboardType: type,
        textCapitalization: type == null ? TextCapitalization.sentences : TextCapitalization.none,
        decoration: InputDecoration(labelText: label, hintText: hint, helperText: helper, helperMaxLines: 2),
      ),
    );
    final digits = [FilteringTextInputFormatter.digitsOnly];
    return Scaffold(
      appBar: AppBar(title: const Text('Business details')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(side, 4, side, 24),
        children: [
          section('At the top of every invoice'),
          field(_name, 'Business name', hint: c.name, helper: 'Left empty, the account name is used.'),
          field(_address, 'Address', lines: 2),
          field(_phone, 'Phone', type: TextInputType.phone),
          field(_taxNumber, 'Tax number (optional)'),
          field(_footer, 'Footer', hint: 'Bank details, or how to pay', lines: 2),
          section('Numbers'),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 130, child: field(_prefix, 'Prefix', hint: 'INV-', type: TextInputType.text)),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: _next,
                    keyboardType: TextInputType.number,
                    inputFormatters: digits,
                    onChanged: (_) => setState(() => _nextError = null),
                    decoration: InputDecoration(labelText: 'Next number', errorText: _nextError),
                  ),
                ),
              ),
            ],
          ),
          Text(
            'The next invoice is ${_prefix.text.trim()}${_next.text.trim()}. A number already given is never given again.',
            style: t.bodySmall,
          ),
          section('For a new invoice'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _days,
                  keyboardType: TextInputType.number,
                  inputFormatters: digits,
                  decoration: const InputDecoration(labelText: 'Due after', suffixText: 'days'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _tax,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Tax', suffixText: '%', hintText: 'None'),
                ),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(side, 8, side, 12 + MediaQuery.viewInsetsOf(context).bottom),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: _saving || !c.canEdit ? null : _save,
            child: const Text('Save'),
          ),
        ),
      ),
    );
  }
}

class SavedItemsPage extends StatelessWidget {
  const SavedItemsPage({super.key});

  Future<void> _edit(BuildContext context, [InvoiceItem? item]) async {
    final c = context.read<InvoiceController>();
    final name = TextEditingController(text: item?.name ?? '');
    final price = TextEditingController(text: item == null ? '' : qtyText(item.price));
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(item == null ? 'New item' : 'Edit item'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: name,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Name', hintText: 'Logo design'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: 'Unit price', prefixText: Fmt.currency.isEmpty ? null : '${Fmt.currency} '),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save')),
        ],
      ),
    );
    final n = name.text.trim();
    final p = evaluateExpression(price.text) ?? 0;
    name.dispose();
    price.dispose();
    if (ok != true || n.isEmpty) return;
    await c.saveItem(id: item?.id, name: n, price: p < 0 ? 0 : p);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<InvoiceController>();
    final t = Theme.of(context).textTheme;
    final items = c.book.items;
    return Scaffold(
      appBar: AppBar(title: const Text('Saved items')),
      floatingActionButton: c.canEdit
          ? FloatingActionButton.extended(
              onPressed: () => _edit(context),
              icon: const Icon(Icons.add_rounded),
              label: const Text('New item'),
            )
          : null,
      body: items.isEmpty
          ? const EmptyState(
              icon: Icons.sell_outlined,
              title: 'Things you bill often',
              message: 'Save an item with its price, and it is offered as you type a line on an invoice.',
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                Card(
                  margin: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final i in items)
                        ListTile(
                          leading: const Icon(Icons.sell_outlined),
                          title: Text(i.name),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(Fmt.money(i.price), style: t.titleSmall),
                              if (c.canEdit)
                                IconButton(
                                  tooltip: 'Delete',
                                  onPressed: () => c.deleteItem(i),
                                  icon: const Icon(Icons.delete_outline_rounded, color: AppTheme.errorColor),
                                ),
                            ],
                          ),
                          onTap: c.canEdit ? () => _edit(context, i) : null,
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
