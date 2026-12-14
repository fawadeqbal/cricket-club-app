import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/env.dart';
import '../config/firebase_config.dart';
import '../data/api/api_client.dart';
import '../data/backend.dart' show Auth;
import '../l10n/strings.dart';
import 'deep_links.dart';
import 'live_follow.dart';
import 'notifications.dart';
import 'support.dart';
import 'push_tray.dart';

/// Push alerts through Firebase Cloud Messaging.
///
/// The server sends each new notification to every phone of the person
/// (supabase/functions/push-send), as data that [PushTray] draws: stacked
/// club alerts with buttons, and the pinned score of followed matches
/// ([LiveFollow]). It runs in the background isolate when the app is
/// closed ([pushInBackground]) and here when it's open. A tap opens what
/// it's about ([DeepLinks]).
///
/// One Android channel per settings group, so people can also change the
/// sound of each kind in the phone's own settings, plus a silent one for
/// quiet hours.
class Push extends ChangeNotifier {
  Push._();
  static final instance = Push._();

  final _local = FlutterLocalNotificationsPlugin();
  bool _started = false;
  bool available = false;

  /// Done once [start] has finished (or found nothing to start).
  final _ready = Completer<void>();
  static const _kAsked = 'push.asked';

  /// Alerts allowed by the phone (Android 13 asks once). Null: not known yet.
  bool? allowed;

  String? _token;
  StreamSubscription<String>? _tokenSub;

  static const _icon = 'ic_stat_notify';
  static const _device = 'Android rich';

  static const _channels = {
    'reminders': Importance.high,
    'live': Importance.high,
    'money': Importance.defaultImportance,
    'club': Importance.defaultImportance,
    'pro': Importance.defaultImportance,
    'news': Importance.low,
  };

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _local.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();

