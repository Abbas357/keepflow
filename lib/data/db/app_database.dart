import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'db_factory_io.dart' if (dart.library.js_interop) 'db_factory_web.dart';

/// The tables mirror `supabase/migrations` column for column, and a later version only ever adds tables.
class AppDatabase {
  static const fileName = 'cash_flow.db';
  static const version = 17;

  static const baseTables = ['accounts', 'account_members', 'entries', 'entry_changes'];

  /// Parents first. Each table after [baseTables] comes with a migration that may not have been run yet.
  static const syncedTables = [
    ...baseTables,
    'account_types',
    'people',
    'debt_entries',
    ...shopTables,
    ...savingsTables,
    ...committeeTables,
    ...billsTables,
    ...groupTables,
    ...rentTables,
    ...feeTables,
    ...staffTables,
    ...projectTables,
    ...invoiceTables,
    ...groceryTables,
    ...bookingTables,
    ...clinicTables,
  ];

  static const shopTables = [
    'shop_settings',
    'shop_categories',
    'shop_products',
    'shop_purchases',
    'shop_sales',
    'shop_sale_lines',
    'shop_stock_moves',
    'shop_payments',
    'shop_shifts',
  ];

  static const savingsTables = ['savings_goals', 'savings_entries'];

  static const committeeTables = [
    'committees',
    'committee_shares',
    'committee_draws',
    'committee_payments',
    'committee_payouts',
  ];

  static const billsTables = ['bills', 'bill_payments'];

  static const groupTables = [
    'group_members',
    'group_expenses',
    'group_expense_payers',
    'group_expense_shares',
    'group_settlements',
  ];

  static const rentTables = ['rent_units', 'rent_tenancies', 'rent_changes', 'rent_payments', 'rent_costs'];

  static const feeTables = ['fee_groups', 'fee_members', 'fee_changes', 'fee_charges', 'fee_payments'];

  static const staffTables = ['staff_settings', 'staff_members', 'staff_changes', 'staff_adjustments', 'staff_payments'];

  static const projectTables = ['projects', 'project_headings', 'project_price_changes', 'project_costs', 'project_receipts'];

  static const invoiceTables = ['invoice_settings', 'invoice_items', 'invoices', 'invoice_lines', 'invoice_payments'];

  static const groceryTables = ['grocery_items', 'grocery_months', 'grocery_lines', 'grocery_purchases'];

  static const bookingTables = ['booking_items', 'bookings', 'booking_lines', 'booking_charges', 'booking_payments'];

  static const clinicTables = [
    'clinic_details',
    'clinic_doctors',
    'clinic_services',
    'clinic_visits',
    'clinic_visit_lines',
    'clinic_payments',
    'clinic_costs',
    'clinic_payouts',
  ];

  static Future<Database> open() async {
    final (factory, path) = await openFactory(fileName);
    return openWith(factory, path);
  }

