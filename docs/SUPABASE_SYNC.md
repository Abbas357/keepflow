> This page still describes Cash Flow, the project KeepFlow was copied from. Phase 1 rewrites it for KeepFlow and its own Supabase project.

# Cloud sync and Google sign-in

Cash Flow is **offline-first**. Every read and write goes to the SQLite
database on the device. Signing in with Google adds a copy in Supabase that
stays in step in the background, so the same books appear on every phone
and browser the person signs in on.

```
 Phone / Desktop / Web                            Supabase
 +--------------------------------+              +------------------------------+
 | UI  ->  LedgerRepository       |              | Auth: Google                 |
 |            |  SQL              |   upsert     | Postgres                     |
 |            v                   | -----------> |  accounts, entries,          |
 |   local SQLite (always)        |              |  account_members,            |
 |     triggers -> sync_outbox    |   select     |  entry_changes               |
 |            ^                   | <----------- |  RLS: owner/editor/viewer    |
 |            |  CloudSync        |   realtime   |  updated_at stamped on write |
 +--------------------------------+ <- - - - - - +------------------------------+
```

## Signing in

* **Web:** "Continue with Google" at the bottom left of the sidebar opens
  Google's account chooser in a small window over the page, and its text
  becomes a spinner, like Claude's own sign-in. The window ends on
  `web/auth-callback.html`, which passes the code to the page on a
  `BroadcastChannel` and closes; the page then finishes the sign-in
  (`lib/services/auth_popup_web.dart`). If the browser blocks the window, the
  whole tab goes to Google and back instead, and Supabase finishes the sign-in
  on load (`Supabase.initialize` in `lib/boot.dart`).
* **Android:** the same button at the bottom of the drawer opens Google in a
  Custom Tab, Chrome's minimal window inside the app. Not a WebView: Google
  refuses to sign in inside one. It returns by the deep link
  `com.finance.cashflow://login-callback` (`com.finance.cashflow.dev://...`
  for the dev app), declared in `AndroidManifest.xml`, and `singleTask` there
  closes the tab. `signInWithOAuth` cannot do this, because it forces Google
  sign-in on Android out to the browser app.
* **Desktop apps** have no redirect to come back to, so they stay offline
  and say so. Use the web app on a computer.
* There are no passwords. Supabase keeps the session on the device and
  refreshes it.

## How sync works (`lib/services/cloud_sync.dart`)

1. **Outbox.** Triggers on the synced tables (`lib/data/db/app_database.dart`,
   schema version 3) record every insert, update and delete in
   `sync_outbox`, one row per changed record. Changes made offline, or
   before signing in, wait there.
2. **First sign-in on a device.** Rows written so far carry a random local
   id as their author; it becomes the Google user's id. If the cloud already
   has books and this device only has the empty starter "Personal" account,
   that account is dropped instead of uploaded, so it does not appear twice.
3. **Upload.** Waiting rows go up with `upsert`, parents first (accounts,
   members, entries, history, account types). A row the cloud refuses for good (for
   example an edit to an account shared as view only) is counted and
   skipped so it cannot block the rest; network errors leave everything
   queued for the next try.
4. **Download.** For each table, rows whose server `updated_at` is newer
   than the last download come down a page at a time, ordered by
   `(updated_at, id)`. A row with a newer change still waiting on the
   device is left alone; that change wins and comes back after uploading.
   Members are few and come down in full, so removals show too.
5. **When.** After each change on the device (1.2 s later), on sign-in, when
   the app comes back to the front, every two minutes, and at once when
   Supabase Realtime reports a change from another device.
6. **Sign out** uploads what it can, then removes the device's copy. The
   books come back on the next sign-in.

History (`entry_changes`) is written by the device at the moment of each
change, offline or not, and uploaded like everything else. The server
trigger from `0001_init.sql` is dropped in `0002_google_sync.sql`: it would
have stamped the time of upload and logged each change twice.

