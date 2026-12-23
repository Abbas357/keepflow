import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../data/models/models.dart';
import 'note_order.dart';
import 'reminder_times.dart';

class SettingsController extends ChangeNotifier {
  final SharedPreferences _prefs;

  SettingsController(this._prefs);

  static const _kTheme = 'theme_mode';
  static const _kWeekStart = 'week_start';
  static const _kName = 'profile_name';
  static const _kUserId = 'local_user_id';
  static const _kOnboarded = 'onboarded';

  ThemeMode get themeMode => ThemeMode.values.firstWhere(
    (m) => m.name == _prefs.getString(_kTheme),
    orElse: () => ThemeMode.system,
  );

  static const _kCountry = 'country_code';

  /// Only for counting installs per country.
  String? get country => _prefs.getString(_kCountry);
  Future<void> setCountry(String code) => _set(_prefs.setString(_kCountry, code));

  static const _kInstallId = 'install_id';
  static const _kInstallReported = 'install_reported';

  /// Separate from [userId], so it cannot be tied to their account or their notes.
  String get installId {
    var id = _prefs.getString(_kInstallId);
    if (id == null) {
      id = const Uuid().v4();
      _prefs.setString(_kInstallId, id);
    }
    return id;
  }

  String? get installReported => _prefs.getString(_kInstallReported);
  Future<void> setInstallReported(String what) => _prefs.setString(_kInstallReported, what);
  Future<void> clearInstallReported() => _set(_prefs.remove(_kInstallReported));

  static const _kInstallStatsOff = 'install_stats_off';

  /// They deleted what this install reported, so it reports nothing more.
  bool get installStatsOff => _prefs.getBool(_kInstallStatsOff) ?? false;
  Future<void> setInstallStatsOff(bool v) => _set(_prefs.setBool(_kInstallStatsOff, v));

  int get weekStart => _prefs.getInt(_kWeekStart) ?? DateTime.monday;

  String get name => _prefs.getString(_kName) ?? '';
  bool get onboarded => _prefs.getBool(_kOnboarded) ?? false;

  String get userId {
    var id = _prefs.getString(_kUserId);
    if (id == null) {
      id = const Uuid().v4();
      _prefs.setString(_kUserId, id);
    }
    return id;
  }

  String get displayName => name.trim().isEmpty ? 'You' : name.trim();

  static const _kCloudUser = 'cloud_user_id';

  String? get cloudUserId => _prefs.getString(_kCloudUser);

  Future<void> setCloudUser(String id) async {
    await _prefs.setString(_kCloudUser, id);
    await _set(_prefs.setString(_kUserId, id));
  }

  /// After signing out: a fresh local id for whatever is written next.
  Future<void> forgetCloudUser() async {
    await _prefs.remove(_kCloudUser);
    await _prefs.remove(_kMuted);
    await _prefs.remove(_kUnsentMutes);
    await _set(_prefs.setString(_kUserId, const Uuid().v4()));
  }

  Future<void> eraseAll() => _set(_prefs.clear());

  Future<void> setName(String v) => _set(_prefs.setString(_kName, v.trim()));

  static const _kNotifyChanges = 'notify_changes';

  bool get notifyChanges => _prefs.getBool(_kNotifyChanges) ?? true;
  Future<void> setNotifyChanges(bool v) => _set(_prefs.setBool(_kNotifyChanges, v));

  static const _kMuted = 'muted_categories';
  static const _kUnsentMutes = 'muted_unsent';

  /// Top categories whose changes send this person no notice.
  bool isMuted(String? accountId) => _prefs.getStringList(_kMuted)?.contains(accountId) ?? false;

  /// Those chosen on this device that the cloud has not heard of yet.
  List<String> get unsentMutes => _prefs.getStringList(_kUnsentMutes) ?? const [];

