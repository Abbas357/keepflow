// Renders key screens to PNG: flutter test test/screenshots_test.dart --dart-define=SHOTS=<dir>. Skipped unless SHOTS is set.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart' show XFile;
import 'package:keepflow/app.dart';
import 'package:keepflow/core/config/brand.dart';
import 'package:keepflow/core/routing/app_router.dart';
import 'package:keepflow/core/theme/app_theme.dart';
import 'package:keepflow/data/db/app_database.dart';
import 'package:keepflow/data/files/file_store_io.dart';
import 'package:keepflow/data/models/models.dart';
import 'package:keepflow/data/repositories/app_repository.dart';
import 'package:keepflow/services/cloud_sync.dart';
import 'package:keepflow/services/file_cloud.dart';
import 'package:keepflow/services/files.dart';
import 'package:keepflow/services/picked_files.dart';
import 'package:keepflow/state/app_controller.dart';
import 'package:keepflow/state/marked_text.dart';
import 'package:keepflow/state/note_doc.dart';
import 'package:keepflow/state/note_order.dart';
import 'package:keepflow/state/reminder_times.dart';
import 'package:keepflow/state/settings_controller.dart';
import 'package:keepflow/state/transfer/zip.dart';
import 'package:keepflow/state/versions.dart';
import 'package:keepflow/ui/home/category_grid.dart';
import 'package:keepflow/ui/notes/note_card.dart';
import 'package:keepflow/ui/home/search_panel.dart';
import 'package:keepflow/ui/navigation/app_menu.dart';
import 'package:keepflow/ui/notes/note_editor.dart';
import 'package:keepflow/ui/parts.dart';
import 'package:keepflow/ui/reminders/reminder_sheet.dart';
import 'package:keepflow/ui/transfer/transfer_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _out = String.fromEnvironment('SHOTS');
// Where the pictures for Google Play go: --dart-define=STORE=docs/store/pictures (docs/store/listing.md).
const _store = String.fromEnvironment('STORE');
// For pictures a person will look at: --dart-define=SCALE=2 draws them twice as sharp.
const _scale = int.fromEnvironment('SCALE', defaultValue: 1);
// What a device set for large text (--dart-define=TEXT=2), or in Arabic (--dart-define=LOCALE=ar), shows.
const _text = int.fromEnvironment('TEXT', defaultValue: 1);
const _locale = String.fromEnvironment('LOCALE', defaultValue: 'en');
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
  _Cloud(super.app, super.settings);

  @override
  bool get available => true;
  @override
  bool get signedIn => false;
}