**Tables newer than the cloud.** `AppDatabase.baseTables` are the four
tables every project has. A table added later (from `account_types` on)
comes with its own migration, which may not have been run yet. When the
cloud answers that such a table does not exist (`PGRST205` or `42P01`),
its rows stay in the outbox, no error is shown, they are not counted as
waiting, and the table is asked about again after 30 minutes, on sign-in
or when the app comes back to the front. Everything else syncs as before.
Realtime for such a table uses a channel of its own, opened only once a
download of it has worked, because a missing table fails the whole channel.

**Account types** (`account_types`, migration 0009). One row per account
that is not an Expense Tracker: its id and the type as a word (`debt`,
`shop`, ...). No row means Expense Tracker, so every older account stays
one. Members read it, only the owner writes it, and the type never changes
once set (a server trigger keeps it). Until 0009 is run, a typed account
uploads without its type and other devices show it as a cash book; this
matters from Phase 4, when the first new type can be created.

**Debt Tracker** (`people` and `debt_entries`, migration 0010). A person
belongs to one account; a debt line (give, take or settle, in or out) names
a person of the same account, checked by `person_in_account`. `due_on` is a
calendar day (`date`), not a time. Members read; owners and editors write;
nothing is ever hard-deleted. Until 0010 is run, people and debt lines stay
on the device and wait to upload, without an error.

**Shop** (`shop_settings`, `shop_categories`, `shop_products`,
`shop_purchases`, `shop_sales`, `shop_sale_lines`, `shop_stock_moves`,
`shop_payments`, `shop_shifts`, migration 0011). Stock is never stored as
one number: it is the sum of stock movements less what was sold, so two
devices selling offline both count after sync. Customers and suppliers are
`people` rows. Every paid sale, payment and purchase also writes an ordinary
row to `entries`. Members read; owners and editors write; nothing is ever
hard-deleted. Until 0011 is run, shop rows stay on the device and wait to
upload, without an error, while their cash book lines sync as usual.

**Savings Goal** (`savings_goals` and `savings_entries`, migration 0012). A
goal has a target, an optional target day (`date`), a picture, a colour and
an optional weekly or monthly reminder. A line (add or withdraw) belongs to
a goal of the same account, checked by `savings_goal_in_account`, and keeps
who recorded it (`created_by`) so a shared goal shows who added what.
Members read; owners and editors write; nothing is ever hard-deleted. Until
0012 is run, goals and their lines stay on the device and wait to upload,
without an error.

**Committee** (`committees`, `committee_shares`, `committee_draws`,
`committee_payments`, `committee_payouts`, migration 0013). One committee per
account; its id must be the account's id, so two devices setting it up
write the same row. Members are `people` rows; a member with two shares has
two `committee_shares` rows, and `position` is the round a share takes the
pot in. Every spin of the wheel is a `committee_draws` row with who drew it.
A payout's id must be `committee_payout_id(account, round)` (a uuid v5 the
app makes the same way), so a round paid out on two devices is one row. A
share names a person of its account; a draw, payment or payout names a share
of its account (`committee_share_in_account`). Members read; owners and
editors write; nothing is ever hard-deleted. Draws are in the realtime
publication, so members watching see a spin as it happens. Until 0013 is
run, the committee stays on the device and waits to upload, without an
error.

**Bills and Subscriptions** (`bills`, `bill_payments`, migration 0014). A
bill keeps the first due day of its schedule (`starts_on`) and the day of the
month it falls on (`due_day`; 31 is the last day of a shorter month), so
every due day is worked out from the start and never drifts. `every` has no
check, so a rule a newer app adds still syncs. A payment names the due day it
settles (`period`), paid or skipped, who recorded it (`created_by`) and the
Cash Out line it wrote, if any (`entry_id`). That line is an ordinary
`entries` row in an Expense Tracker and syncs like any other, before 0014 too.
A payment names a bill of its own account (`bill_in_account`). Members read;
owners and editors write; nothing is ever hard-deleted. Until 0014 is run,
bills and payments stay on the device and wait to upload, without an error.

