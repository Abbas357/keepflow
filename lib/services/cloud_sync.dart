import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/config/cloud_config.dart';
import '../data/db/app_database.dart';
import '../data/models/models.dart';
import '../data/repositories/move_repository.dart';
import '../data/repositories/note_repository.dart';
import '../data/repositories/version_repository.dart';
import '../state/app_controller.dart';
import '../state/settings_controller.dart';
import '../state/versions.dart';
import 'auth_popup_io.dart' if (dart.library.js_interop) 'auth_popup_web.dart';
import 'file_cloud.dart';
import 'files.dart';
import 'install_report.dart';
import 'notifier.dart';
import 'push.dart';

enum SyncState { unavailable, signedOut, syncing, synced, offline, failed }

/// The device is the source of truth: every read and write goes to local SQLite, and this class syncs behind it.
class CloudSync extends ChangeNotifier with WidgetsBindingObserver {
  final AppController app;
  final SettingsController settings;

  /// The bytes of pictures, videos and files, which go their own way after the rows.
  final Files? files;

  CloudSync(this.app, this.settings, {this.files});

  static const _pageSize = 500;

  /// A version holds a whole note, so few of them go in one request, up or down.
  static const _versionPage = 20;

  static int _pageOf(String table) => table == 'note_versions' ? _versionPage : _pageSize;

  static const _uploadDelay = Duration(seconds: 10);

  static const _checkEvery = Duration(minutes: 5);
  static const _nilId = '00000000-0000-0000-0000-000000000000';

  /// Postgres errors that mean the cloud will never take this row; it is skipped so it cannot hold back everything queued after it.
  static const _rejectCodes = {'42501', '23503', '23505', '23514', '23502', '22P02', '22003'};

  /// Tables where the later change wins. Here updated_at is the device's stamp of the change; the cloud keeps it
  /// as changed_at and has its own updated_at to page by (see 0002_notes.sql).
  static const _changeStamped = {'notes', 'note_blocks', 'reminders', 'note_files'};

  /// Changes that tell no one: members are told by their invitation, and the others come with a change that tells.
  static const _quiet = {'account_members', 'reminders', 'note_files', 'note_versions', 'activity'};

  /// Someone who writes for an hour is one piece of news, not a hundred.
  static const _tellAgainAfter = Duration(minutes: 10);
  final _told = <String, DateTime>{};

  /// Columns that hold a moment without `_at` at the end of their name.
  static const _moments = {'at', 'snoozed_until'};

  SyncState status = SyncState.unavailable;
  DateTime? lastSynced;

  bool signingIn = false;

  int pending = 0;

  int rejected = 0;
  String? error;

  List<Invitation> invitations = const [];

  late final Push _pushes = Push(_client);

  void Function(String accountId)? _onOpenAccount;
  String? _openPending;

  set onOpenAccount(void Function(String accountId)? open) {
    _onOpenAccount = open;
    final waiting = _openPending;
    if (open != null && waiting != null) {
      _openPending = null;
      open(waiting);
    }
  }

  void _openFromPush(String accountId) {
    final open = _onOpenAccount;
    if (open == null) {
      _openPending = accountId;
    } else {
      open(accountId);
    }
  }

  StreamSubscription<AuthState>? _auth;
  RealtimeChannel? _channel;
  final _tableChannels = <String, RealtimeChannel>{};

  /// Tables the cloud project does not have yet (a migration still to be run). Their rows wait in the outbox.
  final _cloudLacks = <String, DateTime>{};

  /// Columns of [AppDatabase.laterColumns] the cloud project does not have yet, by (table, column).
  final _cloudLacksColumn = <(String, String), DateTime>{};

  /// Rows that wait in the outbox for a column the cloud lacks, by table: not counted as changes to sync.
  final _held = <String, Set<String>>{};
  static const _askAgainAfter = Duration(minutes: 30);
  Timer? _debounce;
  Timer? _periodic;
  String? _uid;
  int _seenRevision = 0;
  AuthPopup? _popup;
  Timer? _signInBackedOut;
  bool _running = false;
  bool _deleting = false;
  bool _showingArrivals = false;
  bool _again = false;
  bool _leaving = false;

  Database get _db => app.repo.db;
  SupabaseClient get _client => Supabase.instance.client;

  bool get available => CloudConfig.enabled;
  User? get user => available ? _client.auth.currentUser : null;
  bool get signedIn => user != null;

  String get name {
    final meta = user?.userMetadata ?? const {};
    final n = (meta['full_name'] ?? meta['name'] ?? '') as String;
    return n.trim().isNotEmpty ? n.trim() : (user?.email ?? 'You');
  }

  String? get email => user?.email;
  String? get avatarUrl {
    final meta = user?.userMetadata ?? const {};
    return (meta['avatar_url'] ?? meta['picture']) as String?;
  }

