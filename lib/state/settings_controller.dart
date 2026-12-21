import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../core/utils/currencies.dart';
import '../core/utils/formatters.dart';

class SettingsController extends ChangeNotifier {
  final SharedPreferences _prefs;

  SettingsController(this._prefs) {
    _apply();
  }

  static const _kTheme = 'theme_mode';
  static const _kCurrency = 'currency';
  static const _kCurrencyCode = 'currency_code';
  static const _kGrouping = 'grouping';
  static const _kDecimals = 'decimals';
  static const _kWeekStart = 'week_start';
  static const _kName = 'profile_name';
  static const _kAddress = 'profile_address';
  static const _kPhone = 'profile_phone';
  static const _kUserId = 'local_user_id';
  static const _kLastAccount = 'last_account';
  static const _kOnboarded = 'onboarded';

  ThemeMode get themeMode => ThemeMode.values.firstWhere(
    (m) => m.name == _prefs.getString(_kTheme),
    orElse: () => ThemeMode.system,
  );

  /// Before one is picked: the device's region's, or for books started when the app only knew rupees, the one matching their symbol.
  Currency get currencyInfo {
    final picked = Currency.byCode(_prefs.getString(_kCurrencyCode));
    if (picked != null) return picked;
    final symbol = _prefs.getString(_kCurrency);
    if (symbol != null) {
      return currencies.where((c) => c.symbol == symbol).firstOrNull ?? Currency.byCode('PKR')!;
    }
    return Currency.forCountry(country) ??
        Currency.forCountry(PlatformDispatcher.instance.locale.countryCode) ??
        Currency.byCode('USD')!;
  }

  static const _kCountry = 'country_code';

  String? get country => _prefs.getString(_kCountry);
  Future<void> setCountry(String code) => _set(_prefs.setString(_kCountry, code));

  static const _kInstallId = 'install_id';
  static const _kInstallReported = 'install_reported';

  /// Separate from [userId], so it cannot be tied to their account or their books.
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

  String get currency => _prefs.getString(_kCurrency) ?? currencyInfo.symbol;
  NumberGrouping get grouping => NumberGrouping.values.firstWhere(
    (g) => g.name == _prefs.getString(_kGrouping),
    orElse: () => currencyInfo.grouping,
  );
  int get decimals => _prefs.getInt(_kDecimals) ?? 0;

  int get weekStart => _prefs.getInt(_kWeekStart) ?? DateTime.monday;