**Group Expenses** (`group_members`, `group_expenses`,
`group_expense_payers`, `group_expense_shares`, `group_settlements`,
migration 0015). The people are `people` rows; a `group_members` row (its id
is the person's id) says they are in the group, which app user they are
(`user_id`, so each member sees their own side) and the day they left, if
they did. An expense keeps the amount, the split rule and a revision
(`rev`); its payers and parts are rows of their own carrying that
revision. Editing writes the new rows under a new revision and soft-deletes
the old ones, so a device that has the expense but not yet its new parts
leaves it out of the totals instead of counting a half. A part keeps the
cents it comes to and, for shares and percent, the number typed. A payer or
part names an expense of its own account (`group_expense_in_account`) and a
person of it (`person_in_account`); a settlement names two different people
of the account. Money is never stored as a balance: balances and who owes
whom are worked out from the rows. Members read; owners and editors write;
nothing is ever hard-deleted. A bill photo is a file on the device that took
it and is not uploaded. Until 0015 is run, the group stays on the device and
waits to upload, without an error.

**Rent and Tenants** (`rent_units`, `rent_tenancies`, `rent_changes`,
`rent_payments`, `rent_costs`, migration 0016). A unit has a name and an
address. A tenancy puts a person (a `people` row) in a unit with the monthly
rent, the due day (31 is the last day of a shorter month), the advance held,
the day they moved in (`start_on`) and the day they left (`end_on`), with
the advance returned or kept (`advance_back`). A rent change is the new
amount from a month (`from_month`, always the 1st); earlier months keep the
old amount. A payment names its tenancy, the amount, the day and who
recorded it (`created_by`), but not the months it pays: those are worked out
on each device, oldest unpaid month first, so payments recorded offline on
two devices add up the same everywhere. Nothing owed is ever stored. A cost
names a unit. A tenancy names a unit and a person of its own account
(`rent_unit_in_account`, `person_in_account`); a change or payment names a
tenancy of its account (`rent_tenancy_in_account`). Members read; owners and
editors write; nothing is ever hard-deleted. Until 0016 is run, rent stays
on the device and waits to upload, without an error.

**Fee Collection** (`fee_groups`, `fee_members`, `fee_changes`,
`fee_charges`, `fee_payments`, migration 0017). A group has a name, a
monthly fee and a due day (31 is the last day of a shorter month, 0 the day
each member joined). A member puts a person (a `people` row) in a group from
`joined_on` to `left_on`, with `fee` null while they pay the group's fee. A
change is from a month (`from_month`, always the 1st): a group's new fee, or
for one member a fee of their own, the group's fee again (no amount) or a
move to another group; earlier months keep theirs. A charge is a one-time
amount owed from `due_on`. A payment names its member, the amount, the day
and who recorded it, and a charge when it pays one, but not the months: those
are worked out on each device, oldest unpaid month first. The rows of one
collection share `receipt_id`. A member names a group and a person of its
own account, a change a member or group of it, a charge a member, and a
payment a member and any charge (`fee_group_in_account`,
`fee_member_in_account`, `fee_charge_in_account`, `person_in_account`).
Members read; owners and editors write; nothing is ever hard-deleted. Until
0017 is run, fees stay on the device and wait to upload, without an error.

**Staff and Salary** (`staff_settings`, `staff_members`, `staff_changes`,
`staff_adjustments`, `staff_payments`, migration 0018). The settings row has
the account's id as its own and holds the pay day (0 the last day of the
month, 1 to 28 that day of the next month). An employee puts a person (a
`people` row) in the account from `joined_on` to `left_on`, `per` month or
day, with `salary` a month's salary or a day's rate, and `pay_from` the first
month counted when that is later than joining. A change is a new salary from
`from_month` (always the 1st); earlier months keep theirs. An adjustment
counts in one `month`: an advance (`amount`, and `per_month` when it is taken
off over several months), a bonus or deduction (`amount`), or days absent or
worked (`days`), each with a reason. A payment names its employee, the month
it pays, the amount and the day. An advance or payment also recorded as Cash
Out keeps the cash book line's id in `entry_id`. What is payable each month,
and what carries to the next, is worked out on each device. An employee names
a person of its own account, and a change, adjustment or payment an employee
of it (`person_in_account`, `staff_member_in_account`). Members read; owners
and editors write; nothing is ever hard-deleted. Until 0018 is run, staff stay
on the device and wait to upload, without an error.

