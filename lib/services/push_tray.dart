import 'dart:convert';
import 'dart:ui' show Color, DartPluginRegistrant;

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/env.dart';
import '../l10n/strings.dart';

/// Draws push alerts in the phone's notification tray, the way the design
/// shows them (lib/screens/more/notifications_screen.dart has the inbox):
///
/// - Club alerts (`type: notice`) stack into one Cricket Club group: each
///   alert is its own row with its buttons (I'm playing / Can't make it,
///   See dues, Renew Pro...), and a summary on top lists the newest ones.
/// - A followed match (`type: live`) is one pinned alert that updates itself
///   ball by ball: score and what's needed, the last three balls, a chase
///   or overs bar, Scorecard and Stop. Wickets, fifties, the innings break
///   and the result buzz; other balls update it quietly. The result can be
///   swiped away.
///
/// Runs in the app and in the background isolate that Firebase starts when
/// the app is closed ([pushInBackground]), so it only uses plugins and
/// saved settings, never the app's state.
class PushTray {
  PushTray._();

  static const icon = 'ic_stat_notify';
  static const green = Color(0xFF0F5C46);
  static const noticeGroup = 'cricketclub.notices';
  static const summaryId = 7;

  // Saved settings, readable from the background isolate.
  static const kLang = 'push.lang';
  static const kToken = 'push.token';
  static const kFollow = 'live.follow';
  static const kSeq = 'live.seq.';

  /// A stable notification id for a string (FNV-1a, 31 bits).
  static int idOf(String s) {
    var h = 0x811c9dc5;
    for (final c in utf8.encode(s)) {
      h = ((h ^ c) * 0x01000193) & 0xffffffff;
    }
    h &= 0x7fffffff;
    return h == summaryId ? h + 1 : h;
  }

  static int liveId(String code) => idOf('live:$code');

  static Importance _importance(String channel) => switch (channel) {
        'reminders' || 'live' => Importance.high,
        'news' || 'quiet' => Importance.low,
        _ => Importance.defaultImportance,
      };

  /// Buttons for a club alert, by kind. Each opens the app; the id says
  /// what to do there ([NoticeAction]).
  static List<AndroidNotificationAction> noticeActions(String kind, String lang, [String link = '']) {
    AndroidNotificationAction a(String id, String key) =>
        AndroidNotificationAction(id, translate(lang, key), showsUserInterface: true);
    return switch (kind) {
      'match_reminder' => [a('yes', 'pt_yes'), a('no', 'pt_no')],
      'match_live' || 'match_result' => [a('score', 'pt_score')],
      'payment' => [a('dues', 'pt_dues')],
      'trial_ending' || 'pro_ending' || 'pro_expired' => [a('renew', 'pt_renew')],
      'pro_reward' || 'invite_used' => [a('rewards', 'pt_rewards')],
      'payment_rejected' => [a('renew', 'pt_pay_again')],
      'offer' when link == 'pro' => [a('renew', 'pt_get_pro')],
      'offer' when link == 'invite' => [a('rewards', 'pt_invite_clubs')],
      _ => const [],
    };
  }

  /// Where a button sends the app, given the alert's own link.
  static String linkForAction(String? actionId, String link) => switch (actionId) {
        'dues' => 'money',
        'renew' => 'pro',
        'rewards' => 'invite',
        _ => link,
      };

  static Future<String> _lang(SharedPreferences sp) async => sp.getString(kLang) ?? 'en';

