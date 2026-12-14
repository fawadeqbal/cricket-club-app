import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/env.dart';
import '../data/api/api_client.dart';
import '../data/api/realtime.dart';
import '../data/app_state.dart';
import '../data/backend.dart' show Auth;
import '../l10n/strings.dart';
import '../models/models.dart';
import 'support.dart';
import '../widgets/ds.dart' show pkr;

/// The groups a person can mute, in the order the settings show them.
/// Server kinds map onto these in [AppNotice.group] (and in push-send).
const notifyGroups = ['reminders', 'live', 'money', 'club', 'pro', 'news'];

/// The filter chips on the inbox: All, then these.
enum NoticeFilter { all, matches, money, club, pro }

/// One row of the inbox (public.notifications).
class AppNotice {
  final String id;
  final String? clubId;
  final String kind;
  final String title;
  final String body;

  /// What a tap opens: `match:<id>`, `entry:<id>`, `member:<id>`, money,
  /// pro, invite, `news:<id>`, `url:<https link>`. Empty: nothing more to open.
  final String link;
  final DateTime at;
  bool read;

  AppNotice({
    required this.id,
    required this.kind,
    required this.title,
    this.body = '',
    this.link = '',
    this.clubId,
    required this.at,
    this.read = false,
  });

  /// The settings group this kind belongs to.
  String get group => switch (kind) {
        'match_reminder' => 'reminders',
        'match_live' || 'match_result' => 'live',
        'payment' || 'dues' => 'money',
        'trial_ending' || 'pro_ending' || 'pro_expired' || 'pro_reward' || 'invite_used' => 'pro',
        'plan_changed' || 'trial_extended' || 'payment_approved' || 'payment_rejected' => 'pro',
        'announcement' || 'offer' => 'news',
        // Replies from Help and support: the person asked, so with club news.
        'support_reply' || 'support_resolved' => 'club',
        _ => 'club',
      };

  NoticeFilter get filter => switch (group) {
        'reminders' || 'live' => NoticeFilter.matches,
        'money' => NoticeFilter.money,
        'pro' || 'news' => NoticeFilter.pro,
        _ => NoticeFilter.club,
      };

  factory AppNotice.fromJson(Map<String, dynamic> j) => AppNotice(
        id: '${j['id']}',
        clubId: j['club_id'] as String?,
        kind: '${j['kind'] ?? ''}',
        title: '${j['title'] ?? ''}',
        body: '${j['body'] ?? ''}',
        link: '${j['link'] ?? ''}',
        at: DateTime.tryParse('${j['created_at']}')?.toLocal() ?? DateTime.now(),
        read: j['read_at'] != null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'club_id': clubId,
        'kind': kind,
        'title': title,
        'body': body,
        'link': link,
        'created_at': at.toUtc().toIso8601String(),
        'read_at': read ? 'y' : null,
      };
}

/// What buzzes this person's phones (public.notification_prefs).
class NotifyPrefs {
  final Set<String> muted;
  final bool quiet;
  final int quietFrom, quietTo;
  const NotifyPrefs({this.muted = const {}, this.quiet = true, this.quietFrom = 23, this.quietTo = 7});

  NotifyPrefs copyWith({Set<String>? muted, bool? quiet, int? quietFrom, int? quietTo}) => NotifyPrefs(
        muted: muted ?? this.muted,
        quiet: quiet ?? this.quiet,
        quietFrom: quietFrom ?? this.quietFrom,
        quietTo: quietTo ?? this.quietTo,
      );

  factory NotifyPrefs.fromJson(Map<String, dynamic> j) => NotifyPrefs(
        muted: {for (final m in (j['muted'] as List? ?? const [])) '$m'},
        quiet: j['quiet'] as bool? ?? true,
        quietFrom: (j['quiet_from'] as num?)?.toInt() ?? 23,
        quietTo: (j['quiet_to'] as num?)?.toInt() ?? 7,
      );

  Map<String, dynamic> toJson() =>
      {'muted': muted.toList(), 'quiet': quiet, 'quiet_from': quietFrom, 'quiet_to': quietTo};
}