  String get name => _prefs.getString(_kName) ?? '';
  String get address => _prefs.getString(_kAddress) ?? '';
  String get phone => _prefs.getString(_kPhone) ?? '';
  String? get lastAccountId => _prefs.getString(_kLastAccount);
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
    await _set(_prefs.setString(_kUserId, const Uuid().v4()));
  }

  Future<void> eraseAll() => _set(_prefs.clear());

  Future<void> setName(String v) => _set(_prefs.setString(_kName, v.trim()));

  static const _kNotifyChanges = 'notify_changes';

  bool get notifyChanges => _prefs.getBool(_kNotifyChanges) ?? true;
  Future<void> setNotifyChanges(bool v) => _set(_prefs.setBool(_kNotifyChanges, v));

  static const _kRemindMe = 'due_reminders';

  bool get remindMe => _prefs.getBool(_kRemindMe) ?? true;
  Future<void> setRemindMe(bool v) => _set(_prefs.setBool(_kRemindMe, v));

  static const _kTellOthers = 'tell_others';

  bool get tellOthers => _prefs.getBool(_kTellOthers) ?? true;
  Future<void> setTellOthers(bool v) => _set(_prefs.setBool(_kTellOthers, v));

  static const _kRemindersSaid = 'reminders_said';

  /// Not a preference, so it does not notify listeners.
  Set<String> get remindersSaid => {...?_prefs.getStringList(_kRemindersSaid)};
  Future<void> setRemindersSaid(Set<String> v) => _prefs.setStringList(_kRemindersSaid, v.toList());

  static const _kGoalMarks = 'goal_marks';

  /// Not a preference, so it does not notify listeners.
  Map<String, int> get goalMarks => {
    for (final s in _prefs.getStringList(_kGoalMarks) ?? const <String>[])
      if (s.split(':') case [final id, final mark]) id: int.tryParse(mark) ?? 0,
  };
  Future<void> setGoalMarks(Map<String, int> v) =>
      _prefs.setStringList(_kGoalMarks, [for (final MapEntry(:key, :value) in v.entries) '$key:$value']);

  static const _kUnread = 'unread_changes';

  Set<String> get unreadChanges => {...?_prefs.getStringList(_kUnread)};
  Future<void> setUnreadChanges(Set<String> ids) async {
    // The newest few hundred are plenty for a badge.
    final list = ids.toList();
    await _prefs.setStringList(_kUnread, list.length > 500 ? list.sublist(list.length - 500) : list);
  }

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
    ThemeMode.system =>
      MediaQuery.platformBrightnessOf(context) == Brightness.dark,
  };

  void _apply() {
    Fmt.currency = currency;
    Fmt.grouping = grouping;
    Fmt.decimals = decimals;
  }

  Future<void> _set(Future<bool> write) async {
    await write;
    _apply();
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode m) => _set(_prefs.setString(_kTheme, m.name));

  Future<void> toggleDark(BuildContext context) =>
      setThemeMode(isDark(context) ? ThemeMode.light : ThemeMode.dark);

  Future<void> setCurrency(String v) => _set(_prefs.setString(_kCurrency, v.trim()));

  Future<void> setCurrencyCode(String code) async {
    final c = Currency.byCode(code);
    if (c == null) return;
    await _prefs.setString(_kCurrencyCode, c.code);
    await _prefs.setString(_kGrouping, c.grouping.name);
    await _set(_prefs.setString(_kCurrency, c.symbol));
  }

  /// So a currency guessed from the device's region stays put.
  Future<void> keepCurrency() async {
    if (_prefs.getString(_kCurrency) == null) await setCurrencyCode(currencyInfo.code);
  }

  Future<void> setGrouping(NumberGrouping g) =>
      _set(_prefs.setString(_kGrouping, g.name));
  Future<void> setDecimals(int d) => _set(_prefs.setInt(_kDecimals, d));
  Future<void> setWeekStart(int d) => _set(_prefs.setInt(_kWeekStart, d));
  Future<void> setOnboarded() => _set(_prefs.setBool(_kOnboarded, true));

  Future<void> setProfile({
    required String name,
    required String address,
    required String phone,
  }) async {
    await _prefs.setString(_kName, name.trim());
    await _prefs.setString(_kAddress, address.trim());
    await _set(_prefs.setString(_kPhone, phone.trim()));
  }

  Future<void> setLastAccount(String id) => _prefs.setString(_kLastAccount, id);

  static const _kSidebarWidth = 'sidebar_width';
  static const _kSidebarCollapsed = 'sidebar_collapsed';

  /// Saved quietly (no rebuild of the app): the sidebar keeps its own copy while used.
  double? get sidebarWidth => _prefs.getDouble(_kSidebarWidth);
  bool get sidebarCollapsed => _prefs.getBool(_kSidebarCollapsed) ?? false;
  Future<void> saveSidebar({required double width, required bool collapsed}) async {
    await _prefs.setDouble(_kSidebarWidth, width);
    await _prefs.setBool(_kSidebarCollapsed, collapsed);
  }

  static const _kMenuGroupOpen = 'menu_reports_open';
  static const _kLastType = 'last_account_type';

  bool get menuGroupOpen => _prefs.getBool(_kMenuGroupOpen) ?? true;
  Future<void> saveMenuGroupOpen(bool open) => _prefs.setBool(_kMenuGroupOpen, open);

  /// The type of the account open last time, so the menu drawn before the ledger is read is already that account's.
  String? get lastTypeCode => _prefs.getString(_kLastType);
  Future<void> saveLastType(String? code) async {
    if (code == lastTypeCode) return;
    code == null ? await _prefs.remove(_kLastType) : await _prefs.setString(_kLastType, code);
  }

  static const _kEntryDraft = 'entry_draft';

  /// Not a preference, so it does not notify listeners.
  String? get entryDraft => _prefs.getString(_kEntryDraft);

  Future<void> setEntryDraft(String? json) =>
      json == null ? _prefs.remove(_kEntryDraft) : _prefs.setString(_kEntryDraft, json);
}
