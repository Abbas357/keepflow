enum AccountRole {
  owner,
  editor,
  viewer;

  bool get canEdit => this != AccountRole.viewer;
  bool get canManage => this == AccountRole.owner;

  String get label => switch (this) {
    AccountRole.owner => 'Owner',
    AccountRole.editor => 'Can edit',
    AccountRole.viewer => 'View only',
  };

  static AccountRole parse(String? v) =>
      AccountRole.values.firstWhere((r) => r.name == v, orElse: () => owner);
}

/// UTC ISO-8601 text: the same shape works in SQLite and in Postgres `timestamptz`.
String isoNow() => DateTime.now().toUtc().toIso8601String();
String toIso(DateTime d) => d.toUtc().toIso8601String();
DateTime fromIso(String s) => DateTime.parse(s).toLocal();

/// A top category: a tile on Home, and the thing that is shared.
class Account {
  final String id;
  final String name;
  final String ownerId;
  final String? icon;
  final String? color;

  /// This person's role in it; the cloud keeps the roles in `account_members`.
  final AccountRole role;
  final bool isShared;

  /// The order on Home, this device's own.
  final int sortOrder;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? trashedAt;

  const Account({
    required this.id,
    required this.name,
    required this.ownerId,
    this.icon,
    this.color,
    this.role = AccountRole.owner,
    this.isShared = false,
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
    this.trashedAt,
  });

  bool get canEdit => role.canEdit;
  bool get canManage => role.canManage;

  /// Shared by its owner, or shared with this person by someone else.
  bool get sharedLook => isShared || role != AccountRole.owner;