/// The inbox behind the bell: loads this person's notifications, keeps the
/// unread count live (realtime), and marks them read. Without a server (the
/// demo) it shows alerts made from the sample club, so the screen is the same.
class NotificationCenter extends ChangeNotifier {
  NotificationCenter._();
  static final instance = NotificationCenter._();

  static const _kCache = 'notify.cache';
  static const _kPrefs = 'notify.prefs';

  List<AppNotice> items = const [];
  NotifyPrefs prefs = const NotifyPrefs();
  bool loading = false;
  bool loaded = false;

  /// The list is the saved copy: the server couldn't be reached.
  bool stale = false;

  /// Demo club: made on the phone, nothing saved.
  bool demo = false;

  String? _user;
  RealtimeChannel? _channel;
  void Function()? _stopSocket;
  bool get _api => Env.useApi;
  ApiClient get _http => ApiClient.instance;
  final _hidden = <String>{}; // deleted, waiting for Undo to run out

  int get unread => items.where((n) => !n.read && !_hidden.contains(n.id)).length;
  List<AppNotice> get visible => [for (final n in items) if (!_hidden.contains(n.id)) n];

  int unreadIn(NoticeFilter f) =>
      visible.where((n) => !n.read && (f == NoticeFilter.all || n.filter == f)).length;

