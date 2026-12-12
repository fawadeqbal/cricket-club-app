import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/firebase_config.dart';
import '../l10n/strings.dart';
import 'deep_links.dart';
import 'notifications.dart';

/// Push alerts through Firebase Cloud Messaging.
///
/// The server sends each new notification to every phone of the person
/// (supabase/functions/push-send). When the app is closed or in the
/// background Android shows it by itself; when it's open this shows it.
/// A tap opens what it's about ([DeepLinks]).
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

  /// Alerts allowed by the phone (Android 13 asks once). Null: not known yet.
  bool? allowed;

  String? _token;
  StreamSubscription<String>? _tokenSub;

  static const _icon = 'ic_stat_notify';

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
    if (_started || kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (Platform.environment.containsKey('FLUTTER_TEST')) return; // widget tests
    _started = true;
    try {
      await _local.initialize(
        settings: const InitializationSettings(android: AndroidInitializationSettings(_icon)),
        onDidReceiveNotificationResponse: (r) => DeepLinks.instance.openLink(r.payload ?? ''),
      );
      await makeChannels(lang);
      final launch = await _local.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        DeepLinks.instance.openLink(launch!.notificationResponse?.payload ?? '');
      }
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
      FirebaseMessaging.onMessage.listen(_foreground);
      FirebaseMessaging.onMessageOpenedApp.listen((m) => DeepLinks.instance.openLink(m.data['link'] ?? 'news:'));
      final first = await fm.getInitialMessage();
      if (first != null) DeepLinks.instance.openLink(first.data['link'] ?? 'news:');
    } catch (e) {
      debugPrint('firebase: $e');
    }
    notifyListeners();
  }

  /// Channel names follow the app language.
  Future<void> makeChannels(String lang) async {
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

  /// The phone's own "Allow notifications?" (Android 13 and newer).
  Future<bool> ask() async {
    try {
      final ok = await _android?.requestNotificationsPermission() ?? false;
      allowed = ok;
      notifyListeners();
      if (ok) await register();
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// Tells the server this phone's token, after sign-in or when it changes.
  Future<void> register() async {
    if (!available) return;
    try {
      final db = Supabase.instance.client;
      if (db.auth.currentUser == null) return;
      // The registration token (FCM HTTP v1 sends to it). The newer FID
      // API needs a different send call; tokens keep working.
      // ignore: deprecated_member_use
      final t = await FirebaseMessaging.instance.getToken();
      if (t == null) return;
      _token = t;
      await db.rpc('register_push_token', params: {'p_token': t, 'p_device': 'Android'});
      // ignore: deprecated_member_use
      _tokenSub ??= FirebaseMessaging.instance.onTokenRefresh.listen((t) async {
        _token = t;
        try {
          await Supabase.instance.client.rpc('register_push_token', params: {'p_token': t, 'p_device': 'Android'});
        } catch (_) {}
      });
    } catch (e) {
      debugPrint('push token: $e');
    }
  }

  /// Before sign-out, so the next person on this phone doesn't get them.
  Future<void> unregister() async {
    final t = _token;
    if (!available || t == null) return;
    try {
      await Supabase.instance.client
          .rpc('unregister_push_token', params: {'p_token': t})
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  /// The app is open: Android doesn't show it, so this does, and the inbox
  /// picks it up.
  Future<void> _foreground(RemoteMessage m) async {
    NotificationCenter.instance.pushed();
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

  /// Opening the inbox clears the alerts in the phone's tray.
  Future<void> clearTray() async {
    try {
      await _local.cancelAll();
    } catch (_) {}
  }
}