  static Future<FlutterLocalNotificationsPlugin> _plugin() async {
    final p = FlutterLocalNotificationsPlugin();
    await p.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings(icon)));
    return p;
  }

  /// Shows a data message from push-send. True when it was one of ours.
  static Future<bool> handle(Map<String, dynamic> data, {FlutterLocalNotificationsPlugin? plugin}) async {
    final type = data['type'];
    if (type != 'notice' && type != 'live') return false;
    final sp = await SharedPreferences.getInstance();
    // In the background this runs in its own long-lived isolate whose copy
    // of the settings is from when it started; Follow and Stop in the app
    // change them since.
    await sp.reload();
    final p = plugin ?? await _plugin();
    final lang = await _lang(sp);
    if (type == 'notice') {
      await notice(p, data, lang);
    } else {
      await live(p, LiveView.of(data), lang, sp);
    }
    return true;
  }

  // ------------------------------------------------------------ club alerts
  static Future<void> notice(FlutterLocalNotificationsPlugin p, Map<String, dynamic> d, String lang) async {
    final channel = '${d['channel'] ?? d['group'] ?? 'club'}';
    final title = '${d['title'] ?? ''}', body = '${d['body'] ?? ''}';
    final imp = _importance(channel);
    await p.show(
      id: idOf('${d['id'] ?? title}'),
      title: title,
      body: body,
      payload: '${d['link'] ?? ''}',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          channel,
          translate(lang, 'nt_channel_$channel'),
          icon: icon,
          color: green,
          importance: imp,
          priority: imp == Importance.high ? Priority.high : Priority.defaultPriority,
          groupKey: noticeGroup,
          groupAlertBehavior: GroupAlertBehavior.children,
          styleInformation: BigTextStyleInformation(body, contentTitle: title),
          actions: noticeActions('${d['kind'] ?? ''}', lang, '${d['link'] ?? ''}'),
          when: DateTime.now().millisecondsSinceEpoch,
        ),
      ),
    );
    await summary(p, lang);
  }

  /// The group's top row: "3 new" and the newest titles. Android needs it
  /// to stack the alerts; with one alert there is nothing to sum up.
  static Future<void> summary(FlutterLocalNotificationsPlugin p, String lang) async {
    final android = p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    final active = (await android.getActiveNotifications())
        .where((n) => n.groupKey == noticeGroup && n.id != summaryId)
        .toList();
    if (active.length < 2) {
      if (active.isEmpty) await p.cancel(id: summaryId);
      return;
    }
    final view = SummaryView.of([for (final n in active.reversed) n.title ?? ''], lang);
    await p.show(
      id: summaryId,
      title: view.title,
      body: view.lines.first,
      payload: 'news:',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'club',
          translate(lang, 'nt_channel_club'),
          icon: icon,
          color: green,
          groupKey: noticeGroup,
          setAsGroupSummary: true,
          groupAlertBehavior: GroupAlertBehavior.children,
          onlyAlertOnce: true,
          number: active.length,
          styleInformation: InboxStyleInformation(view.lines, contentTitle: view.title, summaryText: view.more),
        ),
      ),
    );
  }

  /// Clears the club alerts (the inbox was opened), leaving pinned scores.
  static Future<void> clearNotices(FlutterLocalNotificationsPlugin p) async {
    final android = p.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    for (final n in await android.getActiveNotifications()) {
      if (n.groupKey == noticeGroup && n.id != null) await p.cancel(id: n.id!, tag: n.tag);
    }
  }

  // ------------------------------------------------------------- live score
  static Future<void> live(FlutterLocalNotificationsPlugin p, LiveView v, String lang, SharedPreferences sp) async {
    if (v.code.isEmpty) return;
    // Out of order: keep the newest. Only the server's own clock counts
    // (seq 0 is the pin made on this phone when following).
    final last = sp.getInt('$kSeq${v.code}') ?? 0;
    if (v.seq > 0 && v.seq < last) return;
    if (v.seq > last) await sp.setInt('$kSeq${v.code}', v.seq);
    final following = sp.getStringList(kFollow) ?? const <String>[];
    // Stopped on this phone (the server may not know yet): nothing pinned.
    if (!following.contains(v.code)) return;

    await p.show(
      id: liveId(v.code),
      title: v.title,
      body: v.body,
      payload: 'url:${Env.publicUrl}m/${v.code}',
      notificationDetails: NotificationDetails(android: liveDetails(v, lang)),
    );
    if (v.isFinal) {
      await sp.setStringList(kFollow, [for (final c in following) if (c != v.code) c]);
      await sp.remove('$kSeq${v.code}');
    }
  }

  static AndroidNotificationDetails liveDetails(LiveView v, String lang) => AndroidNotificationDetails(
        'live',
        translate(lang, 'nt_channel_live'),
        icon: icon,
        color: green,
        importance: Importance.high,
        priority: v.big ? Priority.high : Priority.low,
        // Big moments pop up and buzz; other balls change it quietly.
        silent: !v.big,
        ongoing: !v.isFinal,
        autoCancel: v.isFinal,
        groupKey: 'cricketclub.live.${v.code}',
        subText: v.teams,
        ticker: v.title,
        category: AndroidNotificationCategory.status,
        visibility: NotificationVisibility.public,
        styleInformation: v.lines.isEmpty
            ? BigTextStyleInformation(v.body, contentTitle: v.title)
            : InboxStyleInformation(v.lines, contentTitle: v.title, summaryText: v.body.isEmpty ? null : v.body),
        showProgress: v.max > 0 && !v.isFinal,
        maxProgress: v.max,
        progress: v.progress.clamp(0, v.max <= 0 ? 0 : v.max),
        when: DateTime.now().millisecondsSinceEpoch,
        actions: [
          AndroidNotificationAction('score', translate(lang, 'pt_score'), showsUserInterface: true),
          if (!v.isFinal) AndroidNotificationAction('stop', translate(lang, 'pt_stop')),
        ],
      );

  /// Stop on the pinned score, tapped while the app may be closed: tells the
  /// server, forgets the match on this phone. The button already took the
  /// alert away.
  static Future<void> stopFromTray(String payload) async {
    final code = codeOfPayload(payload);
    if (code == null) return;
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(kFollow, [for (final c in sp.getStringList(kFollow) ?? const <String>[]) if (c != code) c]);
    await sp.remove('$kSeq$code');
    final token = sp.getString(kToken);
    await Env.load();
    if (token == null || !Env.hasServer) return;
    try {
      if (Env.useApi) {
        await http
            .post(Uri.parse('${Env.apiBase}/v1/public/live-follows/unfollow'),
                headers: {'Content-Type': 'application/json'}, body: jsonEncode({'code': code, 'token': token}))
            .timeout(const Duration(seconds: 10));
        return;
      }
      await http
          .post(Uri.parse('${Env.supabaseUrl}/rest/v1/rpc/unfollow_match'),
              headers: {'apikey': Env.supabaseAnonKey, 'Content-Type': 'application/json'},
              body: jsonEncode({'p_code': code, 'p_token': token}))
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // The server drops it when the match ends anyway.
    }
  }

  /// The match code in a pinned score's payload (`url:<site>m/<code>`).
  static String? codeOfPayload(String? payload) {
    final m = RegExp(r'/m/([0-9a-f]{6,32})$').firstMatch(payload ?? '');
    return m?.group(1);
  }
}