  SupabaseClient? get _db {
    if (Env.useApi) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Called when a club opens. Picks the server or the demo.
  Future<void> attach(AppState s) async {
    final db = s.connected ? _db : null;
    final user = s.connected ? Auth.userId : null;
    if ((db == null && !_api) || user == null) {
      _detachRealtime();
      _user = null;
      demo = true;
      stale = false;
      items = demoNotices(s);
      loaded = true;
      notifyListeners();
      return;
    }
    demo = false;
    if (_user != user) {
      _user = user;
      items = await _readCache(user);
      prefs = await _readPrefs(user);
      loaded = items.isNotEmpty;
      notifyListeners();
      if (_api) {
        _listenApi(user);
      } else {
        _listen(db!, user);
      }
    }
    await refresh();
    unawaited(loadPrefs());
  }

  /// Forget everything (sign out).
  Future<void> detach() async {
    _detachRealtime();
    _user = null;
    items = const [];
    loaded = false;
    demo = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    final db = _db, user = _user;
    if (demo || (db == null && !_api) || user == null || loading) return;
    loading = true;
    notifyListeners();
    try {
      if (_api) {
        final page = await _http.get('/notifications', query: {'limit': 150}).timeout(const Duration(seconds: 12));
        final rows = page is Map ? page['items'] as List? ?? const [] : page as List;
        items = [for (final r in rows) AppNotice.fromJson(Keys.snake(r))];
        stale = false;
        loaded = true;
        unawaited(_writeCache(user));
        return;
      }
      final rows = await db!
          .from('notifications')
          .select('id, club_id, kind, title, body, link, read_at, created_at')
          .order('created_at', ascending: false)
          .limit(150)
          .timeout(const Duration(seconds: 12));
      items = [for (final r in rows) AppNotice.fromJson(Map<String, dynamic>.from(r))];
      stale = false;
      loaded = true;
      unawaited(_writeCache(user));
    } catch (e) {
      debugPrint('notifications: $e');
      stale = true;
      loaded = true;
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  void _listen(SupabaseClient db, String user) {
    _detachRealtime();
    _channel = db
        .channel('notices-$user')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'notifications',
          filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'user_id', value: user),
          callback: (p) {
            final n = AppNotice.fromJson(p.newRecord);
            if (items.any((x) => x.id == n.id)) return;
            items = [n, ...items];
            notifyListeners();
            if (n.kind.startsWith('support_')) SupportCenter.instance.pushed();
            unawaited(_writeCache(user));
          },
        )
        .subscribe();
  }

  /// The API's live updates: `notification.created` in the room `user:<id>`.
  void _listenApi(String user) {
    _detachRealtime();
    _stopSocket = ApiRealtime.instance.subscribe('user:$user', (e) {
      if (e.type != 'notification.created' || e.data is! Map) return;
      final row = (e.data as Map)['notification'];
      if (row is! Map) return;
      final n = AppNotice.fromJson(Keys.snake(row));
      if (items.any((x) => x.id == n.id)) return;
      items = [n, ...items];
      notifyListeners();
      if (n.kind.startsWith('support_')) SupportCenter.instance.pushed();
      unawaited(_writeCache(user));
    });
  }

  void _detachRealtime() {
    _stopSocket?.call();
    _stopSocket = null;
    final c = _channel;
    _channel = null;
    if (c != null) _db?.removeChannel(c);
  }

  /// A push arrived while the app is open: fetch it now.
  void pushed() => unawaited(refresh());

  // ----------------------------------------------------------- read state
  Future<void> markRead(Iterable<String> ids, {bool read = true}) async {
    final set = ids.toSet();
    var changed = false;
    for (final n in items) {
      if (set.contains(n.id) && n.read != read) {
        n.read = read;
        changed = true;
      }
    }
    if (!changed) return;
    notifyListeners();
    final db = _db;
    if (demo || (db == null && !_api)) return;
    try {
      if (_api) {
        await _http.post(read ? '/notifications/read' : '/notifications/unread', {'ids': set.toList()});
      } else if (read) {
        await db!.rpc('mark_notifications_read', params: {'p_ids': set.toList()});
      } else {
        await db!.from('notifications').update({'read_at': null}).inFilter('id', set.toList());
      }
      unawaited(_writeCache(_user!));
    } catch (e) {
      debugPrint('mark read: $e');
    }
  }

  Future<void> markAllRead() async {
    final ids = [for (final n in items) if (!n.read) n.id];
    if (ids.isEmpty) return;
    for (final n in items) {
      n.read = true;
    }
    notifyListeners();
    final db = _db;
    if (demo || (db == null && !_api)) return;
    try {
      if (_api) {
        await _http.post('/notifications/read', <String, dynamic>{});
      } else {
        await db!.rpc('mark_notifications_read');
      }
      unawaited(_writeCache(_user!));
    } catch (e) {
      debugPrint('mark all read: $e');
    }
  }

  /// Hides the row now; deletes it for good when [commit] runs (after the
  /// Undo bar goes away). [undo] brings it back.
  void hide(String id) {
    _hidden.add(id);
    notifyListeners();
  }

  void undo(String id) {
    _hidden.remove(id);
    notifyListeners();
  }

  Future<void> commit(String id) async {
    if (!_hidden.remove(id)) return;
    items = [for (final n in items) if (n.id != id) n];
    notifyListeners();
    final db = _db;
    if (demo || (db == null && !_api)) return;
    try {
      if (_api) {
        await _http.delete('/notifications/$id');
      } else {
        await db!.from('notifications').delete().eq('id', id);
      }
      unawaited(_writeCache(_user!));
    } catch (e) {
      debugPrint('delete notice: $e');
    }
  }

  // ---------------------------------------------------------------- prefs
  Future<void> loadPrefs() async {
    final db = _db, user = _user;
    if (demo || (db == null && !_api) || user == null) return;
    try {
      final r = _api
          ? Keys.snake(await _http.get('/notification-prefs'))
          : await db!.from('notification_prefs').select().eq('user_id', user).maybeSingle();
      if (r != null) {
        prefs = NotifyPrefs.fromJson(r);
        notifyListeners();
        unawaited(_writePrefs(user));
      }
    } catch (e) {
      debugPrint('notify prefs: $e');
    }
  }

  Future<bool> savePrefs(NotifyPrefs p) async {
    prefs = p;
    notifyListeners();
    final db = _db, user = _user;
    if (demo || (db == null && !_api) || user == null) return true;
    unawaited(_writePrefs(user));
    try {
      if (_api) {
        await _http.put('/notification-prefs', Keys.camel(p.toJson()));
        return true;
      }
      await db!.from('notification_prefs').upsert({
        'user_id': user,
        ...p.toJson(),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
      return true;
    } catch (e) {
      debugPrint('save notify prefs: $e');
      return false;
    }
  }

  // ---------------------------------------------------------------- cache
  Future<List<AppNotice>> _readCache(String user) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('$_kCache.$user');
      if (raw == null) return const [];
      return [for (final j in jsonDecode(raw) as List) AppNotice.fromJson(Map<String, dynamic>.from(j as Map))];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _writeCache(String user) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('$_kCache.$user', jsonEncode([for (final n in items.take(60)) n.toJson()]));
  }

  Future<NotifyPrefs> _readPrefs(String user) async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString('$_kPrefs.$user');
      return raw == null ? const NotifyPrefs() : NotifyPrefs.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const NotifyPrefs();
    }
  }

