import 'dart:async';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../config/env.dart';

/// Shown in More and sent with each session. Release builds pass the real
/// one (see .github/workflows/android.yml).
const kAppVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.1.0');

/// One device signed in to the account (a session on the server).
class DeviceSession {
  final String id;
  final bool current;
  final String deviceName;
  final String platform; // android, ios, web, windows, macos, linux
  final String os;
  final String appVersion;
  final String method; // email, facebook
  final String userAgent;
  final String ip;
  final String city, region, country, network;
  final DateTime createdAt;
  final DateTime lastSeenAt;
  final bool isNewDevice;
  final bool reviewed;

  const DeviceSession({
    required this.id,
    this.current = false,
    this.deviceName = '',
    this.platform = '',
    this.os = '',
    this.appVersion = '',
    this.method = 'email',
    this.userAgent = '',
    this.ip = '',
    this.city = '',
    this.region = '',
    this.country = '',
    this.network = '',
    required this.createdAt,
    required this.lastSeenAt,
    this.isNewDevice = false,
    this.reviewed = true,
  });

  factory DeviceSession.fromJson(Map<String, dynamic> j) => DeviceSession(
        id: j['session_id'] as String,
        current: j['current'] == true,
        deviceName: (j['device_name'] as String?) ?? '',
        platform: (j['platform'] as String?) ?? '',
        os: (j['os'] as String?) ?? '',
        appVersion: (j['app_version'] as String?) ?? '',
        method: (j['method'] as String?) ?? 'email',
        userAgent: (j['user_agent'] as String?) ?? '',
        ip: (j['ip'] as String?) ?? '',
        city: (j['city'] as String?) ?? '',
        region: (j['region'] as String?) ?? '',
        country: (j['country'] as String?) ?? '',
        network: (j['network'] as String?) ?? '',
        createdAt: DateTime.tryParse('${j['created_at']}')?.toLocal() ?? DateTime.now(),
        lastSeenAt: DateTime.tryParse('${j['last_seen_at']}')?.toLocal() ?? DateTime.now(),
        isNewDevice: j['is_new_device'] == true,
        reviewed: j['reviewed'] != false,
      );

  bool get isComputer => const {'web', 'windows', 'macos', 'linux'}.contains(platform) &&
      !(platform == 'web' && os.toLowerCase().contains('android'));
}

enum SignInEventKind { signedIn, signedOut, signedOutRemote, notMe, codeSent, wrongCode }

/// One line of the sign-in history.
class SignInEvent {
  final SignInEventKind kind;
  final DateTime at;
  final String deviceName;
  final String platform;
  final String method;
  final String ip;
  final String city, country;
  final bool isNewDevice;
  final int times;
  final String byDevice;
  final bool thisDevice;

  const SignInEvent({
    required this.kind,
    required this.at,
    this.deviceName = '',
    this.platform = '',
    this.method = '',
    this.ip = '',
    this.city = '',
    this.country = '',
    this.isNewDevice = false,
    this.times = 1,
    this.byDevice = '',
    this.thisDevice = false,
  });

  static const _kinds = {
    'signed_in': SignInEventKind.signedIn,
    'signed_out': SignInEventKind.signedOut,
    'signed_out_remote': SignInEventKind.signedOutRemote,
    'not_me': SignInEventKind.notMe,
    'code_sent': SignInEventKind.codeSent,
    'wrong_code': SignInEventKind.wrongCode,
  };

  factory SignInEvent.fromJson(Map<String, dynamic> j) => SignInEvent(
        kind: _kinds[j['kind']] ?? SignInEventKind.signedIn,
        at: DateTime.tryParse('${j['at']}')?.toLocal() ?? DateTime.now(),
        deviceName: (j['device_name'] as String?) ?? '',
        platform: (j['platform'] as String?) ?? '',
        method: (j['method'] as String?) ?? '',
        ip: (j['ip'] as String?) ?? '',
        city: (j['city'] as String?) ?? '',
        country: (j['country'] as String?) ?? '',
        isNewDevice: j['is_new_device'] == true,
        times: (j['times'] as num?)?.toInt() ?? 1,
        byDevice: (j['by_device'] as String?) ?? '',
        thisDevice: j['this_device'] == true,
      );

  bool get failed => kind == SignInEventKind.wrongCode;
}

/// What the server says when the app checks in.
class TouchResult {
  final bool ended;
  final List<DeviceSession> alerts;
  const TouchResult({this.ended = false, this.alerts = const []});
}

/// This phone or browser, as the device list names it.
class ThisDevice {
  final String key, name, platform, os;
  const ThisDevice(this.key, this.name, this.platform, this.os);
  Map<String, String> toJson([String method = 'email']) =>
      {'key': key, 'name': name, 'platform': platform, 'os': os, 'app_version': kAppVersion, 'method': method};

  static ThisDevice? _cached;

