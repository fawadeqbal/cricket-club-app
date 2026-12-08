import 'package:shared_preferences/shared_preferences.dart';

/// Supabase configuration.
///
/// Values are read, in order, from:
/// 1. `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...`
///    (or `--dart-define-from-file=env.json`) at build time;
/// 2. the in-app screen More > Backend (saved on the device).
/// With neither, the app runs in local demo mode with on-device data.
class Env {
  static const _buildUrl = String.fromEnvironment('SUPABASE_URL');
  static const _buildKey = String.fromEnvironment('SUPABASE_ANON_KEY');

  static const _kUrl = 'backend.supabase_url';
  static const _kKey = 'backend.supabase_anon_key';

  /// Where the public match pages live (GitHub Pages). Links are
  /// `<publicUrl>m/<code>` and `<publicUrl>t/<code>`.
  static const publicUrl = String.fromEnvironment('PUBLIC_URL',
      defaultValue: 'https://fawadeqbal.github.io/cricket-club-app/');

  static String supabaseUrl = '';
  static String supabaseAnonKey = '';

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
  static bool get fromBuild => _buildUrl.isNotEmpty && _buildKey.isNotEmpty;

  static Future<void> load() async {
    if (fromBuild) {
      supabaseUrl = _buildUrl;
      supabaseAnonKey = _buildKey;
      return;
    }
    final p = await SharedPreferences.getInstance();
    supabaseUrl = p.getString(_kUrl) ?? '';
    supabaseAnonKey = p.getString(_kKey) ?? '';
  }

  static Future<void> save(String url, String key) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kUrl, url.trim());
    await p.setString(_kKey, key.trim());
    supabaseUrl = url.trim();
    supabaseAnonKey = key.trim();
  }

  static Future<void> clear() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kUrl);
    await p.remove(_kKey);
    supabaseUrl = '';
    supabaseAnonKey = '';
  }
}