  Future<void> _writePrefs(String user) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('$_kPrefs.$user', jsonEncode(prefs.toJson()));
  }

  @visibleForTesting
  void debugSet(List<AppNotice> list, {bool isDemo = true}) {
    items = list;
    demo = isDemo;
    loaded = true;
    stale = false;
    _hidden.clear();
    notifyListeners();
  }
}

/// Alerts for the demo club, made from its data the way the server would.
List<AppNotice> demoNotices(AppState s, {DateTime? now}) {
  final t = now ?? DateTime.now();
  final lang = s.lang;
  String tr(String k, [Map<String, Object>? a]) => translate(lang, k, a);
  final out = <AppNotice>[];
  final upcoming = s.data.matches
      .where((m) => m.status == MatchStatus.upcoming && m.startsAt.isAfter(t))
      .toList()
    ..sort((a, b) => a.startsAt.compareTo(b.startsAt));
  for (final (i, m) in upcoming.take(2).indexed) {
    out.add(AppNotice(
      id: 'demo-rem-${m.id}',
      kind: 'match_reminder',
      title: '${m.teamA} ${tr('vs')} ${m.teamB}',
      body: [_clock(m.startsAt), if (m.ground.isNotEmpty) m.ground].join(' · '),
      link: 'match:${m.id}',
      at: t.subtract(Duration(minutes: 20 + i * 90)),
    ));
  }
  final done = s.data.matches.where((m) => m.status == MatchStatus.completed && m.result.isNotEmpty).toList()
    ..sort((a, b) => b.startsAt.compareTo(a.startsAt));
  for (final m in done.take(2)) {
    out.add(AppNotice(
      id: 'demo-res-${m.id}',
      kind: 'match_result',
      title: m.result,
      body: '${m.teamA} ${tr('vs')} ${m.teamB}',
      link: 'match:${m.id}',
      at: m.startsAt.isAfter(t) ? t.subtract(const Duration(days: 1)) : m.startsAt.add(const Duration(hours: 4)),
      read: true,
    ));
  }
  for (final (i, e) in s.entriesNewestFirst.where((e) => e.isIn).take(3).indexed) {
    out.add(AppNotice(
      id: 'demo-pay-${e.id}',
      kind: 'payment',
      title: '${e.partyName} · ${pkr(e.amount)}',
      body: e.category,
      link: 'entry:${e.id}',
      at: t.subtract(Duration(hours: 3 + i * 20)),
      read: i > 0,
    ));
  }
  final dues = s.duesFor(DateTime(t.year, t.month, 1));
  if (dues.isNotEmpty) {
    out.add(AppNotice(
      id: 'demo-dues-${t.year}-${t.month}',
      kind: 'dues',
      title: tr('dues_card_title', {'n': dues.length, 'amt': pkr(dues.fold<int>(0, (a, d) => a + d.owed))}),
      body: '',
      link: 'money',
      at: DateTime(t.year, t.month, 1, 9).isAfter(t) ? t.subtract(const Duration(hours: 2)) : DateTime(t.year, t.month, 1, 9),
    ));
  }
  out.sort((a, b) => b.at.compareTo(a.at));
  return out;
}

/// "3:00 PM", without locale data (this can run before the app's
/// localizations have loaded).
String _clock(DateTime d) {
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '\u200E$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}\u200E';
}