class _SignedIn extends _Cloud {
  _SignedIn(super.app, super.settings) {
    status = SyncState.synced;
    invitations = [_Invite('Family', 'Sara Ahmed')];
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

/// With [many] false only the starter category is there; with [fresh] the welcome has not been seen.
Future<(SettingsController, AppController)> _seed({
  bool dark = false,
  bool many = true,
  bool fresh = false,
  String person = 'Abbas Khan',
}) async {
  SharedPreferences.setMockInitialValues({
    'theme_mode': dark ? 'dark' : 'light',
    if (!fresh) ...{'profile_name': person, 'onboarded': true},
  });
  final settings = SettingsController(await SharedPreferences.getInstance());
  // A file of its own: an in-memory database would be shared by every scene.
  final db = await AppDatabase.openWith(
    databaseFactoryFfi,
    '${Directory.systemTemp.createTempSync('shots').path}/keepflow.db',
  );
  final app = AppController(AppRepository(db, Actor(settings.userId, settings.displayName)), settings);
  await app.load();
  if (!many) return (settings, app);

  const home = Place.home();
  final work = await app.addCategory(home, name: 'Work', icon: 'work', color: 'lagoon');
  final meetings = await app.addCategory(work, name: 'Meetings', icon: 'meeting', color: 'harbor');
  final weekly = await app.addCategory(meetings, name: 'Weekly', icon: 'calendar', color: 'iris');
  for (final (name, icon, color) in [('Monday standup', 'event', 'iris'), ('Planning', 'list', 'olive')]) {
    await app.addCategory(weekly, name: name, icon: icon, color: color);
  }
  await app.addCategory(meetings, name: 'With clients', icon: 'chat', color: 'amber');
  for (final (name, icon, color) in [
    ('Projects', 'folder', 'fern'),
    ('Clients', 'person', 'berry'),
    ('Ideas', 'idea', 'amber'),
    ('Reading', 'book', 'plum'),
  ]) {
    await app.addCategory(work, name: name, icon: icon, color: color);
  }
  final family = await app.addCategory(home, name: 'Family', icon: 'family', color: 'berry');
  await app.addCategory(family, name: 'School', icon: 'study', color: 'lagoon');
  for (final (name, icon, color) in [
    ('Recipes', 'recipe', 'ember'),
    ('Travel', 'travel', 'harbor'),
    ('Health', 'health', 'berry'),
    ('Garden', 'garden', 'olive'),
    ('Shopping lists', 'shopping', 'amber'),
    ('Books to read', 'book', 'plum'),
    ('Home repairs', 'tools', 'pebble'),
    ('Music', 'music', 'iris'),
  ]) {
    await app.addCategory(home, name: name, icon: icon, color: color);
  }
  // Family is shared with others: its tile wears the people badge.
  await db.update('accounts', {'is_shared': 1}, where: 'id = ?', whereArgs: [family.accountId]);
  await app.reload();
  return (settings, app);
}

/// A note as the editor writes it.
Future<Note> _note(AppController app, Place p, String title, List<String> lines, {String? color, bool pinned = false}) async {
  final doc = NoteDoc.fresh(
    id: AppRepository.newId(),
    accountId: p.accountId!,
    categoryId: p.categoryId,
    newId: AppRepository.newId,
  )..setTitle(title);
  if (lines.isNotEmpty) doc.paste(0, 0, 0, lines.join('\n'));
  await app.saveDoc(doc.takeSave()!);
  var n = (await app.notes.note(doc.id))!;
  if (color != null) await app.colorNote(n, color);
  if (pinned) await app.pinNote(n, true);
  return (await app.notes.note(doc.id))!;
}

/// A note of lines and items: "  [x] eggs" is a ticked item one level in, "Market" a line of text.
Future<Note> _list(AppController app, Place p, String title, List<String> lines, {String? color, String? mode}) async {
  final doc = NoteDoc.fresh(
    id: AppRepository.newId(),
    accountId: p.accountId!,
    categoryId: p.categoryId,
    newId: AppRepository.newId,
  )..setTitle(title);
  final box = RegExp(r'^( *)\[([ x])\] ');
  doc.paste(0, 0, 0, [for (final l in lines) l.replaceFirst(box, '')].join('\n'));
  for (final (i, l) in lines.indexed) {
    final m = box.firstMatch(l);
    if (m == null) continue;
    doc.blocks[i]
      ..kind = BlockKind.check
      ..indent = m.group(1)!.length ~/ 2
      ..checked = m.group(2) == 'x';
  }
  await app.saveDoc(doc.takeSave()!);
  var n = (await app.notes.note(doc.id))!;
  if (color != null) await app.colorNote(n, color);
  if (mode != null) await app.setCheckedMode(n, mode);
  return (await app.notes.note(doc.id))!;
}

/// Shopping lists holds lists: one mixed with text, one three levels deep, one for each way of showing ticks.
Future<Map<String, Object>> _lists(AppController app) async {
  final shop = Place.top(app.accounts.firstWhere((a) => a.name == 'Shopping lists').id);
  final mixed = await _list(app, shop, 'Saturday', [
    'Market first, then the hardware shop.',
    '[x] Milk',
    '[ ] Bread',
    '[x] Eggs',
    'Hardware',
    '[ ] Nails',
    '[x] Wood glue',
  ], color: 'amber');
  final levels = await _list(app, shop, 'Trip to Lahore', [
    '[ ] Pack',
    '  [ ] Clothes',
    '    [x] Shirts',
    '      [x] Two white ones',
    '      [x] The blue one',
    '    [ ] Socks',
    '  [ ] Charger',
    '[ ] Tickets',
    '  [x] Book the train',
    '  [ ] Seats by the window',
  ]);
  final lines = ['[x] Rice', '[ ] Lentils', '[x] Onions', '[ ] Tomatoes', '[ ] Yoghurt', '[x] Tea', '[ ] Sugar'];
  final bottom = await _list(app, shop, 'Groceries', lines, mode: CheckedMode.bottom, color: 'fern');
  await _list(app, shop, 'Pharmacy', ['[ ] Plasters', '[x] Vitamin D', '[ ] Sun cream'], mode: CheckedMode.hide);
  await _list(app, shop, 'For the party', ['Saturday at seven', '[x] Balloons', '[x] Candles', '[x] Cake']);
  await _note(app, shop, 'Gift ideas', ['A good pen for Sara', 'Tea set']);
  return {'shop': shop, 'mixed': mixed, 'levels': levels, 'bottom': bottom};
}

/// Family, shared with Sara, holds notes with reminders of every sort: missed, today, coming, for everyone, done.
Future<Map<String, Object>> _reminders(AppController app, {bool urdu = true}) async {
  final family = Place.top(app.accounts.firstWhere((a) => a.name == 'Family').id);
  await app.repo.db.insert('account_members', {
    'id': 'sara',
    'account_id': family.accountId,
    'user_id': 'sara',
    'display_name': 'Sara Ahmed',
    'role': 'editor',
    'joined_at': isoNow(),
  });
  final now = DateTime.now();
  DateTime on(int days, int hour) => DateTime(now.year, now.month, now.day + days, hour);
  Future<void> remind(Note n, DateTime at, {Repeat? repeat, String? line, bool everyone = false}) => app.addReminder(
    accountId: n.accountId,
    noteId: n.id,
    blockId: line,
    time: ReminderTime(at, repeat: repeat),
    everyone: everyone,
  );
  final trip = await _list(app, family, 'Trip to Lahore', ['[ ] Book the train', '[ ] Passports', '[x] Ask for leave'], color: 'harbor');
  final line = (await app.notes.blocks(trip.id)).first.id;
  await remind(trip, on(-1, 9));
  await remind(trip, on(3, 18), everyone: true);
  await remind(trip, on(6, 8), repeat: Repeat.monthly(on(6, 8).day));
  await remind(trip, on(1, 8), line: line);
  final bins = await _note(app, family, 'Bins out', ['Green one this week'], color: 'fern');
  await remind(bins, on(-2, 20), repeat: Repeat.weekly([1, 4]), everyone: true);
  final call = await _note(app, family, 'Call the school', ['Ask about the trip']);
  await remind(call, now.add(const Duration(minutes: 1)));
  // The pictures for Google Play have no font for Urdu: they would show boxes.
  final water = urdu
      ? await _note(app, family, 'پودوں کو پانی', ['صحن اور چھت'])
      : await _note(app, family, 'Water the plants', ['The yard and the roof']);
  await remind(water, on(2, 7), repeat: Repeat.daily);
  final gift = await _note(app, family, 'Gift for Ahmed', ['A good pen']);
  await remind(gift, on(-3, 9));
  final done = (await app.reminders.ofNote(gift.id)).single.reminder;
  await app.doneReminder(done.id);
  return {'family': family, 'trip': trip, 'line': line};
}

/// Ideas holds a note with every kind of line and mark, beside a plain one and a list.
Future<Map<String, Object>> _formatting(AppController app) async {
  final work = Place.top(app.accounts.firstWhere((a) => a.name == 'Work').id);
  final c = app.tree.children(work).firstWhere((c) => c.name == 'Ideas');
  final ideas = Place.sub(c.accountId, c.id);
  final doc = NoteDoc.fresh(
    id: AppRepository.newId(),
    accountId: ideas.accountId!,
    categoryId: ideas.categoryId,
    newId: AppRepository.newId,
  )..setTitle('Launch plan');
  final lines = [
    (BlockKind.h1, 0, 'Goals'),
    (BlockKind.text, 0, 'Ship the new app by the end of March, and keep it simple.'),
    (BlockKind.h2, 0, 'Before we start'),
    (BlockKind.text, 0, 'Read the brief, and the notes on www.example.com/launch first.'),
    (BlockKind.bullet, 0, 'Design'),
    (BlockKind.bullet, 1, 'Colours'),
    (BlockKind.bullet, 1, 'Icons for every screen'),
    (BlockKind.bullet, 0, 'Build'),
    (BlockKind.number, 0, 'Write the plan'),
    (BlockKind.number, 1, 'Ask Sara'),
    (BlockKind.number, 1, 'Check the budget'),
    (BlockKind.number, 0, 'Start work'),
    (BlockKind.text, 0, 'Old idea: a paid plan. Underlined words stand out.'),
    (BlockKind.check, 0, 'Call the printer'),
    (BlockKind.check, 0, 'Book the room'),
  ];
  doc.paste(0, 0, 0, [for (final l in lines) l.$3].join('\n'));
  for (final (k, l) in lines.indexed) {
    doc.blocks[k]
      ..kind = l.$1
      ..indent = l.$2
      ..checked = k == 14;
  }
  void mark(int k, String words, String kind, [String? url]) {
    final m = doc.blocks[k].marked;
    final at = m.text.indexOf(words);
    doc.setMarked(k, m.add(kind, at, at + words.length, url));
  }

  mark(1, 'end of March', MarkKind.bold);
  mark(1, 'keep it simple', MarkKind.italic);
  mark(3, 'the brief', MarkKind.link, 'https://example.com/brief');
  mark(12, 'a paid plan', MarkKind.strike);
  mark(12, 'Underlined', MarkKind.underline);
  mark(13, 'printer', MarkKind.bold);
  await app.saveDoc(doc.takeSave()!);
  final plan = (await app.notes.note(doc.id))!;
  await app.pinNote(plan, true);
  await _note(app, ideas, 'Plain one', ['A line with no marks', 'And another']);
  return {'ideas': ideas, 'plan': plan};
}

/// Work holds notes of every kind; Reading holds 250, for the pages.
Future<Map<String, Object>> _notes(AppController app) async {
  final work = Place.top(app.accounts.firstWhere((a) => a.name == 'Work').id);
  Place sub(Place p, String name) {
    final c = app.tree.children(p).firstWhere((c) => c.name == name);
    return Place.sub(c.accountId, c.id);
  }

  final meetings = sub(work, 'Meetings');
  final reading = sub(work, 'Reading');
  final open = await _note(app, work, 'Quarter plan', [
    'Hire two people for support',
    'Move the office before June',
    'Budget review with Sara on Thursday',
    'Ask the bank about the new account',
  ], pinned: true, color: 'amber');
  await _note(app, work, 'Passwords to change', ['Email', 'Bank', 'The shared drive'], pinned: true);
  await _note(app, work, 'Lunch places', ['Green bowl', 'The corner cafe', 'Noodle bar on Main Street'], color: 'fern');
  await _note(app, work, 'Call back', ['Ahmed about the invoice', 'The landlord'], color: 'harbor');
  await _note(app, work, 'Desk', ['A lamp', 'A second screen', 'Cable tray']);
  await _note(app, work, '', ['Ask about the parking card before Friday']);
  await _note(app, work, 'Training', ['First aid course in March', 'Book the room'], color: 'plum');
  for (var i = 0; i < 4; i++) {
    await _note(app, meetings, 'Minutes ${i + 1}', ['Present: everyone', 'Next time: the budget']);
  }
  final archived = [
    await _note(app, work, 'Old supplier list', ['Paper Co', 'Ink and more'], color: 'pebble'),
    await _note(app, meetings, 'Last year\'s goals', ['Grow by a third', 'Open a second shop']),
  ];
  for (final n in archived) {
    await app.archiveNote(n, true);
  }
  final db = app.repo.db;
  final batch = db.batch();
  final now = isoNow();
  for (var i = 1; i <= 250; i++) {
    final id = AppRepository.newId();
    batch.insert('notes', {
      'id': id,
      'account_id': reading.accountId,
      'category_id': reading.categoryId,
      'title': 'Book $i',
      'position': i.toDouble(),
      'edited_at': now,
      'created_at': now,
      'updated_at': now,
    });
    batch.insert('note_blocks', {
      'id': AppRepository.newId(),
      'account_id': reading.accountId,
      'note_id': id,
      'text': 'Chapter notes for book $i',
      'position': 1,
      'created_at': now,
      'updated_at': now,
    });
  }
  await batch.commit(noResult: true);
  await app.notesChanged();
  return {'work': work, 'meetings': meetings, 'reading': reading, 'open': open};
}

/// A picture of hills under a sky, [tone] degrees round the wheel from the first.
Uint8List _hills(int width, int height, double tone) {
  final p = img.Image(width: width, height: height);
  img.Color at(double hue, double s, double l) {
    final c = HSLColor.fromAHSL(1, (hue + tone) % 360, s, l).toColor();
    return img.ColorRgb8((c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round());
  }

  img.fill(p, color: at(205, 0.55, 0.78));
  img.fillCircle(p, x: width * 3 ~/ 4, y: height ~/ 4, radius: height ~/ 9, color: at(48, 0.9, 0.8));
  for (final (k, l) in [(0, 0.55), (1, 0.42), (2, 0.3)]) {
    final colour = at(150.0 - k * 8, 0.35, l);
    for (var x = 0; x < width; x++) {
      final wave = math.sin(x / width * (5 + k * 2) + k * 1.7) * height * 0.09;
      final top = (height * (0.48 + k * 0.15) + wave).round();
      img.drawLine(p, x1: x, y1: top, x2: x, y2: height - 1, color: colour);
    }
  }
  return img.encodeJpg(p);
}

/// Nothing gets through: what waits to upload goes on waiting.
class _NoCloud implements FileCloud {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<Uint8List>.error(const SocketException('offline'));
}

/// Travel holds a note with pictures, a video and files between its lines; one file still waits to upload.
Future<(Files, Map<String, Object>)> _filesIn(AppController app) async {
  await app.settings.setCloudUser(app.settings.userId);
  final files = Files(
    app,
    store: () async => FolderFileStore(Directory.systemTemp.createTempSync('shots_files')),
  );
  await files.start();
  final travel = Place.top(app.accounts.firstWhere((a) => a.name == 'Travel').id);
  Future<void> add(Note n, String after, String name, Uint8List bytes, {String caption = '', bool up = true, int? ms}) async {
    final block = AppRepository.newId();
    final f = await files.keep(
      await Files.prepareBytes(bytes, name: name),
      accountId: n.accountId,
      noteId: n.id,
      blockId: block,
    );
    await app.changeNote(n.id, (d) {
      final i = d.blocks.indexWhere((b) => b.text == after);
      d.setText(d.insertAttached(i, after.length, id: block, kind: f.kind), caption);
    });
    if (ms != null) await app.notes.files.setFacts(f.id, width: 1920, height: 1080, durationMs: ms);
    if (up) await app.notes.files.setUploaded([f.id], DateTime.now());
  }

  final trip = await _note(app, travel, 'Four days in the hills', [
    'We leave on Friday at six. This is the view from the first stop:',
    'The road up, filmed last year:',
    'What it costs is in here, with the tickets:',
    'Bring warm clothes.',
  ]);
  await add(trip, 'What it costs is in here, with the tickets:', 'Tickets.pdf', Uint8List(840 * 1024), up: false);
  await add(trip, 'What it costs is in here, with the tickets:', 'Costs.xlsx', Uint8List(96 * 1024));
  await add(trip, 'The road up, filmed last year:', 'The road up.mp4', Uint8List(31 * 1024 * 1024), ms: 74000);
  await add(
    trip,
    'We leave on Friday at six. This is the view from the first stop:',
    'View.jpg',
    _hills(1600, 1000, 0),
    caption: 'The valley from the first stop',
  );
  final walk = await _note(app, travel, 'Walks nearby', ['The lake', 'The old fort']);
  await add(walk, 'The lake', 'Lake.jpg', _hills(1200, 800, 40));
  await add(walk, 'The old fort', 'Fort.jpg', _hills(1000, 1000, 200));
  await _note(app, travel, 'Packing', ['Boots', 'Rain coat', 'A torch'], color: 'amber');
  final papers = await _note(app, travel, 'Papers', ['Passport and insurance'], color: 'harbor', pinned: true);
  await add(papers, 'Passport and insurance', 'Insurance.pdf', Uint8List(2300 * 1024));
  await files.online(_NoCloud());
  await Future<void>.delayed(const Duration(milliseconds: 200));
  return (files, {'travel': travel, 'trip': trip, 'walk': walk});
}

/// A note of the shared category with a history: edits by two people, a conflict and a version put back; and
/// what was done in the category, for its Activity page.
Future<(Place, Note)> _history(AppController app) async {
  final family = Place.top(app.accounts.firstWhere((a) => a.name == 'Family').id);
  final db = app.repo.db;
  final me = app.settings.userId;
  await db.insert('account_members', {
    'id': 'm-sara',
    'account_id': family.accountId,
    'user_id': 'sara',
    'display_name': 'Sara Ahmed',
    'email': 'sara@example.com',
    'role': 'editor',
    'status': 'active',
    'joined_at': isoNow(),
  });
  final note = await _note(app, family, 'Trip to the lake', [
    'We leave on Friday at six.',
    'Bring warm clothes and the blue tent.',
    'Sara books the boat.',
    'Food for two days',
    'Call the lodge about the keys',
  ]);
  final school = await _note(app, family, 'School forms', ['Sign by Monday']);
  final b = [for (final x in await app.notes.blocks(note.id)) x.id];
  final now = DateTime.now();
  Future<void> version(Duration ago, String by, String reason, String title, List<VersionLine> lines) => db.insert(
    'note_versions',
    {
      'id': AppRepository.newId(),
      'account_id': family.accountId,
      'note_id': note.id,
      'made_at': toIso(now.subtract(ago)),
      'made_by': by,
      'reason': reason,
      'title': title,
      'content': VersionLine.encode(lines),
      'created_at': isoNow(),
      'updated_at': isoNow(),
    },
  );
  VersionLine l(int k, String text) => VersionLine(id: b[k], text: text);
  await version(const Duration(days: 2, hours: 3), 'sara', VersionReason.edit, 'Lake trip', [
    l(0, 'We leave on Saturday at eight.'),
    l(1, 'Bring warm clothes.'),
    const VersionLine(id: 'gone-1', text: 'Ask Omar about his car'),
    const VersionLine(id: 'gone-2', kind: BlockKind.check, checked: true, text: 'Book the lodge'),
    l(2, 'Sara books the boat.'),
  ]);
  await version(const Duration(days: 1, hours: 1), me, VersionReason.edit, 'Trip to the lake', [
    l(0, 'We leave on Friday at six.'),
    l(1, 'Bring warm clothes and the tent.'),
    l(2, 'Sara books the boat.'),
    l(3, 'Food for two days'),
  ]);
  await version(const Duration(hours: 3), 'sara', VersionReason.conflict, 'Trip to the lake', [
    l(0, 'We leave on Friday at six.'),
    l(1, 'Bring warm clothes and the green tent, it is bigger.'),
    l(2, 'Sara books the boat.'),
    l(3, 'Food for two days'),
    l(4, 'Call the lodge about the keys'),
  ]);
  await version(const Duration(minutes: 40), me, VersionReason.restore, 'Trip to the lake', [
    l(0, 'We leave on Friday at six.'),
    l(1, 'Bring warm clothes and the blue tent.'),
    l(2, 'Sara books the boat.'),
    l(3, 'Food for three days'),
    l(4, 'Call the lodge about the keys'),
  ]);
  final sub = app.tree.children(family).first;
  for (final (ago, by, verb, noteId, category) in <(Duration, String, String, String?, String?)>[
    (const Duration(days: 2, hours: 5), 'sara', 'made', note.id, null),
    (const Duration(days: 2, hours: 3), 'sara', 'changed', note.id, null),
    (const Duration(days: 1, hours: 6), me, 'made', null, sub.id),
    (const Duration(days: 1, hours: 1), me, 'changed', note.id, null),
    (const Duration(hours: 5), 'sara', 'made', school.id, null),
    (const Duration(hours: 4), 'sara', 'moved', school.id, sub.id),
    (const Duration(hours: 2), me, 'archived', school.id, null),
    (const Duration(hours: 1, minutes: 50), me, 'unarchived', school.id, null),
    (const Duration(minutes: 40), me, 'put_back', note.id, null),
    (const Duration(minutes: 12), 'sara', 'purged', 'a-note-that-is-gone', null),
  ]) {
    await db.insert('activity', {
      'id': AppRepository.newId(),
      'account_id': family.accountId,
      'note_id': noteId,
      'category_id': category,
      'verb': verb,
      'made_at': toIso(now.subtract(ago)),
      'made_by': by,
      'created_at': isoNow(),
      'updated_at': isoNow(),
    });
  }
  await app.notesChanged();
  return (family, note);
}

/// Family is shared with Sara, who changed two of its notes; Club is Sara's, to look at only.
Future<Map<String, Object>> _together(AppController app) async {
  final made = await _reminders(app);
  final family = made['family']! as Place;
  final c = app.tree.children(family).single;
  final school = Place.sub(c.accountId, c.id);
  final play = await _note(app, school, 'School play', ['Costume by Friday', 'Bring the green hat', 'Hall opens at six'], color: 'olive');
  final club = await app.addCategory(const Place.home(), name: 'Book club', icon: 'book', color: 'iris');
  final deep = await app.addCategory(club, name: 'Next books', icon: 'list', color: 'amber');
  final read = await _list(app, club, 'March meeting', ['Chapters one to five', '[ ] Bring tea', '[x] Book the room']);
  await _note(app, deep, 'Ideas for April', ['A short one this time']);
  final work = Place.top(app.accounts.firstWhere((a) => a.name == 'Work').id);
  await _note(app, work, 'Budget', ['Ask for the new numbers'], pinned: true);
  final db = app.repo.db;
  await db.insert('account_members', {
    'id': 'sara2',
    'account_id': club.accountId,
    'user_id': 'sara',
    'display_name': 'Sara Ahmed',
    'role': 'owner',
    'joined_at': isoNow(),
  });
  await db.update('accounts', {'role': 'viewer', 'owner_id': 'sara'}, where: 'id = ?', whereArgs: [club.accountId]);
  for (final n in [play, read, made['trip']! as Note]) {
    await db.update('notes', {'edited_by': 'sara', 'edited_at': isoNow()}, where: 'id = ?', whereArgs: [n.id]);
  }
  await app.reload();
  return {...made, 'school': school, 'play': play, 'club': club, 'read': read, 'work': work};
}

final _frame = GlobalKey();

/// A made up file of Google Takeout.
Future<PickedFiles> _takeoutFile() async {
  final out = BytesBuilder();
  final zip = ZipWriter((b) async => out.add(b));
  Future<void> put(String name, List<int> bytes) =>
      zip.add('Takeout/Keep/$name', [Uint8List.fromList(bytes)], pack: true);
  Future<void> note(String title, Map<String, Object?> more) => put(
    '$title.json',
    utf8.encode(
      jsonEncode({
        'color': 'DEFAULT',
        'isTrashed': false,
        'isPinned': false,
        'isArchived': false,
        'title': title,
        'createdTimestampUsec': 1600000000000000,
        'userEditedTimestampUsec': 1700000000000000,
        ...more,
      }),
    ),
  );
  List<Map<String, String>> labels(List<String> l) => [
    for (final n in l) {'name': n},
  ];
  await note('Paint for the hall', {
    'textContent': 'Two tins of green',
    'labels': labels(['House']),
  });
  await note('Weekend', {
    'listContent': [
      {'text': 'Bread', 'isChecked': true},
      {'text': 'Fix the gate', 'isChecked': false},
    ],
    'labels': labels(['House', 'Garden']),
  });
  await note('Door code', {'textContent': 'Ask Sara', 'isPinned': true, 'color': 'YELLOW'});
  await note('Old plan', {
    'textContent': 'From last year',
    'isArchived': true,
    'labels': labels(['Ideas']),
  });
  await note('Thrown away', {'textContent': 'Nothing', 'isTrashed': true});
  await note('Lake', {
    'textContent': 'The walk round the lake',
    'labels': labels(['Travel']),
    'attachments': [
      {'filePath': 'lake.jpg', 'mimetype': 'image/jpeg'},
    ],
  });
  await note('Books', {
    'textContent': 'https://example.com',
    'labels': labels(['Reading list']),
  });
  await note('Recipe', {
    'textContent': 'Rice and lentils',
    'labels': labels(['Kitchen']),
  });
  await put('lake.jpg', img.encodeJpg(img.Image(width: 60, height: 40)));
  await zip.finish();
  return PickedFiles.open([
    XFile(
      (await File('${Directory.systemTemp.createTempSync('shots').path}/takeout.zip').writeAsBytes(out.toBytes())).path,
    ),
  ]);
}

Widget _app(SettingsController s, AppController a, {Widget? home, CloudSync? cloud, Files? files, String at = '/'}) =>
    RepaintBoundary(
      key: _frame,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: s),
          ChangeNotifierProvider.value(value: a),
          if (cloud != null) ChangeNotifierProvider<CloudSync>.value(value: cloud),
          if (files != null) ChangeNotifierProvider<Files>.value(value: files),
        ],
        child: home == null
            ? KeepFlowApp(initialLocation: at)
            : Builder(
                builder: (context) => MaterialApp(
                  debugShowCheckedModeBanner: false,
                  theme: AppTheme.lightTheme,
                  darkTheme: AppTheme.darkTheme,
                  themeMode: s.themeMode,
                  home: home,
                ),
              ),
      ),
    );