  factory Account.fromRow(Map<String, Object?> r) => Account(
    id: r['id'] as String,
    name: r['name'] as String,
    ownerId: r['owner_id'] as String,
    icon: r['icon'] as String?,
    color: r['color'] as String?,
    role: AccountRole.parse(r['role'] as String?),
    isShared: (r['is_shared'] as int? ?? 0) == 1,
    sortOrder: r['sort_order'] as int? ?? 0,
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
    trashedAt: r['trashed_at'] == null ? null : fromIso(r['trashed_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'name': name,
    'owner_id': ownerId,
    'icon': icon,
    'color': color,
    'role': role.name,
    'is_shared': isShared ? 1 : 0,
    'sort_order': sortOrder,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
    'trashed_at': trashedAt == null ? null : toIso(trashedAt!),
  };
}

/// A sub-category, inside one account. [parentId] is empty for one that sits directly in the top category.
class Category {
  final String id;
  final String accountId;
  final String? parentId;
  final String name;
  final String? icon;
  final String? color;
  final double position;
  final DateTime createdAt;
  final DateTime updatedAt;
  final DateTime? trashedAt;

  const Category({
    required this.id,
    required this.accountId,
    this.parentId,
    required this.name,
    this.icon,
    this.color,
    required this.position,
    required this.createdAt,
    required this.updatedAt,
    this.trashedAt,
  });

  factory Category.fromRow(Map<String, Object?> r) => Category(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    parentId: r['parent_id'] as String?,
    name: r['name'] as String,
    icon: r['icon'] as String?,
    color: r['color'] as String?,
    position: (r['position'] as num).toDouble(),
    createdAt: fromIso(r['created_at'] as String),
    updatedAt: fromIso(r['updated_at'] as String),
    trashedAt: r['trashed_at'] == null ? null : fromIso(r['trashed_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'parent_id': parentId,
    'name': name,
    'icon': icon,
    'color': color,
    'position': position,
    'created_at': toIso(createdAt),
    'updated_at': toIso(updatedAt),
    'trashed_at': trashedAt == null ? null : toIso(trashedAt!),
  };
}

/// Where a sub-category or a note sits. Home is the place above every account.
class Place {
  final String? accountId;

  /// Empty for the top category itself.
  final String? categoryId;

  const Place.home() : accountId = null, categoryId = null;
  const Place.top(String this.accountId) : categoryId = null;
  const Place.sub(String this.accountId, String this.categoryId);

  bool get isHome => accountId == null;
  bool get isTop => accountId != null && categoryId == null;

  @override
  bool operator ==(Object other) =>
      other is Place && other.accountId == accountId && other.categoryId == categoryId;

  @override
  int get hashCode => Object.hash(accountId, categoryId);

  @override
  String toString() => isHome ? 'Home' : '$accountId/${categoryId ?? ''}';
}

/// Only after accepting an invite does a person see the category.
enum MemberStatus {
  active,
  pending,
  declined;

  static MemberStatus parse(String? v) =>
      MemberStatus.values.firstWhere((s) => s.name == v, orElse: () => active);
}

class AccountMember {
  final String id;
  final String accountId;

  /// Until the person accepts: `email:<address>`.
  final String userId;
  final String displayName;
  final String email;
  final AccountRole role;
  final MemberStatus status;
  final DateTime joinedAt;

  const AccountMember({
    required this.id,
    required this.accountId,
    required this.userId,
    required this.displayName,
    this.email = '',
    required this.role,
    this.status = MemberStatus.active,
    required this.joinedAt,
  });

  bool get isPending => status == MemberStatus.pending;

  String get label => displayName.isNotEmpty ? displayName : email;

  factory AccountMember.fromRow(Map<String, Object?> r) => AccountMember(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    userId: r['user_id'] as String,
    displayName: (r['display_name'] as String?) ?? '',
    email: (r['email'] as String?) ?? '',
    role: AccountRole.parse(r['role'] as String?),
    status: MemberStatus.parse(r['status'] as String?),
    joinedAt: fromIso(r['joined_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'user_id': userId,
    'display_name': displayName,
    'email': email,
    'role': role.name,
    'status': status.name,
    'joined_at': toIso(joinedAt),
  };
}

/// A moment for `updated_at` after [previous]: a device's own change always comes after the version it last saw, whatever its clock says.
String stampAfter(String? previous) {
  final now = DateTime.now().toUtc();
  final last = previous == null ? null : DateTime.tryParse(previous)?.toUtc();
  return (last != null && !now.isAfter(last) ? last.add(const Duration(milliseconds: 1)) : now).toIso8601String();
}

/// A note sits in exactly one place: its top category, or one sub-category in it.
class Note {
  final String id;
  final String accountId;
  final String? categoryId;
  final String title;
  final String? color;
  final bool pinned;
  final double position;

  /// When a person last changed its words; what "Edited" shows.
  final DateTime editedAt;
  final DateTime? archivedAt;
  final DateTime? trashedAt;
  final String createdBy;

  /// Who changed its words last; empty where that is not known.
  final String editedBy;
  final DateTime createdAt;

  /// Where its ticked items show: a [CheckedMode].
  final String checkedMode;

  /// Its words show only after a check on the device it is opened on, for everyone who has it.
  final bool private;

  /// Kept to make new notes from: it shows on the Templates page and in no list of notes.
  final bool template;

  /// Sync's own stamp, as stored: never shown.
  final String updatedAt;
  final DateTime? deletedAt;

  const Note({
    required this.id,
    required this.accountId,
    this.categoryId,
    this.title = '',
    this.color,
    this.pinned = false,
    this.position = 0,
    required this.editedAt,
    this.archivedAt,
    this.trashedAt,
    this.createdBy = '',
    this.editedBy = '',
    required this.createdAt,
    this.checkedMode = CheckedMode.stay,
    this.private = false,
    this.template = false,
    required this.updatedAt,
    this.deletedAt,
  });

  Place get place => categoryId == null ? Place.top(accountId) : Place.sub(accountId, categoryId!);

  factory Note.fromRow(Map<String, Object?> r) => Note(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    categoryId: r['category_id'] as String?,
    title: r['title'] as String? ?? '',
    color: r['color'] as String?,
    pinned: (r['pinned'] as int? ?? 0) == 1,
    position: (r['position'] as num? ?? 0).toDouble(),
    editedAt: fromIso(r['edited_at'] as String),
    archivedAt: r['archived_at'] == null ? null : fromIso(r['archived_at'] as String),
    trashedAt: r['trashed_at'] == null ? null : fromIso(r['trashed_at'] as String),
    createdBy: r['created_by'] as String? ?? '',
    editedBy: r['edited_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
    checkedMode: CheckedMode.known(r['checked_mode'] as String?),
    private: (r['private'] as int? ?? 0) == 1,
    template: (r['template'] as int? ?? 0) == 1,
    updatedAt: r['updated_at'] as String,
    deletedAt: r['deleted_at'] == null ? null : fromIso(r['deleted_at'] as String),
  );
}

/// Where a note's ticked items show. It changes only how the list looks, never the order of its rows.
abstract final class CheckedMode {
  static const stay = 'stay';
  static const bottom = 'bottom';
  static const hide = 'hide';

  /// A mode this version does not know shows the items in place.
  static String known(String? mode) => mode == bottom || mode == hide ? mode! : stay;
}

/// What a block holds. A name this version does not know is kept as it is and shown as text.
abstract final class BlockKind {
  static const text = 'text';
  static const h1 = 'h1';
  static const h2 = 'h2';

  /// A checklist item: `checked` is its own.
  static const check = 'check';
  static const bullet = 'bullet';
  static const number = 'number';

  /// A picture, a video or a file: its `text` is the caption, and a row of `note_files` says what it is.
  static const image = 'image';
  static const video = 'video';
  static const file = 'file';

  static const maxIndent = 3;

  static const _words = {text, h1, h2, check, bullet, number};

  /// Kinds that hold only their words, so one with none is empty.
  static bool wordsOnly(String kind) => _words.contains(kind);

  static bool attached(String kind) => kind == image || kind == video || kind == file;

  /// Lines of a list, which take an `indent` (0 to [maxIndent]): items, bullets and numbered lines.
  static bool listed(String kind) => kind == check || kind == bullet || kind == number;

  static bool heading(String kind) => kind == h1 || kind == h2;

  /// The number each numbered line shows, 0 for every other line. Numbers count by run and by depth: a line that
  /// is not in a list starts them again, and so does a line of another kind at the same depth.
  static List<int> numbers(Iterable<(String, int)> lines) {
    final out = <int>[];
    final counts = <int>[];
    for (final (kind, indent) in lines) {
      if (!listed(kind)) {
        counts.clear();
        out.add(0);
        continue;
      }
      final depth = indent.clamp(0, maxIndent);
      while (counts.length > depth + 1) {
        counts.removeLast();
      }
      while (counts.length < depth + 1) {
        counts.add(0);
      }
      counts[depth] = kind == number ? counts[depth] + 1 : 0;
      out.add(counts[depth]);
    }
    return out;
  }
}

/// One line of a note's content: one row, so each syncs on its own.
class Block {
  final String id;
  final String accountId;
  final String noteId;
  final String kind;
  final String text;
  final String? marks;
  final bool checked;
  final int indent;
  final double position;
  final String createdAt;
  final String updatedAt;
  final String? deletedAt;

  const Block({
    required this.id,
    required this.accountId,
    required this.noteId,
    this.kind = BlockKind.text,
    this.text = '',
    this.marks,
    this.checked = false,
    this.indent = 0,
    required this.position,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  factory Block.fromRow(Map<String, Object?> r) => Block(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    noteId: r['note_id'] as String,
    kind: r['kind'] as String? ?? BlockKind.text,
    text: r['text'] as String? ?? '',
    marks: r['marks'] as String?,
    checked: (r['checked'] as int? ?? 0) == 1,
    indent: r['indent'] as int? ?? 0,
    position: (r['position'] as num? ?? 0).toDouble(),
    createdAt: r['created_at'] as String,
    updatedAt: r['updated_at'] as String,
    deletedAt: r['deleted_at'] as String?,
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'note_id': noteId,
    'kind': kind,
    'text': text,
    'marks': marks,
    'checked': checked ? 1 : 0,
    'indent': indent,
    'position': position,
    'created_at': createdAt,
    'updated_at': updatedAt,
    'deleted_at': deletedAt,
  };
}

/// The facts about a picture, a video or a file in a note. Its bytes are never here: they are a file of their own on
/// the device (`FileStore`) and in cloud storage at [path].
class NoteFile {
  final String id;
  final String accountId;
  final String noteId;
  final String blockId;

  /// [BlockKind.image], [BlockKind.video] or [BlockKind.file].
  final String kind;
  final String name;
  final String path;
  final String mime;
  final int bytes;
  final int? width;
  final int? height;
  final int? durationMs;

  /// Null until its bytes are in the cloud.
  final DateTime? uploadedAt;

  const NoteFile({
    required this.id,
    required this.accountId,
    required this.noteId,
    required this.blockId,
    required this.kind,
    required this.name,
    required this.path,
    required this.mime,
    required this.bytes,
    this.width,
    this.height,
    this.durationMs,
    this.uploadedAt,
  });

  bool get inCloud => uploadedAt != null && path.isNotEmpty;
  bool get isPicture => kind == BlockKind.image;

  /// Width over height; null where it is not known.
  double? get shape => (width ?? 0) > 0 && (height ?? 0) > 0 ? width! / height! : null;

  factory NoteFile.fromRow(Map<String, Object?> r) => NoteFile(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    noteId: r['note_id'] as String,
    blockId: r['block_id'] as String,
    kind: r['kind'] as String? ?? BlockKind.file,
    name: r['name'] as String? ?? '',
    path: r['path'] as String? ?? '',
    mime: r['mime'] as String? ?? '',
    bytes: (r['bytes'] as num? ?? 0).toInt(),
    width: (r['width'] as num?)?.toInt(),
    height: (r['height'] as num?)?.toInt(),
    durationMs: (r['duration_ms'] as num?)?.toInt(),
    uploadedAt: r['uploaded_at'] == null ? null : fromIso(r['uploaded_at'] as String),
  );

  Map<String, Object?> toRow() => {
    'id': id,
    'account_id': accountId,
    'note_id': noteId,
    'block_id': blockId,
    'kind': kind,
    'name': name,
    'path': path,
    'mime': mime,
    'bytes': bytes,
    'width': width,
    'height': height,
    'duration_ms': durationMs,
    'uploaded_at': uploadedAt == null ? null : toIso(uploadedAt!),
  };
}

/// When a note, or one line of it, comes back. A note may have several.
/// This person's own snooze: until when, and when it was made.
typedef Snooze = ({DateTime until, DateTime at});

class Reminder {
  final String id;
  final String accountId;
  final String noteId;

  /// The line it is about; empty for the whole note.
  final String? blockId;

  /// Whose it is; empty for one that rings for everyone who shares the category.
  final String? userId;

  /// The next time it rings. A repeat keeps this time of day.
  final DateTime at;

  /// How it repeats, as `Repeat` reads it; empty for once.
  final String? repeat;

  /// The last day it may ring, as `2026-12-31`.
  final String? until;

  /// A repeat's time of day, `09:00`, kept apart from [at]: a time the clocks skip one day is back the next.
  final String? clock;

  /// The time zone of whoever set the repeat: its days and time are read there.
  final String? zone;
  final DateTime? doneAt;

  /// Rings once more then, whatever the repeat does. On one for everyone this is this person's own, kept on this
  /// device and never in the row.
  final DateTime? snoozedUntil;

  /// When it was snoozed.
  final DateTime? snoozedAt;
  final String createdBy;
  final DateTime createdAt;

  const Reminder({
    required this.id,
    required this.accountId,
    required this.noteId,
    this.blockId,
    this.userId,
    required this.at,
    this.repeat,
    this.until,
    this.clock,
    this.zone,
    this.doneAt,
    this.snoozedUntil,
    this.snoozedAt,
    this.createdBy = '',
    required this.createdAt,
  });

  bool get forEveryone => userId == null;

  /// When it asks for attention: the snooze, or the time it was set for.
  DateTime get due => snoozedUntil ?? at;

  bool overdue(DateTime now) => doneAt == null && !due.isAfter(now);

  factory Reminder.fromRow(Map<String, Object?> r, {Snooze? ownSnooze}) => Reminder(
    id: r['id'] as String,
    accountId: r['account_id'] as String,
    noteId: r['note_id'] as String,
    blockId: r['block_id'] as String?,
    userId: r['user_id'] as String?,
    at: fromIso(r['at'] as String),
    repeat: r['repeat'] as String?,
    until: r['until'] as String?,
    clock: r['clock'] as String?,
    zone: r['zone'] as String?,
    doneAt: r['done_at'] == null ? null : fromIso(r['done_at'] as String),
    snoozedUntil: r['snoozed_until'] == null ? ownSnooze?.until : fromIso(r['snoozed_until'] as String),
    // A snooze is the last change of its row: any other one clears it.
    snoozedAt: r['snoozed_until'] == null ? ownSnooze?.at : fromIso(r['updated_at'] as String),
    createdBy: r['created_by'] as String? ?? '',
    createdAt: fromIso(r['created_at'] as String),
  );
}

/// A reminder with what a list or a notice says about it.
class ReminderItem {
  final Reminder reminder;
  final Place place;

  /// The note's title, or its first line when it has none.
  final String noteTitle;

  /// The line it is about; empty for the whole note.
  final String itemText;

  /// Of a private note: then the two above hold its title only, unless its words were asked for.
  final bool private;

  const ReminderItem(this.reminder, this.place, {this.noteTitle = '', this.itemText = '', this.private = false});

  String get _note => noteTitle.trim().isEmpty ? (private ? 'Private note' : 'Untitled note') : noteTitle.trim();

  /// What it is about: the line, or the note.
  String get title => itemText.trim().isEmpty ? _note : itemText.trim();

  /// Where that is: a line names its note before the categories.
  String under(String path) => itemText.trim().isEmpty ? path : '$_note, in $path';
}

/// One line of a note as a card shows it.
class CardLine {
  final String id;
  final String kind;
  final String text;
  final String? marks;
  final bool checked;
  final int indent;

  const CardLine(this.id, this.text, {this.kind = BlockKind.text, this.marks, this.checked = false, this.indent = 0});

  bool get isItem => kind == BlockKind.check;
}

/// A note as a card shows it: the row, its first lines, and how many of its items are ticked. Of a private note, the
/// row only: its card never tells what is in it.
class NoteItem {
  final Note note;
  final List<CardLine> lines;
  final int items;
  final int ticked;

  /// The next of its reminders this person has, and how many are still to come or overdue.
  final Reminder? reminder;
  final int reminders;

  /// Its first picture, how many it has, and how many videos and files.
  final NoteFile? cover;
  final int pictures;
  final int attached;

  /// Changed by another person since this one last had it open.
  final bool isNew;

  /// On its way to another top category: its files are still being copied.
  final bool moving;

  const NoteItem(
    this.note,
    this.lines, {
    this.items = 0,
    this.ticked = 0,
    this.reminder,
    this.reminders = 0,
    this.cover,
    this.pictures = 0,
    this.attached = 0,
    this.isNew = false,
    this.moving = false,
  });
}

/// One page of a list of notes, and how many there are in all.
class NotePage {
  static const size = 100;

  final List<NoteItem> items;
  final int total;
  final int page;

  /// The colours in use in the whole list, whatever it is filtered by; null is no colour. Only a place's list
  /// has them.
  final List<String?> colours;

  const NotePage(this.items, this.total, this.page, {this.colours = const []});

  static const empty = NotePage([], 0, 1);

  int get pages => total == 0 ? 1 : (total + size - 1) ~/ size;
  int get first => (page - 1) * size + 1;
  int get last => first + items.length - 1;
}
