// Renders key screens to PNG: flutter test test/screenshots_test.dart --dart-define=SHOTS=<dir>. Skipped unless SHOTS is set.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:keepflow/app.dart';
import 'package:keepflow/core/theme/app_theme.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/bills_repository.dart';
import 'package:keepflow/data/repositories/committee_repository.dart';
import 'package:keepflow/data/repositories/fee_repository.dart';
import 'package:keepflow/data/repositories/group_repository.dart';
import 'package:keepflow/data/repositories/ledger_repository.dart';
import 'package:keepflow/data/repositories/booking_repository.dart';
import 'package:keepflow/data/repositories/clinic_repository.dart';
import 'package:keepflow/state/clinic.dart' show ServiceDraft;
import 'package:keepflow/state/bookings.dart' show LineDraft;
import 'package:keepflow/data/repositories/grocery_repository.dart';
import 'package:keepflow/data/repositories/invoice_repository.dart';
import 'package:keepflow/data/repositories/project_repository.dart';
import 'package:keepflow/data/repositories/rent_repository.dart';
import 'package:keepflow/data/repositories/savings_repository.dart';
import 'package:keepflow/data/repositories/shop_repository.dart';
import 'package:keepflow/data/repositories/staff_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/pdf_report.dart' show PdfReport, ReportProfile;
import 'package:keepflow/state/bills.dart';
import 'package:keepflow/state/committee_controller.dart';
import 'package:keepflow/state/group.dart' show splitExpense, toCents;
import 'package:keepflow/state/ledger_controller.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/shop.dart';
import 'package:keepflow/ui/accounts/accounts_page.dart';
import 'package:keepflow/ui/accounts/new_account_page.dart';
import 'package:keepflow/ui/accounts/type_icon.dart';
import 'package:keepflow/ui/bills/bill_form.dart';
import 'package:keepflow/ui/bills/bill_pane.dart';
import 'package:keepflow/ui/bills/pay_form.dart';
import 'package:keepflow/ui/committee/collect_form.dart';
import 'package:keepflow/ui/committee/committee_form.dart';
import 'package:keepflow/ui/committee/committee_views.dart';
import 'package:keepflow/ui/committee/order_page.dart';
import 'package:keepflow/ui/committee/round_page.dart';
import 'package:keepflow/ui/debt/debt_form.dart';
import 'package:keepflow/ui/debt/debt_widgets.dart';
import 'package:keepflow/ui/debt/person_pane.dart';
import 'package:keepflow/ui/fees/collect_form.dart' show FeeCollectPage;
import 'package:keepflow/ui/fees/group_pane.dart' show GroupPane;
import 'package:keepflow/ui/fees/member_form.dart' show MemberFormPage;
import 'package:keepflow/ui/fees/member_pane.dart' show MemberPane;
import 'package:keepflow/ui/group/expense_form.dart';
import 'package:keepflow/ui/group/group_views.dart';
import 'package:keepflow/ui/group/people_form.dart';
import 'package:keepflow/ui/group/settle_form.dart';
import 'package:keepflow/ui/bookings/booking_form.dart' show BookingFormPage;
import 'package:keepflow/ui/bookings/booking_widgets.dart' show BookingCalendar;
import 'package:keepflow/ui/clinic/visit_form.dart' show VisitFormPage;
import 'package:keepflow/ui/grocery/grocery_forms.dart' show AddToMonthPage, BuyFormPage;
import 'package:keepflow/ui/grocery/shopping_page.dart' show ShoppingPage;
import 'package:keepflow/ui/help/help_page.dart';
import 'package:keepflow/ui/home/widgets/account_switcher.dart';
import 'package:keepflow/ui/navigation/app_menu.dart';
import 'package:keepflow/ui/navigation/app_shell.dart';
import 'package:keepflow/ui/parts.dart';
import 'package:keepflow/ui/invoices/invoice_form.dart' show InvoiceFormPage;
import 'package:keepflow/ui/project/project_form.dart' show ProjectFormPage;
import 'package:keepflow/ui/project/project_forms.dart' show CostFormPage, PriceFormPage;
import 'package:keepflow/ui/rent/collect_form.dart';
import 'package:keepflow/ui/rent/tenant_form.dart';
import 'package:keepflow/ui/rent/unit_pane.dart';
import 'package:keepflow/ui/reports/insights_page.dart';
import 'package:keepflow/ui/reports/type_report.dart' show ReportView;
import 'package:keepflow/ui/savings/goal_form.dart';
import 'package:keepflow/ui/savings/goal_pane.dart';
import 'package:keepflow/ui/savings/savings_form.dart';
import 'package:keepflow/ui/shop/sell_view.dart';
import 'package:keepflow/ui/staff/employee_form.dart' show EmployeeFormPage;
import 'package:keepflow/ui/staff/employee_pane.dart' show EmployeePane;
import 'package:keepflow/ui/staff/staff_forms.dart' show AdvancePage, PayAllPage, PaySalaryPage;
import 'package:keepflow/ui/shop/shop_widgets.dart';
import 'package:keepflow/ui/widgets/lazy_rows.dart' show LazyList;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _out = String.fromEnvironment('SHOTS');
// For pictures a person will look at: --dart-define=SCALE=2 draws them twice as sharp.
const _scale = int.fromEnvironment('SCALE', defaultValue: 1);
const _fonts = String.fromEnvironment('FONTS', defaultValue: 'E:/dev/flutter/bin/cache/artifacts/material_fonts');

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    // Matched ignoring capitals: the font files are named differently on Linux.
    final all = Directory(_fonts).listSync().whereType<File>().toList();
    for (final f in files) {
      final bytes = all.firstWhere((x) => x.uri.pathSegments.last.toLowerCase() == f).readAsBytesSync();
      loader.addFont(Future.value(ByteData.view(bytes.buffer)));
    }
    await loader.load();
  }

  const roboto = ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf'];
  await load('Roboto', roboto);
  // Text with no family falls back to the test font, which draws boxes.
  await load('FlutterTest', roboto);
  await load('MaterialIcons', ['materialicons-regular.otf']);
}

class _Cloud extends CloudSync {
  _Cloud(super.ledger, super.settings);

  @override
  bool get available => true;
  @override
  bool get signedIn => false;
}

class _SignedIn extends _Cloud {
  _SignedIn(super.ledger, super.settings) {
    status = SyncState.synced;
    invitations = [_Invite('Family budget', 'Sara Ahmed'), _Invite('Office kitty', 'Ali Raza')];
  }

  @override
  bool get signedIn => true;
  @override
  String get name => 'Abbas Khan';
  @override
  String? get email => 'abbas@example.com';
  @override
  String? get avatarUrl => null;
}

class _Invite implements Invitation {
  @override
  final String accountName;
  @override
  final String invitedBy;

  _Invite(this.accountName, this.invitedBy);

  @override
  String get memberId => accountName;
  @override
  String get accountId => accountName;
  @override
  AccountRole get role => AccountRole.editor;
  @override
  DateTime get invitedAt => DateTime.now();
}