**Project** (`projects`, `project_headings`, `project_price_changes`,
`project_costs`, `project_receipts`, migration 0019). The project row has the
account's id as its own and holds the client (a `people` row of the account,
or none), the price first agreed, `start_on`, an optional `end_on`, and
`finished_on` once the job is marked finished. A heading has a name, a
`planned` amount (0 for no budget) and its place in the list; the four a
project starts with (Materials, Labour, Transport, Other) have ids worked out
from the account id (`project_heading_ids`), so two devices setting up the
same project offline write the same rows. A price change is the amount the
price went up (or down, when negative) with its reason and day; the agreed
price is the first price plus every change, so changes made offline on two
devices both count. A cost names its heading (or none), with the amount, day
and note; a photo of the bill stays on the device. A receipt is a payment
from the client with the amount, day and note. What is still to come, spent
against the budget and the profit are worked out on each device. A project
names a person of its own account, and a cost a heading of it
(`person_in_account`, `project_heading_in_account`). Members read; owners and
editors write; nothing is ever hard-deleted. Finished is kept on each device:
a cost added offline on one device while another marks the job finished both
stand once they sync. Until 0019 is run, projects stay on the device and wait
to upload, without an error.

**Invoices** (`invoice_settings`, `invoice_items`, `invoices`,
`invoice_lines`, `invoice_payments`, migration 0020). The settings row has the
account's id as its own and holds the business printed on an invoice, the
prefix, the number to start from, the days until a new invoice is due and its
tax percent. There is no counter row: an invoice takes the larger of that start
and one past the highest number given, so two devices only ever add invoices.
Two devices issuing offline can give one number twice; both rows stay, the app
marks the one issued later and one tap gives it the next number. An invoice
names a customer (a `people` row of the account), has its date, due date, a
discount as an amount or a percent, one tax percent worked out after the
discount, and a note; `issued_at` is null for an estimate, which has no number
(the cloud checks this), and `cancelled_at` keeps a cancelled invoice and its
number out of every total. A line's id is made from its invoice and place
(`invoice_line_id`), so two devices changing one invoice offline write the same
rows instead of two sets of lines. A payment names an invoice; one payment that
pays several invoices, oldest first, is one row each under one `receipt_id`, and
`entry_id` is the Cash In line it also wrote, when asked. Totals, what is owed,
overdue and the age of each unpaid invoice are worked out on each device.
Members read; owners and editors write; nothing is ever hard-deleted. Until
0020 is run, invoices stay on the device and wait to upload, without an error.

**Grocery and Ration** (`grocery_items`, `grocery_months`, `grocery_lines`,
`grocery_purchases`, migration 0021). An item is one thing on the household
list, with its unit, usual quantity a month, category and the price last typed
(`priced_at` says when). A month's id is made from the account and the month
(`grocery_month_id`), and an item's line in it from the month and the item
(`grocery_line_id`), so two devices starting the same month write the same
rows; something bought that is not on the list is a line with no item. A
purchase names a line and a trip; each is its own row, so two people ticking
the same item offline both count, and the month shows more bought than
planned. `entry_id` is the trip's one Cash Out line, when asked. A line taken
off the list on one device while bought on another still counts, as an
extra. Spending, what is left of the budget and price changes are worked out
on each device. Members read; owners and editors write; nothing is ever
hard-deleted. Until 0021 is run, the list stays on the device and waits to
upload, without an error.