  static Future<ThisDevice> get() async {
    if (_cached != null) return _cached!;
    final p = await SharedPreferences.getInstance();
    var key = p.getString('device_key');
    if (key == null) {
      key = const Uuid().v4();
      await p.setString('device_key', key);
    }
    var name = '', platform = '', os = '';
    try {
      final info = DeviceInfoPlugin();
      if (kIsWeb) {
        final w = await info.webBrowserInfo;
        final browser = switch (w.browserName) {
          BrowserName.chrome => 'Chrome',
          BrowserName.edge => 'Edge',
          BrowserName.firefox => 'Firefox',
          BrowserName.safari => 'Safari',
          BrowserName.opera => 'Opera',
          BrowserName.samsungInternet => 'Samsung Internet',
          _ => 'Browser',
        };
        os = osFromUserAgent(w.userAgent ?? '');
        name = os.isEmpty ? browser : '$browser on $os';
        platform = 'web';
      } else {
        switch (defaultTargetPlatform) {
          case TargetPlatform.android:
            final a = await info.androidInfo;
            name = phoneName(a.manufacturer, a.model);
            os = 'Android ${a.version.release}';
            platform = 'android';
          case TargetPlatform.iOS:
            final i = await info.iosInfo;
            name = i.modelName;
            os = 'iOS ${i.systemVersion}';
            platform = 'ios';
          case TargetPlatform.windows:
            final w = await info.windowsInfo;
            name = w.computerName;
            os = 'Windows';
            platform = 'windows';
          case TargetPlatform.macOS:
            final m = await info.macOsInfo;
            name = m.computerName;
            os = 'macOS';
            platform = 'macos';
          default:
            platform = defaultTargetPlatform.name.toLowerCase();
        }
      }
    } catch (_) {
      // Unknown device: the list shows "Unknown device".
    }
    return _cached = ThisDevice(key, name, platform, os);
  }

  /// "samsung", "SM-A546E" -> "Samsung SM-A546E". Brands that put the brand
  /// in the model ("Redmi Note 12") are not doubled.
  static String phoneName(String maker, String model) {
    final m = maker.trim();
    final brand = m.isEmpty ? '' : m[0].toUpperCase() + m.substring(1);
    if (brand.isEmpty) return model;
    if (model.toLowerCase().startsWith(brand.toLowerCase())) return model;
    return '$brand $model';
  }

  static String osFromUserAgent(String ua) {
    final u = ua.toLowerCase();
    if (u.contains('android')) return 'Android';
    if (u.contains('iphone') || u.contains('ipad')) return 'iPhone';
    if (u.contains('windows')) return 'Windows';
    if (u.contains('mac os')) return 'Mac';
    if (u.contains('cros')) return 'Chromebook';
    if (u.contains('linux')) return 'Linux';
    return '';
  }
}

/// The server side of "Security & devices". The app uses [SupabaseSecurity];
/// tests use a fake.
abstract class SecurityApi {
  Future<TouchResult> touch();
  Future<List<DeviceSession>> sessions();
  Future<List<SignInEvent>> history();
  Future<bool> endSession(String id, {bool notMe = false});
  Future<int> endOtherSessions();
  Future<void> confirm(String id);
  Future<void> noteSignOut();
}

class SupabaseSecurity implements SecurityApi {
  SupabaseClient get _db => Supabase.instance.client;
  DateTime? _placeAsked;

  @override
  Future<TouchResult> touch() async {
    final d = await ThisDevice.get();
    final r = await _db.rpc('touch_session', params: {'p_device': d.toJson()});
    final j = Map<String, dynamic>.from(r as Map);
    if (j['state'] == 'ended') return const TouchResult(ended: true);
    unawaited(lookUpPlace());
    return TouchResult(alerts: [
      for (final a in (j['alerts'] as List? ?? const [])) DeviceSession.fromJson(Map<String, dynamic>.from(a as Map)),
    ]);
  }

  /// Asks the ip-place function to note this connection's town, at most
  /// every 10 minutes. Nothing breaks without it: the lists show the IP.
  Future<void> lookUpPlace() async {
    final last = _placeAsked;
    if (last != null && DateTime.now().difference(last) < const Duration(minutes: 10)) return;
    _placeAsked = DateTime.now();
    await SupabaseSecurity.notePlace();
  }

  static Future<void> notePlace() async {
    if (!Env.useSupabase) return; // the API notes the place itself
    try {
      await http.post(Uri.parse('${Env.supabaseUrl}/functions/v1/ip-place'),
          headers: {'apikey': Env.supabaseAnonKey}).timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  @override
  Future<List<DeviceSession>> sessions() async {
    final r = await _db.rpc('my_sessions');
    return [for (final s in (r as List)) DeviceSession.fromJson(Map<String, dynamic>.from(s as Map))];
  }

  @override
  Future<List<SignInEvent>> history() async {
    final r = await _db.rpc('my_sign_in_history');
    return [for (final s in (r as List)) SignInEvent.fromJson(Map<String, dynamic>.from(s as Map))];
  }

  @override
  Future<bool> endSession(String id, {bool notMe = false}) async =>
      await _db.rpc('end_my_session', params: {'p_session': id, 'p_reason': notMe ? 'not_me' : 'other_device'}) ==
      true;

  @override
  Future<int> endOtherSessions() async => ((await _db.rpc('end_my_other_sessions')) as num).toInt();

  @override
  Future<void> confirm(String id) => _db.rpc('confirm_my_session', params: {'p_session': id});

  @override
  Future<void> noteSignOut() => _db.rpc('note_sign_out');

  /// From the sign-in screen: a code was sent, or a wrong one typed. It goes
  /// in the account's history, so its owner sees someone tried.
  static Future<void> noteCode(String email, {required bool wrong}) async {
    try {
      final d = await ThisDevice.get();
      await Supabase.instance.client.rpc('note_code_event', params: {
        'p_email': email.trim(),
        'p_kind': wrong ? 'wrong_code' : 'code_sent',
        'p_device': d.toJson(),
      });
      if (!wrong) unawaited(notePlace());
    } catch (_) {}
  }
}