  Future<void> setMuted(String accountId, bool muted) async {
    await _prefs.setStringList(_kUnsentMutes, {...unsentMutes, accountId}.toList());
    await _set(
      _prefs.setStringList(_kMuted, [
        for (final id in _prefs.getStringList(_kMuted) ?? const <String>[])
          if (id != accountId) id,
        if (muted) accountId,
      ]),
    );
  }

  /// The cloud has [sent], and knows of [muted]. One chosen again meanwhile stays as it was chosen here.
  Future<void> mutesSynced(List<String> sent, Set<String> muted) async {
    final waiting = unsentMutes.where((id) => !sent.contains(id) || isMuted(id) != muted.contains(id)).toList();
    await _prefs.setStringList(_kUnsentMutes, waiting);
    final had = {...?_prefs.getStringList(_kMuted)};
    final now = {
      ...muted.where((id) => !waiting.contains(id)),
      ...had.where(waiting.contains),
    };
    if (now.length != had.length || !now.containsAll(had)) await _set(_prefs.setStringList(_kMuted, now.toList()));
  }

  static const _kRemindersSaid = 'reminders_said';

  /// Not a preference, so it does not notify listeners.
  Set<String> get remindersSaid => {...?_prefs.getStringList(_kRemindersSaid)};
  Future<void> setRemindersSaid(Set<String> v) => _prefs.setStringList(_kRemindersSaid, v.toList());

  static const _kMorning = 'time_morning';
  static const _kAfternoon = 'time_afternoon';
  static const _kEvening = 'time_evening';

  /// What "this evening" and "tomorrow morning" mean, in minutes from midnight.
  DayTimes get dayTimes => DayTimes(
    morning: _prefs.getInt(_kMorning) ?? DayTimes.usual.morning,
    afternoon: _prefs.getInt(_kAfternoon) ?? DayTimes.usual.afternoon,
    evening: _prefs.getInt(_kEvening) ?? DayTimes.usual.evening,
  );

  Future<void> setDayTimes(DayTimes t) async {
    await _prefs.setInt(_kMorning, t.morning);
    await _prefs.setInt(_kAfternoon, t.afternoon);
    await _set(_prefs.setInt(_kEvening, t.evening));
  }

  static const _kSnoozes = 'reminder_snoozes';

  /// This person's snooze of a reminder for everyone, `id|the time it was set for|until|when snoozed`: it is theirs
  /// alone, so it stays out of the row they all share. Moot once the reminder has another time.
  Snooze? snoozeOf(String reminderId, DateTime at) {
    final start = '$reminderId|${toIso(at)}|';
    final found = _prefs.getStringList(_kSnoozes)?.where((s) => s.startsWith(start)).firstOrNull;
    final parts = found?.substring(start.length).split('|');
    return parts == null ? null : (until: fromIso(parts.first), at: fromIso(parts.last));
  }

  Future<void> setSnooze(String reminderId, DateTime at, DateTime? until) {
    final old = DateTime.now().subtract(const Duration(days: 90));
    return _prefs.setStringList(_kSnoozes, [
      for (final s in _prefs.getStringList(_kSnoozes) ?? const <String>[])
        if (!s.startsWith('$reminderId|') && fromIso(s.split('|').last).isAfter(old)) s,
      if (until != null) '$reminderId|${toIso(at)}|${toIso(until)}|${isoNow()}',
    ]);
  }

  /// Written by a button of a notice while the app was not running (`ReminderPresses`), so read past the copy this
  /// object keeps.
  Future<Map<String, String>> presses() async {
    await _prefs.reload();
    final keys = [for (final k in _prefs.getKeys()) if (k.startsWith(ReminderPress.key)) k]..sort();
    return {for (final k in keys) k: ?_prefs.getString(k)};
  }

  Future<void> forgetPress(String key) => _prefs.remove(key);

  static const _kLockApp = 'lock_app';
  static const _kLockAfter = 'lock_after';
  static const _kPin = 'lock_pin';
  static const _kPinWrong = 'lock_pin_wrong';
  static const _kPinWait = 'lock_pin_wait';