**Bookings and Rentals** (`booking_items`, `bookings`, `booking_lines`,
`booking_charges`, `booking_payments`, migration 0022). An item is one thing
hired out: how it is charged (`day`, `hour` or `booking`), the rate, how many
and the deposit. A booking names a person in `people`, its start and end
(`timed` 0 keeps whole days, stored as the calendar day at midnight UTC so
they read the same in every time zone), the place, discount, deposit asked
and note, and when it went out, came back or was cancelled. Its lines and
charges take ids made from the booking and their place (`booking_part_id`),
so a change from two devices updates the same rows; a charge is an extra, a
late return or damage. A payment is a payment, a deposit, a deposit given
back or money given back; one receipt can hold a payment and a deposit under
one `receipt_id`, and `entry_id` is the Cash In (or, for money given back,
Cash Out) line it also wrote. What is free on a date is worked out on each
device; two bookings made offline for the last ones both stay and both show
as overbooked. Members read; owners and editors write; nothing is ever
hard-deleted. Until 0022 is run, bookings stay on the device and wait to
upload, without an error.

**Clinic** (`clinic_details`, `clinic_doctors`, `clinic_services`,
`clinic_visits`, `clinic_visit_lines`, `clinic_payments`, `clinic_costs`,
`clinic_payouts`, migration 0023). It keeps money only: no diagnosis,
prescription or test result has a column. The details row has the account's
own id. A doctor has a share rule (`percent`, `fixed` or `none`) and a
`left_at`; a service has its fee, whether the share applies and whether it is
the consultation or the follow up. A visit names a person in `people` and a
doctor of the same account, its moment, an optional age, discount or `free`
(0 or 1) with a reason, the doctor's share rule as it was then, when the
patient was seen and the next visit day. The token is never stored: it is
worked out on each device from the order of the day's visits for that
doctor, so visits taken offline on two phones take their place by time.
Visit lines take ids made from the visit and their place (`clinic_part_id`).
A payment belongs to a visit; one receipt can cover several visits under one
`receipt_id`, and `entry_id` is the Cash In line it also wrote. Costs and
payments to doctors say whether they came from the cash drawer. Members
read; owners and editors write; nothing is ever hard-deleted. Until 0023 is
run, the clinic stays on the device and waits to upload, without an error.

Two people editing the same entry offline: the last upload wins, and both
edits stay in the entry's history with their before and after values.

## Turning it on

Steps 1, 2 and 6 are done: the project is **cashflow**
(the one Cash Flow uses, which KeepFlow must never use), all five migrations and the notify-changes function are in place, and
the app points at it. `0009_account_types.sql` (Phase 3) and
`0010_debt_tracker.sql` (Phase 4), `0011_shop.sql` (Phase 5),
`0012_savings_goal.sql` (Phase 6), `0013_committee.sql` (Phase 7),
`0014_bills.sql` (Phase 8), `0015_group_expenses.sql` (Phase 9), `0016_rent.sql` (Phase 10), `0017_fees.sql` (Phase 11), `0018_staff.sql` (Phase 12), `0019_project.sql` (Phase 13), `0020_invoices.sql` (Phase 19), `0021_grocery.sql` (Phase 20), `0022_bookings.sql` (Phase 21) and `0023_clinic.sql` (Phase 22) are still to be run, and the
`notify-debts` function is still to be deployed.

1. **Create a Supabase project** at https://supabase.com (free tier is fine).
2. **Run the migrations** in order, in the SQL editor (or `supabase db push`):
   `0001_init.sql`, `0002_google_sync.sql`, `0003_harden_functions.sql`,
   `0004_share_by_email_and_qr.sql`, `0005_push_devices.sql`,
   `0006_delete_account.sql`, `0007_installs.sql`,
   `0008_delete_install.sql`, `0009_account_types.sql`,
   `0010_debt_tracker.sql`, `0011_shop.sql`, `0012_savings_goal.sql`,
   `0013_committee.sql`, `0014_bills.sql`, `0015_group_expenses.sql`,
   `0016_rent.sql`, `0017_fees.sql`, `0018_staff.sql`, `0019_project.sql`,
   `0020_invoices.sql`, `0021_grocery.sql`, `0022_bookings.sql`, `0023_clinic.sql`. Deploy `supabase/functions/notify-changes` and
   `supabase/functions/notify-debts` (both with JWT verification off: they
   check the caller themselves). Both use the `FIREBASE_SERVICE_ACCOUNT`
   secret; without it they send nothing and nothing fails.
