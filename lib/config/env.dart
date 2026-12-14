import 'package:shared_preferences/shared_preferences.dart';

/// Which server the app talks to.
///
/// * [BackendKind.supabase] (the default): the Supabase project, as every
///   phone out there does today.
/// * [BackendKind.api]: our own NestJS API (backend/). Turned on per phone in
///   More > Backend, or for a whole build with `--dart-define=BACKEND=api`.
enum BackendKind { supabase, api }

/// Server configuration.
///
/// Supabase values are read, in order, from:
/// 1. `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...`
///    (or `--dart-define-from-file=env.json`) at build time;
/// 2. the in-app screen More > Backend (saved on the device).
///
/// The new API: `--dart-define=API_URL=https://api.example.com` (and
/// `BACKEND=api` to use it by default), or More > Backend on the device.
/// With no server at all, the app runs in local demo mode with on-device data.
class Env {
  static const _buildUrl = String.fromEnvironment('SUPABASE_URL');
  static const _buildKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const _buildApiUrl = String.fromEnvironment('API_URL');
  static const _buildBackend = String.fromEnvironment('BACKEND');

  static const _kUrl = 'backend.supabase_url';
  static const _kKey = 'backend.supabase_anon_key';
  static const _kApiUrl = 'backend.api_url';
  static const _kKind = 'backend.kind';
  static const _kRemoteKind = 'backend.remote_kind';
  static const _kRemoteUrl = 'backend.remote_url';

  /// Where the public match pages live (GitHub Pages). Links are
  /// `<publicUrl>m/<code>` and `<publicUrl>t/<code>`.
  static const publicUrl = String.fromEnvironment('PUBLIC_URL',
      defaultValue: 'https://cricket.fawadiqbal.dev/');

  static String supabaseUrl = '';
  static String supabaseAnonKey = '';

  /// The API's address, without /v1 (e.g. https://api.example.com).
  static String apiUrl = '';
  static BackendKind backend = BackendKind.supabase;

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
  static bool get fromBuild => _buildUrl.isNotEmpty && _buildKey.isNotEmpty;

  /// The new API is in use on this phone.
  static bool get useApi => backend == BackendKind.api && apiUrl.isNotEmpty;

  /// Supabase is in use on this phone.
  static bool get useSupabase => !useApi && hasSupabase;

  /// Some server is in use (not the demo).
  static bool get hasServer => useApi || hasSupabase;

  /// The address of the server in use, to show.
  static String get serverLabel => useApi ? apiUrl : supabaseUrl;

  /// [apiUrl] without a trailing slash, for building request URLs.
  static String get apiBase => apiUrl.endsWith('/') ? apiUrl.substring(0, apiUrl.length - 1) : apiUrl;

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    if (fromBuild) {
      supabaseUrl = _buildUrl;
      supabaseAnonKey = _buildKey;
    } else {
      supabaseUrl = p.getString(_kUrl) ?? '';
      supabaseAnonKey = p.getString(_kKey) ?? '';
    }
    // A choice made on this phone (More > Backend) wins; then the switch
    // the server sent ([saveRemote]); then the build's.
    final mine = p.getString(_kKind);
    final remoteUrl = p.getString(_kRemoteUrl) ?? '';
    apiUrl = p.getString(_kApiUrl) ?? (remoteUrl.isNotEmpty ? remoteUrl : _buildApiUrl);
    final kind = mine ?? p.getString(_kRemoteKind) ?? _buildBackend;
    backend = kind == 'api' ? BackendKind.api : BackendKind.supabase;
    if (mine == null && backend == BackendKind.api && remoteUrl.isNotEmpty) apiUrl = remoteUrl;
  }

  /// The switch every phone reads from the server it uses now
  /// (app_settings.backend and api_url): 'api' with an address moves the
  /// phone to the API; any other value ('supabase', or 'moving' while the
  /// final copy of the data runs) keeps it on Supabase. An empty value (a
  /// server without the switch) changes nothing.
  static Future<void> saveRemote(String kind, String url) async {
    if (kind.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final api = kind == 'api' && url.trim().isNotEmpty;
    await p.setString(_kRemoteKind, api ? 'api' : 'supabase');
    if (api) await p.setString(_kRemoteUrl, url.trim());
  }

  /// The API's address when the server's switch says to use it (and this
  /// phone didn't pick a server itself), else null.
  static Future<String?> remoteApiUrl() async {
    final p = await SharedPreferences.getInstance();
    if (p.containsKey(_kKind) || p.getString(_kRemoteKind) != 'api') return null;
    final url = p.getString(_kRemoteUrl) ?? '';
    return url.isEmpty ? null : url;
  }

  /// Uses the API from now on, in this run of the app (the switch is saved
  /// already, so the next start agrees).
  static void moveToApi(String url) {
    apiUrl = url;
    backend = BackendKind.api;
  }

  /// Forgets this phone's own choice: the server's switch decides again.
  static Future<void> clearPicked() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kKind);
    await p.remove(_kApiUrl);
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

  /// Saves the API's address and which server to use. The app restarts to
  /// switch.
  static Future<void> saveApi(String url, {required bool use}) async {
    final p = await SharedPreferences.getInstance();
    apiUrl = url.trim();
    backend = use ? BackendKind.api : BackendKind.supabase;
    await p.setString(_kApiUrl, apiUrl);
    await p.setString(_kKind, backend.name);
  }
}