  /// Once, at app start. Quietly does nothing on the web, in tests, or when
  /// Firebase isn't set up for this build.
  Future<void> start(String lang) async {
    if (_started) return;
    _started = true;
    try {
      await _start(lang);
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<void> _start(String lang) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return; // widget tests
    try {
      await _local.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings(_icon)),
        onDidReceiveNotificationResponse: _tap,
        onDidReceiveBackgroundNotificationResponse: pushActionInBackground,
      );
      await makeChannels(lang);
      final launch = await _local.getNotificationAppLaunchDetails();
      final r = launch?.notificationResponse;
      if (launch?.didNotificationLaunchApp == true && r != null) _tap(r);
      allowed = await _android?.areNotificationsEnabled();
    } catch (e) {
      debugPrint('local notifications: $e');
    }
    if (!FirebaseConfig.ready) {
      notifyListeners();
      return;
    }
    try {
      await Firebase.initializeApp(options: FirebaseConfig.options);
      available = true;
      final fm = FirebaseMessaging.instance;
      FirebaseMessaging.onBackgroundMessage(pushInBackground);
      FirebaseMessaging.onMessage.listen(_foreground);
      FirebaseMessaging.onMessageOpenedApp.listen((m) => DeepLinks.instance.openLink(m.data['link'] ?? 'news:'));
      final first = await fm.getInitialMessage();
      if (first != null) DeepLinks.instance.openLink(first.data['link'] ?? 'news:');
    } catch (e) {
      debugPrint('firebase: $e');
    }
    notifyListeners();
    unawaited(LiveFollow.instance.load());
  }

  /// A tap on an alert or one of its buttons.
  void _tap(NotificationResponse r) {
    final link = r.payload ?? '';
    final a = r.actionId;
    if (a == 'stop') {
      PushTray.stopFromTray(link).then((_) => LiveFollow.instance.load());
      return;
    }
    if (a == 'yes' || a == 'no') {
      final t = targetOfLink(link);
      if (t is MatchTarget && t.id != null) {
        DeepLinks.instance.open(MatchTarget(id: t.id, answer: a));
        return;
      }
    }
    DeepLinks.instance.openLink(PushTray.linkForAction(a, link));
  }

  /// Channel names follow the app language; the background isolate reads
  /// the language from here too.
  Future<void> makeChannels(String lang) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await sp.setString(PushTray.kLang, lang);
    } catch (_) {}
    final a = _android;
    if (a == null) return;
    for (final e in _channels.entries) {
      await a.createNotificationChannel(AndroidNotificationChannel(
        e.key,
        translate(lang, 'nt_channel_${e.key}'),
        importance: e.value,
      ));
    }
    await a.createNotificationChannel(AndroidNotificationChannel(
      'quiet',
      translate(lang, 'nt_channel_quiet'),
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
    ));
  }

  /// With a club open: the first time on this phone, the phone's own
  /// "Allow notifications?" comes up by itself; after that the inbox and
  /// Notification settings offer it. Then this phone's token goes to the
  /// server.
  Future<void> askFirstTime() async {
    try {
      await _ready.future.timeout(const Duration(seconds: 20));
    } catch (_) {}
    if (!available) return;
    if (allowed == false) {
      final sp = await SharedPreferences.getInstance();
      if (sp.getBool(_kAsked) != true) {
        await sp.setBool(_kAsked, true);
        await ask();
        return;
      }
    }
    await register();
  }

  /// The phone's own "Allow notifications?" (Android 13 and newer).
  Future<bool> ask({bool register = true}) async {
    try {
      final ok = await _android?.requestNotificationsPermission() ?? false;
      allowed = ok;
      notifyListeners();
      if (ok && register) await this.register();
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// This phone's Firebase token, also kept for the background isolate.
  Future<String?> token() async {
    if (!available) return null;
    try {
      // ignore: deprecated_member_use
      final t = _token ?? await FirebaseMessaging.instance.getToken();
      if (t == null) return null;
      _token = t;
      final sp = await SharedPreferences.getInstance();
      if (sp.getString(PushTray.kToken) != t) await sp.setString(PushTray.kToken, t);
      return t;
    } catch (e) {
      debugPrint('push token: $e');
      return null;
    }
  }

  /// Pins a followed match's score now (right after following).
  Future<void> showLive(LiveView v, String lang) async {
    try {
      final sp = await SharedPreferences.getInstance();
      await PushTray.live(_local, v, lang, sp);
    } catch (e) {
      debugPrint('show live: $e');
    }
  }

  Future<void> cancelLive(String code) async {
    try {
      await _local.cancel(id: PushTray.liveId(code));
    } catch (_) {}
  }

  /// Tells the server this phone's token, after sign-in or when it changes.
  Future<void> register() async {
    if (!available) return;
    try {
      if (!Auth.signedIn) return;
      // The registration token (FCM HTTP v1 sends to it). The newer FID
      // API needs a different send call; tokens keep working.
      final t = await token();
      if (t == null) return;
      // "rich": this version draws alerts itself (stacked, with buttons),
      // so push-send sends it data instead of a ready-made notification.
      await _register(t);
      // ignore: deprecated_member_use
      _tokenSub ??= FirebaseMessaging.instance.onTokenRefresh.listen((t) async {
        _token = t;
        try {
          final sp = await SharedPreferences.getInstance();
          await sp.setString(PushTray.kToken, t);
          await _register(t);
        } catch (_) {}
      });
    } catch (e) {
      debugPrint('push token: $e');
    }
  }

  Future<void> _register(String t) => Env.useApi
      ? ApiClient.instance.post('/push-tokens', {'token': t, 'device': _device})
      : Supabase.instance.client.rpc('register_push_token', params: {'p_token': t, 'p_device': _device});

  /// Before sign-out, so the next person on this phone doesn't get them.
  Future<void> unregister() async {
    final t = _token;
    if (!available || t == null) return;
    try {
      final call = Env.useApi
          ? ApiClient.instance.post('/push-tokens/unregister', {'token': t})
          : Supabase.instance.client.rpc('unregister_push_token', params: {'p_token': t});
      await call.timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  /// The app is open: Android doesn't show it, so this does, and the inbox
  /// picks it up.
  Future<void> _foreground(RemoteMessage m) async {
    if (m.data['type'] != 'live') NotificationCenter.instance.pushed();
    if ('${m.data['link'] ?? ''}'.startsWith('support:')) SupportCenter.instance.pushed();
    try {
      if (await PushTray.handle(m.data, plugin: _local)) return;
    } catch (e) {
      debugPrint('show push: $e');
      return;
    }
    final n = m.notification;
    if (n == null) return;
    final group = m.data['group'] as String? ?? 'club';
    final channel = _channels.containsKey(group) ? group : 'club';
    try {
      await _local.show(
        id: (m.data['id'] ?? m.messageId ?? '').hashCode,
        title: n.title,
        body: n.body,
        payload: m.data['link'] as String? ?? '',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            channel,
            channel,
            icon: _icon,
            color: const Color(0xFF0F5C46),
            importance: _channels[channel]!,
            priority: _channels[channel] == Importance.high ? Priority.high : Priority.defaultPriority,
            styleInformation: BigTextStyleInformation(n.body ?? ''),
            tag: m.data['link'] as String?,
          ),
        ),
      );
    } catch (e) {
      debugPrint('show push: $e');
    }
  }

  /// Opening the inbox clears the club alerts in the phone's tray; pinned
  /// live scores stay.
  Future<void> clearTray() async {
    try {
      await PushTray.clearNotices(_local);
    } catch (_) {}
  }
}