3. **Google OAuth client.** In Google Cloud Console, APIs and Services,
   Credentials: create an OAuth client ID of type **Web application**.
   Authorised redirect URI: `https://<project-ref>.supabase.co/auth/v1/callback`.
4. **Enable Google in Supabase.** Authentication, Sign In / Providers,
   Google: paste the client ID and secret.
5. **Redirect URLs.** Authentication, URL Configuration, Redirect URLs, add:
   * `http://localhost:*/**` and `http://127.0.0.1:*/**` (local web, any port)
   * `https://abbas357.github.io/cashflow/**` (GitHub Pages)
   * `com.finance.cashflow://login-callback`
   * `com.finance.cashflow.dev://login-callback`

   Set Site URL to `https://abbas357.github.io/cashflow/`.
6. **Point the app at it.** Paste the Project URL and the publishable (anon)
   key from Project Settings, API into `lib/core/config/cloud_config.dart`,
   or pass them when building:
   `--dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_KEY=<key>`.

Until step 6, the app runs exactly as before, fully offline; the Google
button explains that sign-in is not set up in that build.

## Sharing

People sign in with Google, so they are found by the address Google
verified (`0004_share_by_email_and_qr.sql`). In an account's **Share**
screen the owner picks **Can edit** or **View only**, then either:

* **Invites by email.** The Gmail address is saved as a pending
  `account_members` row (offline too; it uploads with everything else).
  When that person opens the app, `my_invitations()` finds it and the home
  screen shows it with **Accept** and **Decline**. Declined invitations
  show as Declined to the owner, who can invite again.
* **Shows a QR code.** `account_invites` holds a code for one account and
  role, valid for a day or until the owner stops it. It encodes
  `https://abbas357.github.io/cashflow/join/<code>`: the Android app scans
  it under **Sharing, Scan QR code**; any phone camera opens it in the web
  app. `invite_code_details()` says what it is for, and `join_with_code()`
  joins on **Accept**. Scanned while signed out, the code is kept and
  offered again right after Google sign-in.

After joining, the next sync notices an account it can see but does not
have, and downloads it whole (account, entries, history). People removed
from an account lose it from their devices on the next sync.

The menu's **Sharing** page (signed in only) lists invitations waiting for
you, accounts shared with you, and everyone you shared with: whether they
accepted, their role, and how many entries they made.

## Notifications

The **bell** next to the light/dark switch counts changes other people
made (added, edited or deleted an entry) as unread until opened or **Mark
all read**.

**Android: Firebase push, as in the HRM app.** After uploading entry
history to a shared account, the app calls the `notify-changes` Edge
Function (`supabase/functions/notify-changes`) with the ids. It pushes
"Abbas added Cash Out 500: Milk" through Firebase Cloud Messaging to every
other active member's phones (`push_devices`, migration
`0005_push_devices.sql`). Android shows it even when Cash Flow is closed;
tapping it opens the account. Each phone registers its Firebase token after
Google sign-in and removes it on sign-out or when notifications are turned
off in Settings.

**Web:** the browser shows a notification when a sync brings someone
else's change, while the page is open.

**Debt Tracker: telling the other person.** When a debt is recorded with
the email of someone who uses Cash Flow, the `notify-debts` Edge Function
(`supabase/functions/notify-debts`) pushes it to their phones: when it is
recorded, the day before it is due, on the day, and 1, 3, 7, 14 and 30 days
late, while money is still owed. Each is sent once (`debt_notices`, one row
per line and stage, readable only by the function), at most 3 a day from one
person and 6 in all, and the debt never appears in their app. The app asks
after uploading debt lines or a person with an email, and once a day on
sync, so a push can be late on a day the lender does not open Cash Flow.
The function answers the same whatever it found, so it cannot be used to
learn whether an email belongs to a user, and it never sends email. Turned
off in Settings, Tell the other person. **Send a reminder** on a person
works without any of this: it opens WhatsApp, a text message or the email
app with the message ready.

**Reminders to you** (`lib/services/reminders.dart`) need no server: on
Android they are scheduled on the phone and show with the app closed and
offline; on the web they show while the app is open, once a day per debt.

