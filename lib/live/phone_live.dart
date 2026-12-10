import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'live_plan.dart';

/// The live video Facebook gave this phone for a match: where to send the
/// picture, its id (to say the phone is sending, and to end it), and
/// whether it is the one the phone had before (the same post carries on).
class PhoneLive {
  final String url;
  final String? liveId; // null on a server from before phone lives were kept
  final bool resumed;

  /// What viewers see, as the server keeps it: 'auto' (the camera) or
  /// 'score' (camera off: the relay sends the score screen). Null on a
  /// server from before the score screen.
  final String? mode;

  /// The relay is sending the score screen to this live now: the phone
  /// waits until it has let go before sending its picture.
  final bool wait;

  const PhoneLive(this.url, {this.liveId, this.resumed = false, this.mode, this.wait = false});

  static PhoneLive? fromJson(Object? r) {
    if (r is! Map) return null;
    final url = '${r['url'] ?? ''}';
    if (url.isEmpty) return null;
    final id = '${r['live_id'] ?? ''}';
    final mode = r['mode'];
    return PhoneLive(url,
        liveId: id.isEmpty ? null : id,
        resumed: r['resumed'] == true,
        mode: mode is String && mode.isNotEmpty ? mode : null,
        wait: r['wait'] == true);
  }
}

/// The phone live this phone was sending when the app closed or the scorer
/// left the match, so coming back to the match carries on with it. Cleared
/// when the scorer ends the live or the match ends.
class PhoneLiveSaved {
  static const _key = 'phone_live';

  final String matchId;
  final String? liveId;
  final LiveStart start;
  const PhoneLiveSaved(this.matchId, this.liveId, this.start);

  Map<String, dynamic> toJson() => {
        'match': matchId,
        'live': liveId,
        'dest': start.destinationId,
        'title': start.title,
        'text': start.text,
        'strip': start.strip,
        'popups': start.popups,
      };

  static PhoneLiveSaved? fromJson(Map<String, dynamic> j) {
    final match = '${j['match'] ?? ''}', dest = '${j['dest'] ?? ''}';
    if (match.isEmpty || dest.isEmpty) return null;
    final live = '${j['live'] ?? ''}';
    return PhoneLiveSaved(
      match,
      live.isEmpty ? null : live,
      LiveStart(
        LiveCam.phone,
        dest,
        '${j['title'] ?? ''}',
        '${j['text'] ?? ''}',
        strip: j['strip'] != false,
        popups: j['popups'] != false,
      ),
    );
  }

  /// The saved live for [matchId], if this phone was live on it.
  static Future<PhoneLiveSaved?> load(String matchId) async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_key);
    if (raw == null) return null;
    try {
      final s = fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      return s?.matchId == matchId ? s : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, jsonEncode(toJson()));
  }

  /// Forgets the saved live (of [matchId] only, when given).
  static Future<void> clear([String? matchId]) async {
    final p = await SharedPreferences.getInstance();
    if (matchId != null) {
      final raw = p.getString(_key);
      if (raw == null) return;
      try {
        if ((jsonDecode(raw) as Map)['match'] != matchId) return;
      } catch (_) {/* unreadable: drop it */}
    }
    await p.remove(_key);
  }
}