Future<(SettingsController, LedgerController)> _seed({
  bool dark = false,
  bool typed = false,
  bool fresh = false,
  bool debts = false,
  bool viewer = false,
  bool shop = false,
  bool savings = false,
  bool committee = false,
  bool bills = false,
  bool group = false,
  bool rent = false,
  bool fees = false,
  bool staff = false,
  bool project = false,
  bool invoices = false,
  bool grocery = false,
  bool bookings = false,
  bool clinic = false,
}) async {
  SharedPreferences.setMockInitialValues({
    'theme_mode': dark ? 'dark' : 'light',
    if (!fresh) ...{'profile_name': 'Abbas Khan', 'onboarded': true},
  });
  final prefs = await SharedPreferences.getInstance();
  final settings = SettingsController(prefs);
  // A file of its own: an in-memory database would be shared by every scene.
  final db = await AppDatabase.openWith(databaseFactoryFfi, '${Directory.systemTemp.createTempSync('shots').path}/cash_flow.db');
  final repo = LedgerRepository(db, Actor(settings.userId, settings.displayName));
  final flat = await repo.createAccount('Flat Expenditures');
  await repo.createAccount('Construction');
  await repo.createAccount('Home Expenses');
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);

  Future<Entry> add(int daysAgo, int h, int m, EntryType t, double amt, String note) => repo.addEntry(
    accountId: flat.id,
    type: t,
    amount: amt,
    note: note,
    occurredAt: today.subtract(Duration(days: daysAgo)).add(Duration(hours: h, minutes: m)),
  );

  for (var month = 5; month >= 1; month--) {
    final d = month * 30;
    await add(d + 2, 10, 0, EntryType.cashIn, 85000 + month * 1500, 'Salary');
    await add(d, 9, 20, EntryType.cashOut, 2000 + month * 300, 'Chikado');
    await add(d - 3, 19, 0, EntryType.cashOut, 18000, 'Rent');
    await add(d - 6, 13, 10, EntryType.cashOut, 6500 + month * 900, 'Groceries');
    await add(d - 9, 8, 45, EntryType.cashOut, 3200, 'Fare to office');
  }
  await add(40, 20, 0, EntryType.cashOut, 640, 'Shop: milk and bread');
  await add(25, 11, 0, EntryType.cashOut, 4300, 'Electricity bill');
  await add(12, 9, 0, EntryType.cashOut, 180, 'Buttermilk');
  await add(18, 10, 0, EntryType.cashIn, 92000, 'Salary');
  await add(16, 19, 0, EntryType.cashOut, 18000, 'Rent');
  await add(3, 9, 22, EntryType.cashOut, 150, 'Fare to office');
  await add(3, 9, 22, EntryType.cashOut, 2000, 'Chikado');
  await add(3, 9, 23, EntryType.cashOut, 130, 'Nashta');
  final milk = await add(3, 19, 30, EntryType.cashOut, 100, 'Milk');
  await add(3, 19, 30, EntryType.cashOut, 30, 'Roti');
  await add(2, 9, 25, EntryType.cashOut, 200, 'Fare to office');
  await add(1, 18, 5, EntryType.cashIn, 5000, 'Freelance payment');
  await add(0, 8, 40, EntryType.cashOut, 250, 'Fare to office');
  await repo.updateEntry(milk.copyWith(amount: 120));
  if (typed) {
    for (final (name, code) in [('Site work', 'project'), ('Market stall', 'stall')]) {
      final a = await repo.createAccount(name);
      await db.insert('account_types', {
        'id': LedgerRepository.newId(),
        'account_id': a.id,
        'type': code,
        'created_at': isoNow(),
        'updated_at': isoNow(),
      });
    }
  }

  var open = flat;
  if (debts) {
    open = await repo.createAccount('Money lent', type: AccountType.debt);
    if (viewer) await db.update('accounts', {'role': 'viewer', 'is_shared': 1}, where: 'id = ?', whereArgs: [open.id]);
    Future<Person> person(String name, {String phone = '', String email = ''}) =>
        repo.addPerson(accountId: open.id, name: name, phone: phone, email: email);
    Future<void> debt(Person p, DebtKind kind, double amount, int daysAgo, {int? dueIn, String note = ''}) =>
        repo.addDebtEntry(
          person: p,
          kind: kind,
          type: kind == DebtKind.take ? EntryType.cashIn : (kind == DebtKind.give ? EntryType.cashOut : (p.name == 'Sara Ahmed' ? EntryType.cashOut : EntryType.cashIn)),
          amount: amount,
          note: note,
          occurredAt: today.subtract(Duration(days: daysAgo)).add(const Duration(hours: 11)),
          dueOn: dueIn == null ? null : today.add(Duration(days: dueIn)),
        );
    final ali = await person('Ali Raza', phone: '0300 1234567', email: 'ali@example.com');
    await debt(ali, DebtKind.give, 12000, 20, dueIn: -3, note: 'For his bike repair');
    await debt(ali, DebtKind.settle, 2000, 6);
    await debt(ali, DebtKind.give, 3000, 2, dueIn: 12, note: 'Wedding gift share');
    final sara = await person('Sara Ahmed', phone: '+92 321 7654321');
    await debt(sara, DebtKind.take, 8000, 10, dueIn: 2, note: 'Rent top up');
    await debt(sara, DebtKind.settle, 3000, 1);
    final bilal = await person('Bilal Hussain');
    await debt(bilal, DebtKind.give, 3500, 7, dueIn: 0);
    final usman = await person('Usman Tariq', email: 'usman@example.com');
    await debt(usman, DebtKind.give, 25000, 4, dueIn: 26, note: 'Shop stock');
    final hina = await person('Hina Malik');
    await debt(hina, DebtKind.give, 1500, 30, dueIn: -20);
    await debt(hina, DebtKind.settle, 1500, 15);
  }

  if (shop) {
    open = await repo.createAccount('Corner Store', type: AccountType.shop);
    final s = ShopRepository(repo);
    await s.saveDetails(ShopDetails(accountId: open.id, address: 'Shop 4, Main Bazaar, Lahore', phone: '0300 1234567', footer: 'Thank you, come again'));
    final cats = <String, ShopCategory>{};
    for (final (i, name) in ['Dairy', 'Bakery', 'Drinks', 'Snacks', 'Grocery', 'Household'].indexed) {
      cats[name] = await s.addCategory(open.id, name, categoryColors[i]);
    }
    const baskets = [
      [('Milk 1L', 2.0), ('Bread large', 1.0)],
      [('Cola 1.5L', 1.0), ('Crisps', 3.0), ('Chocolate', 1.0)],
      [('Sugar', 2.0), ('Rice', 5.0), ('Cooking oil 1L', 1.0)],
      [('Tea 950g', 1.0), ('Biscuits', 4.0)],
      [('Yogurt 500g', 1.0), ('Milk 1L', 1.0), ('Eggs', 1.0)],
      [('Water 1.5L', 2.0), ('Mango juice', 3.0)],
      [('Soap', 2.0), ('Detergent 1kg', 1.0)],
      [('Butter 200g', 1.0), ('Rusk', 1.0), ('Cake slice', 2.0)],
    ];
    final hours = [8, 9, 10, 10, 11, 12, 13, 13, 14, 16, 17, 18];
    final plan = <(DateTime, int)>[
      for (var d = 13; d >= 1; d--)
        for (var k = 0; k < 3 + (d * 7) % 5; k++)
          (today.subtract(Duration(days: d)).add(Duration(hours: 9 + (k * 3) % 12, minutes: 10 * k)), (d + k) % baskets.length),
      for (final (k, h) in hours.indexed) (today.add(Duration(hours: h, minutes: 7 * k)), k % baskets.length),
    ];
    final sold = <String, double>{};
    for (final (_, b) in [...plan, (today, 2), (today, 4)]) {
      for (final (name, q) in baskets[b]) {
        sold[name] = (sold[name] ?? 0) + q;
      }
    }
    final items = <String, ShopProduct>{};
    Future<void> item(String cat, String name, double price, double cost, double left,
        {double min = 5, String code = '', ShopUnit unit = ShopUnit.piece, double wholesale = 0, double bought = 0}) async {
      items[name] = await s.addProduct(
        ShopProduct(
          id: '',
          accountId: open.id,
          categoryId: cats[cat]!.id,
          name: name,
          barcode: code,
          unit: unit,
          price: price,
          cost: cost,
          wholesale: wholesale,
          minStock: min,
        ),
        opening: left + (sold[name] ?? 0) - bought,
      );
    }
    await item('Dairy', 'Milk 1L', 220, 190, 26, min: 6, code: '8964000100012');
    await item('Dairy', 'Yogurt 500g', 180, 150, 4, code: '8964000100029', bought: 6);
    await item('Dairy', 'Butter 200g', 650, 560, 8, min: 2, code: '8964000100036');
    await item('Dairy', 'Cheese slices', 520, 450, 0, min: 2, code: '8964000100043');
    await item('Bakery', 'Bread large', 180, 150, 14, code: '8964000200019');
    await item('Bakery', 'Rusk', 250, 200, 12, min: 3);
    await item('Bakery', 'Cake slice', 120, 90, 9, min: 3);
    await item('Drinks', 'Cola 1.5L', 220, 185, 45, min: 8, code: '8964000300016', bought: 24);
    await item('Drinks', 'Water 1.5L', 100, 80, 40, min: 10, code: '8964000300023');
    await item('Drinks', 'Mango juice', 60, 48, 5, min: 6, code: '8964000300030');
    await item('Drinks', 'Tea 950g', 1650, 1500, 6, min: 2, code: '8964000300047', wholesale: 1600);
    await item('Snacks', 'Crisps', 50, 40, 21, min: 12, code: '8964000400013');
    await item('Snacks', 'Biscuits', 40, 32, 50, min: 12, code: '8964000400020');
    await item('Snacks', 'Chocolate', 150, 120, 9, code: '8964000400037');
    await item('Grocery', 'Sugar', 160, 145, 38, min: 10, unit: ShopUnit.kg);
    await item('Grocery', 'Rice', 420, 370, 30, min: 10, unit: ShopUnit.kg);
    await item('Grocery', 'Cooking oil 1L', 560, 500, 7, min: 4, code: '8964000500010', wholesale: 540);
    await item('Grocery', 'Eggs', 380, 340, 10, min: 3, unit: ShopUnit.pack);
    await item('Household', 'Soap', 120, 95, 2, code: '8964000600017');
    await item('Household', 'Detergent 1kg', 480, 420, 7, min: 3, code: '8964000600024');

    final ali = await repo.addPerson(accountId: open.id, name: 'Ali Raza', phone: '0300 1234567');
    final sara = await repo.addPerson(accountId: open.id, name: 'Sara Ahmed', phone: '+92 321 7654321');
    final hamid = await repo.addPerson(accountId: open.id, name: 'Hamid Traders', phone: '042 3567890');

    const methods = [PayMethod.cash, PayMethod.cash, PayMethod.card, PayMethod.cash, PayMethod.wallet, PayMethod.cash];
    var n = 0;
    Future<ShopSale> sale(DateTime at, List<(String, double)> basket, {Person? customer, double? paid, int? dueIn}) {
      final lines = [
        for (final (name, q) in basket) Ticket.empty.add(items[name]!, quantity: q).lines.single.toSaleLine(),
      ];
      final total = lines.fold(0.0, (t, l) => t + l.total);
      n++;
      return s.sell(
        accountId: open.id,
        lines: lines,
        paid: paid ?? total,
        received: paid == null ? (total / 500).ceil() * 500 : 0,
        method: paid == null ? methods[n % methods.length] : PayMethod.cash,
        customerId: customer?.id,
        dueOn: dueIn == null ? null : today.add(Duration(days: dueIn)),
        at: at,
      );
    }

    final todayFrom = plan.length - hours.length;
    for (final (at, b) in plan.take(todayFrom)) {
      await sale(at, baskets[b]);
    }
    await sale(today.subtract(const Duration(days: 9)).add(const Duration(hours: 12)), baskets[2], customer: sara, paid: 0, dueIn: -2);
    await s.purchase(
      accountId: open.id,
      items: [
        (product: items['Cola 1.5L']!, quantity: 24.0, cost: 185.0, expiry: null),
        (product: items['Yogurt 500g']!, quantity: 6.0, cost: 150.0, expiry: today.add(const Duration(days: 4))),
      ],
      supplier: hamid,
      paid: 3000,
      at: today.subtract(const Duration(days: 3)),
    );
    for (final (at, b) in plan.skip(todayFrom)) {
      await sale(at, baskets[b]);
    }
    await sale(today.add(const Duration(hours: 15)), baskets[4], customer: ali, paid: 500, dueIn: 6);
    await s.openTill(open.id, 5000);
  }

  if (savings) {
    open = await repo.createAccount('Family savings', type: AccountType.savings);
    await db.update('accounts', {'is_shared': 1}, where: 'id = ?', whereArgs: [open.id]);
    const sara = '00000000-0000-4000-8000-0000000000aa';
    await db.insert(
      'account_members',
      AccountMember(
        id: LedgerRepository.newId(),
        accountId: open.id,
        userId: sara,
        displayName: 'Sara Ahmed',
        role: AccountRole.editor,
        joinedAt: now,
      ).toRow(),
    );
    final mine = SavingsRepository(repo);
    final hers = SavingsRepository(LedgerRepository(db, const Actor(sara, 'Sara Ahmed')));
    Future<SavingsGoal> goal(String name, String icon, int color, double target,
        {required int monthsAgo, int? monthsLeft, RemindEvery remind = RemindEvery.none, int remindDay = 1}) async {
      final g = await mine.addGoal(SavingsGoal(
        id: '',
        accountId: open.id,
        name: name,
        target: target,
        targetOn: monthsLeft == null ? null : addMonths(today, monthsLeft),
        icon: icon,
        color: color,
        remind: remind,
        remindDay: remindDay,
        createdAt: now,
        updatedAt: now,
      ));
      await db.update('savings_goals', {'created_at': toIso(addMonths(today, -monthsAgo))}, where: 'id = ?', whereArgs: [g.id]);
      return g;
    }

    Future<void> put(SavingsGoal g, double amount, int daysAgo, {bool byHer = false, bool out = false, String note = ''}) =>
        (byHer ? hers : mine).addEntry(
          goal: g,
          kind: out ? SavingsKind.withdraw : SavingsKind.add,
          amount: amount,
          note: note,
          occurredAt: today.subtract(Duration(days: daysAgo)).add(const Duration(hours: 10)),
        );

    final hajj = await goal('Hajj for Ammi and Abbu', 'hajj', 0xFF0F766E, 1200000,
        monthsAgo: 8, monthsLeft: 16, remind: RemindEvery.monthly, remindDay: 1);
    for (var m = 8; m >= 1; m--) {
      await put(hajj, m.isEven ? 45000 : 40000, m * 30 - 3, byHer: m % 3 == 0, note: 'Monthly saving');
    }
    await put(hajj, 15000, 20, out: true, note: 'Car repair');
    final phone = await goal('New phone', 'phone', 0xFF2563EB, 150000,
        monthsAgo: 3, monthsLeft: 2, remind: RemindEvery.weekly, remindDay: DateTime.friday);
    await put(phone, 40000, 85, note: 'Eid money');
    await put(phone, 35000, 55, byHer: true);
    await put(phone, 25000, 25, note: 'Bonus');
    await put(phone, 12000, 4);
    final fund = await goal('Emergency fund', 'emergency', 0xFFDC2626, 300000, monthsAgo: 6);
    for (var m = 6; m >= 1; m--) {
      await put(fund, 20000, m * 30 - 10, byHer: m == 2);
    }
    final wedding = await goal("Hina's wedding", 'wedding', 0xFFDB2777, 500000, monthsAgo: 10, monthsLeft: 1);
    for (var m = 10; m >= 1; m--) {
      await put(wedding, 52000, m * 30, byHer: m.isOdd);
    }
    final laptop = await goal('Laptop for university', 'laptop', 0xFF7C3AED, 180000, monthsAgo: 12, monthsLeft: -2);
    await put(laptop, 100000, 330);
    await put(laptop, 80000, 120);
    await mine.updateGoal(laptop.copyWith(finishedAt: today.subtract(const Duration(days: 60))));
  }

  if (committee) {
    open = await repo.createAccount('Family committee', type: AccountType.committee);
    final cr = CommitteeRepository(repo);
    final plan = Committee(
      accountId: open.id,
      amount: 5000,
      startOn: dayAfter(addMonths(today, -3), -2),
      orderBy: CommitteeOrder.drawEach,
      createdAt: now,
      updatedAt: now,
    );
    await cr.saveCommittee(plan);
    final shares = <String, List<CommitteeShare>>{};
    for (final (name, phone, n) in [
      ('Ali Raza', '0300 1234567', 1),
      ('Sara Ahmed', '+92 321 7654321', 1),
      ('Bilal Hussain', '0333 2223344', 1),
      ('Hina Malik', '', 1),
      ('Usman Tariq', '0345 9988776', 2),
      ('Ayesha Khan', '', 1),
      ('Kamran Shah', '0301 5556677', 1),
      ('Zara Iqbal', '', 1),
      ('Omar Farooq', '', 1),
    ]) {
      final p = await repo.addPerson(accountId: open.id, name: name, phone: phone);
      shares[name] = await cr.addShares(open.id, p.id, n, place: false);
    }
    CommitteeShare one(String name) => shares[name]!.first;
    Future<void> draw(int round, CommitteeShare picked, {CommitteeShare? before}) async {
      final d = await cr.draw(round: round, picked: picked, before: before, redraw: before != null);
      final at = dayAfter(collectionDay(plan, round), -3).add(const Duration(hours: 20));
      await db.update('committee_draws', {'drawn_at': toIso(at)}, where: 'id = ?', whereArgs: [d.id]);
    }

    for (final (round, winner) in [(1, one('Ali Raza')), (2, one('Hina Malik')), (3, one('Usman Tariq'))]) {
      final day = collectionDay(plan, round);
      if (round == 2) await draw(2, one('Kamran Shah'));
      await draw(round, winner, before: round == 2 ? one('Kamran Shah') : null);
      for (final list in shares.entries) {
        for (final sh in list.value) {
          final short = round == 3 && list.key == 'Bilal Hussain';
          await cr.pay([(sh, short ? 4000.0 : 5000.0)], round: round, at: day.add(const Duration(hours: 18)));
        }
      }
      await cr.payOut(round: round, share: winner, amount: 50000, at: day.add(const Duration(days: 1, hours: 12)));
    }
    final day4 = collectionDay(plan, 4);
    for (final name in ['Ali Raza', 'Hina Malik', 'Usman Tariq', 'Ayesha Khan', 'Kamran Shah', 'Omar Farooq']) {
      for (final sh in shares[name]!) {
        await cr.pay([(sh, 5000)], round: 4, at: day4.add(const Duration(hours: 17)));
      }
    }
    await cr.pay([(one('Sara Ahmed'), 2000)], round: 4, at: day4.add(const Duration(hours: 19)));
  }

  if (bills) {
    final home = (await repo.accounts()).firstWhere((a) => a.name == 'Home Expenses');
    open = await repo.createAccount('Home bills', type: AccountType.bills);
    final br = BillsRepository(repo);
    Future<Bill> bill(String name, String category, double amount,
        {required DateTime next,
        required int periods,
        BillEvery every = BillEvery.monthly,
        int everyN = 1,
        bool varies = false,
        int remind = 3,
        double Function(int k)? amounts,
        Set<int> skipped = const {},
        bool cash = true}) async {
      final b = await br.addBill(Bill(
        id: '',
        accountId: open.id,
        name: name,
        amount: amount,
        varies: varies,
        every: every,
        everyN: everyN,
        startsOn: every == BillEvery.yearly ? addMonths(next, -12 * periods) : addMonths(next, -everyN * periods),
        dueDay: next.day,
        remindDays: remind,
        category: category,
        createdAt: now,
        updatedAt: now,
      ));
      for (var k = 0; k < periods; k++) {
        final due = dueAt(b, k);
        if (skipped.contains(k)) {
          await br.skip(bill: b, period: due, note: 'Summer holidays');
          continue;
        }
        await br.pay(
          bill: b,
          period: due,
          amount: amounts?.call(k) ?? amount,
          at: dayAfter(due, k == periods - 1 ? 0 : -(k % 3)).add(const Duration(hours: 11)),
          cashBook: cash ? home.id : null,
        );
      }
      return b;
    }

    await bill('Internet', 'internet', 2500, next: dayAfter(today, -2), periods: 9);
    await bill('Mobile', 'phone', 1500, next: today, periods: 6, remind: 1);
    const power = <double>[4300, 5200, 7800, 11200, 13900, 12600, 9100, 6200, 4800, 4100];
    await bill('Electricity', 'electricity', 0,
        varies: true, next: dayAfter(today, 3), periods: power.length, amounts: (k) => power[k]);
    const gas = <double>[1800, 2100, 2600, 3400, 5200, 7900];
    await bill('Gas', 'gas', 0, varies: true, next: dayAfter(today, 9), periods: gas.length, amounts: (k) => gas[k]);
    await bill('Netflix', 'streaming', 1100, next: dayAfter(today, 5), periods: 14, amounts: (k) => k < 8 ? 950 : 1100);
    await bill('House rent', 'rent', 45000, next: DateTime(today.year, today.month + 1), periods: 12, remind: 5);
    await bill('School fees', 'education', 15000, next: dayAfter(today, 12), periods: 6, skipped: {2});
    await bill('Car insurance', 'insurance', 38000,
        every: BillEvery.yearly, next: addMonths(dayAfter(today, 20), 2), periods: 2, remind: 7);
    await bill('Water', 'water', 1200, everyN: 2, next: dayAfter(today, 20), periods: 5, cash: false);
    final gym = await bill('Gym', 'fitness', 9000, everyN: 3, next: dayAfter(today, -40), periods: 3);
    await br.updateBill(gym.copyWith(pausedOn: dayAfter(today, -30)));
    final cloud = await bill('Cloud storage', 'software', 600, next: dayAfter(today, -70), periods: 8);
    await br.updateBill(cloud.copyWith(endedOn: dayAfter(today, -75)));
  }

  if (group) {
    open = await repo.createAccount('Trip to Hunza', type: AccountType.group);
    final gr = GroupRepository(repo);
    Person p(String name, {String phone = ''}) =>
        Person(id: LedgerRepository.newId(), accountId: open.id, name: name, phone: phone, createdAt: now, updatedAt: now);
    final me = p('Abbas Khan'), sara = p('Sara Ahmed', phone: '+923001234567'), bilal = p('Bilal Hussain');
    final hina = p('Hina Raza'), usman = p('Usman Tariq');
    await gr.addPeople(open.id, [
      (person: me, isNew: true, userId: repo.actor.id),
      for (final x in [sara, bilal, hina, usman]) (person: x, isNew: true, userId: null),
    ]);
    DateTime ago(int days, int hour) => today.subtract(Duration(days: days)).add(Duration(hours: hour));
    Future<void> spend(String what, double amount, DateTime at, Map<Person, double> paid, GroupSplit how,
        Map<Person, double> split, {String note = ''}) async {
      final parts = splitExpense(how, amount, [for (final e in split.entries) (personId: e.key.id, value: e.value)]);
      await gr.saveExpense(
        GroupExpense(id: '', accountId: open.id, what: what, amount: amount, split: how, rev: '', note: note,
            occurredAt: at, createdBy: repo.actor.id, createdAt: now, updatedAt: now),
        payers: {for (final e in paid.entries) e.key.id: toCents(e.value)},
        shares: [for (final e in parts.parts.entries) (personId: e.key, cents: e.value, weight: parts.weights[e.key])],
      );
    }

    final four = {me: 1.0, sara: 1.0, bilal: 1.0, hina: 1.0};
    await spend('Fuel to Gilgit', 8500, ago(40, 8), {bilal: 8500}, GroupSplit.equal, four);
    await spend('Hotel, 3 nights', 36000, ago(12, 14), {me: 36000}, GroupSplit.equal, four, note: 'Two rooms');
    await spend('Boat on Attabad Lake', 4000, ago(10, 11), {usman: 4000}, GroupSplit.equal, {usman: 1, sara: 1, me: 1});
    await spend('Dinner at Karimabad', 6240, ago(9, 20), {sara: 6240}, GroupSplit.shares,
        {me: 1, sara: 1, bilal: 2, hina: 1});
    await spend('Jeep to Hopper Glacier', 12000, ago(8, 9), {me: 7000, bilal: 5000}, GroupSplit.exact,
        {me: 2500, sara: 2500, bilal: 4000, hina: 3000});
    await spend('Snacks and tea', 1850, ago(8, 17), {hina: 1850}, GroupSplit.percent,
        {me: 25, sara: 25, bilal: 30, hina: 20});
    await spend('Fuel back home', 9100, ago(7, 7), {bilal: 9100}, GroupSplit.equal, four);
    await gr.settle(GroupSettlement(id: '', accountId: open.id, fromId: hina.id, toId: me.id, amount: 5000,
        note: 'Cash', occurredAt: ago(2, 18), createdBy: repo.actor.id, createdAt: now, updatedAt: now));
    await gr.setLeft(GroupMember(accountId: open.id, personId: usman.id, createdAt: now, updatedAt: now), ago(9, 0));
  }

  if (rent) {
    open = await repo.createAccount('Rented property', type: AccountType.rent);
    final rr = RentRepository(repo);
    DateTime month(int back) => DateTime(today.year, today.month - back);
    DateTime on(DateTime m, int day, [int hour = 11]) => DateTime(m.year, m.month, day, hour);
    Future<Tenancy> tenant(String unit, String address, String name, String phone,
            {required double rent, required int dueDay, required DateTime start, double advance = 0}) =>
        rr.addTenancy(
          accountId: open.id,
          newUnit: (name: unit, address: address),
          newPerson: (name: name, phone: phone),
          rent: rent,
          dueDay: dueDay,
          advance: advance,
          startOn: start,
        );
    Future<void> pay(Tenancy t, double amount, DateTime at, [String note = '']) async {
      if (!at.isAfter(now)) await rr.collect(t, amount: amount, at: at, note: note);
    }

    final ali = await tenant('Flat 1', 'Ground floor, 12 Mall Road', 'Ali Raza', '0300 1234567',
        rent: 22000, dueDay: 5, start: on(month(13), 1), advance: 44000);
    await rr.changeRent(ali, amount: 25000, fromMonth: month(1));
    for (var k = 13; k >= 0; k--) {
      await pay(ali, k <= 1 ? 25000 : 22000, on(month(k), 3 + k % 4), k == 0 ? 'Bank transfer' : '');
    }
    final sara = await tenant('Flat 2', 'First floor, 12 Mall Road', 'Sara Ahmed', '+92 321 7654321',
        rent: 30000, dueDay: 1, start: on(month(7), 1), advance: 60000);
    for (var k = 7; k >= 1; k--) {
      await pay(sara, 30000, on(month(k), 2));
    }
    await pay(sara, 15000, today.subtract(const Duration(days: 1)).add(const Duration(hours: 18)), 'Rest next week');
    final bilal = await tenant('Shop 3', 'Main Bazaar', 'Bilal Hussain', '0333 9876543',
        rent: 18000, dueDay: 1, start: on(month(5), 1), advance: 36000);
    for (var k = 5; k >= 2; k--) {
      await pay(bilal, 18000, on(month(k), 4));
    }
    await pay(bilal, 9000, on(month(1), 12));
    final hina = await tenant('Upper portion', '14 Mall Road', 'Hina Malik', '0345 5551234',
        rent: 20000, dueDay: 7, start: on(month(11), 1), advance: 40000);
    for (var k = 11; k >= 4; k--) {
      await pay(hina, 20000, on(month(k), 6));
    }
    await pay(hina, 12000, on(month(3), 9));
    await rr.leave(hina, endOn: DateTime(today.year, today.month - 2, 0), advanceBack: 'returned');
    final room = await rr.addUnit(accountId: open.id, name: 'Room 5', address: 'Roof, 14 Mall Road');
    await rr.addTenancy(
      accountId: open.id,
      unitId: room.id,
      newPerson: (name: 'Usman Tariq', phone: ''),
      rent: 12000,
      dueDay: 5,
      startOn: today.add(const Duration(days: 6)),
    );
    final units = await rr.units(accountId: open.id);
    RentUnit unit(String name) => units.firstWhere((u) => u.name == name);
    await rr.addCost(unit('Flat 1'), what: 'Paint', amount: 12000, at: on(month(4), 15));
    await rr.addCost(unit('Flat 1'), what: 'Plumber', amount: 2500, at: on(month(1), 20));
    await rr.addCost(unit('Shop 3'), what: 'Property tax', amount: 8000, at: on(month(6), 10));
    await rr.addCost(unit('Upper portion'), what: 'Repairs after tenant left', amount: 6500, at: on(month(1), 8));
  }

  if (fees) {
    open = await repo.createAccount('City Academy', type: AccountType.fees);
    final fr = FeeRepository(repo);
    DateTime month(int back) => DateTime(today.year, today.month - back);
    DateTime on(DateTime m, int day, [int hour = 11]) => DateTime(m.year, m.month, day, hour);
    final five = await fr.addGroup(accountId: open.id, name: 'Class 5', fee: 2500, dueDay: 10);
    await fr.changeGroupFee(five, amount: 3000, fromMonth: month(2));
    final six = await fr.addGroup(accountId: open.id, name: 'Class 6', fee: 3500, dueDay: 10);
    final coding = await fr.addGroup(accountId: open.id, name: 'Weekend coding', fee: 4000, dueDay: FeeGroup.joiningDay);
    Future<FeeMember> member(FeeGroup g, String name, String phone, DateTime joined) async => (await fr.addMembers(
      accountId: open.id,
      groupId: g.id,
      people: [(personId: null, name: name, phone: phone)],
      joinedOn: joined,
    )).single;
    Future<void> pay(FeeMember m, double amount, DateTime at, {List<(String, double)> charges = const [], String note = ''}) async {
      if (!at.isAfter(now)) await fr.collect(m, months: amount, charges: charges, at: at, note: note);
    }

    final ali = await member(five, 'Ali Raza', '0300 1234567', on(month(8), 1));
    for (var k = 8; k >= 0; k--) {
      await pay(ali, k <= 2 ? 3000 : 2500, on(month(k), k == 0 ? 1 : 3));
    }
    final hina = await member(five, 'Hina Malik', '0345 5551234', on(month(3), 4));
    final admission = await fr.addCharge(hina, what: 'Admission', amount: 5000, dueOn: on(month(3), 4));
    await pay(hina, 2500, on(month(3), 4), charges: [(admission.id, 5000)]);
    for (var k = 2; k >= 1; k--) {
      await pay(hina, 3000, on(month(k), 8));
    }
    final usman = await member(five, 'Usman Tariq', '0333 9876543', on(month(6), 1));
    for (var k = 6; k >= 2; k--) {
      await pay(usman, k <= 2 ? 3000 : 2500, on(month(k), 9));
    }
    final zainab = await member(five, 'Zainab Ali', '+92 321 7654321', on(month(5), 1));
    await fr.changeFee(zainab, amount: 2000, fromMonth: month(2));
    for (var k = 5; k >= 1; k--) {
      await pay(zainab, k <= 2 ? 2000 : 2500, on(month(k), 6), note: k == 2 ? 'Scholarship from now' : '');
    }
    await pay(zainab, 1000, on(month(0), 1, 17), note: 'Rest next week');
    final bilal = await member(five, 'Bilal Hussain', '0311 3334445', on(month(9), 1));
    for (var k = 9; k >= 3; k--) {
      await pay(bilal, 2500, on(month(k), 5));
    }
    await fr.leave(bilal, DateTime(today.year, today.month - 2, 0));

    final sara = await member(six, 'Sara Ahmed', '0301 2223334', on(month(10), 1));
    for (var k = 10; k >= 2; k--) {
      await pay(sara, 3500, on(month(k), 7));
    }
    await pay(sara, 10500, on(month(1), 8), note: 'Three months');
    final omar = await member(six, 'Omar Farooq', '0312 4445556', on(month(4), 1));
    for (var k = 4; k >= 3; k--) {
      await pay(omar, 3500, on(month(k), 9));
    }
    await fr.addCharge(omar, what: 'Exam fee', amount: 1500, dueOn: on(month(0), 1));
    await member(six, 'Fatima Noor', '', today.add(const Duration(days: 6)));
    final ayesha = await member(six, 'Ayesha Khan', '0322 1112223', on(month(7), 1));
    for (var k = 7; k >= 3; k--) {
      await pay(ayesha, 3500, on(month(k), 6));
    }
    await fr.leave(ayesha, DateTime(today.year, today.month - 1, 0));

    final danish = await member(coding, 'Danish Iqbal', '0300 7778889', on(month(2), 14));
    for (var k = 2; k >= 0; k--) {
      await pay(danish, 4000, on(month(k), 14));
    }
    final maryam = await member(coding, 'Maryam Shah', '0333 1212121', on(month(1), 22));
    await pay(maryam, 4000, on(month(1), 22));
  }

  if (staff) {
    final bakery = await repo.createAccount('Bakery');
    open = await repo.createAccount('Bakery staff', type: AccountType.staff);
    final sr = StaffRepository(repo);
    await sr.setPayDay(open.id, 5);
    DateTime month(int back) => DateTime(today.year, today.month - back);
    DateTime on(DateTime m, int day, [int hour = 18]) => DateTime(m.year, m.month, day, hour);
    Future<StaffMember> hire(String name, String phone, String role, double salary, DateTime joined, {bool daily = false}) =>
        sr.addMember(accountId: open.id, name: name, phone: phone, role: role, daily: daily, salary: salary, joinedOn: joined);
    Future<void> pay(StaffMember m, String name, DateTime mo, double amount, DateTime at, {String note = '', bool book = false}) async {
      if (at.isAfter(now)) return;
      await sr.pay([(member: m, name: name, month: mo, amount: amount)], at: at, note: note, cashBook: book ? bakery.id : null);
    }

    final imran = await hire('Imran Ali', '0300 1112223', 'Cashier', 35000, on(month(14), 1));
    await sr.changeSalary(imran, salary: 38000, fromMonth: month(3));
    for (var k = 14; k >= 1; k--) {
      await pay(imran, 'Imran Ali', month(k), k <= 3 ? 38000 : 35000, on(month(k - 1), 4), book: k <= 2);
    }
    await sr.addAdjustment(imran, name: 'Imran Ali', kind: StaffKind.advance, month: month(0), amount: 12000, perMonth: 4000,
        reason: 'Medical', at: on(month(1), 20), cashBook: bakery.id);
    await sr.addAdjustment(imran, name: 'Imran Ali', kind: StaffKind.bonus, month: month(0), amount: 5000, reason: 'Year end',
        at: today);

    final nadia = await hire('Nadia Perveen', '0345 2223334', 'Accountant', 45000, on(month(6), 1));
    for (var k = 6; k >= 1; k--) {
      await pay(nadia, 'Nadia Perveen', month(k), 45000, on(month(k - 1), 5), note: 'Bank transfer');
    }
    await pay(nadia, 'Nadia Perveen', month(0), 20000, on(month(0), today.day > 2 ? today.day - 2 : 1, 12), note: 'Rest at month end');

    final kashif = await hire('Kashif Mehmood', '0333 4445556', 'Driver', 28000, on(month(10), 1));
    for (var k = 10; k >= 1; k--) {
      await pay(kashif, 'Kashif Mehmood', month(k), k == 1 ? 25000 : 28000, on(month(k - 1), 3), book: k <= 2);
    }
    await sr.addAdjustment(kashif, name: 'Kashif Mehmood', kind: StaffKind.absence, month: month(0), days: 2, reason: 'Sick',
        at: today);

    final rashid = await hire('Rashid Khan', '0311 6667778', 'Helper', 1200, on(month(4), 1), daily: true);
    for (var k = 4; k >= 1; k--) {
      await sr.addAdjustment(rashid, name: 'Rashid Khan', kind: StaffKind.days, month: month(k), days: 26, at: on(month(k), 28));
      await pay(rashid, 'Rashid Khan', month(k), 26 * 1200, on(month(k - 1), 2));
    }
    await sr.addAdjustment(rashid, name: 'Rashid Khan', kind: StaffKind.days, month: month(0), days: 14,
        reason: 'First two weeks', at: today);

    await hire('Saima Bibi', '', 'Cleaner', 18000, today.subtract(const Duration(days: 11)));

    final tariq = await hire('Tariq Javed', '0322 8889990', 'Security guard', 25000, on(month(9), 1));
    for (var k = 9; k >= 2; k--) {
      await pay(tariq, 'Tariq Javed', month(k), 25000, on(month(k - 1), 4), book: true);
    }
    await sr.leave(tariq, DateTime(today.year, today.month - 1, 15));

    await hire('Zubair Ahmed', '0301 5554443', 'Baker', 40000, today.add(const Duration(days: 6)));
  }

  if (project) {
    open = await repo.createAccount('House renovation', type: AccountType.project);
    final pr = ProjectRepository(repo);
    String h(String code) => ProjectRepository.headingId(open.id, code);
    DateTime ago(int days, [int hour = 11]) => today.subtract(Duration(days: days)).add(Duration(hours: hour));
    await pr.save(
      accountId: open.id,
      newClient: (name: 'Bilal Ahmed', phone: '0300 9998887'),
      price: 500000,
      startOn: today.subtract(const Duration(days: 40)),
      endOn: today.add(const Duration(days: 20)),
      budget: [
        (id: h('materials'), name: 'Materials', planned: 220000),
        (id: h('labour'), name: 'Labour', planned: 150000),
        (id: h('transport'), name: 'Transport', planned: 20000),
        (id: h('other'), name: 'Other', planned: 10000),
      ],
    );
    Future<void> cost(String code, double amount, int days, String note) =>
        pr.addCost(accountId: open.id, headingId: code.isEmpty ? null : h(code), amount: amount, at: ago(days), note: note);
    await pr.receive(accountId: open.id, amount: 200000, at: ago(39, 16), note: 'Advance');
    await cost('materials', 85000, 38, 'Cement 100 bags');
    await cost('transport', 6000, 38, 'Truck for cement');
    await cost('labour', 30000, 31, 'Masons, first week');
    await cost('materials', 64000, 27, 'Bricks 8,000');
    await cost('labour', 30000, 24, 'Masons, second week');
    await cost('other', 3500, 20, 'Site cleaning');
    await cost('materials', 48000, 16, 'Floor tiles');
    await pr.changePrice(accountId: open.id, amount: 30000, reason: 'Extra bathroom tiles', at: ago(14, 15));
    await cost('transport', 4500, 14, 'Tiles delivery');
    await cost('materials', 46000, 9, 'Bathroom tiles and fittings');
    await pr.receive(accountId: open.id, amount: 150000, at: ago(8, 17), note: 'Second part');
    await cost('labour', 30000, 6, 'Tile fitters');
    await cost('', 2500, 2, 'Tea and lunch for the team');
  }

  if (invoices) {
    open = await repo.createAccount('Studio bills', type: AccountType.invoices);
    final ir = InvoiceRepository(repo);
    DateTime ago(int days) => today.subtract(Duration(days: days));
    await ir.saveSettings(InvoiceSettings(
      accountId: open.id,
      name: 'Abbas Design Studio',
      address: '12 Mall Road, Lahore',
      phone: '0300 1112223',
      prefix: 'INV-',
      startNumber: 1001,
      dueDays: 15,
      footer: 'Bank transfer to Meezan Bank, account 0101 2345 6789. Thank you for your business.',
    ));
    await ir.saveItem(accountId: open.id, name: 'Logo design', price: 15000);
    await ir.saveItem(accountId: open.id, name: 'Business cards, 500', price: 3500);
    final ali = await ir.save(
      accountId: open.id,
      newPerson: (name: 'Ali Raza', phone: '0300 1234567', email: 'ali@example.com'),
      issuedOn: ago(60),
      dueOn: ago(45),
      lines: [(what: 'Logo design', quantity: 1, price: 15000), (what: 'Website, five pages', quantity: 1, price: 30000)],
      issue: true,
    );
    final sara = await ir.save(
      accountId: open.id,
      newPerson: (name: 'Sara Ahmed', phone: '0321 7654321', email: ''),
      issuedOn: ago(30),
      dueOn: ago(15),
      lines: [(what: 'Brochure design', quantity: 1, price: 12000), (what: 'Printing, 500 copies', quantity: 500, price: 13)],
      issue: true,
    );
    final hamid = await ir.save(
      accountId: open.id,
      newPerson: (name: 'Hamid Traders', phone: '042 3578 9900', email: ''),
      issuedOn: ago(12),
      dueOn: today.add(const Duration(days: 3)),
      lines: [(what: 'Design', quantity: 2, price: 1500), (what: 'Printing', quantity: 1, price: 2000)],
      discount: 10,
      discountKind: DiscountKind.percent,
      taxPercent: 5,
      note: 'Thank you for choosing us.',
      issue: true,
    );
    final paid = await ir.save(
      accountId: open.id,
      personId: ali.personId,
      issuedOn: ago(8),
      dueOn: today.add(const Duration(days: 7)),
      lines: [(what: 'Business cards, 500', quantity: 2, price: 3500)],
      issue: true,
    );
    final gone = await ir.save(
      accountId: open.id,
      personId: hamid.personId,
      issuedOn: ago(6),
      dueOn: today.add(const Duration(days: 9)),
      lines: [(what: 'Banner', quantity: 1, price: 6000)],
      issue: true,
    );
    await ir.cancel(gone);
    await ir.save(
      accountId: open.id,
      personId: sara.personId,
      issuedOn: ago(2),
      dueOn: today.add(const Duration(days: 13)),
      lines: [(what: 'Social media posts', quantity: 12, price: 1500)],
    );
    await ir.receive(accountId: open.id, customer: 'Ali Raza', parts: [(ali, 20000)], at: ago(40), method: PayMethod.bank, note: 'First part');
    await ir.receive(accountId: open.id, customer: 'Ali Raza', parts: [(paid, 7000)], at: ago(5));
  }

  if (grocery) {
    open = await repo.createAccount('Ration', type: AccountType.grocery);
    final gr = GroceryRepository(repo);
    final items = await gr.addItems(open.id, [
      (name: 'Flour', unit: ShopUnit.kg, usual: 20, category: GroceryCategory.staples, price: 115),
      (name: 'Rice', unit: ShopUnit.kg, usual: 5, category: GroceryCategory.staples, price: 320),
      (name: 'Sugar', unit: ShopUnit.kg, usual: 3, category: GroceryCategory.staples, price: 150),
      (name: 'Cooking oil', unit: ShopUnit.litre, usual: 5, category: GroceryCategory.staples, price: 560),
      (name: 'Lentils', unit: ShopUnit.kg, usual: 2, category: GroceryCategory.staples, price: 300),
      (name: 'Tea', unit: ShopUnit.pack, usual: 2, category: GroceryCategory.staples, price: 450),
      (name: 'Onions', unit: ShopUnit.kg, usual: 5, category: GroceryCategory.produce, price: 90),
      (name: 'Potatoes', unit: ShopUnit.kg, usual: 5, category: GroceryCategory.produce, price: 70),
      (name: 'Tomatoes', unit: ShopUnit.kg, usual: 4, category: GroceryCategory.produce, price: 120),
      (name: 'Milk', unit: ShopUnit.litre, usual: 30, category: GroceryCategory.dairy, price: 200),
      (name: 'Yogurt', unit: ShopUnit.kg, usual: 4, category: GroceryCategory.dairy, price: 220),
      (name: 'Eggs', unit: ShopUnit.piece, usual: 30, category: GroceryCategory.dairy, price: 28),
      (name: 'Chicken', unit: ShopUnit.kg, usual: 4, category: GroceryCategory.meat, price: 650),
      (name: 'Washing powder', unit: ShopUnit.pack, usual: 2, category: GroceryCategory.cleaning, price: 380),
      (name: 'Dish soap', unit: ShopUnit.piece, usual: 2, category: GroceryCategory.cleaning, price: 150),
    ]);
    final byName = {for (final i in items) i.name: i};
    const shops = ['Imtiaz', 'Al Fatah', 'Corner shop'];
    // Prices a little higher each month, some cheaper at one shop.
    for (final (back, budget, rise) in [(3, 27000.0, 0.0), (2, 28000.0, 0.03), (1, 29000.0, 0.05)]) {
      final m = DateTime(today.year, today.month - back);
      final month = await gr.startMonth(open.id, m, budget: budget, plan: [
        for (final i in items) (item: i, quantity: i.usual, price: i.price),
      ]);
      for (final (n, i) in items.indexed) {
        final shop = shops[n % 3];
        final price = (i.price * (1 + rise + (shop == 'Al Fatah' ? -0.02 : 0)) * 100).round() / 100;
        await gr.buy(
          accountId: open.id,
          monthId: month.id,
          item: i,
          quantity: back == 1 && i.name == 'Chicken' ? 5 : i.usual,
          price: price,
          on: DateTime(m.year, m.month, 3 + n % 20),
          shop: shop,
        );
      }
    }
    final now = await gr.startMonth(open.id, DateTime(today.year, today.month), budget: 30000, plan: [
      for (final i in items)
        (item: i, quantity: i.usual, price: (i.price * 1.05 * 100).round() / 100),
    ]);
    final first = DateTime(today.year, today.month);
    Future<void> got(String name, double q, double price, {String shop = 'Imtiaz', DateTime? on}) => gr.buy(
      accountId: open.id,
      monthId: now.id,
      item: byName[name],
      quantity: q,
      price: price,
      on: on ?? today,
      shop: shop,
    );
    await got('Flour', 10, 130, on: first);
    await got('Rice', 5, 340, on: first);
    await got('Cooking oil', 5, 590, on: first);
    await got('Milk', 15, 210, shop: 'Corner shop', on: first);
    await got('Milk', 10, 215, shop: 'Corner shop');
    await got('Eggs', 30, 30);
    await got('Onions', 5, 85, shop: 'Al Fatah');
    await got('Chicken', 4, 700, shop: 'Al Fatah');
    await gr.buy(
      accountId: open.id,
      monthId: now.id,
      extra: (name: 'Candles', unit: ShopUnit.piece, category: GroceryCategory.other),
      quantity: 6,
      price: 40,
      on: today,
      shop: 'Corner shop',
    );
  }

  if (bookings) {
    open = await repo.createAccount('Raza Tent Service', type: AccountType.bookings);
    final br = BookingRepository(repo);
    final hall = await br.saveItem(accountId: open.id, name: 'Marquee hall', by: ChargeBy.booking, rate: 40000, quantity: 1, deposit: 10000);
    final chairs = await br.saveItem(accountId: open.id, name: 'Chairs', by: ChargeBy.day, rate: 20, quantity: 200);
    final tents = await br.saveItem(accountId: open.id, name: 'Tents', by: ChargeBy.day, rate: 3000, quantity: 6);
    final gen = await br.saveItem(accountId: open.id, name: 'Generator', by: ChargeBy.hour, rate: 1500, quantity: 2, deposit: 5000);
    final car = await br.saveItem(accountId: open.id, name: 'Car with driver', by: ChargeBy.day, rate: 8000, quantity: 1, deposit: 10000);
    LineDraft line(BookingItem i, int q) => (itemId: i.id, name: i.name, quantity: q, rate: i.rate, by: i.charge);
    DateTime on(int days, [int h = 0]) => today.add(Duration(days: days, hours: h));

    final ali = await br.save(
      accountId: open.id,
      newPerson: (name: 'Ali Raza', phone: '0300 1234567', email: ''),
      starts: on(1),
      ends: on(2),
      place: 'Model Town, Lahore',
      lines: [line(hall, 1), line(chairs, 150), line(tents, 2)],
      discount: 4000,
      deposit: 10000,
      note: 'Wedding. Set up by 4 pm.',
    );
    await br.receive(booking: ali, customer: 'Ali Raza', payment: 20000, deposit: 10000, at: on(-10, 12), method: PayMethod.bank);

    final sara = await br.save(
      accountId: open.id,
      newPerson: (name: 'Sara Ahmed', phone: '0321 7654321', email: ''),
      starts: on(-3),
      ends: on(-1),
      place: 'Murree trip',
      lines: [line(car, 1)],
      deposit: 10000,
    );
    await br.receive(booking: sara, customer: 'Sara Ahmed', payment: 24000, deposit: 10000, at: on(-4, 11));
    await br.handOver(sara, on(-3, 9));

    final hamid = await br.save(
      accountId: open.id,
      newPerson: (name: 'Hamid Traders', phone: '042 3578 9900', email: ''),
      starts: on(0, 18),
      ends: on(0, 23),
      timed: true,
      place: 'Hamid shop, Anarkali',
      lines: [line(gen, 1)],
      deposit: 5000,
    );
    await br.receive(booking: hamid, customer: 'Hamid Traders', payment: 2000, at: on(-1, 16));

    final bilal = await br.save(
      accountId: open.id,
      newPerson: (name: 'Bilal Khan', phone: '0333 4445556', email: ''),
      starts: on(-12),
      ends: on(-10),
      place: 'Johar Town',
      lines: [line(chairs, 50), line(tents, 1)],
    );
    await br.receive(booking: bilal, customer: 'Bilal Khan', payment: 8000, at: on(-13, 10));
    await br.handOver(bilal, on(-12, 8));
    await br.returned(bilal, at: on(-10, 20));

    final fatima = await br.save(
      accountId: open.id,
      newPerson: (name: 'Fatima Noor', phone: '0345 1112223', email: ''),
      starts: on(-40),
      ends: on(-40),
      place: 'DHA Phase 5',
      lines: [line(hall, 1), line(chairs, 200)],
      deposit: 10000,
    );
    await br.receive(booking: fatima, customer: 'Fatima Noor', payment: 44000, deposit: 10000, at: on(-50, 12), method: PayMethod.bank);
    await br.handOver(fatima, on(-40, 9));
    await br.returned(fatima, at: on(-39, 10), damage: 1500, damageNote: 'Three chairs broken', depositBack: 8500);

    final usman = await br.save(
      accountId: open.id,
      newPerson: (name: 'Usman Ghani', phone: '0301 9998887', email: ''),
      starts: on(-25),
      ends: on(-25),
      lines: [line(hall, 1)],
    );
    await br.receive(booking: usman, customer: 'Usman Ghani', payment: 15000, at: on(-35, 15));
    await br.cancel(usman, at: on(-30, 11), keep: 5000);

    final nadia = await br.save(
      accountId: open.id,
      newPerson: (name: 'Nadia Hussain', phone: '0312 5556667', email: ''),
      starts: on(6),
      ends: on(6),
      place: 'Gulberg',
      lines: [line(chairs, 100), line(tents, 1)],
      extras: [('Transport', 2500)],
    );
    await br.receive(booking: nadia, customer: 'Nadia Hussain', payment: 5000, at: on(-2, 13));
    final kamran = await br.save(
      accountId: open.id,
      newPerson: (name: 'Kamran Ali', phone: '0322 8889990', email: ''),
      starts: on(9),
      ends: on(10),
      place: 'Iqbal Town',
      lines: [line(chairs, 150)],
    );
    // As if a second phone had booked these days offline: its booking arrives by sync, past the check.
    String day(DateTime d) => DateTime.utc(d.year, d.month, d.day).toIso8601String();
    await repo.db.update('bookings', {'starts_at': day(on(6)), 'ends_at': day(on(7))}, where: 'id = ?', whereArgs: [kamran.id]);
  }

  if (clinic) {
    open = await repo.createAccount('City Care Clinic', type: AccountType.clinic);
    final cr = ClinicRepository(repo);
    await cr.setUp(
      open.id,
      ClinicDetails(accountId: open.id, name: 'City Care Clinic', address: '12 Main Boulevard, Gulberg, Lahore', phone: '042 3571 2345'),
      [
        (name: 'Dr Ayesha Khan', kind: ShareKind.percent, value: 40),
        (name: 'Dr Bilal Ahmed', kind: ShareKind.fixed, value: 300),
        (name: 'Dr Abbas (owner)', kind: ShareKind.none, value: 0),
      ],
      [
        (name: 'Consultation', fee: 1000, shareApplies: true, kind: ServiceKind.consultation),
        (name: 'Follow up', fee: 500, shareApplies: true, kind: ServiceKind.followUp),
        (name: 'Blood test', fee: 800, shareApplies: false, kind: ServiceKind.other),
        (name: 'Dressing', fee: 300, shareApplies: false, kind: ServiceKind.other),
        (name: 'Injection', fee: 200, shareApplies: false, kind: ServiceKind.other),
      ],
    );
    final book = await cr.book(open.id);
    final ayesha = book.doctors.firstWhere((d) => d.name.startsWith('Dr Ayesha'));
    final bilal = book.doctors.firstWhere((d) => d.name.startsWith('Dr Bilal'));
    final owner = book.doctors.firstWhere((d) => d.name.startsWith('Dr Abbas'));
    ServiceDraft of(String name) {
      final x = book.services.firstWhere((s) => s.name == name);
      return (serviceId: x.id, name: x.name, fee: x.fee, shareApplies: x.shareApplies);
    }
    DateTime on(int days, int h, [int m = 0]) => today.add(Duration(days: days, hours: h, minutes: m));
    final ids = <String, String>{};
    Future<ClinicVisit> visit(
      String name,
      ClinicDoctor d,
      DateTime at,
      List<String> services, {
      String phone = '',
      int? age,
      double discount = 0,
      bool free = false,
      String reason = '',
      double? paid,
      PayMethod method = PayMethod.cash,
      DateTime? next,
      bool seen = true,
    }) async {
      final v = await cr.saveVisit(
        accountId: open.id,
        personId: ids[name],
        newPerson: ids[name] == null ? (name: name, phone: phone, email: '') : null,
        doctorId: d.id,
        at: at,
        age: age,
        lines: [for (final s in services) of(s)],
        discount: discount,
        free: free,
        reason: reason,
        nextOn: next,
        paidNow: paid ?? 0,
        method: method,
      );
      ids[name] = v.personId;
      if (seen) await cr.setSeen(v, seen: true);
      return v;
    }

    // Earlier days, so the reports and the patients' history have something to show.
    final names = ['Hamza Iqbal', 'Rabia Anwar', 'Kashif Mehmood', 'Mehwish Tariq', 'Tahir Hussain', 'Saima Javed', 'Imran Qureshi', 'Nida Farooq'];
    for (var d = 24; d >= 1; d--) {
      if (on(-d, 0).weekday == DateTime.sunday) continue;
      for (var i = 0; i < 3 + d % 4; i++) {
        final who = names[(d + i) % names.length];
        final doc = [ayesha, bilal, ayesha, owner][i % 4];
        final services = i % 3 == 0 ? ['Consultation', 'Blood test'] : ['Consultation'];
        final charge = services.length == 2 ? 1800.0 : 1000.0;
        await visit(who, doc, on(-d, 9 + i, 10 * i), services, phone: '0300 55${(d * 7 + i) % 10}${i}12${d % 10}', paid: (d + i) % 7 == 0 ? charge / 2 : charge);
      }
    }
    await visit('Ali Raza', ayesha, on(-5, 10), ['Consultation'], phone: '0300 1234567', age: 42, paid: 1000, next: today);
    await visit('Zara Sheikh', bilal, on(-3, 11), ['Consultation', 'Blood test'], phone: '0321 7654321', age: 29, paid: 800);

    // Today.
    await visit('Sara Ahmed', ayesha, on(0, 9, 5), ['Consultation', 'Blood test'], phone: '0333 4445556', age: 36, discount: 300, reason: 'Staff family', paid: 1000);
    await visit('Bilal Khan', ayesha, on(0, 9, 20), ['Consultation'], phone: '0345 1112223', age: 58, paid: 1000, method: PayMethod.wallet);
    await visit('Fatima Noor', bilal, on(0, 9, 30), ['Consultation', 'Injection'], phone: '0301 9998887', age: 24, paid: 1200);
    await visit('Hamza Iqbal', ayesha, on(0, 10), ['Follow up'], paid: 500, next: today.add(const Duration(days: 7)));
    await visit('Usman Ghani', owner, on(0, 10, 15), ['Consultation'], phone: '0312 5556667', age: 67, free: true, reason: 'Poor patient');
    await visit('Nadia Hussain', bilal, on(0, 10, 40), ['Consultation', 'Dressing'], phone: '0322 8889990', age: 31, paid: 1000, method: PayMethod.card, seen: false);
    await visit('Kamran Ali', ayesha, on(0, 11), ['Consultation'], phone: '0302 3334445', age: 45, seen: false);
    await visit('Rabia Anwar', ayesha, on(0, 11, 20), ['Follow up'], paid: 500, seen: false);
    await cr.addCost(accountId: open.id, what: 'Supplies', amount: 1200, at: on(0, 12));
    await cr.addCost(accountId: open.id, what: 'Rent', amount: 45000, at: on(-today.day + 1, 10), fromCash: false);
    await cr.addCost(accountId: open.id, what: 'Staff', amount: 30000, at: on(-2, 17), fromCash: false);
    await cr.payDoctor(accountId: open.id, doctorId: ayesha.id, amount: 10000, at: on(-1, 18), note: 'For last week');
  }

  final ledger = LedgerController(repo, settings);
  await ledger.load();
  await ledger.selectAccount(ledger.accounts.firstWhere((a) => a.id == open.id));
  return (settings, ledger);
}

