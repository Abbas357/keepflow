/// After changing it, run `dart run tool/make_privacy_html.dart`: a test fails if web/privacy/index.html differs.
library;

class PolicySection {
  final String title;
  final String? intro;
  final List<String> bullets;
  final String? outro;

  const PolicySection(
    this.title, {
    this.intro,
    this.bullets = const [],
    this.outro,
  });
}

const privacyUpdated = '21 December 2026';
const privacyEmails = ['abbaskhan357@gmail.com', 'azaz.hussain619@gmail.com'];
const privacyUrl = 'https://abbas357.github.io/cashflow/privacy/';
const deleteAccountUrl = 'https://abbas357.github.io/cashflow/delete-account/';

const privacyIntro =
    'Cash Flow is a cash book for Android and the web, made by Abbas Khan & Syed Azaz Hussain Shah. This policy explains '
    'what the app collects, why, who can see it, how long it is kept and how you can delete it.';

const privacySections = <PolicySection>[
  PolicySection(
    'The short version',
    bullets: [
      'Until you sign in, your accounts and entries stay on your device.',
      'To count users per country, the app sends a small usage record with no name or entries in it. You can delete it in Settings.',
      'If you sign in with Google, your accounts and entries are also stored in the cloud, so they stay safe and reach your other devices and the people you share with.',
      'The Android app shows one small ad banner, from Google AdMob. Ads never see your accounts or entries, and your data is not sold.',
    ],
  ),
  PolicySection(
    'What stays on your device',
    intro: 'These are kept in the app on your device:',
    bullets: [
      'Your accounts, entries, notes and change history, until you sign in.',
      'People you record in a Debt Tracker, with the phone number and email you enter for them, until you sign in.',
      "A Shop's products, stock, sales and till counts, and the customers and suppliers you record in it with the phone number you enter for them, until you sign in.",
      "A Committee's members, with the phone number and email you enter for them, and their payments, draws and payouts, until you sign in.",
      "The people in a Group Expenses account, with the phone number and email you enter for them, and the expenses, splits and payments between them, until you sign in.",
      'The units in a Rent and Tenants account with their address, the tenants with the phone number you enter for them, the rent, advance and dates of each tenancy, the rent collected and the costs, until you sign in.',
      "A Fee Collection account's groups with their fees, the members with the phone number you enter for them (theirs or a parent's), the day each joined or left, their fees, one-time charges and the fees collected, until you sign in.",
      "A Staff and Salary account's employees with the phone number and role you enter for them, their salary or daily wage and any raise, the day each joined or left, their advances, bonuses, deductions, days absent or worked and the salaries paid, until you sign in.",
      "A Project account's client with the phone number you enter for them, the price agreed and every change to it with its reason, the start, end and finish days, the budget under each heading, each cost and each payment from the client, until you sign in.",
      "An Invoices account's business details, its customers with the phone number and email you enter for them, the saved items, every estimate and invoice with its lines, discount, tax, dates and note, and each payment received, until you sign in.",
      "A Grocery and Ration account's household items with their units, usual quantities and the prices you type, each month's list and budget, and each purchase with its quantity, price, day and the shop you name, until you sign in.",
      "A Bookings and Rentals account's things you hire out with their rates, how many you have and the deposit, its customers with the phone number you enter for them, every booking with its dates, place, things, charges, discount and note, and each payment, deposit and refund, until you sign in.",
      "A Clinic account's name, address and phone, its doctors with their share, its services with their fees, its patients' names, the phone number and age you enter for them, every visit with its date, doctor, token, services, fees, discount and reason, next visit date and whether the patient was seen, each payment, cost and payment to a doctor, until you sign in. It keeps no diagnosis, prescription or test result.",
      'Receipt photos you attach, bill photos on a group expense or a project cost, and product photos you add to a Shop. They are not uploaded, even when you are signed in.',
      'Your address and phone number, which are printed on the reports, rent receipts, fee receipts, salary slips, project statements, booking slips, visit receipts and payment receipts you create, and a Shop\'s address and phone, printed on its receipts.',
      'Your name, which is also printed on reports. If you sign in, it is stored with the changes you make, as described below.',
      'Your settings, such as currency and theme.',
    ],
    outro:
        'Backup, PDF and CSV files are saved or shared only where you choose.',
  ),
  PolicySection(
    'Usage statistics',
    intro:
        'To count how many people use Cash Flow in each country, the app sends the following to our cloud '
        'provider, Supabase, whether or not you have signed in:',
    bullets: [
      'A random ID created for this installation. It is not linked to your Google account.',
      'Your country, worked out on your device from your SIM, mobile network, time zone or language setting. The app does not use GPS and asks for no permission to do this.',
      'Your currency.',
      'Your device type, for example Android or web.',
    ],
    outro:
        'Your name, address, email, phone number, accounts and entries are never part of this. As with any '
        'internet connection, Supabase can see your IP address when the app connects; it is not stored with '
        'these statistics. You can see this information and delete it in Settings, under Usage statistics, '
        'which also stops the app sending it from that device.',
  ),
  PolicySection(
    'If you sign in with Google',
    intro: 'Signing in is optional. If you do, the following is stored in the cloud so your books stay in step on every device:',
    bullets: [
      'From Google: your name, email address, profile photo and account ID. Cash Flow never sees your Google password.',
      'Your accounts, entries, amounts, dates, notes and change history, including the name shown with each change.',
      'People you record in a Debt Tracker (their name, and the phone number and email if you enter them), and the money given, taken and returned with them.',
      "A Shop's products, stock, sales, receipts and till counts, and its customers and suppliers (their name, and the phone number if you enter it) with what they owe or are owed.",
      "A Committee's members (their name, and the phone number and email if you enter them), what each paid in every round, the draws of who takes the pot and the payouts.",
      'The people in a Group Expenses account (their name, and the phone number and email if you enter them), each expense with who paid it and how it was split, and the payments between them. Which person in the group is you is stored with your account ID.',
      "A Rent and Tenants account's units and their address, its tenants (their name, and the phone number if you enter it), each tenancy's rent, due day, advance and dates, the rent collected and each unit's costs.",
      "A Fee Collection account's groups and their fees, its members (their name, and the phone number if you enter it), the day each joined or left, their own fees and any change to them, one-time charges and the fees collected.",
      "A Staff and Salary account's pay day, its employees (their name, and the phone number and role if you enter them), each one's salary or daily wage and raises, the day each joined or left, every advance, bonus, deduction and day absent or worked with its reason, and the salaries paid.",
      "A Project account's client (their name, and the phone number if you enter it), the price agreed and each change to it with its reason, the start, end and finish days, the budget under each heading, and each cost and payment from the client. A photo of a bill on a cost stays on your device.",
      "An Invoices account's business details (name, address, phone, tax number and footer), its customers (their name, and the phone number and email if you enter them), the saved items with their prices, every estimate and invoice with its number, lines, discount, tax, dates and note, and each payment received with how it was paid.",
      "A Grocery and Ration account's household items (name, unit, usual quantity, category and price), each month's list and budget, and each purchase with its quantity, price, day and the shop if you name one. It keeps no other people.",
      "A Bookings and Rentals account's things hired out (name, how each is charged, rate, how many and deposit), its customers (their name, and the phone number if you enter it), every booking with its dates and times, place, things, extra charges, late or damage charges, discount and note, when it went out, came back or was cancelled, and each payment, deposit and refund with how it was paid.",
      "A Clinic account's details (name, address and phone), its doctors (name and share), its services (name, fee and whether the share applies), its patients (their name, and the phone number and age if you enter them), every visit with its date and time, doctor, services and fees, discount or free visit and its reason, next visit date and when the patient was seen, each payment with how it was paid, its costs and each payment to a doctor. It holds no diagnosis, prescription, test result or other health information.",
    ],
  ),
  PolicySection(
    'Sharing an account',
    intro: 'Sharing happens only when you choose it:',
    bullets: [
      'People you share an account with can see its entries and history, and the name shown with each change.',
      'When you invite someone by email, their address is stored so the invitation can reach them. An invitation can also be a QR code that you show them.',
      'Your name and email can be shown to the other members of a shared account.',
    ],
  ),
  PolicySection(
    'Other people you record',
    intro:
        'A Debt Tracker keeps the people you lend money to or borrow it from, a Shop the customers and '
        'suppliers you record, a Committee its members, a Group Expenses account the people who share '
        'the costs, a Rent and Tenants account your tenants, a Fee Collection account your members or '
        'students, a Staff and Salary account your employees, a Project account your client, and an Invoices '
        'account your customers. Only add people who would expect you to keep such a record.',
    bullets: [
      'You choose what to enter: a name, and if you wish a phone number and an email address.',
      "Picking someone from your contacts uses your phone's own contact picker. It hands Cash Flow only the one person you tap, so the app cannot read the rest of your contacts and asks for no permission to.",
      'These details are kept like your entries: on your device, in the cloud once you sign in, and visible to the people you share that account with.',
      'Send a reminder writes a message for you to send from your own WhatsApp, text messages or email app, or to copy. Cash Flow itself sends no email and no text message to anyone.',
      'If you are signed in and the email you entered belongs to a Cash Flow user, that person gets a push notification when the debt is recorded, the day before it is due, on the day, and a few times while it is overdue. It shows your name, the amount and the due date. Each is sent once and only a few are sent a day. They go out when your app syncs, so one can come late or not at all on a day you do not open Cash Flow. Turn this off in Settings, under Tell the other person. The debt never appears in their app.',
      'If someone recorded a debt with your email and you would rather not be told, ask them to remove your email or contact us.',
      "A Shop's customers and suppliers are never notified by Cash Flow. A receipt or reminder you send them goes from your own WhatsApp, text messages or email app.",
      'The people in a group are never notified by Cash Flow either. A summary or reminder you send them goes from your own WhatsApp, text messages or email app.',
      'Tenants are never notified by Cash Flow either. A rent receipt or reminder you send them goes from your own WhatsApp, text messages or email app.',
      'Members of a Fee Collection account, and their parents, are never notified by Cash Flow either. A fee receipt or reminder you send them goes from your own WhatsApp, text messages or email app, one at a time, even when you remind everyone who has not paid.',
      'Employees are never notified by Cash Flow either. A salary slip you send them goes from your own WhatsApp, text messages or email app. Their pay is kept only for your own record; Cash Flow does no payroll, tax or bank transfer.',
      'The client of a Project is never notified by Cash Flow either. A payment receipt or statement you send them goes from your own WhatsApp, text messages or email app.',
      'The customers of an Invoices account are never notified by Cash Flow either. An invoice, receipt, statement or reminder you send them goes from your own WhatsApp, text messages or email app.',
    ],
  ),
  PolicySection(
    'Notifications',
    bullets: [
      'On Android, after you sign in, your phone registers a notification token with Google\'s Firebase Cloud Messaging. It is stored with your account and removed when you sign out or turn these notifications off in Settings.',
      'When someone changes a shared account, the other members are notified with who made the change, the type of entry, the amount and the note. On Android this message passes through Firebase.',
      'On the web, your browser shows these notifications itself while the page is open.',
      'Due date reminders are set on your phone, or shown by your browser while the page is open. They are not sent from a server. Turn them off in Settings.',
    ],
  ),
  PolicySection(
    'Ads on Android',
    intro:
        'The Android app shows a banner ad from Google AdMob at the bottom of the home screen. The web app has no ads. '
        'To choose and count ads, Google AdMob collects from your phone:',
    bullets: [
      "Your phone's advertising ID, which you can reset or delete in your phone's Google settings.",
      'Your IP address, rough location worked out from it, and device details such as model and language.',
      'Which ads were shown and tapped.',
    ],
    outro:
        'Your accounts, entries, notes, name, address and email are never given to AdMob. In Europe, the UK and '
        'places with similar laws, the app asks before personalised ads are shown, and you can change your answer '
        "in Settings, under Ad privacy choices. Google's use of this data is explained at "
        'https://policies.google.com/technologies/ads.',
  ),
  PolicySection(
    'Permissions on Android',
    bullets: [
      'Internet: for sign-in, sync, usage statistics and ads.',
      'Advertising ID: added by Google AdMob, for the ads described above.',
      'Notifications: to tell you about changes in shared accounts and to remind you of money due.',
      'Run at startup: so reminders set for later are set again after the phone restarts.',
      'Camera: only when you choose to scan an invitation QR code or a barcode, or take a photo of a receipt, a bill or a product. Scanning reads the code on your device; no picture is kept or sent.',
    ],
    outro:
        'Photos you attach and people you pick from your contacts are chosen by you with the phone\'s own '
        'pickers. Cash Flow does not read your contacts, messages or precise location.',
  ),
  PolicySection(
    'Who provides these services',
    bullets: [
      'Supabase stores the cloud data and runs sign-in. Its servers for Cash Flow are in Mumbai, India, so your data may be handled outside your country.',
      'Google provides Google sign-in, and Firebase Cloud Messaging and AdMob ads on Android.',
      'GitHub Pages hosts the web app and, like any web host, can see your IP address when you open it.',
    ],
    outro:
        'Your accounts and entries are not sold or used for advertising, and they are not given to anyone else '
        'unless the law requires it.',
  ),
  PolicySection(
    'How your data is protected',
    intro:
        'Data travels over encrypted HTTPS connections. In the cloud, access rules let only you and the people '
        'you share an account with read it. Data on your device relies on your device\'s own security, such as '
        'its screen lock. No system is completely secure, so keep your device and Google account protected.',
  ),
  PolicySection(
    'How long data is kept, and deleting it',
    bullets: [
      'On your device: until you use Settings, Delete all data, or remove the app. Signing out removes the copy on that device.',
      'In the cloud: until you delete your account, so your books are there when you sign in again. An entry or person you delete is kept marked as deleted so the deletion can reach your other devices, and it is removed for good when your account is deleted. A note of which notifications were sent about a debt, so none is sent twice, goes with that debt\'s account.',
      'Deleting your account: use Settings, Delete account in the app, or visit $deleteAccountUrl. It happens at once and cannot be undone. Entries you added to accounts other people own stay in their books, shown as made by "Deleted user". Technical logs at Supabase may mention your account until they expire shortly afterwards.',
      'Usage statistics: kept until you delete them in Settings, and removed when you delete your account. Removing the app does not remove them, so delete them in Settings first if you want them gone.',
    ],
  ),
  PolicySection(
    'Your choices',
    intro:
        'You can use Cash Flow without signing in, and sign out at any time. You can correct your details in the '
        'app, and email us to ask what we hold about you or to have it corrected or deleted.',
  ),
  PolicySection(
    'Children',
    intro:
        'Cash Flow is not directed at children under 13, and we do not knowingly collect their information. If '
        'you believe a child has used it, email us and we will delete what we hold.',
  ),
  PolicySection(
    'Changes to this policy',
    intro:
        'If this policy changes, the new version will appear in the app and at $privacyUrl with a new date at the top.',
  ),
  PolicySection(
    'Contact',
    intro: 'For questions or requests about your privacy, contact Abbas Khan or Syed Azaz Hussain Shah at abbaskhan357@gmail.com or azaz.hussain619@gmail.com.',
  ),
];