  /// Call once, after the app has loaded.
  Future<void> start() async {
    if (!available) return;
    status = SyncState.signedOut;
    _seenRevision = app.revision;
    app.addListener(_onApp);
    WidgetsBinding.instance.addObserver(this);
    await _countPending();
    _auth = _client.auth.onAuthStateChange.listen(
      (s) => unawaited(_onAuth(s.session?.user)),
      onError: (Object e) {
        error = '$e';
        notifyListeners();
      },
    );
    try {
      await _onAuth(_client.auth.currentUser);
    } catch (e) {
      status = SyncState.failed;
      error = '$e';
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _auth?.cancel();
    _signInBackedOut?.cancel();
    _debounce?.cancel();
    _periodic?.cancel();
    _channel?.unsubscribe();
    _stopTableChannels();
    if (available) {
      app.removeListener(_onApp);
      WidgetsBinding.instance.removeObserver(this);
    }
    super.dispose();
  }

  /// The window must open straight from the tap, so nothing here waits first.
  Future<void> signIn() async {
    if (signingIn) {
      _popup?.focus();
      return;
    }
    _setSigningIn(true);
    try {
      if (kIsWeb) {
        await _signInOnWeb();
      } else if (defaultTargetPlatform == TargetPlatform.android) {
        await _signInOnAndroid();
      } else {
        await _client.auth.signInWithOAuth(
          OAuthProvider.google,
          redirectTo: CloudConfig.redirectUrl,
          queryParams: _signInQuery,
        );
      }
    } catch (_) {
      _setSigningIn(false);
      rethrow;
    }
  }

  static const _signInQuery = {'prompt': 'select_account'};

  Future<void> _signInOnWeb() async {
    final popup = AuthPopup.open();
    // Blocked: the whole tab goes to Google and comes back instead.
    if (popup == null) {
      await _client.auth.signInWithOAuth(
        OAuthProvider.google,
        redirectTo: CloudConfig.redirectUrl,
        queryParams: _signInQuery,
      );
      return;
    }
    _popup = popup;
    try {
      final OAuthResponse start;
      try {
        start = await _client.auth.getOAuthSignInUrl(
          provider: OAuthProvider.google,
          redirectTo: '${CloudConfig.redirectUrl}${AuthPopup.callbackPage}',
          queryParams: _signInQuery,
        );
      } catch (_) {
        popup.close();
        rethrow;
      }
      popup.go(start.url);
      final result = await popup.result;
      final code = result.code;
      if (code != null) {
        await _client.auth.exchangeCodeForSession(code);
      } else if (result.error != null && result.error != 'access_denied') {
        throw AuthException(result.error!);
      }
    } finally {
      _popup = null;
      _setSigningIn(false);
    }
  }

  /// Not `signInWithOAuth`: on Android it always sends Google sign-in out to the browser app.
  Future<void> _signInOnAndroid() async {
    final start = await _client.auth.getOAuthSignInUrl(
      provider: OAuthProvider.google,
      redirectTo: CloudConfig.redirectUrl,
      queryParams: _signInQuery,
    );
    final tab = await supportsLaunchMode(LaunchMode.inAppBrowserView);
    await launchUrl(Uri.parse(start.url), mode: tab ? LaunchMode.inAppBrowserView : LaunchMode.externalApplication);
  }

  void _setSigningIn(bool on) {
    _signInBackedOut?.cancel();
    if (signingIn == on) return;
    signingIn = on;
    notifyListeners();
  }

  Future<void> signOut() async {
    // No Undo is left to wait for.
    _leaving = true;
    try {
      await sync();
    } catch (_) {
    } finally {
      _leaving = false;
    }
    await _leave(settings.forgetCloudUser);
  }

  /// Throws with nothing changed if the cloud cannot be reached or refuses.
  Future<void> deleteAccount() async {
    // No sync may run alongside: one finishing after the wipe below would write downloaded rows back to the device.
    _deleting = true;
    _debounce?.cancel();
    try {
      while (_running) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final stored = await files?.owned() ?? const [];
      await deleteFromCloud();
      await _removeFiles(stored);
    } catch (_) {
      _deleting = false;
      rethrow;
    }
    // Before the wipe, which takes the only id that can find this record.
    try {
      await InstallReport.delete(settings);
    } catch (_) {
      // The account is already gone, and this record has no link to it.
    }
    rejected = 0;
    error = null;
    await _leave(settings.eraseAll);
    _deleting = false;
  }

  /// Storage keeps files when the rows that name them go. Only after the account is gone, for a deletion that failed
  /// must leave every file; `files_to_clear` (0005_files.sql) lets their owner do it then.
  Future<void> _removeFiles(List<String> paths) async {
    if (paths.isEmpty) return;
    for (var left = 3; left > 0; left--) {
      try {
        return await fileCloud.remove(paths);
      } on Object catch (e) {
        debugPrint('KeepFlow: files of the deleted account are still there (${e.runtimeType})');
      }
    }
  }

  late final _files = SupabaseFiles(_client);
  FileCloud get fileCloud => _files;

  @protected
  Future<void> deleteFromCloud() => _client.rpc<void>('delete_my_account');

  Future<void> _leave(Future<void> Function() forget) async {
    // While still signed in, so the server forgets this phone.
    await _pushes.stop();
    try {
      await _client.auth.signOut(scope: SignOutScope.local);
    } catch (_) {}
    await _onAuth(null);
    invitations = const [];
    await _wipeLocal();
    await forget();
    await app.reload();
    _seenRevision = app.revision;
    await _countPending();
    notifyListeners();
  }

  Future<void> _onAuth(User? u) async {
    if (u != null) _setSigningIn(false);
    if (u?.id == _uid) return;
    _uid = u?.id;
    _cloudLacks.clear();
    _held.clear();
    _told.clear();
    if (u == null) {
      unawaited(_pushes.stop());
      _periodic?.cancel();
      await _channel?.unsubscribe();
      _channel = null;
      _stopTableChannels();
      status = SyncState.signedOut;
      notifyListeners();
      return;
    }
    await _adopt(u);
    _listenForChanges();
    _periodic?.cancel();
    _periodic = Timer.periodic(_checkEvery, (_) => _schedule(Duration.zero));
    await sync();
    await updatePush();
  }

  Future<void> updatePush() async {
    if (!Push.available) return;
    if (signedIn && settings.notifyChanges) {
      await _pushes.start(
        // Android shows nothing for a push while the app is open.
        onArrived: (title, body, accountId) {
          if (!settings.isMuted(accountId)) unawaited(Notifier.show(title, body));
          _schedule(Duration.zero);
        },
        onOpened: _openFromPush,
      );
    } else {
      await _pushes.stop();
    }
  }

  /// Categories left by someone who never signed out are removed first, so one person's notes never upload into another's account.
  Future<void> _adopt(User u) async {
    final tied = settings.cloudUserId;
    if (tied == u.id) return;
    if (tied != null) await _wipeLocal();

    final old = settings.userId;
    await _db.transaction((txn) async {
      await txn.rawUpdate('UPDATE accounts SET owner_id = ? WHERE owner_id = ?', [u.id, old]);
      await txn.rawUpdate('UPDATE account_members SET user_id = ? WHERE user_id = ?', [u.id, old]);
      await txn.rawUpdate('UPDATE notes SET created_by = ? WHERE created_by = ?', [u.id, old]);
      await txn.rawUpdate('UPDATE notes SET edited_by = ? WHERE edited_by = ?', [u.id, old]);
      await txn.rawUpdate('UPDATE reminders SET user_id = ? WHERE user_id = ?', [u.id, old]);
      await txn.rawUpdate('UPDATE reminders SET created_by = ? WHERE created_by = ?', [u.id, old]);
      await txn.rawUpdate('UPDATE note_versions SET made_by = ? WHERE made_by = ?', [u.id, old]);
      await txn.rawUpdate('UPDATE activity SET made_by = ? WHERE made_by = ?', [u.id, old]);
      await _setMeta(txn, 'fresh', '1');
    });
    await settings.setCloudUser(u.id);
    if (settings.name.trim().isEmpty && name != (u.email ?? 'You')) {
      await settings.setName(name);
    }
    await app.reload();
    _seenRevision = app.revision;
  }

  void _onApp() {
    if (app.revision == _seenRevision) return;
    _seenRevision = app.revision;
    // The screen refreshing with downloaded rows is not a change to upload.
    if (_showingArrivals) return;
    unawaited(_countPending());
    if (signedIn) _schedule(_uploadDelay);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && signedIn) {
      // A migration may have been run meanwhile.
      _cloudLacks.clear();
      _schedule(Duration.zero);
    }
    // Back from the Custom Tab with no session on its way: they closed it without signing in.
    if (state == AppLifecycleState.resumed && signingIn && _popup == null) {
      _signInBackedOut?.cancel();
      _signInBackedOut = Timer(const Duration(seconds: 5), () => _setSigningIn(false));
    }
    if (state == AppLifecycleState.paused) _signInBackedOut?.cancel();
  }

  void _schedule(Duration after) {
    _debounce?.cancel();
    _debounce = Timer(after, () => unawaited(sync()));
  }

