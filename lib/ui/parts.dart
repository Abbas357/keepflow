import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter/widgets.dart';

import '../data/models/models.dart';
import '../services/files.dart';
import 'help/help_page.dart' deferred as help;
import 'help/how_to_use_page.dart' deferred as how_to;
import 'help/shortcuts_page.dart' deferred as shortcuts;
import 'legal/privacy_policy_page.dart' deferred as privacy;
import 'lock/lock_page.dart' deferred as lock;
import 'notes/file_viewer.dart' deferred as file_viewer;
import 'notes/history_page.dart' deferred as history;
import 'reminders/reminder_sheet.dart' deferred as reminder_sheet;
import 'sharing/activity_page.dart' deferred as activity;
import 'sharing/invite_qr.dart' deferred as invite_qr;
import 'settings/room_page.dart' deferred as room;
import 'sharing/invite_scan.dart' deferred as invite_scan;
import 'transfer/export_panel.dart' deferred as export_panel;
import 'transfer/transfer_page.dart' deferred as transfer;
import 'widgets/part.dart';

/// Every piece the web fetches when first used. Show one with `PartView`, or wait for it with `loadPart`, before calling its builder here.
final helpPart = Part(help.loadLibrary);
Widget helpPage() => help.HelpPage();

final howToPart = Part(how_to.loadLibrary);
Widget howToUsePage() => how_to.HowToUsePage();

final shortcutsPart = Part(shortcuts.loadLibrary);
Widget shortcutsPage() => shortcuts.ShortcutsPage();

final lockPart = Part(lock.loadLibrary);
Widget lockPage() => lock.LockPage();

final privacyPart = Part(privacy.loadLibrary);
Widget privacyPolicyPage() => privacy.PrivacyPolicyPage();

final inviteQrPart = Part(invite_qr.loadLibrary);
Widget inviteQrDialog(Account account, AccountRole role) => invite_qr.InviteQrDialog(account: account, role: role);

final inviteScanPart = Part(invite_scan.loadLibrary);
Widget inviteScanPage() => invite_scan.InviteScanPage();

final remindersPart = Part(reminder_sheet.loadLibrary);
Future<void> openReminders(BuildContext context, Note note, {String? blockId, Reminder? edit}) =>
    reminder_sheet.openReminderSheet(context, note, blockId: blockId, edit: edit);
Future<DateTime?> chooseMoment(BuildContext context, DateTime initial) => reminder_sheet.pickMoment(context, initial);
Future<TimeOfDay?> chooseClock(BuildContext context, TimeOfDay initial) => reminder_sheet.pickClock(context, initial);

final viewerPart = Part(file_viewer.loadLibrary);
Widget fileViewer(Files files, List<(NoteFile, String)> shown, int start) =>
    file_viewer.FileViewer(files: files, shown: shown, start: start);

final roomPart = Part(room.loadLibrary);
Widget roomPage() => room.RoomPage();

final historyPart = Part(history.loadLibrary);
Widget historyPage(String noteId) => history.HistoryPage(noteId: noteId);

final activityPart = Part(activity.loadLibrary);
Widget activityPage(String accountId) => activity.ActivityPage(accountId: accountId);

final transferPart = Part(transfer.loadLibrary);
Widget transferPage() => transfer.TransferPage();

final exportPart = Part(export_panel.loadLibrary);

/// A category with everything under it, or the notes in [ids], as a zip.
Future<void> openExport(BuildContext context, {Place? place, List<String>? ids, required String name}) async {
  if (!await loadPart(context, exportPart) || !context.mounted) return;
  await export_panel.exportMany(context, place: place, ids: ids, name: name);
}

/// One note as Markdown, plain text or PDF, or on paper.
Future<void> openNoteExport(BuildContext context, Note n) async {
  if (!await loadPart(context, exportPart) || !context.mounted) return;
  await export_panel.exportNote(context, n);
}

/// Phones and desktops have every part inside the app, so this takes no time there and nothing ever waits on a loader.
Future<void> warmParts() => Future.wait([
  for (final part in [
    helpPart,
    howToPart,
    shortcutsPart,
    privacyPart,
    inviteQrPart,
    inviteScanPart,
    remindersPart,
    viewerPart,
    roomPart,
    historyPart,
    activityPart,
    transferPart,
    exportPart,
  ])
    part.load(),
]);
