import 'dart:async';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/repository.dart';
import 'live_stream.dart';

/// This phone films the match's camera link, like a camera page on another
/// phone: it becomes the link's camera (camera_self), sends its picture to
/// the club's relay over RTMP, and tells the server how it goes every 2 s
/// (camera_report). The studio draws the strip and sends the live on to the
/// website and Facebook, so the phone draws nothing itself.
class PhoneCamera {
  PhoneCamera(this.repo, this.live);

  final Repository repo;
  final LiveStream live;

  String? linkId, token, url;
  Timer? _beat;
  bool _stopped = false;

  /// Called once when the server says to stop (the link ended, or another
  /// phone took over as the camera).
  void Function()? onStop;

  static const _keyPref = 'phone_camera.key';
  static String _linkPref(String matchId) => 'phone_camera.$matchId';

  /// This phone's own device key (48 hex characters), made once.
  static Future<String> deviceKey() async {
    final p = await SharedPreferences.getInstance();
    var k = p.getString(_keyPref);
    if (k == null || k.length < 32) {
      final r = Random.secure();
      k = List.generate(48, (_) => r.nextInt(16).toRadixString(16)).join();
      await p.setString(_keyPref, k);
    }
    return k;
  }

  /// Becomes [link]'s camera and gets the address to send to. Throws a
  /// [StateError] with ended, no_relay or offline when it can't.
  Future<String> join(String link) async {
    final key = await deviceKey();
    final r = await repo.cameraSelf(link, key, 'This phone');
    final state = r?['state'];
    if (r == null) throw StateError('offline');
    if (state != 'ok' || r['url'] is! String) throw StateError('$state');
    linkId = link;
    token = '${r['token']}';
    url = r['url'] as String;
    return url!;
  }

  /// Reports every 2 s until [stop].
  void startReports() {
    _stopped = false;
    _beat?.cancel();
    _report();
    _beat = Timer.periodic(const Duration(seconds: 2), (_) => _report());
  }

  String get _state => switch (live.state) {
        LiveState.live => 'live',
        LiveState.reconnecting || LiveState.failed => 'reconnecting',
        _ => 'waiting',
      };

  Future<void> _report() async {
    final t = token;
    if (t == null || _stopped) return;
    try {
      final r = await repo.cameraReport(t, _state, await deviceKey(), camera: {'device': 'This phone'});
      if (!_stopped && r != null && (r['stop'] == true || r['state'] == 'ended' || r['state'] == 'missing')) {
        stop();
        onStop?.call();
      }
    } catch (_) {
      // Offline: the next beat tries again; the studio shows the score screen meanwhile.
    }
  }

  void stop() {
    _stopped = true;
    _beat?.cancel();
    _beat = null;
  }

  /// The link this phone was filming for [matchId], so coming back to the
  /// match carries on.
  static Future<String?> recall(String matchId) async =>
      (await SharedPreferences.getInstance()).getString(_linkPref(matchId));

  static Future<void> remember(String matchId, String link) async =>
      (await SharedPreferences.getInstance()).setString(_linkPref(matchId), link);

  static Future<void> forget(String matchId) async =>
      (await SharedPreferences.getInstance()).remove(_linkPref(matchId));
}