/// A live score alert, from push-send's data or made from a public card.
class LiveView {
  final String code, kind, title, body, teams;
  final List<String> lines;
  final bool big, isFinal;
  final int progress, max, seq;
  const LiveView({
    required this.code,
    this.kind = 'ball',
    required this.title,
    this.body = '',
    this.teams = '',
    this.lines = const [],
    this.big = false,
    this.isFinal = false,
    this.progress = 0,
    this.max = 0,
    this.seq = 0,
  });

  factory LiveView.of(Map<String, dynamic> d) {
    int n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    bool b(Object? v) => v == true || v == '1' || v == 'true';
    final lines = d['lines'];
    return LiveView(
      code: '${d['code'] ?? ''}'.toLowerCase(),
      kind: '${d['kind'] ?? 'ball'}',
      title: '${d['title'] ?? ''}',
      body: '${d['body'] ?? ''}',
      teams: '${d['teams'] ?? ''}',
      lines: lines is List
          ? [for (final l in lines) '$l']
          : '${lines ?? ''}'.split('\n').where((l) => l.trim().isNotEmpty).toList(),
      big: b(d['big']),
      isFinal: b(d['final']),
      progress: n(d['progress']),
      max: n(d['max']),
      seq: n(d['seq']),
    );
  }

  /// The quiet "where it is now" alert, made from a match's public card
  /// right after following it (same text as notify_private.live_event on
  /// the server). Null when the match isn't live.
  static LiveView? ofCard(Map<String, dynamic> card, String code, {int? seq}) {
    if (card['status'] != 'live') return null;
    String s(Object? v) => v == null ? '' : '$v';
    final summary = (card['summary'] as Map?) ?? const {};
    String team(String k, String side) =>
        s((summary[k] as Map?)?['name']).isNotEmpty ? s((summary[k] as Map?)?['name']) : s(((card['teams'] as Map?)?[side] as Map?)?['name']);
    final teams = '${team('a', 'A').isEmpty ? 'Team A' : team('a', 'A')} vs ${team('b', 'B').isEmpty ? 'Team B' : team('b', 'B')}';
    final inns = (card['innings'] as List?) ?? const [];
    final cur = inns.isEmpty ? null : inns.last as Map;
    final score = cur == null ? '' : '${cur['team']} ${cur['score']}/${cur['wkts']} (${cur['overs']} ov)';
    final live = (card['live'] as Map?) ?? const {};
    final need = s(live['need']).isNotEmpty ? s(live['need']) : (live['crr'] != null ? 'Run rate ${live['crr']}' : '');
    final lines = [
      for (final e in ((card['commentary'] as List?) ?? const []).whereType<Map>().where((e) => e['kind'] != 'fan' && e['over'] != null).take(3))
        '${[e['over'], if (s(e['label']).isNotEmpty) e['label']].join('  ')} · ${s(e['dis']).isNotEmpty ? e['dis'] : s(e['text'])}',
    ];
    var progress = 0, max = 0;
    int n(Object? v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
    if (cur != null && live['target'] != null) {
      progress = n(cur['score']);
      max = n(live['target']);
    } else if (cur != null && n(cur['max_overs']) > 0) {
      progress = n(cur['balls']);
      max = n(cur['max_overs']) * (n(card['bpo']) > 0 ? n(card['bpo']) : 6);
    }
    return LiveView(
      code: code.toLowerCase(),
      title: score.isEmpty ? teams : score,
      body: need,
      teams: teams,
      lines: lines,
      progress: progress,
      max: max,
      // Not the phone's clock: if it runs ahead, the server's updates
      // would look older than this and be skipped.
      seq: seq ?? 0,
    );
  }
}

/// The group summary's text: "3 new", the newest titles, and "+2 more".
class SummaryView {
  final String title;
  final List<String> lines;
  final String? more;
  const SummaryView(this.title, this.lines, this.more);

  static SummaryView of(List<String> titlesNewestFirst, String lang) {
    final shown = titlesNewestFirst.where((t) => t.trim().isNotEmpty).take(5).toList();
    final rest = titlesNewestFirst.length - shown.length;
    return SummaryView(
      translate(lang, 'pt_new', {'n': titlesNewestFirst.length}),
      shown.isEmpty ? [''] : shown,
      rest > 0 ? translate(lang, 'pt_more', {'n': rest}) : null,
    );
  }
}

/// Firebase calls this in its own isolate for data messages while the app
/// is closed or in the background.
@pragma('vm:entry-point')
Future<void> pushInBackground(RemoteMessage m) async {
  DartPluginRegistrant.ensureInitialized();
  try {
    await PushTray.handle(m.data);
  } catch (e) {
    debugPrint('push in background: $e');
  }
}

/// A button on an alert that doesn't open the app (Stop on a pinned score).
@pragma('vm:entry-point')
void pushActionInBackground(NotificationResponse r) {
  DartPluginRegistrant.ensureInitialized();
  if (r.actionId == 'stop') PushTray.stopFromTray(r.payload ?? '');
}
