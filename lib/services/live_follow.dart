import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/env.dart';
import '../data/api/api_client.dart';
import 'push.dart';
import 'push_tray.dart';

enum FollowResult { ok, blocked, noPush, ended, missing, failed }

/// Following a public match: its live score pinned to this phone's
/// notifications (see [PushTray.live]). Anyone can follow, no club or
/// sign-in needed: the server keeps this phone's push token against the
/// match (follow_match) and drops it after the result.
///
/// The followed matches (short codes) are kept on the phone too, so the
/// Follow buttons show the right state and Stop works with the app closed.
class LiveFollow extends ChangeNotifier with WidgetsBindingObserver {
  LiveFollow._();
  static final instance = LiveFollow._();

  Set<String> _codes = {};
  final Set<String> _busy = {};
  bool _watching = false;

  bool isFollowing(String code) => _codes.contains(code.toLowerCase());
  bool isBusy(String code) => _busy.contains(code.toLowerCase());

  /// Reads the list again (Stop on the pinned alert changes it from the
  /// background).
  Future<void> load() async {
    if (!_watching) {
      _watching = true;
      WidgetsBinding.instance.addObserver(this);
    }
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.reload();
      final next = (sp.getStringList(PushTray.kFollow) ?? const <String>[]).toSet();
      if (!setEquals(next, _codes)) {
        _codes = next;
        notifyListeners();
      }
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) load();
  }

  Future<void> _save() async {
    final sp = await SharedPreferences.getInstance();
    await sp.setStringList(PushTray.kFollow, _codes.toList());
  }

  /// Follows the match with this short code. [card] is its public card, to
  /// pin the score straight away when it's already live.
  Future<FollowResult> follow(String code, {Map<String, dynamic>? card, String lang = 'en'}) async {
    code = code.toLowerCase();
    final push = Push.instance;
    if (!push.available || !Env.hasServer) return FollowResult.noPush;
    _busy.add(code);
    notifyListeners();
    try {
      if (push.allowed != true && !await push.ask(register: false)) return FollowResult.blocked;
      final token = await push.token();
      if (token == null) return FollowResult.failed;
      final res = Env.useApi
          ? await _followApi(code, token)
          : Map<String, dynamic>.from(await Supabase.instance.client
              .rpc('follow_match', params: {'p_code': code, 'p_token': token, 'p_platform': 'android'})
              .timeout(const Duration(seconds: 15)) as Map);
      if (res['ok'] != true) {
        return switch (res['why']) {
          'ended' => FollowResult.ended,
          'missing' => FollowResult.missing,
          _ => FollowResult.failed,
        };
      }
      _codes = {..._codes, code};
      await _save();
      final view = card == null ? null : LiveView.ofCard(card, code);
      if (view != null) await push.showLive(view, lang);
      return FollowResult.ok;
    } catch (e) {
      debugPrint('follow: $e');
      return FollowResult.failed;
    } finally {
      _busy.remove(code);
      notifyListeners();
    }
  }

  /// follow_match on the API: refusals come back as errors with the same
  /// reason the old function answered ({ok: false, why}).
  Future<Map<String, dynamic>> _followApi(String code, String token) async {
    try {
      await ApiClient.instance
          .post('/public/live-follows', {'code': code, 'token': token, 'platform': 'android'}, false)
          .timeout(const Duration(seconds: 15));
      return {'ok': true};
    } on ApiException catch (e) {
      return {
        'ok': false,
        'why': switch (e.code) {
          'MATCH_ENDED' => 'ended',
          'MATCH_NOT_FOUND' => 'missing',
          _ => (e.details is Map ? (e.details as Map)['why'] : null) ?? 'failed',
        },
      };
    }
  }

  Future<void> unfollow(String code) async {
    code = code.toLowerCase();
    _codes = {..._codes}..remove(code);
    notifyListeners();
    await _save();
    await Push.instance.cancelLive(code);
    final token = await Push.instance.token();
    if (token == null || !Env.hasServer) return;
    try {
      if (Env.useApi) {
        await ApiClient.instance
            .post('/public/live-follows/unfollow', {'code': code, 'token': token}, false)
            .timeout(const Duration(seconds: 10));
        return;
      }
      await Supabase.instance.client
          .rpc('unfollow_match', params: {'p_code': code, 'p_token': token})
          .timeout(const Duration(seconds: 10));
    } catch (_) {
      // Dropped by the server after the match anyway.
    }
  }

  @visibleForTesting
  void debugSet(Set<String> codes) {
    _codes = codes;
    notifyListeners();
  }
}