  /// The message itself is not used: the download fetches everything newer than the last one.
  void _listenForChanges() {
    unawaited(_channel?.unsubscribe());
    _stopTableChannels();
    var channel = _client.channel('keepflow-${_uid ?? ''}');
    for (final t in AppDatabase.baseTables) {
      channel = channel.onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: t,
        callback: (_) => _schedule(const Duration(milliseconds: 600)),
      );
    }
    _channel = channel.subscribe();
  }

  /// A newer table gets a channel of its own: a table the cloud lacks fails the whole channel it is in.
  void _listenTo(String table) {
    final uid = _uid;
    if (uid == null || _tableChannels.containsKey(table)) return;
    _tableChannels[table] = _client
        .channel('keepflow-$uid-$table')
        .onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: table,
          callback: (_) => _schedule(const Duration(milliseconds: 600)),
        )
        .subscribe();
  }

  void _stopTableChannels() {
    for (final c in _tableChannels.values) {
      unawaited(c.unsubscribe());
    }
    _tableChannels.clear();
  }

  bool _lacks(String table) {
    final at = _cloudLacks[table];
    return at != null && DateTime.now().difference(at) < _askAgainAfter;
  }

  /// Only a table newer than [AppDatabase.baseTables] may be missing; it is left alone for a while, with no error shown.
  bool _waitsForCloud(String table, PostgrestException e) {
    if (AppDatabase.baseTables.contains(table)) return false;
    // PostgREST's "not in the schema cache", or Postgres's own "no such relation".
    if (e.code != 'PGRST205' && e.code != '42P01') return false;
    _cloudLacks[table] = DateTime.now();
    debugPrint('KeepFlow sync: the cloud has no "$table" table yet; its changes wait on this device');
    return true;
  }

  /// A column added after its table's first migration, whose migration is still to be run: rows that hold its
  /// default go up without it, and the others wait in the outbox. True when [e] says so.
  bool _lacksColumn(String table, PostgrestException e) {
    // PostgREST's "column not in the schema cache", or Postgres's own "no such column".
    if (e.code != 'PGRST204' && e.code != '42703') return false;
    final later = AppDatabase.laterColumns[table]?.keys ?? const <String>[];
    final column = later.where((c) => e.message.contains("'$c'") || e.message.contains('"$c"')).firstOrNull;
    if (column == null) return false;
    _cloudLacksColumn[(table, column)] = DateTime.now();
    debugPrint('KeepFlow sync: the cloud has no "$table.$column" column yet; rows that need it wait on this device');
    return true;
  }

  /// [rows] as the cloud can take them now, and the ids of those that must wait for a column it lacks.
  (List<Map<String, Object?>>, Set<String>) _withoutLacking(String table, List<Map<String, Object?>> rows) {
    final defaults = AppDatabase.laterColumns[table] ?? const <String, Object>{};
    final loose = AppDatabase.looseColumns[table] ?? const <String>{};
    final now = DateTime.now();
    final lacks = {
      for (final c in defaults.keys)
        if (_cloudLacksColumn[(table, c)] case final at? when now.difference(at) < _askAgainAfter) c,
    };
    if (lacks.isEmpty) return (rows, const {});
    final send = <Map<String, Object?>>[];
    final held = <String>{};
    for (final r in rows) {
      if (lacks.any((c) => !loose.contains(c) && r[c] != null && r[c] != defaults[c])) {
        held.add(r['id'] as String);
      } else {
        send.add({
          for (final e in r.entries)
            if (!lacks.contains(e.key)) e.key: e.value,
        });
      }
    }
    return (send, held);
  }

  /// Safe to call any time. A call during a run makes it go round once more and waits for that round,
  /// so on return what the caller just did is through.
  Future<void> sync() {
    if (!signedIn || _deleting) return Future.value();
    if (_syncing case final running?) {
      _again = true;
      return running;
    }
    return _syncing = () async {
      try {
        // A call that came after the last round's check still gets its round.
        do {
          await _run();
        } while (_again && signedIn && !_deleting);
      } finally {
        _syncing = null;
      }
    }();
  }

  Future<void>? _syncing;

  Future<void> _run() async {
    _running = true;
    status = SyncState.syncing;
    notifyListeners();
    var arrived = false;
    try {
      var rounds = 0;
      do {
        _again = false;
        arrived = await _dropStarter() || arrived;
        await _keepLosers();
        await _push();
        arrived = await _pull() || arrived;
        // What a move left to send goes in a round of its own; a few are enough, and the next sync goes on.
        if (await _settleMoves()) {
          arrived = true;
          if (++rounds < 4) _again = true;
        }
      } while (_again);
      if (arrived) {
        arrived = false;
        await _showArrivals();
      }
      await _syncMutes();
      await _refreshInvitations();
      status = SyncState.synced;
      lastSynced = DateTime.now();
      error = null;
    } on PostgrestException catch (e) {
      status = SyncState.failed;
      error = e.message;
    } on AuthException catch (e) {
      status = SyncState.failed;
      error = e.message;
    } catch (e) {
      status = SyncState.offline;
      error = '$e';
    } finally {
      // The connection went after some had come: the next sync would find nothing new, and they would not show.
      if (arrived) {
        try {
          await _showArrivals();
        } on Object catch (e) {
          debugPrint('KeepFlow sync: what came could not be shown (${e.runtimeType})');
        }
      }
      _running = false;
      await _countPending();
      notifyListeners();
      if (status == SyncState.synced && signedIn && !_deleting) {
        unawaited(files?.online(fileCloud));
        // A move just made waits for its Undo to pass.
        if (await app.notes.moves.fresh()) _schedule(MoveRepository.undoFor);
      } else {
        files?.offline();
      }
    }
  }

  Future<void> _showArrivals() async {
    _showingArrivals = true;
    try {
      await app.syncArrived();
    } finally {
      _showingArrivals = false;
    }
  }

  /// The empty "My notes" made at first launch goes if nothing was put in it and the cloud has categories.
  Future<bool> _dropStarter() async {
    if (await _meta(_db, 'fresh') == null) return false;
    final cloud = await _client.from('accounts').select('id').limit(1);
    final untouched =
        await _count('SELECT COUNT(*) FROM notes') == 0 &&
        await _count('SELECT COUNT(*) FROM categories') == 0 &&
        await _count("SELECT COUNT(*) FROM account_members WHERE role != 'owner'") == 0 &&
        await _count('SELECT COUNT(*) FROM accounts') <= 1;
    final drop = cloud.isNotEmpty && untouched;
    await _db.transaction((txn) async {
      if (drop) {
        await AppDatabase.quietly(txn, () async {
          for (final t in AppDatabase.syncedTables.reversed) {
            await txn.delete(t);
          }
          await txn.delete('sync_outbox');
        });
      }
      await txn.delete('sync_meta', where: 'key = ?', whereArgs: ['fresh']);
    });
    return drop;
  }

  Future<void> _push() async {
    final changed = <String>{};
    final notesIn = <String>{};
    _held.clear();
    for (final table in AppDatabase.syncedTables) {
      if (_lacks(table)) continue;
      // Read past rows held back for a column the cloud lacks, which stay queued.
      var after = 0;
      while (true) {
        final queued = await _db.query(
          'sync_outbox',
          where: 'tbl = ? AND seq > ?',
          whereArgs: [table, after],
          orderBy: 'seq',
          limit: table == 'note_versions' ? _versionPage : 200,
        );
        if (queued.isEmpty) break;
        after = queued.last['seq'] as int;

        final changedIds = [
          for (final q in queued)
            if (q['op'] == 'upsert') q['row_id'] as String,
        ];
        final found = changedIds.isEmpty
            ? const <Map<String, Object?>>[]
            : table == 'note_versions'
            ? await VersionRepository.rows(_db, changedIds)
            : await _db.query(table, where: 'id IN (${_marks(changedIds.length)})', whereArgs: changedIds);
        // Asked after the rows are read: a note moved meanwhile waits, and its rows from before the move are not sent.
        final moving = await app.notes.moves.held();
        final waiting = {
          for (final r in found)
            if (moving.has(table, r)) r['id']! as String,
        };
        final upserts = [
          for (final r in found)
            if (!waiting.contains(r['id'])) r,
        ];
        final deletes = [
          for (final q in queued)
            if (q['op'] == 'delete') q['row_id'] as String,
        ];

        var held = const <String>{};
        var sent = const <String, (String, String)>{};
        if (upserts.isNotEmpty) {
          final owned = table == 'categories' ? const <String>{} : await _ownedAccounts();
          final payload = [for (final r in upserts) ?_toCloud(table, r, owned)];
          final waits = await _upload(table, payload);
          if (waits == null) break;
          held = waits;
          _held.putIfAbsent(table, () => {}).addAll(held);
          if (_keepsLosers.contains(table)) {
            sent = {
              for (final r in payload)
                if (!held.contains(r['id']))
                  r['id'] as String: (
                    r['updated_at'] as String? ?? '',
                    (r[table == 'notes' ? 'title' : 'text'] as String?) ?? '',
                  ),
            };
          }
          if (!_quiet.contains(table)) {
            final told = [
              for (final r in payload)
                if (!held.contains(r['id'])) (r['account_id'] ?? r['id']) as String,
            ];
            changed.addAll(told);
            if (table.startsWith('note')) notesIn.addAll(told);
          }
        }
        // Categories are only soft-deleted in the cloud; people removed from one are really removed.
        if (deletes.isNotEmpty && table == 'account_members') {
          await _guard(() => _client.from(table).delete().inFilter('id', deletes));
        }

        final seqs = [
          for (final q in queued)
            if (!held.contains(q['row_id']) && !waiting.contains(q['row_id'])) q['seq'],
        ];
        if (seqs.isNotEmpty) {
          await _db.delete('sync_outbox', where: 'seq IN (${_marks(seqs.length)})', whereArgs: seqs);
        }
        // Changed again while it went up: what the cloud has of it now is what was just sent (see _keepLosers).
        if (sent.isNotEmpty) {
          for (final q in await _db.query(
            'sync_outbox',
            columns: ['row_id'],
            where: 'tbl = ? AND row_id IN (${_marks(sent.length)})',
            whereArgs: [table, ...sent.keys],
          )) {
            final (stamp, words) = sent[q['row_id']]!;
            await _db.update(
              'sync_outbox',
              {'base': stamp, 'base_text': words},
              where: 'tbl = ? AND row_id = ?',
              whereArgs: [table, q['row_id']],
            );
          }
        }
      }
    }
    await _tellOthers(changed, notesIn);
  }

  /// Finishes the moves to another top category that can be finished: the cloud is given the new notes and told that
  /// the old ones are gone in one statement, so for everyone else a note goes from one place to the other at once.
  /// Only when all that the new notes hold is there. True when there is something to send now.
  Future<bool> _settleMoves() async {
    final moves = app.notes.moves;
    var more = false;
    for (final batch in await moves.ready(now: _leaving)) {
      moves.settling(batch, true);
      try {
        more = await _settle(batch) || more;
      } finally {
        moves.settling(batch, false);
      }
    }
    return more;
  }

  Future<bool> _settle(String batch) async {
    final moves = app.notes.moves;
    final (olds, _) = await moves.notesOf(batch);
    if (_lacks('notes') || _lacks('note_blocks')) return false;
    final columns = await _columns('notes');
    final theirs = <String, Map<String, Object?>>{};
    for (var i = 0; i < olds.length; i += 100) {
      final chunk = olds.sublist(i, i + 100 > olds.length ? olds.length : i + 100);
      for (final r in await _client.from('notes').select().inFilter('id', chunk)) {
        final row = _toLocal('notes', r, columns);
        theirs[row['id']! as String] = row;
      }
    }
    // What others wrote in the old notes since goes along, and goes up first.
    final carried = await moves.carry(batch, theirs);
    final (_, news) = await moves.notesOf(batch);
    if (carried || await _waitsIn(news) || await _queued('categories', await moves.placesOf(batch))) {
      moves.release(batch);
      return true;
    }

    final ids = [...olds, ...news];
    final seqs = <int>[];
    final rows = <Map<String, Object?>>[];
    for (var i = 0; i < ids.length; i += 400) {
      final chunk = ids.sublist(i, i + 400 > ids.length ? ids.length : i + 400);
      for (final q in await _db.query(
        'sync_outbox',
        columns: ['seq'],
        where: "tbl = 'notes' AND row_id IN (${_marks(chunk.length)})",
        whereArgs: chunk,
      )) {
        seqs.add(q['seq']! as int);
      }
      rows.addAll(await _db.query('notes', where: 'id IN (${_marks(chunk.length)})', whereArgs: chunk));
    }
    final payload = [
      for (final r in rows)
        _toCloud('notes', {
          ...r,
          if (r['deleted_at'] != null) ...{
            'title': '',
            // After every change the cloud has of it, whatever the clocks of the devices say.
            'updated_at': _laterOf(r['updated_at']! as String, theirs[r['id']]?['updated_at'] as String?),
          },
        }, const {})!,
    ];
    for (var tries = 0; ; tries++) {
      final (send, held) = _withoutLacking('notes', payload);
      if (held.isNotEmpty) return false;
      try {
        await _client.from('notes').upsert(send);
        break;
      } on PostgrestException catch (e) {
        if (tries < AppDatabase.laterColumns['notes']!.length && _lacksColumn('notes', e)) continue;
        if (!_rejectCodes.contains(e.code)) rethrow;
        // They may not write in one of the two any more, or the cloud will not take the note: it stays where it was.
        debugPrint('KeepFlow sync: a move was refused by the cloud: ${e.message}');
        await _movesBack(only: batch);
        return true;
      }
    }
    await _db.transaction((txn) async {
      for (var i = 0; i < seqs.length; i += 400) {
        final chunk = seqs.sublist(i, i + 400 > seqs.length ? seqs.length : i + 400);
        // Changed again meanwhile, a row has a new number and goes up again.
        await txn.delete('sync_outbox', where: 'seq IN (${_marks(chunk.length)})', whereArgs: chunk);
      }
      await AppDatabase.quietly(txn, () async {
        for (final r in payload) {
          if (r['deleted_at'] == null) continue;
          await txn.update('notes', {'updated_at': r['updated_at']}, where: 'id = ?', whereArgs: [r['id']]);
        }
      });
    });
    await moves.finish(batch);
    // Both lists of notes change for the others here too: the emptied rows go up now.
    return true;
  }

  static String _laterOf(String mine, String? theirs) =>
      theirs == null || DateTime.parse(mine).isAfter(DateTime.parse(theirs)) ? mine : stampAfter(theirs);

  /// Whether lines or files of [notes] are still to go up.
  Future<bool> _waitsIn(List<String> notes) async {
    for (final table in ['note_blocks', 'note_files']) {
      if (_lacks(table)) continue;
      for (var i = 0; i < notes.length; i += 400) {
        final chunk = notes.sublist(i, i + 400 > notes.length ? notes.length : i + 400);
        final n = await _count(
          '''SELECT COUNT(*) FROM sync_outbox o JOIN $table t ON t.id = o.row_id
             WHERE o.tbl = ? AND t.note_id IN (${_marks(chunk.length)})''',
          [table, ...chunk],
        );
        if (n > 0) return true;
      }
    }
    return false;
  }

  Future<bool> _queued(String table, List<String> ids) async {
    for (var i = 0; i < ids.length; i += 400) {
      final chunk = ids.sublist(i, i + 400 > ids.length ? ids.length : i + 400);
      final n = await _count('SELECT COUNT(*) FROM sync_outbox WHERE tbl = ? AND row_id IN (${_marks(chunk.length)})', [
        table,
        ...chunk,
      ]);
      if (n > 0) return true;
    }
    return false;
  }

  /// Moves that cannot be finished go back, before what they wrote leaves this device with its category.
  Future<bool> _movesBack({Set<String> shut = const {}, String? only}) async {
    final theirs = <String, Map<String, Object?>>{};
    for (final MapEntry(key: table, value: ids) in (await app.notes.moves.leaving(shut: shut, only: only)).entries) {
      final columns = await _columns(table);
      for (var i = 0; i < ids.length; i += 100) {
        final chunk = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
        for (final r in await _client.from(table).select().inFilter('id', chunk)) {
          theirs[r['id'] as String] = _toLocal(table, r, columns);
        }
      }
    }
    final back = await app.notes.moves.takeBack(shut: shut, only: only, theirs: theirs);
    if (back.isEmpty) return false;
    await app.movesTakenBack(back);
    return true;
  }

  /// Tables whose rows hold words that two devices can both change.
  static const _keepsLosers = {'notes', 'note_blocks'};

  /// Before this device's changes go up. A title or a line changed here that the cloud holds with another stamp
  /// than the one this device started from was changed elsewhere too. The later change shows (keep_later in the
  /// cloud, _write here); the words that lose are kept as a version of the note marked as a conflict.
  Future<void> _keepLosers() async {
    final titles = <String, String>{};
    final swaps = <String, Map<String, VersionLine?>>{};
    final accounts = <String, String>{};
    final mineOnly = <String, bool>{};
    final goneNotes = <String, bool>{};
    final moved = await app.notes.moves.standIns();
    for (final table in _keepsLosers) {
      if (_lacks(table)) continue;
      final bases = {
        for (final q in await _db.query(
          'sync_outbox',
          columns: ['row_id', 'base', 'base_text'],
          where: "tbl = ? AND op = 'upsert' AND base IS NOT NULL",
          whereArgs: [table],
        ))
          q['row_id'] as String: (q['base'] as String, q['base_text'] as String? ?? ''),
      };
      final ids = bases.keys.toList();
      final columns = await _columns(table);
      for (var i = 0; i < ids.length; i += 100) {
        final chunk = ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100);
        final List<Map<String, dynamic>> rows;
        try {
          rows = await _client.from(table).select().inFilter('id', chunk);
        } on PostgrestException catch (e) {
          if (_waitsForCloud(table, e)) break;
          rethrow;
        }
        for (final r in rows) {
          final theirs = _toLocal(table, r, columns);
          final id = theirs['id'] as String;
          final stamp = theirs['updated_at'] as String;
          final (base, started) = bases[id]!;
          if (DateTime.parse(stamp).isAtSameMomentAs(DateTime.parse(base))) continue;
          final mine = (await _db.query(table, where: 'id = ?', whereArgs: [id])).firstOrNull;
          if (mine == null) continue;
          // Seen now: a sync that stops halfway does not keep the same words twice.
          Future<void> seen() => _db.update(
            'sync_outbox',
            {'base': stamp, 'base_text': theirs[table == 'notes' ? 'title' : 'text']},
            where: 'tbl = ? AND row_id = ?',
            whereArgs: [table, id],
          );
          final old = (table == 'notes' ? id : mine['note_id']) as String;
          // On its way to another top category: the note there keeps the words. An Undo compares the title again.
          final away = moved[old];
          final leaves = table == 'notes' && away != null;
          if (!leaves) await seen();
          final since = leaves ? away.stamp : mine['updated_at'] as String;
          final iWin = !DateTime.parse(since).isBefore(DateTime.parse(stamp));
          final loser = iWin ? theirs : mine;
          if (loser['deleted_at'] != null && !(leaves && !iWin)) continue;
          final note = away?.id ?? old;
          // A note gone for good keeps nothing, and nothing new is kept for it.
          final gone = goneNotes[note] ??=
              (await _db.query('notes', columns: ['deleted_at'], where: 'id = ?', whereArgs: [note]))
                  .firstOrNull?['deleted_at'] !=
              null;
          if (gone) continue;
          // Only words the loser wrote are lost: a tick or a move there on the words both began with loses nothing.
          final words = (loser[table == 'notes' ? 'title' : 'text'] as String?) ?? '';
          if (words.isEmpty || words == started) continue;
          if (table == 'notes') {
            if (mine['title'] == theirs['title'] || theirs['deleted_at'] != null) continue;
            if (mine['deleted_at'] != null && !leaves) continue;
            if (leaves) await seen();
            if (iWin) titles[note] = words;
          } else {
            if (mine['text'] == theirs['text'] && mine['deleted_at'] == null && theirs['deleted_at'] == null) continue;
            (swaps[note] ??= {})[moved[id]?.id ?? id] = iWin ? VersionLine.of(Block.fromRow(theirs)) : VersionLine.of(Block.fromRow(mine));
          }
          accounts[note] = away?.account ?? mine['account_id'] as String;
          mineOnly[note] = (mineOnly[note] ?? true) && !iWin;
        }
      }
    }
    for (final MapEntry(key: note, value: account) in accounts.entries) {
      await _db.transaction(
        (txn) => VersionRepository.keep(
          txn,
          accountId: account,
          noteId: note,
          by: mineOnly[note]! ? _uid ?? '' : '',
          reason: VersionReason.conflict,
          title: titles[note],
          swap: swaps[note] ?? const {},
        ),
      );
    }
  }

  /// Gives the ids of rows that stay queued for a column the cloud lacks, or null when it has no such table yet:
  /// then they all stay queued for when it does.
  Future<Set<String>?> _upload(String table, List<Map<String, Object?>> rows) async {
    final later = AppDatabase.laterColumns[table]?.length ?? 0;
    for (var tries = 0; ; tries++) {
      final (send, held) = _withoutLacking(table, rows);
      if (send.isEmpty) return held;
      try {
        await _client.from(table).upsert(send);
      } on PostgrestException catch (e) {
        if (_waitsForCloud(table, e)) return null;
        if (tries < later && _lacksColumn(table, e)) continue;
        if (!_rejectCodes.contains(e.code)) rethrow;
        // One row is refused: send them one by one so the rest still go.
        for (final r in send) {
          await _guard(() => _client.from(table).upsert(r));
        }
      }
      return held;
    }
  }

  Future<void> _guard(Future<void> Function() call) async {
    try {
      await call();
    } on PostgrestException catch (e) {
      if (!_rejectCodes.contains(e.code)) rethrow;
      rejected++;
      error = e.message;
      debugPrint('KeepFlow sync: refused by the cloud: ${e.message}');
    }
  }

  Future<Set<String>> _ownedAccounts() async => {
    for (final r in await _db.query('accounts', columns: ['id'], where: "role = 'owner'")) r['id'] as String,
  };

  Map<String, Object?>? _toCloud(String table, Map<String, Object?> row, Set<String> owned) {
    final r = Map<String, Object?>.of(row);
    switch (table) {
      case 'accounts':
        if (!owned.contains(r['id'])) return null;
        r.remove('role');
        r.remove('sort_order');
        r['is_shared'] = r['is_shared'] == 1;
      case 'account_members':
        // The cloud adds each account's owner itself.
        if (r['role'] == AccountRole.owner.name || !owned.contains(r['account_id'])) return null;
        // An invite has no user until the person accepts it.
        final user = r['user_id'] as String;
        if (user.startsWith('email:')) r['user_id'] = null;
    }
    if (_changeStamped.contains(table)) r['changed_at'] = r['updated_at'];
    return r;
  }

  Future<bool> _pull() async {
    var arrived = false;
    for (final table in AppDatabase.syncedTables) {
      if (table == 'account_members') continue;
      arrived = await _pullTable(table) || arrived;
    }
    var visible = await _pullMembers();
    // Categories shared with this user since the last time come down whole; one cut off halfway comes down again.
    final local = {
      for (final r in await _db.query('accounts', columns: ['id'])) r['id'] as String,
    };
    final unfinished = (await _meta(_db, 'arriving'))?.split(',') ?? const <String>[];
    final missing = visible.difference(local)..addAll(unfinished.where(visible.contains));
    if (missing.isNotEmpty) {
      await _setMeta(_db, 'arriving', missing.join(','));
      await _pullAccounts(missing);
      await _db.delete('sync_meta', where: 'key = ?', whereArgs: ['arriving']);
      visible = await _pullMembers();
      arrived = true;
    }
    await _db.transaction((txn) => AppDatabase.quietly(txn, () => _fixRoles(txn)));
    arrived = await _movesBack(shut: await _shut(visible)) || arrived;
    arrived = await _dropLost(visible) || arrived;
    return arrived;
  }

  /// Top categories this person may not write in, or does not see any more. Their own are not among them: not a new
  /// one, and not one they deleted, out of which a move still goes on.
  Future<Set<String>> _shut(Set<String> visible) async => {
    for (final r in await _db.query('accounts', columns: ['id', 'role', 'deleted_at']))
      if (r['role'] == AccountRole.viewer.name ||
          r['role'] != AccountRole.owner.name && (r['deleted_at'] != null || !visible.contains(r['id'])))
        r['id']! as String,
  };

  Future<void> _pullAccounts(Set<String> ids) async {
    final list = ids.toList();
    for (final (table, column) in [
      ('accounts', 'id'),
      for (final t in AppDatabase.syncedTables)
        if (t != 'accounts' && t != 'account_members') (t, 'account_id'),
    ]) {
      if (_lacks(table)) continue;
      final columns = await _columns(table);
      var after = _nilId;
      while (true) {
        final List<Map<String, dynamic>> rows;
        try {
          rows = await _client
              .from(table)
              .select()
              .inFilter(column, list)
              .gt('id', after)
              .order('id', ascending: true)
              .limit(_pageOf(table));
        } on PostgrestException catch (e) {
          if (_waitsForCloud(table, e)) break;
          rethrow;
        }
        if (rows.isEmpty) break;
        await _db.transaction(
          (txn) => AppDatabase.quietly(txn, () async {
            for (final r in rows) {
              await _write(txn, table, _toLocal(table, r, columns));
            }
          }),
        );
        after = rows.last['id'] as String;
        if (rows.length < _pageOf(table)) break;
      }
    }
    // All of it is new to this device, so none of it is news.
    await NoteRepository.seeAll(_db, list);
  }

  /// Accounts this user can no longer see (removed, or left) leave this device too.
  Future<bool> _dropLost(Set<String> visible) async {
    final lost = [
      for (final r in await _db.query('accounts', columns: ['id'], where: "role != 'owner'"))
        if (!visible.contains(r['id'])) r['id'] as String,
    ];
    if (lost.isEmpty) return false;
    final marks = _marks(lost.length);
    await _db.transaction(
      (txn) => AppDatabase.quietly(txn, () async {
        for (final t in AppDatabase.syncedTables.reversed) {
          if (t == 'accounts') continue;
          await txn.delete(t, where: 'account_id IN ($marks)', whereArgs: lost);
        }
        await txn.delete('accounts', where: 'id IN ($marks)', whereArgs: lost);
      }),
    );
    return true;
  }

  Future<bool> _pullTable(String table) async {
    if (_lacks(table)) return false;
    final base = AppDatabase.baseTables.contains(table);
    final idColumn = table == 'accounts' ? 'id' : 'account_id';
    final key = 'cursor:$table';
    final since = await _meta(_db, key);
    // A row stamped just before the last download may be committed just after it; looking back a little catches it.
    var afterTime = since == null
        ? null
        : DateTime.parse(since).toUtc().subtract(const Duration(seconds: 5)).toIso8601String();
    var afterId = _nilId;
    final columns = await _columns(table);
    var arrived = false;

    while (true) {
      var query = _client.from(table).select();
      if (afterTime != null) {
        query = query.or('updated_at.gt."$afterTime",and(updated_at.eq."$afterTime",id.gt.$afterId)');
      }
      final List<Map<String, dynamic>> rows;
      try {
        rows = await query.order('updated_at', ascending: true).order('id', ascending: true).limit(_pageOf(table));
      } on PostgrestException catch (e) {
        if (_waitsForCloud(table, e)) return arrived;
        rethrow;
      }
      if (!base) _listenTo(table);
      if (rows.isEmpty) break;

      final waiting = await _waiting(table);
      await _db.transaction((txn) async {
        await AppDatabase.quietly(txn, () async {
          // A category not on this device yet comes down whole (see _pullAccounts), older rows and all.
          final here = {
            for (final r in await txn.query('accounts', columns: ['id'])) r['id'] as String,
          };
          for (final r in rows) {
            // A newer change on this device wins; it uploads next and comes back down afterwards.
            if (waiting.contains(r['id']) || !here.contains(r[idColumn])) continue;
            if (await _write(txn, table, _toLocal(table, r, columns))) arrived = true;
          }
        });
        final last = rows.last;
        afterTime = _utc(last['updated_at'] as String);
        afterId = last['id'] as String;
        await _setMeta(txn, key, afterTime!);
      });
      if (rows.length < _pageOf(table)) break;
    }
    return arrived;
  }

  /// All members come down each time, so people removed from an account disappear here too.
  Future<Set<String>> _pullMembers() async {
    final rows = await _client.from('account_members').select();
    final columns = await _columns('account_members');
    final waiting = await _waiting('account_members');
    final ids = {for (final r in rows) r['id'] as String};
    final accounts = {for (final r in rows) r['account_id'] as String};

    await _db.transaction((txn) async {
      await AppDatabase.quietly(txn, () async {
        final known = {
          for (final r in await txn.query('accounts', columns: ['id'])) r['id'] as String,
        };
        for (final r in rows) {
          if (waiting.contains(r['id']) || !known.contains(r['account_id'])) continue;
          final row = _toLocal('account_members', r, columns);
          // The cloud's copy of a person replaces the one made here.
          await txn.delete(
            'account_members',
            where: 'account_id = ? AND user_id = ? AND id != ?',
            whereArgs: [row['account_id'], row['user_id'], row['id']],
          );
          await _write(txn, 'account_members', row);
        }
        for (final local in await txn.query('account_members', columns: ['id', 'account_id'])) {
          final id = local['id'] as String;
          if (accounts.contains(local['account_id']) && !ids.contains(id) && !waiting.contains(id)) {
            await txn.delete('account_members', where: 'id = ?', whereArgs: [id]);
          }
        }
      });
    });
    return accounts;
  }

  /// Each account's role here is this user's role in it.
  Future<void> _fixRoles(Transaction txn) => txn.rawUpdate(
    '''UPDATE accounts SET role = COALESCE(
         (SELECT m.role FROM account_members m
          WHERE m.account_id = accounts.id AND m.user_id = ? AND m.status = 'active'),
         CASE WHEN owner_id = ? THEN 'owner' ELSE 'viewer' END)''',
    [_uid, _uid],
  );

  Map<String, Object?> _toLocal(String table, Map<String, dynamic> row, Set<String> columns) {
    final r = <String, Object?>{};
    for (final MapEntry(:key, :value) in row.entries) {
      if (!columns.contains(key) || table == 'accounts' && (key == 'role' || key == 'sort_order')) continue;
      r[key] = switch (value) {
        bool b => b ? 1 : 0,
        Map<String, dynamic> m => jsonEncode(m),
        String s when key.endsWith('_at') || _moments.contains(key) => toIso(DateTime.parse(s)),
        _ => value,
      };
    }
    if (table == 'account_members' && r['user_id'] == null) {
      r['user_id'] = 'email:${(r['email'] as String? ?? '').toLowerCase()}';
    }
    final changed = row['changed_at'];
    if (_changeStamped.contains(table) && changed is String) r['updated_at'] = toIso(DateTime.parse(changed));
    return r;
  }

  /// Not INSERT OR REPLACE: that deletes first, and deleting a top category cascades to what is in it.
  Future<bool> _write(Transaction txn, String table, Map<String, Object?> row) async {
    // Written once and then only blanked (0006_history.sql), so its long lines need not be read to compare.
    if (table == 'note_versions') {
      final old = await txn.query(table, columns: ['deleted_at'], where: 'id = ?', whereArgs: [row['id']]);
      if (old.isEmpty) {
        await txn.insert(table, row);
        return true;
      }
      if (old.first['deleted_at'] != null || row['deleted_at'] == null) return false;
      await txn.update(table, row, where: 'id = ?', whereArgs: [row['id']]);
      return true;
    }
    final existing = await txn.query(table, where: 'id = ?', whereArgs: [row['id']]);
    if (existing.isEmpty) {
      // A category new to this device goes last on Home.
      if (table == 'accounts') {
        final last = await txn.rawQuery('SELECT COALESCE(MAX(sort_order), -1) + 1 AS n FROM accounts');
        row = {...row, 'sort_order': last.first['n']};
      }
      await txn.insert(table, row);
      return true;
    }
    final old = existing.first;
    // A cloud without the column does not say who: not the one who edited before them.
    if (table == 'notes' && !row.containsKey('edited_by') && row['edited_at'] != old['edited_at']) {
      row = {...row, 'edited_by': ''};
    }
    if (table == 'notes') row = {...row, ...laterPrivate(row, old)};
    if (row.entries.every((e) => old[e.key] == e.value)) return false;
    // Gone for good elsewhere: its versions go here too, as the cloud's own copies do (0006_history.sql).
    if (table == 'notes' && row['deleted_at'] != null && old['deleted_at'] == null) {
      await VersionRepository.purge(txn, 'id = ?', [row['id']], isoNow());
    }
    // An older change than the one here: this device's newer one is in the cloud already, or on its way.
    if (_changeStamped.contains(table) &&
        DateTime.parse(row['updated_at'] as String).isBefore(DateTime.parse(old['updated_at'] as String))) {
      if (table != 'notes' || row['private_at'] == null || row['private_at'] == old['private_at']) return false;
      row = {'private': row['private'], 'private_at': row['private_at']};
    }
    await txn.update(table, row, where: 'id = ?', whereArgs: [row['id']]);
    return true;
  }

  Future<void> _refreshInvitations() async {
    final rows = await _client.rpc('my_invitations') as List;
    final list = [for (final r in rows) Invitation._(r as Map<String, dynamic>)];
    if (list.length != invitations.length || list.indexed.any((e) => e.$2.memberId != invitations[e.$1].memberId)) {
      invitations = list;
      notifyListeners();
    }
  }

  Future<String> acceptInvitation(Invitation i) async {
    final id = await _client.rpc('accept_invitation', params: {'p_member': i.memberId}) as String;
    invitations = [
      for (final x in invitations)
        if (x.memberId != i.memberId) x,
    ];
    notifyListeners();
    await sync();
    return id;
  }

  Future<void> declineInvitation(Invitation i) async {
    await _client.rpc('decline_invitation', params: {'p_member': i.memberId});
    invitations = [
      for (final x in invitations)
        if (x.memberId != i.memberId) x,
    ];
    notifyListeners();
  }

  /// A code lasts a day. Needs the internet; the account uploads first.
  Future<InviteCode> createInviteCode(String accountId, AccountRole role) async {
    await sync();
    final row = await _client
        .from('account_invites')
        .insert({'account_id': accountId, 'role': role.name})
        .select('id, expires_at')
        .single();
    return InviteCode(row['id'] as String, DateTime.parse(row['expires_at'] as String).toLocal());
  }

  Future<void> stopInviteCode(String code) =>
      _client.from('account_invites').update({'stopped_at': DateTime.now().toUtc().toIso8601String()}).eq('id', code);

  Future<CodeDetails?> codeDetails(String code) async {
    final rows = await _client.rpc('invite_code_details', params: {'p_code': code}) as List;
    return rows.isEmpty ? null : CodeDetails._(rows.first as Map<String, dynamic>);
  }

  Future<String> joinWithCode(String code) async {
    final id = await _client.rpc('join_with_code', params: {'p_code': code}) as String;
    await sync();
    return id;
  }

  int get unread => invitations.length;

  /// The others in a shared category hear of the change by push, at most once in [_tellAgainAfter] for one category.
  /// Only the ids of the top categories go out, those where a note was changed marked: never a title nor a word. A
  /// failure only costs the push: the change is in.
  Future<void> _tellOthers(Set<String> accountIds, Set<String> notesIn) async {
    final now = DateTime.now();
    _told.removeWhere((_, at) => now.difference(at) >= _tellAgainAfter);
    final ids = accountIds.where((id) => !_told.containsKey(id)).toList();
    if (ids.isEmpty) return;
    final shared = await _db.rawQuery(
      '''SELECT DISTINCT account_id FROM account_members
         WHERE account_id IN (${_marks(ids.length)}) AND user_id != ? AND status = ?''',
      [...ids, _uid, MemberStatus.active.name],
    );
    if (shared.isEmpty) return;
    final tell = [for (final r in shared) r['account_id']! as String];
    _told.addAll({for (final id in tell) id: now});
    try {
      await _client.functions.invoke(
        'notify-changes',
        body: {
          'account_ids': tell,
          'note_account_ids': [for (final id in tell) if (notesIn.contains(id)) id],
        },
      );
    } catch (e) {
      debugPrint('KeepFlow: could not ask for pushes: $e');
    }
  }

  /// Out of a category someone shared with this person. What was changed here and not sent yet goes up first.
  Future<void> leaveCategory(String accountId) async {
    final me = _uid;
    if (me == null) return;
    // No Undo of a move is left to wait for.
    _leaving = true;
    try {
      await sync();
    } finally {
      _leaving = false;
    }
    if (status != SyncState.synced || await _unsentIn(accountId)) {
      throw StateError('Not everything has been sent yet');
    }
    await _client.from('account_members').delete().eq('account_id', accountId).eq('user_id', me);
    await sync();
  }

  /// Whether something of a top category is only on this device. A table the cloud lacks does not count: its rows
  /// could wait for ever.
  Future<bool> _unsentIn(String accountId) async {
    for (final table in AppDatabase.syncedTables) {
      if (table == 'accounts' || table == 'account_members' || _lacks(table)) continue;
      final n = await _count(
        '''SELECT COUNT(*) FROM sync_outbox o JOIN $table t ON t.id = o.row_id
           WHERE o.tbl = ? AND t.account_id = ?''',
        [table, accountId],
      );
      if (n > 0) return true;
    }
    return await _count('SELECT COUNT(*) FROM moves WHERE from_account = ?1 OR to_account = ?1', [accountId]) > 0;
  }

  /// Notices off or on for one top category, for this person on all their devices.
  Future<void> setMuted(String accountId, bool muted) async {
    await settings.setMuted(accountId, muted);
    if (signedIn) _schedule(const Duration(seconds: 1));
  }

  static const _mutes = 'notice_mutes';

  /// The cloud sends the pushes, so it must know: what was chosen here goes up, then what was chosen elsewhere comes
  /// down. Without its table (0007_together.sql) the choice holds only while this app is open.
  Future<void> _syncMutes() async {
    if (_lacks(_mutes)) return;
    try {
      final unsent = settings.unsentMutes;
      // One at a time: a category left since they chose is refused, and must not take the others with it.
      for (final id in unsent) {
        try {
          await _client.from(_mutes).upsert({'user_id': _uid, 'account_id': id, 'muted': settings.isMuted(id)});
        } on PostgrestException catch (e) {
          if (_waitsForCloud(_mutes, e) || !_rejectCodes.contains(e.code)) rethrow;
        }
      }
      final rows = await _client.from(_mutes).select('account_id').eq('muted', true);
      await settings.mutesSynced(unsent, {for (final r in rows) r['account_id'] as String});
    } on PostgrestException catch (e) {
      _waitsForCloud(_mutes, e);
    }
  }

  Future<void> _wipeLocal() async {
    await app.transfer.end();
    await settings.clearSearches();
    await _db.transaction((txn) async {
      await AppDatabase.quietly(txn, () async {
        for (final t in [...AppDatabase.ownTables, ...AppDatabase.syncedTables.reversed]) {
          await txn.delete(t);
        }
      });
      await txn.delete('sync_outbox');
      await txn.delete('sync_meta');
    });
    await files?.wipe();
  }

  /// How many changes are not in the cloud yet, those too that wait for a migration.
  Future<int> unsaved() => _count('SELECT COUNT(*) FROM sync_outbox');

  /// Rows waiting for a table the cloud lacks are not counted: they are not late.
  Future<void> _countPending() async {
    final lacking = [
      for (final t in _cloudLacks.keys)
        if (_lacks(t)) "'$t'",
    ];
    var n = await _count(
      'SELECT COUNT(*) FROM sync_outbox${lacking.isEmpty ? '' : ' WHERE tbl NOT IN (${lacking.join(', ')})'}',
    );
    for (final MapEntry(key: table, value: ids) in _held.entries) {
      if (ids.isEmpty || _lacks(table)) continue;
      n -= await _count('SELECT COUNT(*) FROM sync_outbox WHERE tbl = ? AND row_id IN (${_marks(ids.length)})', [
        table,
        ...ids,
      ]);
    }
    if (n != pending) {
      pending = n;
      notifyListeners();
    }
  }

  Future<int> _count(String sql, [List<Object?>? args]) async {
    final rows = await _db.rawQuery(sql, args);
    return (rows.first.values.first as num? ?? 0).toInt();
  }

  Future<Set<String>> _waiting(String table) async => {
    for (final r in await _db.query('sync_outbox', columns: ['row_id'], where: 'tbl = ?', whereArgs: [table]))
      r['row_id'] as String,
  };

  final _columnCache = <String, Set<String>>{};
  Future<Set<String>> _columns(String table) async =>
      _columnCache[table] ??= {for (final r in await _db.rawQuery('PRAGMA table_info($table)')) r['name'] as String};

  static Future<String?> _meta(DatabaseExecutor ex, String key) async {
    final rows = await ex.query('sync_meta', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  static Future<void> _setMeta(DatabaseExecutor ex, String key, String value) =>
      ex.insert('sync_meta', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  /// Keeps the microseconds: a DateTime on the web would drop them, and the next page would repeat.
  static String _utc(String s) => s.endsWith('+00:00') ? '${s.substring(0, s.length - 6)}Z' : toIso(DateTime.parse(s));

  static String _marks(int n) => List.filled(n, '?').join(', ');
}

class Invitation {
  final String memberId;
  final String accountId;
  final String accountName;
  final AccountRole role;
  final String invitedBy;
  final DateTime invitedAt;

  Invitation._(Map<String, dynamic> r)
    : memberId = r['member_id'] as String,
      accountId = r['account_id'] as String,
      accountName = r['account_name'] as String? ?? '',
      role = AccountRole.parse(r['role'] as String?),
      invitedBy = r['invited_by_name'] as String? ?? '',
      invitedAt = DateTime.parse(r['invited_at'] as String).toLocal();
}

class InviteCode {
  final String code;
  final DateTime expiresAt;
  const InviteCode(this.code, this.expiresAt);
}

class CodeDetails {
  final String accountId;
  final String accountName;
  final AccountRole role;
  final String invitedBy;
  final bool usable;
  final bool alreadyMember;

  CodeDetails._(Map<String, dynamic> r)
    : accountId = r['account_id'] as String,
      accountName = r['account_name'] as String? ?? '',
      role = AccountRole.parse(r['role'] as String?),
      invitedBy = r['invited_by_name'] as String? ?? '',
      usable = r['usable'] as bool? ?? false,
      alreadyMember = r['already_member'] as bool? ?? false;
}
