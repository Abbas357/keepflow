import 'package:flutter/widgets.dart';

import '../data/models/models.dart';
import '../state/analytics.dart';
import 'bills/bills_home.dart' deferred as bills;
import 'bookings/bookings_home.dart' deferred as bookings;
import 'clinic/clinic_home.dart' deferred as clinic;
import 'committee/committee_home.dart' deferred as committee;
import 'debt/debt_home.dart' deferred as debt;
import 'fees/fees_home.dart' deferred as fees;
import 'grocery/grocery_home.dart' deferred as grocery;
import 'group/group_home.dart' deferred as group;
import 'help/help_page.dart' deferred as help;
import 'invoices/invoices_home.dart' deferred as invoices;
import 'help/how_to_use_page.dart' deferred as how_to;
import 'legal/privacy_policy_page.dart' deferred as privacy;
import 'project/project_home.dart' deferred as project;
import 'rent/rent_home.dart' deferred as rent;
import 'reports/charts.dart' deferred as charts;
import 'reports/pdf_door.dart';
import 'reports/report_pages.dart' deferred as reports;
import 'reports/type_report_page.dart' deferred as type_report;
import 'savings/savings_home.dart' deferred as savings;
import 'sharing/invite_qr.dart' deferred as invite_qr;
import 'sharing/invite_scan.dart' deferred as invite_scan;
import 'shop/camera_scanner.dart' deferred as camera;
import 'shop/shop_home.dart' deferred as shop;
import 'staff/staff_home.dart' deferred as staff;
import 'widgets/part.dart';

/// Every piece the web fetches when first used. Show one with `PartView`, or wait for it with `loadPart`, before calling its builder here.
final typeParts = <AccountType, Part>{
  AccountType.debt: Part(debt.loadLibrary),
  AccountType.savings: Part(savings.loadLibrary),
  AccountType.committee: Part(committee.loadLibrary),
  AccountType.bills: Part(bills.loadLibrary),
  AccountType.group: Part(group.loadLibrary),
  AccountType.shop: Part(shop.loadLibrary),
  AccountType.rent: Part(rent.loadLibrary),
  AccountType.fees: Part(fees.loadLibrary),
  AccountType.staff: Part(staff.loadLibrary),
  AccountType.project: Part(project.loadLibrary),
  AccountType.invoices: Part(invoices.loadLibrary),
  AccountType.grocery: Part(grocery.loadLibrary),
  AccountType.bookings: Part(bookings.loadLibrary),
  AccountType.clinic: Part(clinic.loadLibrary),
};

/// The Expense Tracker is not here: it opens with the app.
Widget typeHome(AccountType type) => switch (type) {
  AccountType.debt => debt.DebtHome(),
  AccountType.savings => savings.SavingsHome(),
  AccountType.committee => committee.CommitteeHome(),
  AccountType.bills => bills.BillsHome(),
  AccountType.group => group.GroupHome(),
  AccountType.shop => shop.ShopHome(),
  AccountType.rent => rent.RentHome(),
  AccountType.fees => fees.FeesHome(),
  AccountType.staff => staff.StaffHome(),
  AccountType.project => project.ProjectHome(),
  AccountType.invoices => invoices.InvoicesHome(),
  AccountType.grocery => grocery.GroceryHome(),
  AccountType.bookings => bookings.BookingsHome(),
  AccountType.clinic => clinic.ClinicHome(),
  AccountType.expense => throw ArgumentError.value(type),
};

/// A type's own report pages come with its part, in [typeParts]; [typeReportPart] only finds the page for an address.
Widget typeReport(AccountType type, String name) => switch (type) {
  AccountType.debt => debt.debtReport(name),
  AccountType.savings => savings.savingsReport(name),
  AccountType.committee => committee.committeeReport(name),
  AccountType.bills => bills.billsReport(name),
  AccountType.group => group.groupReport(name),
  AccountType.shop => shop.shopReport(name),
  AccountType.rent => rent.rentReport(name),
  AccountType.fees => fees.feeReport(name),
  AccountType.staff => staff.staffReport(name),
  AccountType.project => project.projectReport(name),
  AccountType.invoices => invoices.invoiceReport(name),
  AccountType.grocery => grocery.groceryReport(name),
  AccountType.bookings => bookings.bookingReport(name),
  AccountType.clinic => clinic.clinicReport(name),
  AccountType.expense => throw ArgumentError.value(type),
};

final typeReportPart = Part(type_report.loadLibrary);
Widget typeReportPage(String name) => type_report.TypeReportPage(name: name);

final reportsPart = Part(reports.loadLibrary);
Widget insightsPage() => reports.InsightsPage();
Widget accountSummaryPage() => reports.AccountSummaryPage();
Widget allTransactionsPage() => reports.AllTransactionsPage();
Widget reportsPage() => reports.ReportsPage();

final chartsPart = Part(charts.loadLibrary);
Widget inOutBarChart(List<Bucket> buckets, {required double height}) =>
    charts.InOutBarChart(buckets: buckets, height: height);

final helpPart = Part(help.loadLibrary);
Widget helpPage() => help.HelpPage();

final howToPart = Part(how_to.loadLibrary);
Widget howToUsePage() => how_to.HowToUsePage();

final privacyPart = Part(privacy.loadLibrary);
Widget privacyPolicyPage() => privacy.PrivacyPolicyPage();

final inviteQrPart = Part(invite_qr.loadLibrary);
Widget inviteQrDialog(Account account, AccountRole role) => invite_qr.InviteQrDialog(account: account, role: role);

final inviteScanPart = Part(invite_scan.loadLibrary);
Widget inviteScanPage() => invite_scan.InviteScanPage();

final cameraScanPart = Part(camera.loadLibrary);
Widget cameraScanner(Future<String?> Function(String code) onCode) => camera.CameraScanner(onCode: onCode);

/// Phones and desktops have every part inside the app, so this takes no time there and nothing ever waits on a loader.
Future<void> warmParts() => Future.wait([
  for (final part in [
    ...typeParts.values,
    reportsPart,
    typeReportPart,
    chartsPart,
    helpPart,
    howToPart,
    privacyPart,
    inviteQrPart,
    inviteScanPart,
    cameraScanPart,
    Pdf.part,
  ])
    part.load(),
]);