  static Future<Database> openWith(DatabaseFactory factory, String path) {
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: version,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) async {
          await _create(db);
          await _createSync(db);
          await _createAccountTypes(db);
          await _createDebts(db);
          await _createShop(db);
          await _createSavings(db);
          await _createCommittee(db);
          await _createBills(db);
          await _createGroup(db);
          await _createRent(db);
          await _createFees(db);
          await _createStaff(db);
          await _createProject(db);
          await _createInvoices(db);
          await _createGrocery(db);
          await _createBookings(db);
          await _createClinic(db);
        },
        onUpgrade: (db, from, _) async {
          if (from < 2) {
            await _createSync(db);
            // Everything written before the outbox existed still has to reach the cloud on the first sign-in.
            for (final t in baseTables) {
              await db.execute(
                "INSERT OR REPLACE INTO sync_outbox (tbl, row_id, op) SELECT '$t', id, 'upsert' FROM $t",
              );
            }
          }
          if (from < 3) await _createAccountTypes(db);
          if (from < 4) await _createDebts(db);
          if (from < 5) await _createShop(db);
          if (from < 6) await _createSavings(db);
          if (from < 7) await _createCommittee(db);
          if (from < 8) await _createBills(db);
          if (from < 9) await _createGroup(db);
          if (from < 10) await _createRent(db);
          if (from < 11) await _createFees(db);
          if (from < 12) await _createStaff(db);
          if (from < 13) await _createProject(db);
          if (from < 14) await _createInvoices(db);
          if (from < 15) await _createGrocery(db);
          if (from < 16) await _createBookings(db);
          if (from < 17) await _createClinic(db);
        },
      ),
    );
  }

  static Future<void> _create(Database db) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE accounts (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        description TEXT NOT NULL DEFAULT '',
        owner_id TEXT NOT NULL,
        role TEXT NOT NULL DEFAULT 'owner',
        is_shared INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('''
      CREATE TABLE entries (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        type TEXT NOT NULL CHECK (type IN ('in', 'out')),
        amount REAL NOT NULL CHECK (amount >= 0),
        note TEXT NOT NULL DEFAULT '',
        occurred_at TEXT NOT NULL,
        attachment TEXT,
        transfer_id TEXT,
        created_by TEXT NOT NULL,
        updated_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT,
        version INTEGER NOT NULL DEFAULT 1
      )''');
    batch.execute(
      'CREATE INDEX idx_entries_account ON entries(account_id, occurred_at)',
    );
    batch.execute('CREATE INDEX idx_entries_transfer ON entries(transfer_id)');
    batch.execute('''
      CREATE TABLE entry_changes (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL,
        entry_id TEXT NOT NULL,
        action TEXT NOT NULL,
        old_data TEXT,
        new_data TEXT,
        changed_by TEXT NOT NULL,
        changed_by_name TEXT NOT NULL DEFAULT '',
        changed_at TEXT NOT NULL
      )''');
    batch.execute(
      'CREATE INDEX idx_changes_entry ON entry_changes(entry_id, changed_at)',
    );
    batch.execute(
      'CREATE INDEX idx_changes_account ON entry_changes(account_id, changed_at)',
    );
    batch.execute('''
      CREATE TABLE account_members (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        user_id TEXT NOT NULL,
        display_name TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        phone TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'active',
        joined_at TEXT NOT NULL,
        UNIQUE (account_id, user_id)
      )''');
    await batch.commit(noResult: true);
  }

  static Future<void> _createSync(Database db) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE sync_outbox (
        seq INTEGER PRIMARY KEY AUTOINCREMENT,
        tbl TEXT NOT NULL,
        row_id TEXT NOT NULL,
        op TEXT NOT NULL,
        UNIQUE (tbl, row_id)
      )''');
    batch.execute('''
      CREATE TABLE sync_meta (
        key TEXT PRIMARY KEY,
        value TEXT
      )''');
    for (final t in baseTables) {
      _outboxTriggers(batch, t);
    }
    await batch.commit(noResult: true);
  }

  static void _outboxTriggers(Batch batch, String table) {
    const local = "NOT EXISTS (SELECT 1 FROM sync_meta WHERE key = 'applying')";
    for (final (event, row, op) in [
      ('INSERT', 'NEW', 'upsert'),
      ('UPDATE', 'NEW', 'upsert'),
      ('DELETE', 'OLD', 'delete'),
    ]) {
      batch.execute('''
        CREATE TRIGGER sync_${table}_${event.toLowerCase()} AFTER $event ON $table
        WHEN $local
        BEGIN
          INSERT OR REPLACE INTO sync_outbox (tbl, row_id, op) VALUES ('$table', $row.id, '$op');
        END''');
    }
  }

  /// An account with no row here is an Expense Tracker, so accounts made before this table keep their meaning.
  static Future<void> _createAccountTypes(Database db) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE account_types (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL UNIQUE REFERENCES accounts(id) ON DELETE CASCADE,
        type TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    _outboxTriggers(batch, 'account_types');
    await batch.commit(noResult: true);
  }

  /// `due_on` is a calendar day, so it reads the same in every time zone.
  static Future<void> _createDebts(Database db) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE people (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        phone TEXT NOT NULL DEFAULT '',
        email TEXT NOT NULL DEFAULT '',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_people_account ON people(account_id)');
    batch.execute('''
      CREATE TABLE debt_entries (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        person_id TEXT NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN ('give', 'take', 'settle')),
        type TEXT NOT NULL CHECK (type IN ('in', 'out')),
        amount REAL NOT NULL CHECK (amount > 0),
        note TEXT NOT NULL DEFAULT '',
        occurred_at TEXT NOT NULL,
        due_on TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_debt_entries_person ON debt_entries(person_id, occurred_at)');
    batch.execute('CREATE INDEX idx_debt_entries_account ON debt_entries(account_id)');
    _outboxTriggers(batch, 'people');
    _outboxTriggers(batch, 'debt_entries');
    await batch.commit(noResult: true);
  }

  /// Stock is never stored as a number: it is the stock moves less the sale lines, so sales on two devices both count.
  static Future<void> _createShop(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'shop_settings': "address TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '', footer TEXT NOT NULL DEFAULT ''",
      'shop_categories': 'name TEXT NOT NULL, color INTEGER NOT NULL, sort_order INTEGER NOT NULL DEFAULT 0',
      'shop_products':
          "category_id TEXT, name TEXT NOT NULL, barcode TEXT NOT NULL DEFAULT '', unit TEXT NOT NULL DEFAULT 'piece', "
          'price REAL NOT NULL DEFAULT 0, cost REAL NOT NULL DEFAULT 0, wholesale REAL NOT NULL DEFAULT 0, '
          'min_stock REAL NOT NULL DEFAULT 0, photo TEXT',
      'shop_purchases':
          "supplier_id TEXT, total REAL NOT NULL, paid REAL NOT NULL DEFAULT 0, method TEXT NOT NULL DEFAULT 'cash', "
          "note TEXT NOT NULL DEFAULT '', entry_id TEXT, occurred_at TEXT NOT NULL, created_by TEXT NOT NULL",
      'shop_sales':
          'number INTEGER NOT NULL, customer_id TEXT, subtotal REAL NOT NULL, discount REAL NOT NULL DEFAULT 0, '
          "total REAL NOT NULL, paid REAL NOT NULL, received REAL NOT NULL DEFAULT 0, method TEXT NOT NULL DEFAULT 'cash', "
          "due_on TEXT, note TEXT NOT NULL DEFAULT '', entry_id TEXT, occurred_at TEXT NOT NULL, created_by TEXT NOT NULL",
      'shop_sale_lines':
          "sale_id TEXT NOT NULL, product_id TEXT, category_id TEXT, name TEXT NOT NULL, unit TEXT NOT NULL DEFAULT 'piece', "
          'quantity REAL NOT NULL, price REAL NOT NULL, cost REAL NOT NULL DEFAULT 0',
      'shop_stock_moves':
          'product_id TEXT NOT NULL, '
          "kind TEXT NOT NULL CHECK (kind IN ('opening', 'restock', 'correction', 'return')), "
          'quantity REAL NOT NULL, cost REAL NOT NULL DEFAULT 0, purchase_id TEXT, sale_id TEXT, line_id TEXT, '
          "refund REAL NOT NULL DEFAULT 0, credited REAL NOT NULL DEFAULT 0, entry_id TEXT, reason TEXT NOT NULL DEFAULT '', expiry_on TEXT, "
          'occurred_at TEXT NOT NULL, created_by TEXT NOT NULL',
      'shop_payments':
          "person_id TEXT NOT NULL, type TEXT NOT NULL CHECK (type IN ('in', 'out')), method TEXT NOT NULL DEFAULT 'cash', "
          "amount REAL NOT NULL CHECK (amount > 0), note TEXT NOT NULL DEFAULT '', entry_id TEXT, "
          'occurred_at TEXT NOT NULL, created_by TEXT NOT NULL',
      'shop_shifts':
          'opened_at TEXT NOT NULL, opening REAL NOT NULL DEFAULT 0, closed_at TEXT, counted REAL, expected REAL, '
          "note TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL",
    };
    final batch = db.batch();
    for (final t in shopTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_shop_sales_time ON shop_sales(account_id, occurred_at)');
    batch.execute('CREATE INDEX idx_shop_sale_lines_sale ON shop_sale_lines(sale_id)');
    batch.execute('CREATE INDEX idx_shop_stock_moves_product ON shop_stock_moves(product_id)');
    await batch.commit(noResult: true);
  }

  /// `remind` has no check, so a kind added by a newer app still syncs.
  static Future<void> _createSavings(Database db) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE savings_goals (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        target REAL NOT NULL CHECK (target > 0),
        target_on TEXT,
        icon TEXT NOT NULL DEFAULT 'savings',
        color INTEGER NOT NULL,
        remind TEXT NOT NULL DEFAULT '',
        remind_day INTEGER NOT NULL DEFAULT 1,
        sort_order INTEGER NOT NULL DEFAULT 0,
        finished_at TEXT,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_savings_goals_account ON savings_goals(account_id)');
    batch.execute('''
      CREATE TABLE savings_entries (
        id TEXT PRIMARY KEY,
        account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
        goal_id TEXT NOT NULL,
        kind TEXT NOT NULL CHECK (kind IN ('add', 'withdraw')),
        amount REAL NOT NULL CHECK (amount > 0),
        note TEXT NOT NULL DEFAULT '',
        occurred_at TEXT NOT NULL,
        created_by TEXT NOT NULL,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        deleted_at TEXT
      )''');
    batch.execute('CREATE INDEX idx_savings_entries_account ON savings_entries(account_id)');
    batch.execute('CREATE INDEX idx_savings_entries_goal ON savings_entries(goal_id, occurred_at)');
    _outboxTriggers(batch, 'savings_goals');
    _outboxTriggers(batch, 'savings_entries');
    await batch.commit(noResult: true);
  }

  /// A payout's id comes from the account and the round, so a round is paid out once even from two devices.
  static Future<void> _createCommittee(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'committees':
          "amount REAL NOT NULL CHECK (amount > 0), every TEXT NOT NULL DEFAULT 'monthly', "
          "every_days INTEGER NOT NULL DEFAULT 30 CHECK (every_days > 0), start_on TEXT NOT NULL, order_by TEXT NOT NULL DEFAULT 'hand'",
      'committee_shares': 'person_id TEXT NOT NULL, position INTEGER, sort_order INTEGER NOT NULL DEFAULT 0',
      'committee_draws':
          'round INTEGER NOT NULL, share_id TEXT NOT NULL, redraw INTEGER NOT NULL DEFAULT 0, '
          'drawn_at TEXT NOT NULL, created_by TEXT NOT NULL',
      'committee_payments':
          'share_id TEXT NOT NULL, round INTEGER NOT NULL, amount REAL NOT NULL CHECK (amount > 0), '
          'occurred_at TEXT NOT NULL, created_by TEXT NOT NULL',
      'committee_payouts':
          'round INTEGER NOT NULL, share_id TEXT NOT NULL, amount REAL NOT NULL DEFAULT 0, '
          'occurred_at TEXT NOT NULL, created_by TEXT NOT NULL',
    };
    final batch = db.batch();
    for (final t in committeeTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    await batch.commit(noResult: true);
  }

  /// Due days come from `starts_on` and `due_day` (31 is the last day of a shorter month), so a schedule never drifts.
  static Future<void> _createBills(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'bills':
          'name TEXT NOT NULL, amount REAL NOT NULL DEFAULT 0 CHECK (amount >= 0), varies INTEGER NOT NULL DEFAULT 0, '
          "every TEXT NOT NULL DEFAULT 'monthly', every_n INTEGER NOT NULL DEFAULT 1 CHECK (every_n > 0), "
          'starts_on TEXT NOT NULL, due_day INTEGER NOT NULL DEFAULT 1, remind_days INTEGER NOT NULL DEFAULT 3, '
          "category TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '', paused_on TEXT, ended_on TEXT",
      'bill_payments':
          "bill_id TEXT NOT NULL, kind TEXT NOT NULL DEFAULT 'paid' CHECK (kind IN ('paid', 'skipped')), "
          'period TEXT NOT NULL, amount REAL NOT NULL DEFAULT 0 CHECK (amount >= 0), occurred_at TEXT NOT NULL, '
          "note TEXT NOT NULL DEFAULT '', entry_id TEXT, created_by TEXT NOT NULL",
    };
    final batch = db.batch();
    for (final t in billsTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_bill_payments_bill ON bill_payments(bill_id, period)');
    await batch.commit(noResult: true);
  }

  /// Payers and shares carry the expense's `rev`: an edit writes a new set, so two devices editing offline never mix parts.
  static Future<void> _createGroup(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'group_members': 'person_id TEXT NOT NULL, user_id TEXT, left_on TEXT, sort_order INTEGER NOT NULL DEFAULT 0',
      'group_expenses':
          "what TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), split TEXT NOT NULL DEFAULT 'equal', "
          "rev TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', photo TEXT, occurred_at TEXT NOT NULL, created_by TEXT NOT NULL",
      'group_expense_payers':
          'expense_id TEXT NOT NULL, rev TEXT NOT NULL, person_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0)',
      'group_expense_shares':
          'expense_id TEXT NOT NULL, rev TEXT NOT NULL, person_id TEXT NOT NULL, '
          'amount REAL NOT NULL CHECK (amount >= 0), weight REAL',
      'group_settlements':
          'from_person TEXT NOT NULL, to_person TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), '
          "note TEXT NOT NULL DEFAULT '', occurred_at TEXT NOT NULL, created_by TEXT NOT NULL",
    };
    final batch = db.batch();
    for (final t in groupTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_group_expense_payers_expense ON group_expense_payers(expense_id)');
    batch.execute('CREATE INDEX idx_group_expense_shares_expense ON group_expense_shares(expense_id)');
    await batch.commit(noResult: true);
  }

  /// Payments are never tied to a month: they pay off the oldest month first, so two devices collecting offline both count.
  static Future<void> _createRent(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'rent_units': "name TEXT NOT NULL, address TEXT NOT NULL DEFAULT '', sort_order INTEGER NOT NULL DEFAULT 0",
      'rent_tenancies':
          'unit_id TEXT NOT NULL, person_id TEXT NOT NULL, rent REAL NOT NULL CHECK (rent >= 0), '
          'due_day INTEGER NOT NULL DEFAULT 1, advance REAL NOT NULL DEFAULT 0 CHECK (advance >= 0), '
          "start_on TEXT NOT NULL, end_on TEXT, advance_back TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT ''",
      'rent_changes': 'tenancy_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount >= 0), from_month TEXT NOT NULL',
      'rent_payments':
          'tenancy_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), occurred_at TEXT NOT NULL, '
          "note TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL",
      'rent_costs':
          'unit_id TEXT NOT NULL, what TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), '
          'occurred_at TEXT NOT NULL, created_by TEXT NOT NULL',
    };
    final batch = db.batch();
    for (final t in rentTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_rent_payments_tenancy ON rent_payments(tenancy_id, occurred_at)');
    await batch.commit(noResult: true);
  }

  /// Payments name no month and pay off the oldest month first; one with `charge_id` pays that one-time charge.
  static Future<void> _createFees(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'fee_groups':
          'name TEXT NOT NULL, fee REAL NOT NULL DEFAULT 0 CHECK (fee >= 0), due_day INTEGER NOT NULL DEFAULT 10, '
          'sort_order INTEGER NOT NULL DEFAULT 0',
      'fee_members':
          'person_id TEXT NOT NULL, group_id TEXT NOT NULL, fee REAL CHECK (fee >= 0), joined_on TEXT NOT NULL, '
          "left_on TEXT, note TEXT NOT NULL DEFAULT ''",
      'fee_changes': 'member_id TEXT, group_id TEXT, amount REAL CHECK (amount >= 0), from_month TEXT NOT NULL',
      'fee_charges':
          'member_id TEXT NOT NULL, what TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), due_on TEXT NOT NULL, '
          'created_by TEXT NOT NULL',
      'fee_payments':
          'member_id TEXT NOT NULL, charge_id TEXT, receipt_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), '
          "occurred_at TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL",
    };
    final batch = db.batch();
    for (final t in feeTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_fee_payments_member ON fee_payments(member_id, occurred_at)');
    await batch.commit(noResult: true);
  }

  /// A payment names the month it pays, and what is left of a month carries into the next.
  static Future<void> _createStaff(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'staff_settings': 'pay_day INTEGER NOT NULL DEFAULT 0',
      'staff_members':
          "person_id TEXT NOT NULL, role TEXT NOT NULL DEFAULT '', per TEXT NOT NULL DEFAULT 'month', "
          "salary REAL NOT NULL DEFAULT 0 CHECK (salary >= 0), joined_on TEXT NOT NULL, pay_from TEXT, left_on TEXT, "
          "note TEXT NOT NULL DEFAULT ''",
      'staff_changes': 'member_id TEXT NOT NULL, salary REAL NOT NULL CHECK (salary >= 0), from_month TEXT NOT NULL',
      'staff_adjustments':
          'member_id TEXT NOT NULL, kind TEXT NOT NULL, month TEXT NOT NULL, '
          'amount REAL NOT NULL DEFAULT 0 CHECK (amount >= 0), days REAL NOT NULL DEFAULT 0 CHECK (days >= 0), '
          "per_month REAL CHECK (per_month > 0), reason TEXT NOT NULL DEFAULT '', occurred_at TEXT NOT NULL, "
          'entry_id TEXT, created_by TEXT NOT NULL',
      'staff_payments':
          'member_id TEXT NOT NULL, month TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), occurred_at TEXT NOT NULL, '
          "note TEXT NOT NULL DEFAULT '', entry_id TEXT, created_by TEXT NOT NULL",
    };
    final batch = db.batch();
    for (final t in staffTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_staff_adjustments_member ON staff_adjustments(member_id, month)');
    batch.execute('CREATE INDEX idx_staff_payments_member ON staff_payments(member_id, month)');
    await batch.commit(noResult: true);
  }

  /// The agreed price is `price` plus every price change, so changes made on two devices both count.
  static Future<void> _createProject(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'projects':
          'client_id TEXT, price REAL NOT NULL DEFAULT 0 CHECK (price >= 0), start_on TEXT NOT NULL, end_on TEXT, '
          'finished_on TEXT',
      'project_headings':
          'name TEXT NOT NULL, planned REAL NOT NULL DEFAULT 0 CHECK (planned >= 0), sort_order INTEGER NOT NULL DEFAULT 0',
      'project_price_changes':
          "amount REAL NOT NULL CHECK (amount <> 0), reason TEXT NOT NULL DEFAULT '', occurred_at TEXT NOT NULL, created_by TEXT NOT NULL",
      'project_costs':
          'heading_id TEXT, amount REAL NOT NULL CHECK (amount > 0), occurred_at TEXT NOT NULL, '
          "note TEXT NOT NULL DEFAULT '', photo TEXT, created_by TEXT NOT NULL",
      'project_receipts':
          "amount REAL NOT NULL CHECK (amount > 0), occurred_at TEXT NOT NULL, note TEXT NOT NULL DEFAULT '', "
          'created_by TEXT NOT NULL',
    };
    final batch = db.batch();
    for (final t in projectTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    await batch.commit(noResult: true);
  }

  /// No stored counter: the next number is worked out from the numbers used, so two devices never fight over one row.
  static Future<void> _createInvoices(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'invoice_settings':
          "name TEXT NOT NULL DEFAULT '', address TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '', "
          "tax_number TEXT NOT NULL DEFAULT '', footer TEXT NOT NULL DEFAULT '', prefix TEXT NOT NULL DEFAULT '', "
          'start_number INTEGER NOT NULL DEFAULT 1 CHECK (start_number >= 1), '
          'due_days INTEGER NOT NULL DEFAULT 0 CHECK (due_days >= 0), '
          'tax_percent REAL NOT NULL DEFAULT 0 CHECK (tax_percent >= 0 AND tax_percent <= 100)',
      'invoice_items': 'name TEXT NOT NULL, price REAL NOT NULL DEFAULT 0 CHECK (price >= 0)',
      'invoices':
          "person_id TEXT NOT NULL, prefix TEXT NOT NULL DEFAULT '', number INTEGER CHECK (number IS NULL OR number >= 1), "
          'issued_on TEXT NOT NULL, due_on TEXT NOT NULL, discount REAL NOT NULL DEFAULT 0 CHECK (discount >= 0), '
          "discount_kind TEXT NOT NULL DEFAULT 'amount' CHECK (discount_kind IN ('amount', 'percent')), "
          'tax_percent REAL NOT NULL DEFAULT 0 CHECK (tax_percent >= 0 AND tax_percent <= 100), '
          "note TEXT NOT NULL DEFAULT '', issued_at TEXT, cancelled_at TEXT, created_by TEXT NOT NULL",
      'invoice_lines':
          'invoice_id TEXT NOT NULL, what TEXT NOT NULL, quantity REAL NOT NULL CHECK (quantity > 0), '
          'price REAL NOT NULL CHECK (price >= 0), sort_order INTEGER NOT NULL DEFAULT 0',
      'invoice_payments':
          'invoice_id TEXT NOT NULL, receipt_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), '
          "occurred_at TEXT NOT NULL, method TEXT NOT NULL DEFAULT 'cash', note TEXT NOT NULL DEFAULT '', "
          'entry_id TEXT, created_by TEXT NOT NULL',
    };
    final batch = db.batch();
    for (final t in invoiceTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_invoice_lines_invoice ON invoice_lines(invoice_id)');
    batch.execute('CREATE INDEX idx_invoice_payments_invoice ON invoice_payments(invoice_id)');
    await batch.commit(noResult: true);
  }

  /// A month's id comes from its account and month, and an item's line from its month and item, so two devices starting one month offline write the same rows.
  static Future<void> _createGrocery(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'grocery_items':
          "name TEXT NOT NULL, unit TEXT NOT NULL DEFAULT 'piece', usual REAL NOT NULL DEFAULT 0 CHECK (usual >= 0), "
          "category TEXT NOT NULL DEFAULT 'other', sort_order INTEGER NOT NULL DEFAULT 0, "
          'price REAL NOT NULL DEFAULT 0 CHECK (price >= 0), priced_at TEXT',
      'grocery_months': 'month TEXT NOT NULL, budget REAL NOT NULL DEFAULT 0 CHECK (budget >= 0)',
      'grocery_lines':
          "month_id TEXT NOT NULL, item_id TEXT, name TEXT NOT NULL DEFAULT '', unit TEXT NOT NULL DEFAULT 'piece', "
          "category TEXT NOT NULL DEFAULT 'other', planned REAL NOT NULL DEFAULT 0 CHECK (planned >= 0), "
          'price REAL NOT NULL DEFAULT 0 CHECK (price >= 0)',
      'grocery_purchases':
          'line_id TEXT NOT NULL, trip_id TEXT NOT NULL, quantity REAL NOT NULL CHECK (quantity > 0), '
          "price REAL NOT NULL CHECK (price >= 0), bought_on TEXT NOT NULL, shop TEXT NOT NULL DEFAULT '', "
          'entry_id TEXT, created_by TEXT NOT NULL',
    };
    final batch = db.batch();
    for (final t in groceryTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_grocery_lines_month ON grocery_lines(month_id)');
    batch.execute('CREATE INDEX idx_grocery_purchases_line ON grocery_purchases(line_id)');
    await batch.commit(noResult: true);
  }

  static Future<void> _createBookings(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const tables = {
      'booking_items':
          "name TEXT NOT NULL, charge TEXT NOT NULL DEFAULT 'day' CHECK (charge IN ('day', 'hour', 'booking')), "
          'rate REAL NOT NULL DEFAULT 0 CHECK (rate >= 0), quantity INTEGER NOT NULL DEFAULT 1 CHECK (quantity >= 1), '
          'deposit REAL NOT NULL DEFAULT 0 CHECK (deposit >= 0)',
      'bookings':
          'person_id TEXT NOT NULL, starts_at TEXT NOT NULL, ends_at TEXT NOT NULL, timed INTEGER NOT NULL DEFAULT 0, '
          "place TEXT NOT NULL DEFAULT '', discount REAL NOT NULL DEFAULT 0 CHECK (discount >= 0), "
          "deposit REAL NOT NULL DEFAULT 0 CHECK (deposit >= 0), note TEXT NOT NULL DEFAULT '', "
          'out_at TEXT, returned_at TEXT, cancelled_at TEXT, created_by TEXT NOT NULL',
      'booking_lines':
          "booking_id TEXT NOT NULL, item_id TEXT NOT NULL, name TEXT NOT NULL DEFAULT '', "
          'quantity INTEGER NOT NULL CHECK (quantity >= 1), rate REAL NOT NULL CHECK (rate >= 0), '
          "charge TEXT NOT NULL DEFAULT 'day' CHECK (charge IN ('day', 'hour', 'booking')), sort_order INTEGER NOT NULL DEFAULT 0",
      'booking_charges':
          "booking_id TEXT NOT NULL, what TEXT NOT NULL DEFAULT '', amount REAL NOT NULL CHECK (amount >= 0), "
          "kind TEXT NOT NULL DEFAULT 'extra' CHECK (kind IN ('extra', 'late', 'damage')), sort_order INTEGER NOT NULL DEFAULT 0",
      'booking_payments':
          'booking_id TEXT NOT NULL, receipt_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), '
          "kind TEXT NOT NULL DEFAULT 'payment' CHECK (kind IN ('payment', 'deposit', 'deposit_back', 'refund')), "
          "occurred_at TEXT NOT NULL, method TEXT NOT NULL DEFAULT 'cash', note TEXT NOT NULL DEFAULT '', "
          'entry_id TEXT, created_by TEXT NOT NULL',
    };
    final batch = db.batch();
    for (final t in bookingTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_booking_lines_booking ON booking_lines(booking_id)');
    batch.execute('CREATE INDEX idx_booking_charges_booking ON booking_charges(booking_id)');
    batch.execute('CREATE INDEX idx_booking_payments_booking ON booking_payments(booking_id)');
    await batch.commit(noResult: true);
  }

  static Future<void> _createClinic(Database db) async {
    const account = 'account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE';
    const stamps = 'created_at TEXT NOT NULL, updated_at TEXT NOT NULL, deleted_at TEXT';
    const share = "share_kind TEXT NOT NULL DEFAULT 'none' CHECK (share_kind IN ('percent', 'fixed', 'none')), "
        'share_value REAL NOT NULL DEFAULT 0 CHECK (share_value >= 0)';
    const tables = {
      'clinic_details':
          "name TEXT NOT NULL DEFAULT '', address TEXT NOT NULL DEFAULT '', phone TEXT NOT NULL DEFAULT '', "
          'follow_up_days INTEGER NOT NULL DEFAULT 7 CHECK (follow_up_days >= 0)',
      'clinic_doctors': 'name TEXT NOT NULL, $share, left_at TEXT',
      'clinic_services':
          'name TEXT NOT NULL, fee REAL NOT NULL DEFAULT 0 CHECK (fee >= 0), share_applies INTEGER NOT NULL DEFAULT 1, '
          "kind TEXT NOT NULL DEFAULT 'other' CHECK (kind IN ('consultation', 'follow_up', 'other')), sort_order INTEGER NOT NULL DEFAULT 0",
      'clinic_visits':
          'person_id TEXT NOT NULL, doctor_id TEXT NOT NULL, occurred_at TEXT NOT NULL, age INTEGER CHECK (age >= 0), '
          'discount REAL NOT NULL DEFAULT 0 CHECK (discount >= 0), free INTEGER NOT NULL DEFAULT 0, '
          "reason TEXT NOT NULL DEFAULT '', $share, seen_at TEXT, next_on TEXT, created_by TEXT NOT NULL",
      'clinic_visit_lines':
          "visit_id TEXT NOT NULL, service_id TEXT NOT NULL, name TEXT NOT NULL DEFAULT '', "
          'fee REAL NOT NULL DEFAULT 0 CHECK (fee >= 0), share_applies INTEGER NOT NULL DEFAULT 1, sort_order INTEGER NOT NULL DEFAULT 0',
      'clinic_payments':
          'visit_id TEXT NOT NULL, receipt_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), occurred_at TEXT NOT NULL, '
          "method TEXT NOT NULL DEFAULT 'cash', note TEXT NOT NULL DEFAULT '', entry_id TEXT, created_by TEXT NOT NULL",
      'clinic_costs':
          "what TEXT NOT NULL DEFAULT '', amount REAL NOT NULL CHECK (amount > 0), occurred_at TEXT NOT NULL, "
          'from_cash INTEGER NOT NULL DEFAULT 1, created_by TEXT NOT NULL',
      'clinic_payouts':
          'doctor_id TEXT NOT NULL, amount REAL NOT NULL CHECK (amount > 0), occurred_at TEXT NOT NULL, '
          "from_cash INTEGER NOT NULL DEFAULT 1, note TEXT NOT NULL DEFAULT '', created_by TEXT NOT NULL",
    };
    final batch = db.batch();
    for (final t in clinicTables) {
      batch.execute('CREATE TABLE $t (id TEXT PRIMARY KEY, $account, ${tables[t]}, $stamps)');
      batch.execute('CREATE INDEX idx_${t}_account ON $t(account_id)');
      _outboxTriggers(batch, t);
    }
    batch.execute('CREATE INDEX idx_clinic_visits_person ON clinic_visits(person_id)');
    batch.execute('CREATE INDEX idx_clinic_visit_lines_visit ON clinic_visit_lines(visit_id)');
    batch.execute('CREATE INDEX idx_clinic_payments_visit ON clinic_payments(visit_id)');
    await batch.commit(noResult: true);
  }
}