### Turning on Firebase push

1. **Firebase project.** At https://console.firebase.google.com, add a
   project (for example "Cash Flow"; Google Analytics is not needed).
2. **Android apps.** In the project, Add app, Android, twice:
   `com.finance.cash_flow` (Cash Flow) and `com.finance.cash_flow.dev`
   (Cash Flow Dev). After the second one, download `google-services.json`
   (it covers both) into `android/app/`. Builds apply the Google services
   plugin only when that file is there. It is git-ignored (the repo is
   public), so keep a copy with the signing key.
3. **Service account key.** Project settings, Service accounts, Generate new
   private key. Keep the downloaded JSON private.
4. **Give it to the Edge Function.** Supabase dashboard, Edge Functions,
   Secrets: add `FIREBASE_SERVICE_ACCOUNT` with the whole JSON file as the
   value. Then delete the downloaded file.
5. **Rebuild the APK** (`dart tool/build.dart`) and install it on both
   phones.

## Deleting an account

Google Play requires a way to delete an account from inside the app and a
public web address for it. Both are here.

* **In the app** (Android and web): **Settings, Delete account**, or the
  account popup at the bottom of the menu. It opens `/settings/delete-account`,
  which asks to type DELETE first.
* **On the web:** https://abbas357.github.io/cashflow/delete-account/ is plain
  HTML (`web/delete-account/index.html`) that says what is deleted and links to
  that page. This is the address to give in Play Console, under App content,
  Data safety. It is not the app's own page because GitHub Pages answers those
  addresses with its 404 file.

`delete_my_account()` (`0006_delete_account.sql`) runs in one transaction, so
it either all happens or none of it does. It removes the person from
`auth.users`, which takes their Google identity, sessions, profile, phones and
owned accounts (with entries, history, members and QR codes) with it, along
with invitations addressed to them.

Entries they added to accounts other people own stay in those books, and the
history there reads "Deleted user". The author columns keep the old random id,
which leads to nobody: devices store them as `NOT NULL`, so clearing them would
stop the other members' sync. Accounts they owned leave the other members'
devices on their next sync.

After the server agrees, the app removes everything on the device: books,
outbox, shared preferences (name, address, drafts, settings) and receipt photos.
If the server cannot be reached, nothing is removed. Copies on the person's
other devices stay until cleared there; those devices are signed out when their
session can no longer be refreshed.

## Web updates

GitHub Pages lets browsers keep files for 10 minutes. After each build,
`tool/web_cache_bust.dart` gives the scripts versioned addresses
(`main.dart.js?v=<commit>`, `canvaskit-<engine>/`), so a plain refresh
loads the new version. The parts of the app that are fetched when first
used go into `parts-<commit>/`: a page of another build gets "not found"
for them, never another build's file.

A service worker (`web/sw.js`, stamped with the build by the same tool)
keeps the app's files on the device, so a visit opens from disk and works
offline. That means the visit after a deploy starts on the build already
kept:

1. The browser sees that `sw.js` changed, and the new worker fetches the
   new `index.html` in the background. If the server still answers with
   the last build, it gives up and tries again on the next visit.
2. It takes over. The last build's files stay until the build after this
   one, because the page that is open still runs the last build and may
   ask for a part of it that it has not used yet; anything older is
   removed. The engine's files are kept from build to build, until a
   Flutter upgrade renames their folder.
3. The running app checks `build_id.txt` 20 seconds after starting, every
   few minutes, and when the tab comes back to the front, and offers
   **Reload** when a newer build is live. Reload waits for the new worker
   before loading the page again (`cashFlowReload` in `index.html`).

`build_id.txt`, `sw.js`, `auth-callback.html` and the plain pages
(`privacy/`, `delete-account/`) always come from the server. To switch the
service worker off for everyone, publish a `sw.js` that only unregisters
itself; the lines are at the top of `web/sw.js`.

## Receipts

Receipt photos are still stored on the device only. Uploading them to a
private Storage bucket per account, with the storage path in
`entries.attachment`, is a later step.