final _frame = GlobalKey();

Widget _app(SettingsController s, LedgerController l, {Widget? home, CloudSync? cloud}) => RepaintBoundary(key: _frame, child: MultiProvider(
  providers: [
    ChangeNotifierProvider.value(value: s),
    ChangeNotifierProvider.value(value: l),
    if (cloud != null) ChangeNotifierProvider<CloudSync>.value(value: cloud),
  ],
  child: home == null
      ? const CashFlowApp()
      : Builder(
          builder: (context) => MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme,
            darkTheme: AppTheme.darkTheme,
            themeMode: s.themeMode,
            home: home,
          ),
        ),
));

/// With [settle] false the picture is taken mid-animation.
Future<void> _shot(WidgetTester tester, String name, {bool settle = true}) async {
  for (var i = 0; i < 5 && settle; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  if (settle) await tester.pumpAndSettle();
  final boundary = _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: _scale.toDouble());
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final f = File('$_out/$name.png');
    await f.create(recursive: true);
    await f.writeAsBytes(png!.buffer.asUint8List());
  });
}

void main() {
  sqfliteFfiInit();
  // As lib/boot.dart does on phones. Loaded inside a scene, a part would wait for ever on an earlier scene's fake clock.
  setUpAll(warmParts);

  final sizes = {
    'phone': const Size(412, 900),
    'desktop': const Size(1500, 920),
  };

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      testWidgets('home $tag', (tester) async {
        await _loadFonts();
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'home_$tag');
        await tester.tap(find.byTooltip('Search'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'rent');
        await _shot(tester, 'home_${tag}_search');
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      testWidgets('notes $tag', (tester) async {
        await _loadFonts();
        // The test framework draws shadows as solid black lines; the list is a raised panel.
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'notes_${tag}_home');
        await tester.tap(find.text('Cash Out').last);
        await _shot(tester, 'notes_${tag}_form');
        final notes = find.widgetWithText(TextField, 'Notes');
        await tester.tap(notes);
        if (entry.key == 'desktop') await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await _shot(tester, 'notes_${tag}_open');
        await tester.enterText(notes, 'mil sh');
        await _shot(tester, 'notes_${tag}_typed');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      testWidgets('logo $tag', (tester) async {
        await _loadFonts();
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark)))!;
        await tester.pumpWidget(_app(s, l, home: Scaffold(
          body: Center(
            child: Wrap(
              spacing: 32,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [for (final size in [30.0, 44.0, 72.0, 96.0]) BrandMark(size: size)],
            ),
          ),
        )));
        await _shot(tester, 'logo_$tag');
        await tester.pumpWidget(_app(s, l, home: const HelpPage()));
        await _shot(tester, 'logo_${tag}_help');
      }, skip: _out.isEmpty);
    }
  }

  testWidgets('type icons', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1160, 330);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, l) = (await tester.runAsync(() => _seed()))!;
    await tester.pumpWidget(_app(s, l, home: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          for (final size in [24.0, 40.0, 72.0])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                for (final t in [...AccountType.values, null])
                  Padding(padding: const EdgeInsets.only(right: 10), child: TypeIcon(t, size: size)),
              ]),
            ),
        ]),
      ),
    )));
    await _shot(tester, 'types_icons');
  }, skip: _out.isEmpty);

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      testWidgets('types $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, typed: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'types_${tag}_home');
        await tester.tap(find.byType(AccountTitle));
        await _shot(tester, 'types_${tag}_switcher');
        await tester.tap(find.text('Add account').last);
        await _shot(tester, 'types_${tag}_grid');
        if (entry.key == 'desktop') {
          final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
          await mouse.addPointer(location: Offset.zero);
          addTearDown(mouse.removePointer);
          await mouse.moveTo(tester.getCenter(find.descendant(of: find.byType(NewAccountPage), matching: find.text('Project'))));
          await tester.pump(const Duration(seconds: 1));
          await _shot(tester, 'types_${tag}_hover');
          await mouse.moveTo(Offset.zero);
        }
        await tester.tap(find.descendant(of: find.byType(NewAccountPage), matching: find.text('Expense Tracker')));
        await _shot(tester, 'types_${tag}_name');
        await tester.enterText(find.widgetWithText(TextField, 'Account name'), 'Market');
        await tester.tap(find.text('Create'));
        await _shot(tester, 'types_${tag}_created');

        final stall = l.accounts.firstWhere((a) => a.name == 'Market stall');
        await tester.runAsync(() => l.selectAccount(stall));
        await _shot(tester, 'types_${tag}_notice_newer');

        await tester.pumpWidget(_app(s, l, home: const AccountsPage()));
        await _shot(tester, 'types_${tag}_accounts');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('debts $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, debts: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'debts_${tag}_list');

        Future<void> back() async {
          Navigator.of(tester.element(find.byType(DebtFormPage))).pop();
          await tester.pumpAndSettle();
        }

        await tester.tap(find.text('Give').last);
        await _shot(tester, 'debts_${tag}_give');
        await back();

        await tester.tap(find.text('Ali Raza').first);
        await _shot(tester, 'debts_${tag}_person');
        final pane = phone ? find.byType(PersonPage) : find.byType(PersonPane);
        await tester.tap(find.descendant(of: pane, matching: find.text('Settle')));
        await _shot(tester, 'debts_${tag}_settle');
        await back();

        await tester.tap(find.text('Send a reminder'));
        await _shot(tester, 'debts_${tag}_remind');
        await tester.tapAt(Offset(entry.value.width / 2, 5));
        await tester.pumpAndSettle();
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('Overdue  1'));
        await _shot(tester, 'debts_${tag}_overdue');

        final (vs, vl) = (await tester.runAsync(() => _seed(dark: dark, debts: true, viewer: true)))!;
        await tester.pumpWidget(_app(vs, vl));
        await _shot(tester, 'debts_${tag}_viewer');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('shop $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, shop: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'shop_${tag}_sell');

        for (final name in ['Bread large', 'Bread large', 'Cola 1.5L', 'Biscuits']) {
          await tester.tap(find.text(name).first);
          await tester.pump();
        }
        // A USB scanner types the code and presses Enter, wherever the cursor is.
        FocusManager.instance.primaryFocus?.unfocus();
        Future<void> scan(String code) async {
          for (final ch in code.split('')) {
            await tester.sendKeyEvent(LogicalKeyboardKey(LogicalKeyboardKey.digit0.keyId + int.parse(ch)));
          }
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
          await tester.pumpAndSettle();
        }

        await scan('8964000400013');
        await scan('8964000400013');
        if (phone) {
          await tester.tap(find.textContaining('items').last);
          await tester.pumpAndSettle();
        }
        final ticket = find.byType(TicketPanel);
        expect(find.descendant(of: ticket, matching: find.text('Crisps')), findsOneWidget);
        expect(find.descendant(of: ticket, matching: find.text('Bread large')), findsOneWidget);
        await _shot(tester, 'shop_${tag}_ticket');

        await tester.tap(find.byType(ChargeButton).last);
        await _shot(tester, 'shop_${tag}_charge');
        await tester.tap(find.text('Exact'));
        await tester.pump();
        await tester.tap(find.text('Done'));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'shop_${tag}_charged');
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        FocusManager.instance.primaryFocus?.unfocus();
        await scan('5012345678900');
        await _shot(tester, 'shop_${tag}_unknown');
        await tester.tap(find.text('Add product'));
        await tester.pumpAndSettle();
        expect(find.widgetWithText(TextField, '5012345678900'), findsOneWidget);
        await _shot(tester, 'shop_${tag}_new_product');
        await tester.tap(find.byTooltip('Back').evaluate().isEmpty ? find.byTooltip('Close') : find.byTooltip('Back'));
        await tester.pumpAndSettle();

        final tabs = tester.widget<ShopTabBar>(find.byType(ShopTabBar)).controller;
        for (final t in ShopTab.values.skip(1)) {
          tabs.index = t.index;
          await tester.pump();
          await _shot(tester, 'shop_${tag}_${t.name}');
        }
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('savings $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, savings: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'savings_${tag}_home');

        await tester.tap(find.text('New phone').first);
        await _shot(tester, 'savings_${tag}_goal');
        final pane = find.descendant(of: find.byType(GoalPane), matching: find.byType(Scrollable)).first;
        await tester.drag(pane, const Offset(0, -560));
        await _shot(tester, 'savings_${tag}_goal_more');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        Future<void> add(String goal, String amount) async {
          await tester.tap(find.widgetWithText(DebtButton, 'Add').last);
          await tester.pumpAndSettle();
          if (phone) await tester.tap(find.descendant(of: find.byType(SavingsFormPage), matching: find.text(goal)));
          await tester.pumpAndSettle();
          final f = find.widgetWithText(TextField, 'Amount');
          await tester.tap(f);
          await tester.pumpAndSettle();
          await tester.enterText(f, amount);
          await tester.pump();
        }

        await add('New phone', '40000');
        await _shot(tester, 'savings_${tag}_add');
        await tester.tap(find.descendant(of: find.byType(SavingsFormPage), matching: find.byType(DebtButton)));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'savings_${tag}_reached');
        await tester.tap(find.text('Keep saving'));
        await tester.pumpAndSettle();

        if (!phone) await tester.tap(find.text('Emergency fund').first);
        await tester.pumpAndSettle();
        await add('Emergency fund', '30000');
        await tester.tap(find.descendant(of: find.byType(SavingsFormPage), matching: find.byType(DebtButton)));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'savings_${tag}_halfway');
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('New goal'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Wedding').last);
        await tester.enterText(find.widgetWithText(TextField, 'Target amount'), '600000');
        await tester.tap(find.text('1 year'));
        await tester.pump();
        await tester.scrollUntilVisible(find.text('Monthly'), 300,
            scrollable: find.descendant(of: find.byType(GoalFormPage), matching: find.byType(Scrollable)).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Monthly'));
        await tester.pumpAndSettle();
        await _shot(tester, 'savings_${tag}_new_goal');
        Navigator.of(tester.element(find.text('Create goal'))).pop();
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Holiday fund', type: AccountType.savings));
        });
        await _shot(tester, 'savings_${tag}_empty');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('committee $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, committee: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'committee_${tag}_home');
        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
          await _shot(tester, 'committee_${tag}_home_more');
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
          await tester.pumpAndSettle();
        }
        final c = tester.element(find.byType(CurrentRoundCard)).read<CommitteeController>();

        Future<void> close(Type page) async {
          Navigator.of(tester.element(find.byType(page))).pop();
          await tester.pumpAndSettle();
        }

        await tester.tap(find.text('Round 4 of 10'));
        await _shot(tester, 'committee_${tag}_round');
        await tester.tap(find.byTooltip('Send a reminder').first);
        await _shot(tester, 'committee_${tag}_remind');
        await tester.tapAt(Offset(entry.value.width / 2, 5));
        await tester.pumpAndSettle();
        await close(RoundPage);

        await tester.tap(find.text('Spin the wheel').first);
        await _shot(tester, 'committee_${tag}_wheel');
        await tester.tap(find.text('Start'));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 1200));
        await _shot(tester, 'committee_${tag}_spinning', settle: false);
        await tester.pump(const Duration(milliseconds: 4200));
        await tester.pump(const Duration(milliseconds: 700));
        await _shot(tester, 'committee_${tag}_result', settle: false);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Collect').last);
        await _shot(tester, 'committee_${tag}_collect');
        await close(CollectPage);

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Order of taking the pot'));
        await _shot(tester, 'committee_${tag}_order');
        await close(OrderPage);

        final bilal = find.descendant(of: find.byType(MemberList), matching: find.text('Bilal Hussain'));
        if (phone) await tester.scrollUntilVisible(bilal, 300, scrollable: find.byType(Scrollable).first);
        await tester.tap(bilal);
        await _shot(tester, 'committee_${tag}_member');
        await tester.tapAt(Offset(entry.value.width / 2, 5));
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          for (var r = c.book.current!.number; r <= c.book.roundCount; r++) {
            if (c.book.round(r).taker == null) await c.draw(r);
            await c.payOut(r, c.book.pot, DateTime.now());
          }
        });
        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 2000));
          await tester.pumpAndSettle();
        }
        await _shot(tester, 'committee_${tag}_finished');

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Office committee', type: AccountType.committee));
        });
        await _shot(tester, 'committee_${tag}_empty');
        await tester.tap(find.text('Set up the committee'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Each share pays a round'), '10000');
        for (final name in ['Imran', 'Fatima', 'Danish']) {
          await tester.enterText(find.widgetWithText(TextField, 'Name'), name);
          await tester.ensureVisible(find.text('Add'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Add'));
          await tester.pump();
        }
        await tester.ensureVisible(find.byTooltip('One share more').at(1));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('One share more').at(1));
        await tester.pump();
        await tester.scrollUntilVisible(find.textContaining('a pot of'), 300,
            scrollable: find.descendant(of: find.byType(CommitteeFormPage), matching: find.byType(Scrollable)).first);
        await _shot(tester, 'committee_${tag}_setup');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('bills $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, bills: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'bills_${tag}_home');
        final list = find.byType(Scrollable).first;
        await tester.drag(list, const Offset(0, -700));
        await _shot(tester, 'bills_${tag}_home_more');
        await tester.drag(list, const Offset(0, 2000));
        await tester.pumpAndSettle();

        // The last: on a desktop the first is in what the bills cost.
        await tester.tap(find.text('Electricity').last);
        await _shot(tester, 'bills_${tag}_bill');
        final pane = find.descendant(of: find.byType(BillPane), matching: find.byType(Scrollable)).first;
        await tester.drag(pane, const Offset(0, -600));
        await _shot(tester, 'bills_${tag}_bill_more');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Month view'));
          await _shot(tester, 'bills_${tag}_month');
          await tester.pageBack();
          await tester.pumpAndSettle();
        } else {
          await tester.tap(find.text('Internet').first);
          await tester.pumpAndSettle();
        }

        await tester.tap(find.widgetWithText(DebtButton, 'Mark paid').last);
        await tester.pumpAndSettle();
        if (phone) await tester.tap(find.descendant(of: find.byType(PayFormPage), matching: find.text('Internet')).first);
        await _shot(tester, 'bills_${tag}_pay');
        await tester.tap(find.descendant(of: find.byType(PayFormPage), matching: find.byType(DebtButton)));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'bills_${tag}_paid');
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('New bill'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Bill name'), 'Spotify');
        await tester.enterText(find.widgetWithText(TextField, 'Amount each time'), '350');
        await tester.pumpAndSettle();
        await _shot(tester, 'bills_${tag}_new_bill');
        Navigator.of(tester.element(find.byType(BillFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Office bills', type: AccountType.bills));
        });
        await _shot(tester, 'bills_${tag}_empty');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('rent $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, rent: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'rent_${tag}_home');

        await tester.tap(find.text('Shop 3').first);
        await _shot(tester, 'rent_${tag}_unit');
        final pane = find.descendant(of: find.byType(UnitPane), matching: find.byType(Scrollable)).first;
        await tester.drag(pane, const Offset(0, -500));
        await _shot(tester, 'rent_${tag}_unit_more');
        await tester.drag(pane, const Offset(0, -900));
        await _shot(tester, 'rent_${tag}_unit_end');
        await tester.drag(pane, const Offset(0, 3000));
        await tester.pumpAndSettle();

        await tester.tap(find.descendant(of: find.byType(TenancyCard), matching: find.widgetWithText(DebtButton, 'Collect rent')));
        await _shot(tester, 'rent_${tag}_collect');
        await tester.enterText(find.descendant(of: find.byType(CollectFormPage), matching: find.byType(TextField)).first, '30000');
        await _shot(tester, 'rent_${tag}_collect_more');
        await tester.tap(find.descendant(of: find.byType(CollectFormPage), matching: find.byType(DebtButton)));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'rent_${tag}_receipt');
        // Above the sheet, clear of the menu beside it on a desktop.
        await tester.tapAt(Offset(entry.value.width - 200, 60));
        await tester.pumpAndSettle();
        await _shot(tester, 'rent_${tag}_collected');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        await tester.tap(find.text('Upper portion').first);
        await _shot(tester, 'rent_${tag}_empty_unit');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        await tester.tap(find.widgetWithText(DebtButton, 'Add tenant').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Kamran Shah');
        await tester.enterText(find.widgetWithText(TextField, 'Monthly rent'), '15000');
        await tester.pumpAndSettle();
        await _shot(tester, 'rent_${tag}_add_tenant');
        Navigator.of(tester.element(find.byType(TenantFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Shops for rent', type: AccountType.rent));
        });
        await _shot(tester, 'rent_${tag}_empty');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('fees $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, fees: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'fees_${tag}_home');
        if (phone) {
          final list = find.byType(Scrollable).first;
          await tester.drag(list, const Offset(0, -600));
          await _shot(tester, 'fees_${tag}_home_more');
          await tester.drag(list, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }

        // The member list builds its rows as they scroll into view, so one below the window is not there yet.
        final members = find.descendant(of: find.byType(LazyList), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(find.text('Omar Farooq'), 300, scrollable: members);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Omar Farooq').first);
        await _shot(tester, 'fees_${tag}_member');
        final pane = find.descendant(of: find.byType(MemberPane), matching: find.byType(Scrollable)).first;
        await tester.drag(pane, const Offset(0, -500));
        await _shot(tester, 'fees_${tag}_member_more');
        await tester.drag(pane, const Offset(0, 3000));
        await tester.pumpAndSettle();

        await tester.tap(find.descendant(of: find.byType(MemberPane), matching: find.widgetWithText(DebtButton, 'Collect fee')));
        await _shot(tester, 'fees_${tag}_collect');
        await tester.tap(find.descendant(of: find.byType(FeeCollectPage), matching: find.text('2 months')));
        await _shot(tester, 'fees_${tag}_collect_more');
        await tester.tap(find.descendant(of: find.byType(FeeCollectPage), matching: find.byType(DebtButton)));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'fees_${tag}_receipt');
        await tester.tapAt(Offset(entry.value.width - 200, 60));
        await tester.pumpAndSettle();
        await _shot(tester, 'fees_${tag}_collected');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
          await tester.pumpAndSettle();
          await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.textContaining('Class 6')));
        } else {
          await tester.tap(find.descendant(of: find.byType(GroupPane), matching: find.text('Class 6')));
        }
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.textContaining('Overdue')));
        await _shot(tester, 'fees_${tag}_filter');
        await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.textContaining('All ')).first);
        await tester.pumpAndSettle();

        await tester.tap(find.textContaining('Send a reminder to'));
        await _shot(tester, 'fees_${tag}_remind');
        await tester.tap(find.textContaining('Skip '));
        await _shot(tester, 'fees_${tag}_remind_next');
        await tester.tap(find.text('Stop'));
        await tester.pumpAndSettle();

        if (phone) {
          await tester.tap(find.byTooltip('Groups'));
          await _shot(tester, 'fees_${tag}_groups');
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        await tester.tap(find.widgetWithText(DebtButton, 'Add member').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Paste a list'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, 'Names'),
          '1. Kamran Shah 0300 5556667\n2. Nida Hassan, 0321 8889990\n3. Asad Mehmood\n4. Rabia Javed',
        );
        await tester.pumpAndSettle();
        await _shot(tester, 'fees_${tag}_add_list');
        await tester.tap(find.text('One member'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Kamran Shah');
        await tester.enterText(find.widgetWithText(TextField, 'Monthly fee'), '2500');
        await tester.pumpAndSettle();
        await _shot(tester, 'fees_${tag}_add_member');
        Navigator.of(tester.element(find.byType(MemberFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Fitness club', type: AccountType.fees));
        });
        await _shot(tester, 'fees_${tag}_empty');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('staff $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, staff: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'staff_${tag}_home');
        final list = find.byType(Scrollable).first;
        if (phone) {
          await tester.drag(list, const Offset(0, -600));
          await _shot(tester, 'staff_${tag}_home_more');
          await tester.drag(list, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }

        Future<void> open(String name) async {
          await tester.ensureVisible(find.text(name).first);
          await tester.pumpAndSettle();
          await tester.tap(find.text(name).first);
          await tester.pumpAndSettle();
        }

        Future<void> back() async {
          if (!phone) return;
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        await open('Imran Ali');
        await _shot(tester, 'staff_${tag}_employee');
        final pane = find.descendant(of: find.byType(EmployeePane), matching: find.byType(Scrollable)).first;
        await tester.drag(pane, const Offset(0, -600));
        await _shot(tester, 'staff_${tag}_employee_more');
        await tester.drag(pane, const Offset(0, 3000));
        await tester.pumpAndSettle();

        await tester.tap(find.descendant(of: find.byType(EmployeePane), matching: find.widgetWithText(DebtButton, 'Pay salary')));
        await _shot(tester, 'staff_${tag}_pay');
        await tester.enterText(find.widgetWithText(TextField, 'Amount paid'), '30000');
        await _shot(tester, 'staff_${tag}_pay_part');
        await tester.tap(find.descendant(of: find.byType(PaySalaryPage), matching: find.byType(DebtButton)));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'staff_${tag}_slip');
        await tester.tapAt(Offset(entry.value.width - 200, 60));
        await tester.pumpAndSettle();
        await _shot(tester, 'staff_${tag}_paid');
        await back();

        await tester.tap(find.widgetWithText(DebtButton, 'Give advance').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Advance given'), '9000');
        await tester.tap(find.text('Over months'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Taken off each month'), '3000');
        await _shot(tester, 'staff_${tag}_advance');
        Navigator.of(tester.element(find.byType(AdvancePage))).pop();
        await tester.pumpAndSettle();

        Future<void> top() async {
          await tester.drag(find.ancestor(of: find.text('Imran Ali').first, matching: find.byType(Scrollable)).first, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }

        await top();
        await tester.tap(find.textContaining('Pay everyone'));
        await _shot(tester, 'staff_${tag}_pay_all');
        Navigator.of(tester.element(find.byType(PayAllPage))).pop();
        await tester.pumpAndSettle();

        await open('Kashif Mehmood');
        await _shot(tester, 'staff_${tag}_carried');
        await tester.tap(find.descendant(of: find.byType(EmployeePane), matching: find.text('Days absent')));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Days absent'), '1');
        await _shot(tester, 'staff_${tag}_absent');
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        await back();

        await open('Rashid Khan');
        await _shot(tester, 'staff_${tag}_daily');
        await back();

        await top();
        await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.textContaining('Not paid')));
        await _shot(tester, 'staff_${tag}_filter');
        await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.textContaining('Left')));
        await _shot(tester, 'staff_${tag}_left');
        await tester.tap(find.descendant(of: find.byType(ChoiceChip), matching: find.textContaining('All ')).first);
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Add employee (Ctrl+M)'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Asif Raza');
        await tester.enterText(find.widgetWithText(TextField, 'Role (optional)'), 'Baker');
        await tester.enterText(find.widgetWithText(TextField, 'Monthly salary'), '32000');
        await tester.pumpAndSettle();
        await _shot(tester, 'staff_${tag}_add');
        Navigator.of(tester.element(find.byType(EmployeeFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Shop staff', type: AccountType.staff));
        });
        await _shot(tester, 'staff_${tag}_empty');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('project $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, project: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'project_${tag}_home');
        final list = find.byType(Scrollable).first;
        if (phone) {
          await tester.drag(list, const Offset(0, -650));
          await _shot(tester, 'project_${tag}_home_more');
          await tester.drag(list, const Offset(0, -900));
          await _shot(tester, 'project_${tag}_history');
          await tester.drag(list, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }

        await tester.ensureVisible(find.descendant(of: find.byType(Card), matching: find.text('Materials')).first);
        await tester.pumpAndSettle();
        await tester.tap(find.descendant(of: find.byType(Card), matching: find.text('Materials')).first);
        await tester.pumpAndSettle();
        if (phone) {
          await tester.drag(list, const Offset(0, -700));
          await tester.pumpAndSettle();
        }
        await _shot(tester, 'project_${tag}_heading');
        await tester.drag(list, const Offset(0, 3000));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Add cost').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Amount spent'), '18000');
        final note = find.widgetWithText(TextField, 'Note (optional)');
        await tester.tap(note);
        await tester.pumpAndSettle();
        await tester.enterText(note, 'Pai');
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_cost');
        Navigator.of(tester.element(find.byType(CostFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Receive payment').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Received from Bilal Ahmed'), '100000');
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_receive');
        await tester.tap(find.widgetWithText(DebtButton, 'Save payment'));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'project_${tag}_receipt');
        await tester.tapAt(Offset(entry.value.width - 200, 60));
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_received');

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Change the price'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'The price goes up by'), '25000');
        await tester.enterText(find.widgetWithText(TextField, 'Reason'), 'A second coat of paint');
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_price');
        Navigator.of(tester.element(find.byType(PriceFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Statement for the client'));
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_statement');
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Project details'));
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_details');
        Navigator.of(tester.element(find.byType(ProjectFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mark finished'));
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_finish');
        await tester.tap(find.widgetWithText(FilledButton, 'Mark finished'));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await _shot(tester, 'project_${tag}_finished');

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Shop fit out', type: AccountType.project));
        });
        await _shot(tester, 'project_${tag}_empty');
        await tester.tap(find.text('Set up the project'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Sana Traders');
        await tester.enterText(find.widgetWithText(TextField, 'Price agreed with the client'), '850000');
        await tester.pumpAndSettle();
        await _shot(tester, 'project_${tag}_setup');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('group $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, group: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'group_${tag}_home');
        if (phone) {
          final list = find.byType(Scrollable).first;
          await tester.drag(list, const Offset(0, -700));
          await _shot(tester, 'group_${tag}_home_more');
          await tester.drag(list, const Offset(0, -900));
          await _shot(tester, 'group_${tag}_home_end');
          await tester.drag(list, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }

        Future<void> close(Type page) async {
          Navigator.of(tester.element(find.byType(page))).pop();
          await tester.pumpAndSettle();
        }

        final dinner = find.text('Dinner at Karimabad');
        if (phone) await tester.scrollUntilVisible(dinner, 300, scrollable: find.byType(Scrollable).first);
        await tester.ensureVisible(dinner);
        await tester.pumpAndSettle();
        await tester.tap(dinner);
        await _shot(tester, 'group_${tag}_expense');
        await tester.tapAt(Offset(entry.value.width / 2, 5));
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Add expense'));
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Amount'), '4800');
        await tester.enterText(find.widgetWithText(TextField, 'What was it'), 'Breakfast');
        await tester.tap(find.text('Shares'));
        await tester.pumpAndSettle();
        final formList = find.descendant(of: find.byType(ExpenseFormPage), matching: find.byType(Scrollable)).first;
        Future<Finder> part(String name) async {
          final who = find.descendant(of: find.byType(ExpenseFormPage), matching: find.text(name)).last;
          await tester.scrollUntilVisible(who, 200, scrollable: formList);
          await tester.pumpAndSettle();
          return find.descendant(
            of: find.ancestor(of: who, matching: find.byType(InkWell)).first,
            matching: find.byType(TextField),
          );
        }

        await tester.enterText(await part('Bilal Hussain'), '2');
        await tester.pumpAndSettle();
        await _shot(tester, 'group_${tag}_add_shares');
        await tester.scrollUntilVisible(find.text('%'), -200, scrollable: formList);
        await tester.tap(find.text('%'));
        await tester.pumpAndSettle();
        await tester.enterText(await part('Sara Ahmed'), '40');
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(DebtButton, 'Save expense'));
        await tester.pumpAndSettle();
        await _shot(tester, 'group_${tag}_add_refused');
        await close(ExpenseFormPage);

        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }
        await tester.ensureVisible(find.text('Record').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Record').first);
        await tester.pumpAndSettle();
        await _shot(tester, 'group_${tag}_settle');
        await close(SettleFormPage);

        await tester.tap(find.byTooltip('More'));
        await _shot(tester, 'group_${tag}_more');
        await tester.tap(find.text('Send a summary'));
        await _shot(tester, 'group_${tag}_summary');
        await tester.tapAt(Offset(entry.value.width / 2, 5));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('People in the group'));
        await _shot(tester, 'group_${tag}_people');
        await close(GroupPeoplePage);

        await tester.runAsync(() async {
          await l.repo.db.update('group_members', {'user_id': null});
          await l.changed();
        });
        for (var i = 0; i < 5; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.drag(
          find.ancestor(of: find.text('Who owes whom'), matching: find.byType(Scrollable)).first,
          const Offset(0, 3000),
        );
        await _shot(tester, 'group_${tag}_which_one');
        expect(find.byType(WhoAreYouCard), findsOneWidget);

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Dinner on Friday', type: AccountType.group));
        });
        await _shot(tester, 'group_${tag}_empty');
        await tester.tap(find.text('Set up the group'));
        await tester.pumpAndSettle();
        for (final name in ['Imran', 'Fatima', 'Danish']) {
          await tester.enterText(find.widgetWithText(TextField, 'Name'), name);
          await tester.tap(find.text('Add'));
          await tester.pumpAndSettle();
        }
        await _shot(tester, 'group_${tag}_setup');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      testWidgets('welcome $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, fresh: true)))!;
        await tester.pumpWidget(_app(s, l, cloud: _Cloud(l, s)));
        await _shot(tester, 'welcome_$tag');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  for (final dark in [false, true]) {
    final look = dark ? 'dark' : 'light';
    Future<(SettingsController, LedgerController, Account)> seeded(WidgetTester tester) async {
      final (s, l) = (await tester.runAsync(() => _seed(dark: dark, debts: true)))!;
      final debt = l.current!;
      await tester.runAsync(() => l.selectAccount(l.accounts.firstWhere((a) => a.name == 'Flat Expenditures')));
      return (s, l, debt);
    }

    testWidgets('menu desktop $look', (tester) async {
      await _loadFonts();
      debugDisableShadows = false;
      // A computer: in a test the app otherwise takes itself for an Android tablet, which has no rail.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, l, debt) = await seeded(tester);
      await tester.pumpWidget(_app(s, l, cloud: _SignedIn(l, s)));
      final name = 'menu_desktop_$look';
      void go(String path) => GoRouter.of(tester.element(find.byType(AppSidebar))).go(path);
      await _shot(tester, '${name}_open');
      await tester.tap(find.text('Reports'));
      await _shot(tester, '${name}_group_closed');
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Insights'));
      await _shot(tester, '${name}_report');
      await tester.tap(find.byTooltip('Close sidebar (Ctrl+B)'));
      await _shot(tester, '${name}_rail');
      await tester.tap(find.byTooltip('Reports'));
      await _shot(tester, '${name}_rail_reports');
      await tester.tapAt(const Offset(900, 600));
      await tester.pumpAndSettle();
      go('/');
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(700, 500));
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byTooltip('Open sidebar (Ctrl+B)')));
      await tester.pump(const Duration(seconds: 1));
      await _shot(tester, '${name}_rail_hover');
      await mouse.moveTo(const Offset(700, 500));
      await tester.pumpAndSettle();
      await _shot(tester, '${name}_rail_home');
      await tester.runAsync(() => l.selectAccount(debt));
      await _shot(tester, '${name}_debt_rail');
      await tester.tap(find.byTooltip('Open sidebar (Ctrl+B)'));
      await _shot(tester, '${name}_debt_open');
      go('/insights');
      await _shot(tester, '${name}_debt_insights');
      go('/activity');
      await _shot(tester, '${name}_debt_activity');
      debugDefaultTargetPlatformOverride = null;
      debugDisableShadows = true;
    }, skip: _out.isEmpty);

    testWidgets('menu phone $look', (tester) async {
      await _loadFonts();
      debugDisableShadows = false;
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, l, debt) = await seeded(tester);
      await tester.pumpWidget(_app(s, l, cloud: _SignedIn(l, s)));
      final name = 'menu_phone_$look';
      await _shot(tester, '${name}_home');
      await tester.tap(find.byTooltip('Menu'));
      await _shot(tester, '${name}_drawer');
      await tester.tap(find.text('Reports'));
      await _shot(tester, '${name}_drawer_closed');
      await tester.tap(find.byTooltip('Close menu'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => l.selectAccount(debt));
      await _shot(tester, '${name}_debt_home');
      await tester.tap(find.byTooltip('Menu'));
      await _shot(tester, '${name}_debt_drawer');
      debugDisableShadows = true;
    }, skip: _out.isEmpty);

    testWidgets('menu tablet $look', (tester) async {
      await _loadFonts();
      tester.view.physicalSize = const Size(1180, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, l, debt) = await seeded(tester);
      await tester.pumpWidget(_app(s, l));
      await _shot(tester, 'menu_tablet_$look');
      await tester.runAsync(() => l.selectAccount(debt));
      await _shot(tester, 'menu_tablet_${look}_debt');
    }, skip: _out.isEmpty);
  }

  // Phase 19: Invoices.
  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('invoices $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, invoices: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'invoices_${tag}_home');
        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
          await _shot(tester, 'invoices_${tag}_list');
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.textContaining('INV-1003').first);
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_invoice');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        final invoiceList = find.ancestor(of: find.text('Search by customer or number'), matching: find.byType(Scrollable)).first;
        await tester.scrollUntilVisible(find.textContaining('INV-1001'), 200, scrollable: invoiceList);
        await tester.tap(find.textContaining('INV-1001').first);
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_overdue');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        await tester.tap(find.widgetWithText(DebtButton, 'New invoice').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Sana Textiles');
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Line 1: what'), 'Logo');
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_form_item');
        await tester.tap(find.text('Logo design').last);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.widgetWithText(TextField, 'Discount'),
          300,
          scrollable: find.descendant(of: find.byType(InvoiceFormPage), matching: find.byType(Scrollable)).first,
        );
        await tester.enterText(find.widgetWithText(TextField, 'Discount'), '5');
        await tester.tap(find.text('%').first);
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_form');
        Navigator.of(tester.element(find.byType(InvoiceFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Receive payment').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.widgetWithText(TextField, 'Amount received'), '20000');
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_receive');
        await tester.tap(find.widgetWithText(DebtButton, 'Receive payment').last);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_receipt');
        await tester.tapAt(Offset(entry.value.width - 200, 60));
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_menu');
        await tester.tap(find.text('Customers'));
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_customers');
        await tester.tap(find.text('Sara Ahmed').first);
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_customer');
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Business details'));
        await tester.pumpAndSettle();
        await _shot(tester, 'invoices_${tag}_details');
        if (phone) {
          await tester.pageBack();
        } else {
          Navigator.of(tester.element(find.text('Business details').last)).pop();
        }
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Shop invoices', type: AccountType.invoices));
        });
        await _shot(tester, 'invoices_${tag}_empty');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  // Phase 20: Grocery and Ration.
  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('grocery $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, grocery: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'grocery_${tag}_home');
        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
          await _shot(tester, 'grocery_${tag}_list');
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -1400));
          await _shot(tester, 'grocery_${tag}_bought');
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 4000));
          await tester.pumpAndSettle();
        }

        await tester.tap(find.text('Flour').first);
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_line');
        Navigator.of(tester.element(find.text('Not this month'))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Buy').last);
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_shopping');
        await tester.tap(find.descendant(of: find.byType(ShoppingPage), matching: find.text('Sugar')).first);
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_shopping_buy');
        await tester.tap(find.widgetWithText(DebtButton, 'Bought').last);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_shopping_after');
        await tester.scrollUntilVisible(
          find.text('Something not on the list'),
          300,
          scrollable: find.descendant(of: find.byType(ShoppingPage), matching: find.byType(Scrollable)).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Something not on the list'));
        await tester.pumpAndSettle();
        await tester.enterText(find.descendant(of: find.byType(BuyFormPage), matching: find.byType(TextField)).first, 'Matches');
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_extra');
        Navigator.of(tester.element(find.byType(BuyFormPage))).pop();
        await tester.pumpAndSettle();
        Navigator.of(tester.element(find.byType(ShoppingPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Add item').last);
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_add');
        Navigator.of(tester.element(find.byType(AddToMonthPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_menu');
        await tester.tap(find.text('Household items'));
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_items');
        await tester.tap(find.text('Cooking oil').first);
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_item');
        await tester.pageBack();
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.tap(find.byIcon(Icons.chevron_left_rounded).first);
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_earlier');

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Ration at the flat', type: AccountType.grocery));
        });
        await _shot(tester, 'grocery_${tag}_empty');
        await tester.tap(find.text('Set up the list'));
        await tester.pumpAndSettle();
        await _shot(tester, 'grocery_${tag}_setup');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  // Phase 21: Bookings and Rentals.
  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('bookings $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, bookings: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'bookings_${tag}_home');
        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
          await _shot(tester, 'bookings_${tag}_list');
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Calendar'));
          await tester.pumpAndSettle();
          await _shot(tester, 'bookings_${tag}_calendar');
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        final now = DateTime.now();
        // On a desktop a booking is opened from its day in the calendar.
        Future<void> open(String name, DateTime day, String shot) async {
          if (phone) {
            await tester.scrollUntilVisible(find.text(name), 200, scrollable: find.byType(Scrollable).first);
            // Clear of the buttons along the bottom.
            await tester.runAsync(() => Scrollable.ensureVisible(tester.element(find.text(name).first), alignment: 0.3));
            await tester.pumpAndSettle();
            await tester.tap(find.text(name).first);
          } else {
            await tester.tap(find.descendant(of: find.byType(BookingCalendar), matching: find.text('${day.day}')).first);
          }
          await tester.pumpAndSettle();
          await _shot(tester, 'bookings_${tag}_$shot');
          if (phone) {
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
        }

        await open('Ali Raza', DateTime(now.year, now.month, now.day + 1), 'booking');
        await open('Sara Ahmed', DateTime(now.year, now.month, now.day - 1), 'late');
        final clash = find.textContaining('Overbooked by 50: Chairs for Nadia');
        if (phone) await tester.scrollUntilVisible(clash, -200, scrollable: find.byType(Scrollable).first);
        await tester.tap(clash.first);
        await tester.pumpAndSettle();
        await _shot(tester, 'bookings_${tag}_overbooked');
        if (phone) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }

        await tester.tap(find.widgetWithText(DebtButton, 'New booking').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Zainab Bibi');
        await tester.pumpAndSettle();
        await _shot(tester, 'bookings_${tag}_form');
        Navigator.of(tester.element(find.byType(BookingFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Receive payment').last);
        await tester.pumpAndSettle();
        await _shot(tester, 'bookings_${tag}_receive');
        Navigator.of(tester.element(find.text('Paid by').last)).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await _shot(tester, 'bookings_${tag}_menu');
        await tester.tap(find.text('Things you hire out'));
        await tester.pumpAndSettle();
        await _shot(tester, 'bookings_${tag}_items');
        await tester.pageBack();
        await tester.pumpAndSettle();

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Car hire', type: AccountType.bookings));
        });
        await _shot(tester, 'bookings_${tag}_empty');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  // Phase 22: Clinic.
  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      final phone = entry.key == 'phone';
      testWidgets('clinic $tag', (tester) async {
        await _loadFonts();
        debugDisableShadows = false;
        tester.view.physicalSize = entry.value;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final (s, l) = (await tester.runAsync(() => _seed(dark: dark, clinic: true)))!;
        await tester.pumpWidget(_app(s, l));
        await _shot(tester, 'clinic_${tag}_home');
        if (phone) {
          await tester.drag(find.byType(Scrollable).first, const Offset(0, -700));
          await _shot(tester, 'clinic_${tag}_tokens');
          await tester.drag(find.byType(Scrollable).first, const Offset(0, 3000));
          await tester.pumpAndSettle();
        }

        Future<void> open(String name, String shot) async {
          if (phone) {
            await tester.scrollUntilVisible(find.textContaining(name), 200, scrollable: find.byType(Scrollable).first);
            await tester.runAsync(() => Scrollable.ensureVisible(tester.element(find.textContaining(name).first), alignment: 0.3));
            await tester.pumpAndSettle();
          }
          await tester.tap(find.textContaining(name).first);
          await tester.pumpAndSettle();
          await _shot(tester, 'clinic_${tag}_$shot');
          if (phone) {
            await tester.pageBack();
            await tester.pumpAndSettle();
          }
        }

        await open('Sara Ahmed', 'visit');
        await open('Hamza Iqbal', 'follow_up');

        await tester.tap(find.widgetWithText(DebtButton, 'New visit').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, 'Hamza');
        await tester.pumpAndSettle();
        await _shot(tester, 'clinic_${tag}_form_search');
        await tester.tap(find.text('Hamza Iqbal').last);
        await tester.pumpAndSettle();
        await _shot(tester, 'clinic_${tag}_form');
        Navigator.of(tester.element(find.byType(VisitFormPage))).pop();
        await tester.pumpAndSettle();

        await tester.tap(find.widgetWithText(DebtButton, 'Receive payment').last);
        await tester.pumpAndSettle();
        await _shot(tester, 'clinic_${tag}_receive');
        Navigator.of(tester.element(find.text('From').last)).pop();
        await tester.pumpAndSettle();

        Future<void> menu(String item, String shot, {bool sheet = false}) async {
          await tester.tap(find.byTooltip('More'));
          await tester.pumpAndSettle();
          if (shot == 'close_day') await _shot(tester, 'clinic_${tag}_menu');
          await tester.tap(find.text(item).last);
          await tester.pumpAndSettle();
          await _shot(tester, 'clinic_${tag}_$shot');
          if (sheet) {
            Navigator.of(tester.element(find.text('Cash in the drawer'))).pop();
          } else {
            await tester.pageBack();
          }
          await tester.pumpAndSettle();
        }

        await menu('Close the day', 'close_day', sheet: true);
        await menu('Doctors and shares', 'doctors');
        await menu('Patients who owe', 'dues');
        await menu('Costs', 'costs');
        await menu('Services and fees', 'services');

        await tester.runAsync(() async {
          await l.selectAccount(await l.createAccount('Night clinic', type: AccountType.clinic));
        });
        await _shot(tester, 'clinic_${tag}_empty');
        await tester.tap(find.text('Set up the clinic'));
        await tester.pumpAndSettle();
        await _shot(tester, 'clinic_${tag}_setup');
        debugDisableShadows = true;
      }, skip: _out.isEmpty);
    }
  }

  // Phases 17 and 18: every report of a type, through its address, and its PDF beside it.
  final typeReports = <String, (Future<(SettingsController, LedgerController)> Function(bool dark), List<String>)>{
    'debt': ((dark) => _seed(dark: dark, debts: true), ['debt-balances', 'debt-due-dates']),
    'savings': ((dark) => _seed(dark: dark, savings: true), ['savings-progress', 'savings-by-month']),
    'committee': ((dark) => _seed(dark: dark, committee: true), ['committee-rounds', 'committee-payments']),
    'bills': ((dark) => _seed(dark: dark, bills: true), ['bills-this-month', 'bills-cost-per-year']),
    'group': ((dark) => _seed(dark: dark, group: true), ['group-balances', 'group-spending']),
    'shop': ((dark) => _seed(dark: dark, shop: true), ['shop-sales', 'shop-stock', 'shop-dues']),
    'rent': ((dark) => _seed(dark: dark, rent: true), ['rent-collection', 'rent-arrears', 'rent-units']),
    'fees': ((dark) => _seed(dark: dark, fees: true), ['fees-collection', 'fees-unpaid', 'fees-by-group']),
    'staff': ((dark) => _seed(dark: dark, staff: true), ['staff-payroll', 'staff-advances']),
    'project': ((dark) => _seed(dark: dark, project: true), ['project-budget', 'project-profit']),
    'invoices': ((dark) => _seed(dark: dark, invoices: true), ['invoices-sales', 'invoices-outstanding', 'invoices-by-customer', 'invoices-tax']),
    'grocery': ((dark) => _seed(dark: dark, grocery: true), ['grocery-this-month', 'grocery-prices', 'grocery-by-month']),
    'bookings': ((dark) => _seed(dark: dark, bookings: true), ['bookings-by-month', 'bookings-use', 'bookings-dues', 'bookings-deposits']),
    'clinic': ((dark) => _seed(dark: dark, clinic: true), ['clinic-daily', 'clinic-doctors', 'clinic-services', 'clinic-dues']),
  };
  for (final dark in [false, true]) {
    for (final entry in sizes.entries) {
      final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
      for (final MapEntry(key: type, value: (seed, names)) in typeReports.entries) {
        testWidgets('reports $type $tag', (tester) async {
          await _loadFonts();
          tester.view.physicalSize = Size(entry.value.width, entry.key == 'phone' ? 1400 : 1100);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final (s, l) = (await tester.runAsync(() => seed(dark)))!;
          await tester.pumpWidget(_app(s, l));
          await tester.pump();
          void go(String path) => GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);
          for (final name in names) {
            go('/report/$name');
            await _shot(tester, 'reports_${name}_$tag');
            if (entry.key == 'desktop' && !dark) {
              final doc = tester.widget<ReportView>(find.byType(ReportView)).doc!;
              final bytes = (await tester.runAsync(() => PdfReport.doc(doc, const ReportProfile(name: 'Abbas Khan'))))!;
              await tester.runAsync(() => File('$_out/reports_$name.pdf').writeAsBytes(bytes));
            }
          }
          if (type == 'debt') {
            go('/report/savings-progress');
            await _shot(tester, 'reports_other_type_$tag');
            await tester.runAsync(() async {
              await l.repo.createAccount('Holiday fund', type: AccountType.savings);
              await l.changed();
            });
            await _shot(tester, 'reports_other_type_switch_$tag');
            await tester.tap(find.text('Holiday fund').last);
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
            await _shot(tester, 'reports_other_type_switched_$tag');
            go('/report/no-such-report');
            await _shot(tester, 'reports_unknown_$tag');
            go('/');
            await _shot(tester, 'reports_home_$tag');
            if (entry.key == 'phone') {
              await tester.tap(find.byTooltip('Menu'));
            }
            await _shot(tester, 'reports_menu_$tag');
          }
        }, skip: _out.isEmpty);
      }
    }
  }

  // Help shows the open account's own topics first.
  for (final (size, dark) in [('phone', false), ('desktop', true)]) {
    testWidgets('help $size', (tester) async {
      await _loadFonts();
      tester.view.physicalSize = sizes[size]!;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, l) = (await tester.runAsync(() => _seed(dark: dark, debts: true)))!;
      final name = 'help_${size}_${dark ? 'dark' : 'light'}';
      await tester.pumpWidget(_app(s, l, home: const HelpPage()));
      await _shot(tester, '${name}_debt');
      await tester.runAsync(() => l.selectAccount(l.accounts.firstWhere((a) => a.name == 'Flat Expenditures')));
      await _shot(tester, '${name}_cash_book');
    }, skip: _out.isEmpty);
  }

  // Transfer money is only where money moves: a cash book's More menu, its Options in Accounts, a shop's Sales.
  for (final (size, dark) in [('phone', false), ('desktop', true)]) {
    testWidgets('transfer $size', (tester) async {
      await _loadFonts();
      tester.view.physicalSize = sizes[size]!;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (s, l) = (await tester.runAsync(() => _seed(dark: dark)))!;
      await tester.pumpWidget(_app(s, l));
      await tester.pump();
      final name = 'transfer_${size}_${dark ? 'dark' : 'light'}';
      if (size == 'phone') {
        await tester.tap(find.byTooltip('Menu'));
        await _shot(tester, '${name}_menu');
        await tester.tap(find.byTooltip('Close menu'));
        await tester.pumpAndSettle();
      } else {
        await _shot(tester, '${name}_menu');
      }
      await tester.tap(find.byTooltip('More'));
      await _shot(tester, '${name}_more');
      await tester.tap(find.text('Transfer money'));
      await _shot(tester, '${name}_page');
      GoRouter.of(tester.element(find.byType(Scaffold).first)).go('/accounts');
      await _shot(tester, '${name}_accounts');
      await tester.tap(find.byTooltip('Options').at(1));
      await _shot(tester, '${name}_options');
      await tester.tap(find.text('Transfer money'));
      await _shot(tester, '${name}_from');
    }, skip: _out.isEmpty);
  }

  testWidgets('insights desktop', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1400, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, l) = (await tester.runAsync(() => _seed()))!;
    await tester.pumpWidget(_app(s, l, home: const InsightsPage()));
    await _shot(tester, 'insights_desktop');
  }, skip: _out.isEmpty);

  testWidgets('insights phone dark', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(412, 1900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, l) = (await tester.runAsync(() => _seed(dark: true)))!;
    await tester.pumpWidget(_app(s, l, home: const InsightsPage()));
    await _shot(tester, 'insights_phone_dark');
  }, skip: _out.isEmpty);
}
