import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/models.dart';

/// "Also record as Cash In or Cash Out": the money is written as an ordinary line in a cash book too.
class CashBookChoice extends StatelessWidget {
  final bool record;
  final Account? book;
  final List<Account> books;
  final ValueChanged<bool> onRecord;
  final ValueChanged<Account> onBook;

  /// Money in: a Cash In line, else a Cash Out line.
  final bool cashIn;

  /// What to say when there is no cash book to write in.
  final String none;

  const CashBookChoice({
    super.key,
    required this.record,
    required this.book,
    required this.books,
    required this.onRecord,
    required this.onBook,
    required this.none,
    this.cashIn = false,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final c = context.cash;
    final on = record && books.isNotEmpty;
    final tone = cashIn ? c.inText : c.outText;
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: on ? tone.withValues(alpha: 0.5) : c.hairline),
        borderRadius: BorderRadius.circular(AppTheme.radius),
      ),
      child: Column(
        children: [
          SwitchListTile(
            value: on,
            onChanged: books.isEmpty ? null : onRecord,
            secondary: Icon(Icons.menu_book_outlined, color: on ? tone : c.muted),
            title: Text(cashIn ? 'Also record as Cash In' : 'Also record as Cash Out'),
            subtitle: Text(
              books.isEmpty ? none : 'An ordinary line in a cash book. Taking it back here takes the line away too.',
              style: t.bodySmall,
            ),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppTheme.radius)),
          ),
          if (on)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: DropdownButtonFormField<String>(
                key: ValueKey(book?.id),
                initialValue: book?.id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'In the cash book'),
                items: [
                  for (final a in books) DropdownMenuItem(value: a.id, child: Text(a.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (id) => onBook(books.firstWhere((a) => a.id == id)),
              ),
            ),
        ],
      ),
    );
  }
}