  /// The lock is this device's alone: nothing of it is in the database, so it is never synced or in a backup.
  bool get lockApp => _prefs.getBool(_kLockApp) ?? false;
  Future<void> setLockApp(bool on) => _set(_prefs.setBool(_kLockApp, on));
  int get lockAfter => _prefs.getInt(_kLockAfter) ?? 0;
  Future<void> setLockAfter(int minutes) => _set(_prefs.setInt(_kLockAfter, minutes));

  /// The PIN's salted hash (`AppLock.hashOf`), never the PIN.
  String? get pinHash => _prefs.getString(_kPin);
  Future<void> setPin(String? hash) async {
    await setPinTries(0, null);
    await _set(hash == null ? _prefs.remove(_kPin) : _prefs.setString(_kPin, hash));
  }

  /// Wrong PINs in a row, and until when the next has to wait.
  int get pinWrong => _prefs.getInt(_kPinWrong) ?? 0;
  DateTime? get pinWaitUntil => switch (_prefs.getString(_kPinWait)) {
    final at? => fromIso(at),
    null => null,
  };
  Future<void> setPinTries(int wrong, DateTime? until) async {
    await _prefs.setInt(_kPinWrong, wrong);
    until == null ? await _prefs.remove(_kPinWait) : await _prefs.setString(_kPinWait, toIso(until));
  }

  /// What another tab, or a notice's button, has written since.
  Future<void> readAgain() => _prefs.reload();

  static const _kPendingJoin = 'pending_join';

  String? get pendingJoin => _prefs.getString(_kPendingJoin);
  Future<void> setPendingJoin(String? code) =>
      code == null ? _prefs.remove(_kPendingJoin) : _prefs.setString(_kPendingJoin, code);

  static const _kPendingDelete = 'pending_delete_account';

  bool get pendingDeleteAccount => _prefs.getBool(_kPendingDelete) ?? false;
  Future<void> setPendingDeleteAccount(bool v) =>
      v ? _prefs.setBool(_kPendingDelete, true) : _prefs.remove(_kPendingDelete);

  bool isDark(BuildContext context) => switch (themeMode) {
    ThemeMode.dark => true,
    ThemeMode.light => false,
    ThemeMode.system => MediaQuery.platformBrightnessOf(context) == Brightness.dark,
  };

  Future<void> _set(Future<bool> write) async {
    await write;
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode m) => _set(_prefs.setString(_kTheme, m.name));

  Future<void> toggleDark(BuildContext context) =>
      setThemeMode(isDark(context) ? ThemeMode.light : ThemeMode.dark);

  Future<void> setWeekStart(int d) => _set(_prefs.setInt(_kWeekStart, d));
  Future<void> setOnboarded() => _set(_prefs.setBool(_kOnboarded, true));

  static const _kLastPlace = 'last_place';

  /// The category last written in: where a note begun on Home goes.
  Place? get lastPlace {
    final v = _prefs.getString(_kLastPlace);
    if (v == null) return null;
    final at = v.indexOf('/');
    if (at <= 0) return null;
    final category = v.substring(at + 1);
    return category.isEmpty ? Place.top(v.substring(0, at)) : Place.sub(v.substring(0, at), category);
  }

  /// Quiet: nothing on screen depends on it.
  Future<void> setLastPlace(Place p) async {
    if (p.isHome) return;
    final v = '${p.accountId}/${p.categoryId ?? ''}';
    if (_prefs.getString(_kLastPlace) != v) await _prefs.setString(_kLastPlace, v);
  }

  static const _kListView = 'notes_as_list';

  bool get notesAsList => _prefs.getBool(_kListView) ?? false;
  Future<void> setNotesAsList(bool v) => _set(_prefs.setBool(_kListView, v));

  static const _kSearches = 'recent_searches';
  static const _maxSearches = 10;

  /// What was searched for on this device, the latest first. It goes nowhere else.
  List<String> get recentSearches => _prefs.getStringList(_kSearches) ?? const [];