/// A category's tile: the tree in the menu names the same categories.
Finder _tile(String name) => find.descendant(of: find.byType(CategoryGrid), matching: find.text(name));

/// The list that [inside] is in, found again once that has scrolled away.
Finder _scrolls(Finder inside) {
  final list = find.ancestor(of: inside, matching: find.byType(Scrollable)).evaluate().first;
  return find.byElementPredicate((e) => e == list);
}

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

  final sizes = {'phone': const Size(412, 900), 'desktop': const Size(1440, 900)};

  /// Runs [body] at each size in light and dark; a desktop size is a computer, not a big Android tablet.
  void scene(String name, Future<void> Function(WidgetTester tester, String tag, bool phone, bool dark) body) {
    for (final dark in [false, true]) {
      for (final entry in sizes.entries) {
        final tag = '${entry.key}_${dark ? 'dark' : 'light'}';
        testWidgets('$name $tag', (tester) async {
          await _loadFonts();
          debugDisableShadows = false;
          final phone = entry.key == 'phone';
          if (!phone) debugDefaultTargetPlatformOverride = TargetPlatform.linux;
          tester.view.physicalSize = entry.value;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          tester.platformDispatcher.textScaleFactorTestValue = _text.toDouble();
          tester.platformDispatcher.localesTestValue = [const Locale(_locale)];
          addTearDown(tester.platformDispatcher.clearAllTestValues);
          await body(tester, tag, phone, dark);
          debugDefaultTargetPlatformOverride = null;
          debugDisableShadows = true;
        }, skip: _out.isEmpty);
      }
    }
  }

  void go(WidgetTester tester, String path) => GoRouter.of(tester.element(find.byType(Scaffold).first)).go(path);

  scene('home one', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark, many: false)))!;
    await tester.pumpWidget(_app(s, a));
    await _shot(tester, 'home_one_$tag');
  });

  scene('home', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark)))!;
    await tester.pumpWidget(_app(s, a, cloud: _SignedIn(a, s)));
    await _shot(tester, 'home_many_$tag');

    if (phone) await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'meet');
    await _shot(tester, 'home_search_$tag');
    go(tester, '/');
    await tester.pumpAndSettle();
    if (phone) {
      await tester.tap(find.byTooltip('Close search'));
    } else {
      await tester.tap(find.byTooltip('Close search (Esc)'));
    }
    await tester.pumpAndSettle();

    // A tile's menu: a long press on a phone, a right click on a computer.
    if (phone) {
      await tester.longPress(_tile('Work'));
    } else {
      await tester.tap(_tile('Work'), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    }
    await _shot(tester, 'tile_menu_$tag');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add category'));
    await _shot(tester, 'category_sheet_$tag');
    await tester.enterText(find.byType(TextField).last, 'Work');
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    await _shot(tester, 'category_sheet_${tag}_taken');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(_tile('Work'));
    await _shot(tester, 'category_$tag');
    await tester.tap(_tile('Meetings'));
    await tester.pumpAndSettle();
    await tester.tap(_tile('Weekly'));
    await _shot(tester, 'category_deep_$tag');
    await tester.tap(_tile('Monday standup'));
    await _shot(tester, 'category_empty_$tag');

    go(tester, '/');
    await tester.pumpAndSettle();
    if (phone) {
      await tester.tap(find.byTooltip('Menu'));
      await _shot(tester, 'menu_$tag');
      await tester.tap(find.byTooltip('Close menu'));
      await tester.pumpAndSettle();
    }
    for (final (path, name) in [
      ('/sharing', 'sharing'),
      ('/notifications', 'notifications'),
      ('/settings', 'settings'),
      ('/backup', 'backup'),
      ('/help', 'help'),
      ('/how-to-use', 'how_to_use'),
    ]) {
      go(tester, path);
      await _shot(tester, '${name}_$tag');
    }
    final family = a.accounts.firstWhere((x) => x.name == 'Family');
    go(tester, '/');
    await tester.pumpAndSettle();
    if (phone) {
      await tester.longPress(_tile('Family'));
    } else {
      await tester.tap(_tile('Family'), buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await _shot(tester, 'sharing_category_$tag');
    expect(family.isShared, isTrue);
  });

  scene('notes', (tester, tag, phone, dark) async {
    final (s, a, places) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      return (s, a, await _notes(a));
    }))!;
    final work = places['work']! as Place;
    final meetings = places['meetings']! as Place;
    final reading = places['reading']! as Place;
    final open = places['open']! as Note;
    await tester.pumpWidget(_app(s, a, at: Routes.place(work)));
    await _shot(tester, 'notes_category_$tag');

    go(tester, Routes.place(reading, page: 2));
    await _shot(tester, 'notes_page2_$tag');

    go(tester, Routes.place(work, note: open.id));
    await _shot(tester, 'note_open_$tag');
    await tester.tap(find.byTooltip(RegExp('^Colour')));
    await _shot(tester, 'note_colours_$tag');
    await tester.tap(find.byTooltip('Amber'));
    await _shot(tester, 'note_open_${tag}_after');
    if (phone) {
      await tester.tap(find.byTooltip('More'));
      await _shot(tester, 'note_more_$tag');
      await tester.tap(find.text('Move to'));
    } else {
      await tester.tap(find.byTooltip(RegExp('^Move to')));
    }
    await _shot(tester, 'note_move_$tag');
    await tester.tap(find.text('Cancel'));
    await _shot(tester, 'note_open_${tag}_back');

    go(tester, Routes.place(work));
    await _shot(tester, 'notes_category_${tag}_closed');
    if (phone) await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'budget');
    await _shot(tester, 'notes_search_$tag');

    go(tester, Routes.archive);
    await _shot(tester, 'archive_$tag');

    await tester.runAsync(() async {
      await a.trash(meetings);
      final n = (await a.notes.inPlace(work)).items.firstWhere((i) => i.note.title == 'Desk').note;
      await a.trashNote(n);
    });
    go(tester, Routes.trash);
    await _shot(tester, 'trash_$tag');
  });

  scene('lists', (tester, tag, phone, dark) async {
    final (s, a, made) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      return (s, a, await _lists(a));
    }))!;
    final shop = made['shop']! as Place;
    final bottom = made['bottom']! as Note;
    await tester.pumpWidget(_app(s, a, at: Routes.place(shop)));
    await _shot(tester, 'lists_cards_$tag');

    go(tester, Routes.place(shop, note: (made['mixed']! as Note).id));
    await _shot(tester, 'list_mixed_$tag');
    go(tester, Routes.place(shop, note: (made['levels']! as Note).id));
    await _shot(tester, 'list_levels_$tag');

    go(tester, Routes.place(shop, note: bottom.id));
    await _shot(tester, 'list_bottom_$tag');
    await tester.tap(find.text('Ticked'));
    await _shot(tester, 'list_bottom_${tag}_folded');
    await tester.tap(find.byTooltip('List options'));
    await _shot(tester, 'list_menu_$tag');
    await tester.tap(find.text('Hide'), warnIfMissed: false);
    await _shot(tester, 'list_hide_$tag');
    await tester.tap(find.byTooltip('List options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Stay in place'), warnIfMissed: false);
    await _shot(tester, 'list_stay_$tag');

    // A new list: its first line is an item.
    go(tester, Routes.place(shop));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(RegExp('^New list')));
    await _shot(tester, 'list_new_$tag');
  });

  scene('reminders', (tester, tag, phone, dark) async {
    final (s, a, made) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      return (s, a, await _reminders(a));
    }))!;
    final family = made['family']! as Place;
    final trip = made['trip']! as Note;
    await tester.pumpWidget(_app(s, a, at: Routes.place(family)));
    await _shot(tester, 'reminders_cards_$tag');
    go(tester, Routes.reminders);
    await _shot(tester, 'reminders_page_$tag');
    // As a tap on a notice opens it: at its line.
    go(tester, Routes.reminder(trip.id, made['line']! as String));
    await tester.pump();
    await _shot(tester, 'reminders_note_$tag');
    await tester.tap(find.byTooltip('Reminders (Alt+R)'));
    await _shot(tester, 'reminders_sheet_$tag');
    await tester.scrollUntilVisible(
      find.text('Date, time and repeat'),
      120,
      scrollable: find.descendant(of: find.byType(ReminderSheet), matching: find.byType(Scrollable)).first,
    );
    await tester.tap(find.text('Date, time and repeat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Does not repeat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Every week').last);
    await _shot(tester, 'reminders_form_$tag');
  });

  scene('files', (tester, tag, phone, dark) async {
    final (s, a, files, made) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      final (files, made) = await _filesIn(a);
      return (s, a, files, made);
    }))!;
    final travel = made['travel']! as Place;
    // Pictures are read and decoded outside the test's fake clock.
    Future<void> shown() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      }
    }

    await tester.pumpWidget(_app(s, a, files: files, cloud: _SignedIn(a, s), at: Routes.place(travel)));
    await shown();
    await _shot(tester, 'files_cards_$tag');
    go(tester, Routes.place(travel, note: (made['trip']! as Note).id));
    await shown();
    await _shot(tester, 'files_note_$tag');
    await tester.tap(find.byTooltip('Add a picture, a video or a file'));
    await _shot(tester, 'files_add_$tag');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Tickets.pdf'), 200, scrollable: find.descendant(of: find.byType(NoteEditor), matching: find.byType(Scrollable)).first);
    await _shot(tester, 'files_note_end_$tag');
    go(tester, Routes.place(travel, note: (made['walk']! as Note).id));
    await shown();
    await _shot(tester, 'files_two_$tag');
    await tester.tap(find.bySemanticsLabel('Picture, open').first);
    await shown();
    await _shot(tester, 'files_viewer_$tag');
    await tester.tap(find.byTooltip('Close (Esc)').last);
    await tester.pumpAndSettle();
    go(tester, Routes.room);
    await _shot(tester, 'files_room_$tag');
    files.dispose();
  });

  scene('transfer', (tester, tag, phone, dark) async {
    final (s, a, files, made, picked) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      final (files, made) = await _filesIn(a);
      return (s, a, files, made, await _takeoutFile());
    }))!;
    final travel = made['travel']! as Place;
    final temp = Directory.systemTemp.createTempSync('shots').path;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => temp,
    );
    // Files are read and written outside the test's fake clock.
    Future<void> shown() async {
      for (var i = 0; i < 12 || (i < 120 && a.transfer.running); i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      }
    }

    await tester.pumpWidget(_app(s, a, cloud: _SignedIn(a, s), files: files, at: Routes.transfer));
    await shown();
    await _shot(tester, 'transfer_$tag');
    go(tester, Routes.backup);
    await _shot(tester, 'transfer_backup_$tag');
    go(tester, Routes.place(travel, note: (made['walk']! as Note).id));
    await shown();
    await tester.tap(find.byTooltip('More').last);
    await _shot(tester, 'transfer_menu_$tag');
    await tester.ensureVisible(find.text('Export or print'));
    await tester.tap(find.text('Export or print'));
    await shown();
    await _shot(tester, 'transfer_note_$tag');
    await tester.tap(find.text('Markdown'));
    await shown();
    await _shot(tester, 'transfer_made_$tag');
    await tester.tap(find.text(phone ? 'Done' : 'Close'));
    await tester.pumpAndSettle();
    final going = Completer<void>();
    unawaited(
      a.transfer.start('Import', 1840, (step, _) async {
        step(612);
        await going.future;
        return 0;
      }),
    );
    await tester.pump(const Duration(seconds: 1));
    await _shot(tester, 'transfer_strip_$tag', settle: false);
    go(tester, Routes.transfer);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await _shot(tester, 'transfer_running_$tag', settle: false);
    going.complete();
    await shown();
    await tester.pumpAndSettle();
    a.transfer.close();

    await tester.pumpWidget(
      _app(
        s,
        a,
        cloud: _SignedIn(a, s),
        files: files,
        home: TransferPage(start: picked),
      ),
    );
    for (var i = 0; i < 40 && find.textContaining('Import 7').evaluate().isEmpty; i++) {
      await shown();
    }
    await _shot(tester, 'transfer_preview_$tag');
    await tester.ensureVisible(find.textContaining('Import 7'));
    await tester.tap(find.textContaining('Import 7'));
    await shown();
    await _shot(tester, 'transfer_ended_$tag');
    files.dispose();
  });

  scene('history', (tester, tag, phone, dark) async {
    final (s, a, family, note) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      final (family, note) = await _history(a);
      return (s, a, family, note);
    }))!;
    // The database answers outside the test's fake clock.
    Future<void> shown() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      }
    }

    await tester.pumpWidget(_app(s, a, cloud: _SignedIn(a, s), at: Routes.place(family, note: note.id)));
    await shown();
    await tester.enterText(find.widgetWithText(TextField, 'Food for two days'), 'Food for two days, and tea');
    await _shot(tester, 'history_undo_$tag');
    await tester.tap(find.byTooltip('More'));
    await shown();
    await _shot(tester, 'history_menu_$tag');
    await tester.tap(find.textContaining('History').last);
    await _shot(tester, 'history_list_$tag');
    if (phone) {
      await tester.tap(find.textContaining('Before your change').last);
      await _shot(tester, 'history_version_$tag');
      await tester.pageBack();
      await shown();
    }
    await tester.tap(find.textContaining('Before a change by Sara Ahmed'));
    await _shot(tester, 'history_changes_$tag');
    await tester.tap(find.byType(Switch));
    await _shot(tester, 'history_plain_$tag');
    await tester.tap(find.byType(Switch));
    await shown();
    if (phone) {
      await tester.pageBack();
      await shown();
    }
    await tester.tap(find.textContaining('which lost to a later change').first);
    await _shot(tester, 'history_conflict_$tag');
    if (phone) {
      await tester.pageBack();
      await shown();
    }
    await tester.pageBack();
    await shown();
    go(tester, Routes.place(family));
    await shown();
    await tester.tap(find.byTooltip('Category options'));
    await _shot(tester, 'history_category_menu_$tag');
    await tester.tap(find.text('Activity'));
    await _shot(tester, 'history_activity_$tag');
  });

  scene('search', (tester, tag, phone, dark) async {
    final (s, a, places) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      await s.addSearch('milk -almond "to buy"');
      await s.addSearch('landlord');
      final made = await _notes(a);
      await _lists(a);
      return (s, a, made);
    }))!;
    final work = places['work']! as Place;
    await tester.pumpWidget(_app(s, a, at: Routes.place(work)));
    await tester.pumpAndSettle();
    if (phone) await tester.tap(find.byTooltip('Search'));
    if (!phone) await tester.tap(find.byType(TextField).first);
    await _shot(tester, 'search_recent_$tag');
    Future<void> type(String q) async {
      await tester.enterText(find.byType(TextField).first, q);
      await _shot(tester, 'search_${q.split(' ').first}_$tag');
    }

    await type('nothinglikethis');
    await type('set');
    await type('me');
    await type('budget sara');
    await tester.tap(find.byType(ScopeChip));
    await type('b');

    await type('budget');
    await tester.ensureVisible(find.textContaining('Budget review').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Budget review').first);
    await _shot(tester, 'search_opened_$tag');
    await tester.tap(find.byTooltip('Replace (Ctrl+H)'));
    await _shot(tester, 'search_replace_$tag');
    go(tester, Routes.place(work));
    await _shot(tester, 'search_back_$tag');
    if (find.text('Has a list').evaluate().isEmpty) {
      await tester.drag(find.byType(NoteCard).last, const Offset(0, 3000));
      await tester.pumpAndSettle();
    }
    await tester.ensureVisible(find.text('Has a list'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Has a list'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '');
    await _shot(tester, 'search_chip_$tag');
  });

  scene('formatting', (tester, tag, phone, dark) async {
    final (s, a, made) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      return (s, a, await _formatting(a));
    }))!;
    final ideas = made['ideas']! as Place;
    final plan = made['plan']! as Note;
    await tester.pumpWidget(_app(s, a, at: Routes.place(ideas)));
    await _shot(tester, 'format_cards_$tag');

    go(tester, Routes.place(ideas, note: plan.id));
    await _shot(tester, 'format_note_$tag');

    // The cursor inside the bold words: Bold shows as on.
    final line = find.byWidgetPredicate((w) => w is TextField && (w.controller?.text.startsWith('Ship') ?? false));
    final field = tester.widget<TextField>(line);
    await tester.showKeyboard(line);
    field.controller!.selection = const TextSelection.collapsed(offset: 33);
    await _shot(tester, 'format_bold_on_$tag');

    // Words selected, then Link.
    field.controller!.selection = const TextSelection(baseOffset: 0, extentOffset: 4);
    await tester.pumpAndSettle();
    // On a phone the toolbar scrolls: Undo and Redo come first.
    await tester.ensureVisible(find.byTooltip(RegExp('^Link')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(RegExp('^Link')));
    await _shot(tester, 'format_link_$tag');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('More'));
    await _shot(tester, 'format_more_$tag');
  });

  scene('order', (tester, tag, phone, dark) async {
    final (s, a, places) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      final places = await _notes(a);
      final work = places['work']! as Place;
      // Notes made and edited on different days, so each order differs.
      final day = DateTime.now().toUtc();
      var k = 0;
      for (final r in await a.repo.db.query('notes', where: 'category_id IS NULL AND account_id = ?', whereArgs: [work.accountId])) {
        k++;
        await a.repo.db.update(
          'notes',
          {'edited_at': toIso(day.subtract(Duration(days: (k * 5) % 9, hours: k))), 'created_at': toIso(day.subtract(Duration(days: 20 + (k * 7) % 11)))},
          where: 'id = ?',
          whereArgs: [r['id']],
        );
      }
      await _note(a, work, 'Note 10', ['Tenth'], color: 'amber');
      await _note(a, work, 'Note 2', ['Second'], color: 'amber');
      await a.notesChanged();
      return (s, a, places);
    }))!;
    final work = places['work']! as Place;
    final meetings = places['meetings']! as Place;
    final reading = places['reading']! as Place;
    // Lets the database answer what a tap asked of it.
    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    // A slower machine takes longer to read a list.
    Future<void> until(Finder shown) async {
      for (var i = 0; i < 20 && shown.evaluate().isEmpty; i++) {
        await settle();
      }
    }

    await tester.pumpWidget(_app(s, a, at: Routes.place(work)));
    await _shot(tester, 'order_hand_$tag');

    await tester.tap(find.byTooltip('Order: By hand'));
    await _shot(tester, 'order_menu_$tag');
    await tester.tap(find.text('Title').last, warnIfMissed: false);
    await _shot(tester, 'order_title_$tag');
    for (final sort in [NoteSort.edited, NoteSort.created]) {
      await tester.runAsync(() => s.setNoteSort(work, sort));
      await _shot(tester, 'order_${sort.name}_$tag');
    }
    await tester.runAsync(() => s.setNoteSort(work, NoteSort.hand));

    await tester.tap(find.byTooltip('View'));
    await _shot(tester, 'view_menu_$tag');
    await tester.tap(find.text('Compact cards'), warnIfMissed: false);
    await _shot(tester, 'view_compact_$tag');
    await tester.runAsync(() async {
      await s.setNotesAsList(true);
      await s.setShowEdited(true);
    });
    await _shot(tester, 'view_compact_list_$tag');
    await tester.runAsync(() => s.setCardsCompact(false));
    await _shot(tester, 'view_list_edited_$tag');
    await tester.runAsync(() async {
      await s.setNotesAsList(false);
      await s.setShowEdited(false);
    });
    await settle();

    await tester.tap(find.byTooltip('Only Amber'));
    await _shot(tester, 'colour_filter_$tag');
    await tester.tap(find.text('Show all'));
    await settle();

    await until(find.text('9 notes'));
    // Many chosen: a long press on a phone, Ctrl+click on a computer, then plain taps.
    await tester.scrollUntilVisible(find.text('Lunch places'), 200, scrollable: _scrolls(find.text('9 notes')));
    await tester.pumpAndSettle();
    if (phone) {
      await tester.longPress(find.text('Lunch places'));
    } else {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('Lunch places'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    }
    await tester.pumpAndSettle();
    await tester.tap(find.text('Call back'));
    await tester.tap(find.text('Desk'));
    await _shot(tester, 'many_chosen_$tag');
    await tester.tap(find.byTooltip('Clear the choice (Esc)'));
    await tester.pumpAndSettle();

    go(tester, Routes.place(reading));
    await until(find.text('Book 1'));
    if (phone) {
      await tester.longPress(find.text('Book 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select all on this page'));
    } else {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tap(find.text('Book 1'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Select all on this page (Ctrl+A)'));
    }
    await _shot(tester, 'many_select_all_$tag');
    await tester.tap(find.byTooltip('Clear the choice (Esc)'));
    await tester.pumpAndSettle();

    // A sub-category's menu: Move to and Details.
    go(tester, Routes.place(work));
    await settle();
    if (phone) {
      await tester.longPress(_tile('Meetings'));
    } else {
      await tester.tap(
        _tile('Meetings'),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
    }
    await _shot(tester, 'category_menu_$tag');
    await tester.tap(find.text('Move to'));
    await _shot(tester, 'category_move_$tag');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    go(tester, Routes.place(meetings));
    await settle();
    await tester.tap(find.byTooltip('Category options'));
    await _shot(tester, 'category_options_$tag');
    await tester.tap(find.text('Details'));
    await _shot(tester, 'category_details_$tag');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // The tree in the menu, open down to where the person is.
    final weekly = a.tree.children(meetings).firstWhere((c) => c.name == 'Weekly');
    go(tester, Routes.place(Place.sub(weekly.accountId, weekly.id)));
    await tester.pumpAndSettle();
    if (phone) {
      tester.state<ScaffoldState>(find.byWidgetPredicate((w) => w is Scaffold && w.drawer != null)).openDrawer();
      await tester.pumpAndSettle();
    }
    await _shot(tester, 'menu_tree_$tag');
    if (phone) {
      await tester.tap(find.byTooltip('Close menu'));
      await tester.pumpAndSettle();
    }

    go(tester, Routes.home);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Order of categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categories by name'), warnIfMissed: false);
    await _shot(tester, 'home_by_name_$tag');

    go(tester, Routes.archive);
    await settle();
    await tester.tap(find.byTooltip('Order: Last archived'));
    await _shot(tester, 'archive_order_$tag');
  });

  scene('together', (tester, tag, phone, dark) async {
    final (s, a, made) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      return (s, a, await _together(a));
    }))!;
    final family = made['family']! as Place;
    final club = made['club']! as Place;
    final trip = made['trip']! as Note;
    Future<void> shown() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      }
    }

    Future<void> menuOf(Finder f) => phone
        ? tester.longPress(f)
        : tester.tap(f, buttons: kSecondaryButton, kind: PointerDeviceKind.mouse);

    await tester.pumpWidget(_app(s, a, cloud: _SignedIn(a, s)));
    await _shot(tester, 'together_home_$tag');
    go(tester, Routes.notes);
    await _shot(tester, 'together_all_$tag');
    if (phone) {
      go(tester, '/');
      await shown();
      await tester.tap(find.byTooltip('Menu'));
      await _shot(tester, 'together_menu_$tag');
      await tester.tap(find.byTooltip('Close menu'));
      await shown();
    }
    go(tester, Routes.place(family));
    await _shot(tester, 'together_cards_$tag');

    // Sara changes a line while the note is open, with the cursor in another.
    go(tester, Routes.place(family, note: trip.id));
    await shown();
    final line = find.widgetWithText(TextField, 'Book the train').last;
    await tester.tap(line);
    await shown();
    final field = tester.widget<TextField>(line);
    field.controller!.selection = const TextSelection.collapsed(offset: 4);
    await shown();
    await tester.runAsync(() async {
      final db = a.repo.db;
      final stamp = toIso(DateTime.now().add(const Duration(seconds: 1)));
      await db.update('note_blocks', {'text': 'Passports and tickets', 'updated_at': stamp}, where: "text = 'Passports'");
      await db.update('notes', {'edited_at': stamp, 'updated_at': stamp}, where: 'id = ?', whereArgs: [trip.id]);
      await a.syncArrived();
    });
    await shown();
    await _shot(tester, 'together_tint_$tag', settle: false);
    expect(tester.widget<TextField>(line).focusNode!.hasFocus, isTrue);
    expect(tester.widget<TextField>(line).controller!.selection, const TextSelection.collapsed(offset: 4));
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.byTooltip(phone ? 'More' : RegExp('^Move to')));
    await shown();
    if (phone) {
      await _shot(tester, 'together_note_menu_$tag');
      await tester.tap(find.text('Move to'));
    }
    await _shot(tester, 'together_move_$tag');
    await tester.tap(find.text('Work').last);
    await _shot(tester, 'together_warn_$tag');
    await tester.tap(find.widgetWithText(FilledButton, 'Move'));
    await shown();
    await _shot(tester, 'together_moved_$tag', settle: false);

    // As a viewer.
    go(tester, Routes.place(club));
    await _shot(tester, 'together_viewer_$tag');
    await menuOf(find.text('March meeting'));
    await _shot(tester, 'together_viewer_card_$tag');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    go(tester, Routes.place(club, note: (made['read']! as Note).id));
    await _shot(tester, 'together_viewer_note_$tag');
    go(tester, Routes.place(club));
    await shown();
    await tester.tap(find.byTooltip('Category options'));
    await _shot(tester, 'together_viewer_options_$tag');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    for (final (name, shot) in [('Book club', 'together_viewer_sharing'), ('Family', 'together_sharing')]) {
      go(tester, '/');
      await shown();
      await tester.ensureVisible(_tile(name));
      await shown();
      await menuOf(_tile(name));
      await shown();
      if (name != 'Family') await _shot(tester, 'together_viewer_tile_$tag');
      await tester.tap(find.text(name == 'Family' ? 'Share' : 'People'));
      await _shot(tester, '${shot}_$tag');
      Navigator.of(tester.element(find.text(name == 'Family' ? 'Invite someone' : 'People'))).pop();
      await tester.pumpAndSettle();
    }
  });

  scene('lock', (tester, tag, phone, dark) async {
    // The PIN is what a browser and a computer ask for, at the size of a phone too.
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final (s, a, made) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      final made = await _reminders(a);
      await a.setPrivate(made['trip']! as Note, true);
      return (s, a, made);
    }))!;
    final family = made['family']! as Place;
    final trip = made['trip']! as Note;
    await tester.pumpWidget(_app(s, a, at: Routes.place(family)));
    await _shot(tester, 'lock_card_$tag');
    go(tester, Routes.place(family, note: trip.id));
    await _shot(tester, 'lock_note_shut_$tag');
    await tester.tap(find.text('Set a PIN'));
    await _shot(tester, 'lock_new_pin_$tag');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => a.lock.setPin('4821'));
    a.lock.openPrivate();
    await _shot(tester, 'lock_note_open_$tag');
    await tester.runAsync(() => a.lock.setAppOn(true));
    go(tester, Routes.lock);
    await _shot(tester, 'lock_settings_$tag');
    a.lock.lockNow();
    await tester.pumpAndSettle();
    await tester.tap(find.text('4'));
    await tester.tap(find.text('8'));
    await tester.tap(find.text('2'));
    await _shot(tester, 'lock_pin_$tag');
    await tester.runAsync(() => s.setPinTries(5, DateTime.now().add(const Duration(seconds: 30))));
    await tester.tap(find.text('Forgotten your PIN?'));
    await _shot(tester, 'lock_forgotten_$tag');
    debugDefaultTargetPlatformOverride = phone ? null : TargetPlatform.linux;
  });

  scene('lock phone check', (tester, tag, phone, dark) async {
    if (!phone) return;
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark)))!;
    await tester.runAsync(() => a.lock.setAppOn(true));
    a.lock.lockNow();
    await tester.pumpWidget(_app(s, a));
    await _shot(tester, 'lock_by_phone_$tag');
  });

  scene('welcome', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark, many: false, fresh: true)))!;
    await tester.pumpWidget(_app(s, a, cloud: _Cloud(a, s)));
    await _shot(tester, 'welcome_$tag');
  });

  scene('links', (tester, tag, phone, dark) async {
    final (s, a, files, ideas, trip, packing) = (await tester.runAsync(() async {
      final (s, a) = await _seed(dark: dark);
      final work = a.tree.tops.firstWhere((t) => t.name == 'Work');
      final ideas = Place.sub(work.id, a.tree.children(Place.top(work.id)).firstWhere((c) => c.name == 'Ideas').id);
      Future<String> put(String title, List<MarkedText> lines, {String? color}) async {
        final doc = NoteDoc.fresh(
          id: AppRepository.newId(),
          accountId: ideas.accountId!,
          categoryId: ideas.categoryId,
          newId: AppRepository.newId,
        )..setTitle(title);
        for (final (i, l) in lines.indexed) {
          if (i > 0) doc.insert(i);
          doc.setMarked(i, l);
        }
        await a.saveDoc(doc.takeSave()!);
        if (color != null) await a.colorNote((await a.notes.note(doc.id))!, color);
        return doc.id;
      }

      MarkedText link(String before, String words, String id, [String after = '']) => MarkedText('$before$words$after')
          .add(MarkKind.note, before.length, before.length + words.length, id);
      final trip = await put('Trip plan', [MarkedText('Boat at nine from the old harbour'), MarkedText('Two nights in the hut')]);
      final gone = await put('Old route', [MarkedText('x')]);
      final packing = await put('Packing', [
        link('Everything for the ', 'Trip plan', trip, ' goes in one bag.'),
        link('The hut: ', 'x', 'elsewhere'),
        link('Not this way any more: ', 'Old route', gone),
        MarkedText('Then '),
      ], color: 'fern');
      await put('سفر کا خرچ', [link('خرچ: ', 'Trip plan', trip, ' کے لیے')]);
      await a.notes.purge(notes: [gone]);
      await a.notesChanged();
      final store = FolderFileStore(Directory.systemTemp.createTempSync('shots_links'));
      return (s, a, Files(a, store: () async => store), ideas, trip, packing);
    }))!;
    Future<void> shown() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      }
    }

    await tester.pumpWidget(_app(s, a, files: files, at: Routes.place(ideas)));
    await _shot(tester, 'links_cards_$tag');
    if (!phone) {
      await tester.tap(find.byTooltip(RegExp('^New from template')));
    } else {
      await tester.longPress(find.text('New note'));
    }
    await _shot(tester, 'templates_none_$tag');
    await tester.ensureVisible(find.text('Add starter templates'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add starter templates'));
    await shown();
    await shown();
    await _shot(tester, 'templates_pick_$tag');
    final list = find.text('Packing list');
    if (list.evaluate().isEmpty) {
      await tester.scrollUntilVisible(list, 100, scrollable: find.byType(Scrollable).last);
    }
    await tester.tap(list);
    await shown();
    await _shot(tester, 'templates_made_$tag');

    go(tester, Routes.place(ideas, note: packing));
    await shown();
    await tester.enterText(find.widgetWithText(TextField, 'Then '), 'Then [');
    await tester.enterText(find.widgetWithText(TextField, 'Then ['), 'Then [[');
    await _shot(tester, 'links_picker_$tag');
    await tester.enterText(find.widgetWithText(TextField, 'Then [['), 'Then [[tr');
    await _shot(tester, 'links_narrowed_$tag');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _shot(tester, 'links_put_$tag');
    if (phone) {
      tester.testTextInput.hide();
      FocusManager.instance.primaryFocus?.unfocus();
      await shown();
    }
    await tester.tap(find.byTooltip('More'));
    await _shot(tester, 'links_menu_$tag');
    await tester.ensureVisible(find.textContaining('Note details'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Note details'));
    await _shot(tester, 'links_details_$tag');
    await tester.tap(find.text('Close'));
    await shown();
    go(tester, Routes.linked(Uri.parse(Routes.place(ideas, note: packing)), trip));
    await _shot(tester, 'links_from_$tag');

    go(tester, Routes.templates);
    await _shot(tester, 'templates_page_$tag');
    final shop = (await tester.runAsync(() => a.notes.templates()))!.items.first.note;
    go(tester, Routes.withNotes(Routes.templates, note: shop.id));
    await _shot(tester, 'templates_open_$tag');
    go(tester, Routes.shortcuts);
    await _shot(tester, 'shortcuts_$tag');
    go(tester, Routes.help);
    await shown();

    // Only Android and a browser share in: the wide one is a browser's.
    final was = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('com.finance.keepflow/capture'),
      (call) async => call.method != 'take'
          ? null
          : {
              'subject': 'Huts on the north shore',
              'text': 'Open from May to October, two beds left in June.\nhttps://example.com/huts',
              'files': [
                {'path': '/shared/hut.jpg', 'mime': 'image/jpeg'},
              ],
              'lost': 0,
            },
    );
    go(tester, Routes.capture);
    await _shot(tester, 'capture_new_$tag');
    await tester.tap(find.text('Add to a note'));
    await shown();
    await tester.tap(find.text('Trip plan'));
    await _shot(tester, 'capture_add_$tag');
    debugDefaultTargetPlatformOverride = was;
  });

  scene('logo', (tester, tag, phone, dark) async {
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark, many: false)))!;
    await tester.pumpWidget(
      _app(
        s,
        a,
        home: Scaffold(
          body: Center(
            child: Wrap(
              spacing: 32,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final size in [24.0, 30.0, 44.0, 72.0, 96.0]) BrandMark(size: size),
              ],
            ),
          ),
        ),
      ),
    );
    await _shot(tester, 'logo_$tag');
  });

  /// A picture for Google Play (docs/store/), at the size it asks for and without transparency, which it refuses.
  void store(
    String name,
    Size size,
    double sharp,
    Future<void> Function(WidgetTester tester, SettingsController s, AppController a) body, {
    bool dark = false,
  }) => testWidgets('store $name', (tester) async {
    await _loadFonts();
    debugDisableShadows = false;
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (s, a) = (await tester.runAsync(() => _seed(dark: dark, person: 'Hina')))!;
    await body(tester, s, a);
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pump(const Duration(milliseconds: 100));
    }
    final boundary = _frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: sharp);
      final raw = (await image.toByteData())!;
      final whole = img.Image.fromBytes(width: image.width, height: image.height, bytes: raw.buffer, numChannels: 4);
      final f = await File('$_store/$name.png').create(recursive: true);
      await f.writeAsBytes(img.encodePng(whole.convert(numChannels: 3), level: 9));
    });
    debugDisableShadows = true;
  }, skip: _store.isEmpty);

  // 1080 by 1920, and 1920 by 1080.
  const hand = Size(360, 640), table = Size(1280, 720);

  store('phone-1', hand, 3, (tester, s, a) async {
    await tester.runAsync(() => _lists(a));
    await tester.pumpWidget(_app(s, a));
  });
  store('phone-2', hand, 3, (tester, s, a) async {
    final made = (await tester.runAsync(() => _lists(a)))!;
    await tester.pumpWidget(_app(s, a, at: Routes.place(made['shop']! as Place)));
  });
  store('phone-3', hand, 3, (tester, s, a) async {
    final made = (await tester.runAsync(() => _formatting(a)))!;
    await tester.pumpWidget(_app(s, a, at: Routes.place(made['ideas']! as Place, note: (made['plan']! as Note).id)));
  });
  store('phone-4', hand, 3, (tester, s, a) async {
    await tester.runAsync(() => _reminders(a, urdu: false));
    await tester.pumpWidget(_app(s, a, at: Routes.reminders));
  });
  store('phone-5', hand, 3, (tester, s, a) async {
    await tester.runAsync(() async {
      await _notes(a);
      await _lists(a);
    });
    await tester.pumpWidget(_app(s, a));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Search'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'sara');
  });
  store('phone-6', hand, 3, dark: true, (tester, s, a) async {
    final made = (await tester.runAsync(() => _lists(a)))!;
    await tester.pumpWidget(
      _app(s, a, at: Routes.place(made['shop']! as Place, note: (made['levels']! as Note).id)),
    );
  });
  store('tablet-1', table, 1.5, (tester, s, a) async {
    await tester.runAsync(() => _lists(a));
    await tester.pumpWidget(_app(s, a));
  });
  store('tablet-2', table, 1.5, (tester, s, a) async {
    final made = (await tester.runAsync(() => _lists(a)))!;
    await tester.pumpWidget(
      _app(s, a, at: Routes.place(made['shop']! as Place, note: (made['levels']! as Note).id)),
    );
  });
  store('tablet-3', table, 1.5, dark: true, (tester, s, a) async {
    await tester.runAsync(() => _reminders(a, urdu: false));
    await tester.pumpWidget(_app(s, a, at: Routes.reminders));
  });
  store('feature', const Size(1024, 500), 1, (tester, s, a) async {
    await tester.runAsync(BrandMark.preload);
    await tester.pumpWidget(
      _app(
        s,
        a,
        home: Builder(
          builder: (context) => ColoredBox(
            color: const Color(0xFF14532D),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(56)),
                  child: const BrandMark(size: 168),
                ),
                const SizedBox(width: 52),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (text, size, weight) in [
                      (appName, 84.0, FontWeight.w700),
                      ('Notes and lists that', 32.0, FontWeight.w400),
                      ('keep up with you', 32.0, FontWeight.w400),
                    ])
                      Text(
                        text,
                        style: TextStyle(
                          fontFamily: 'Roboto',
                          color: Colors.white,
                          fontSize: size,
                          fontWeight: weight,
                          height: 1.25,
                          decoration: TextDecoration.none,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  });
}
