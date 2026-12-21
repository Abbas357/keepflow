import '../data/models/models.dart';
import '../state/bills.dart' deferred as bills;
import '../state/bookings.dart' deferred as bookings;
import '../state/clinic.dart' deferred as clinic;
import '../state/committee.dart' deferred as committee;
import '../state/debts.dart' deferred as debts;
import '../state/fees.dart' deferred as fees;
import '../state/invoices.dart' deferred as invoices;
import '../state/rent.dart' deferred as rent;
import '../state/savings.dart' deferred as savings;
import '../state/shop.dart' deferred as shop;
import '../state/staff.dart' deferred as staff;
import 'reminders.dart';

/// What can be due, by account type. On the web a type's code is fetched only when it is asked for a reminder.
final dueSources = <AccountType, DueSource>{
  AccountType.debt: (repo) async {
    await debts.loadLibrary();
    return debts.debtsDue(repo);
  },
  AccountType.shop: (repo) async {
    await shop.loadLibrary();
    return shop.shopDue(repo);
  },
  AccountType.savings: (repo) async {
    await savings.loadLibrary();
    return savings.savingsDue(repo);
  },
  AccountType.committee: (repo) async {
    await committee.loadLibrary();
    return committee.committeeDue(repo);
  },
  AccountType.bills: (repo) async {
    await bills.loadLibrary();
    return bills.billsDue(repo);
  },
  AccountType.rent: (repo) async {
    await rent.loadLibrary();
    return rent.rentDue(repo);
  },
  AccountType.fees: (repo) async {
    await fees.loadLibrary();
    return fees.feesDue(repo);
  },
  AccountType.staff: (repo) async {
    await staff.loadLibrary();
    return staff.staffDue(repo);
  },
  AccountType.invoices: (repo) async {
    await invoices.loadLibrary();
    return invoices.invoicesDue(repo);
  },
  AccountType.bookings: (repo) async {
    await bookings.loadLibrary();
    return bookings.bookingsDue(repo);
  },
  AccountType.clinic: (repo) async {
    await clinic.loadLibrary();
    return clinic.clinicDue(repo);
  },
};