  Future<void> addSearch(String query) {
    final q = query.trim();
    if (q.isEmpty) return Future.value();
    final others = recentSearches.where((s) => s.toLowerCase() != q.toLowerCase());
    return _set(_prefs.setStringList(_kSearches, [q, ...others].take(_maxSearches).toList()));
  }

  Future<void> removeSearch(String query) =>
      _set(_prefs.setStringList(_kSearches, [...recentSearches.where((s) => s != query)]));
  Future<void> clearSearches() => _set(_prefs.remove(_kSearches));

  static const _kSort = 'note_sort:';
  static const _kTileSort = 'tile_sort:';
  static const _kCompact = 'cards_compact';
  static const _kShowEdited = 'cards_show_edited';

  /// The order of a category's notes, its own on this device; the Archive's is [archiveSort].
  NoteSort noteSort(Place p) => NoteSort.parse(_prefs.getString('$_kSort$p'), NoteSort.hand);
  Future<void> setNoteSort(Place p, NoteSort sort) => _set(_prefs.setString('$_kSort$p', sort.name));

  NoteSort get archiveSort => NoteSort.parse(_prefs.getString('${_kSort}archive'), NoteSort.archived);
  Future<void> setArchiveSort(NoteSort sort) => _set(_prefs.setString('${_kSort}archive', sort.name));

  NoteSort get allNotesSort => NoteSort.parse(_prefs.getString('${_kSort}all'), NoteSort.edited);
  Future<void> setAllNotesSort(NoteSort sort) => _set(_prefs.setString('${_kSort}all', sort.name));

  /// The order of the tiles in [p]: Home and each category choose apart.
  TileSort tileSort(Place p) => TileSort.parse(_prefs.getString('$_kTileSort$p'));
  Future<void> setTileSort(Place p, TileSort sort) => _set(_prefs.setString('$_kTileSort$p', sort.name));

  /// Cards that show fewer lines, closer together.
  bool get cardsCompact => _prefs.getBool(_kCompact) ?? false;
  Future<void> setCardsCompact(bool v) => _set(_prefs.setBool(_kCompact, v));

  /// When each note was last edited, at the foot of its card.
  bool get showEdited => _prefs.getBool(_kShowEdited) ?? false;
  Future<void> setShowEdited(bool v) => _set(_prefs.setBool(_kShowEdited, v));

  static const _kDraft = 'note_draft:';

  /// Edits not yet in the database, by note id: one key each, so two notes open one after the other never wipe
  /// each other's. On the web these are written at once, so closing the tab loses nothing.
  Map<String, String> get noteDrafts => {
    for (final k in _prefs.getKeys())
      if (k.startsWith(_kDraft)) k.substring(_kDraft.length): ?_prefs.getString(k),
  };
  Future<void> setNoteDraft(String noteId, String? json) =>
      json == null ? _prefs.remove('$_kDraft$noteId') : _prefs.setString('$_kDraft$noteId', json);

  /// The note a camera or a picker was opened for, kept in case Android stops the app meanwhile.
  static const _kPickingFor = 'picking_for';
  String? get pickingFor => _prefs.getString(_kPickingFor);
  Future<void> setPickingFor(String? noteId) =>
      noteId == null ? _prefs.remove(_kPickingFor) : _prefs.setString(_kPickingFor, noteId);

  static const _kSidebarWidth = 'sidebar_width';
  static const _kSidebarCollapsed = 'sidebar_collapsed';

  /// Saved quietly (no rebuild of the app): the sidebar keeps its own copy while used.
  double? get sidebarWidth => _prefs.getDouble(_kSidebarWidth);
  bool get sidebarCollapsed => _prefs.getBool(_kSidebarCollapsed) ?? false;
  Future<void> saveSidebar({required double width, required bool collapsed}) async {
    await _prefs.setDouble(_kSidebarWidth, width);
    await _prefs.setBool(_kSidebarCollapsed, collapsed);
  }
}
