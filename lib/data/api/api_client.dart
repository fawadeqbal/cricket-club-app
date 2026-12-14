import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart' show MediaType;
import 'package:shared_preferences/shared_preferences.dart';

import '../../config/env.dart';

/// An answer from the API that isn't a success: `{statusCode, code, message,
/// details?, requestId}` (see backend/AGENTS.md, "Errors"). [code] is stable
/// (UPPER_SNAKE), [message] is written for people.
class ApiException implements Exception {
  final int status;
  final String code;
  final String message;
  final Object? details;
  const ApiException(this.status, this.code, this.message, {this.details});

  /// The server says no to this request (a rule, a plan limit, bad input,
  /// not found), as opposed to an expired sign-in, too many requests or a
  /// server that is down. Sending it again won't help.
  bool get isRefusal => status >= 400 && status < 500 && status != 401 && status != 408 && status != 429;

  bool get notFound => status == 404;

  @override
  String toString() => message.isEmpty ? 'HTTP $status $code' : message;
}

/// The signed-in person's tokens: a 15-minute access token and a refresh
/// token that works once (each refresh gives a new pair).
class ApiSession {
  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String sessionId;
  final String userId;
  final String email;
  const ApiSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.sessionId,
    required this.userId,
    required this.email,
  });

  /// From the API's TokenPairDto.
  factory ApiSession.fromTokens(Map<String, dynamic> j) {
    final user = Map<String, dynamic>.from(j['user'] as Map? ?? const {});
    return ApiSession(
      accessToken: '${j['accessToken']}',
      refreshToken: '${j['refreshToken']}',
      expiresAt: DateTime.now().add(Duration(seconds: (j['expiresIn'] as num?)?.toInt() ?? 900)),
      sessionId: '${j['sessionId'] ?? ''}',
      userId: '${user['id'] ?? ''}',
      email: '${user['email'] ?? ''}',
    );
  }

  Map<String, dynamic> toJson() => {
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt.toIso8601String(),
        'sessionId': sessionId,
        'userId': userId,
        'email': email,
      };

  factory ApiSession.fromJson(Map<String, dynamic> j) => ApiSession(
        accessToken: '${j['accessToken']}',
        refreshToken: '${j['refreshToken']}',
        expiresAt: DateTime.tryParse('${j['expiresAt']}') ?? DateTime.now(),
        sessionId: '${j['sessionId'] ?? ''}',
        userId: '${j['userId'] ?? ''}',
        email: '${j['email'] ?? ''}',
      );
}

/// HTTP to the NestJS API (`<API_URL>/v1/...`): JSON in and out, the bearer
/// token on every request, and the refresh done here so callers never see an
/// expired token. One refresh runs at a time (each refresh token works once).
class ApiClient {
  ApiClient({http.Client? client, String Function()? baseUrl})
      : _http = client ?? http.Client(),
        _base = baseUrl ?? (() => Env.apiBase);

  static ApiClient instance = ApiClient();

  @visibleForTesting
  static void use(ApiClient c) => instance = c;

  final http.Client _http;
  final String Function() _base;
  static const _kSession = 'api.session';
  static const timeout = Duration(seconds: 25);

  ApiSession? _session;
  Future<bool>? _refreshing;

  /// The signed-in session, or null. Changes on sign-in, refresh and sign-out
  /// (the live connection reconnects with the new token).
  final session = ValueNotifier<ApiSession?>(null);

  ApiSession? get current => _session;
  bool get signedIn => _session != null;

  String get base {
    final b = _base();
    return b.endsWith('/') ? b.substring(0, b.length - 1) : b;
  }

  // ------------------------------------------------------------- session

  /// Reads the saved session (app start).
  Future<void> loadSession() async {
    final raw = (await SharedPreferences.getInstance()).getString(_kSession);
    if (raw == null) return _set(null, save: false);
    try {
      await _set(ApiSession.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map)), save: false);
    } catch (_) {
      await _set(null);
    }
  }

  Future<void> setSession(ApiSession? s) => _set(s);

  Future<void> _set(ApiSession? s, {bool save = true}) async {
    _session = s;
    session.value = s;
    if (!save) return;
    final p = await SharedPreferences.getInstance();
    if (s == null) {
      await p.remove(_kSession);
    } else {
      await p.setString(_kSession, jsonEncode(s.toJson()));
    }
  }

  /// A token that is good for at least a minute, refreshing it first when
  /// needed. Null when signed out (or the session was ended elsewhere).
  Future<String?> accessToken() async {
    final s = _session;
    if (s == null) return null;
    if (s.expiresAt.isAfter(DateTime.now().add(const Duration(seconds: 60)))) return s.accessToken;
    await refresh();
    return _session?.accessToken;
  }

  /// Swaps the refresh token for a new pair. False when the server says the
  /// session is over (signed out elsewhere, blocked): the session is
  /// forgotten. Throws when the server can't be reached.
  Future<bool> refresh() => _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<bool> _doRefresh() async {
    final s = _session;
    if (s == null) return false;
    try {
      final r = await _send('POST', '/auth/refresh', body: {'refreshToken': s.refreshToken}, auth: false);
      // Signed out on this phone while the refresh was on its way.
      if (_session?.refreshToken != s.refreshToken) return _session != null;
      await _set(ApiSession.fromTokens(Map<String, dynamic>.from(r as Map)));
      return true;
    } on ApiException catch (e) {
      if (e.status == 401 || e.status == 400 || e.status == 403) {
        await _set(null);
        return false;
      }
      rethrow;
    }
  }

  // ------------------------------------------------------------- requests

  Future<dynamic> get(String path, {Map<String, Object?>? query, bool auth = true}) =>
      _send('GET', path, query: query, auth: auth);

  Future<dynamic> post(String path, [Object? body, bool auth = true]) => _send('POST', path, body: body, auth: auth);

  Future<dynamic> put(String path, [Object? body]) => _send('PUT', path, body: body);

  Future<dynamic> patch(String path, [Object? body]) => _send('PATCH', path, body: body);

  Future<dynamic> delete(String path, {Map<String, Object?>? query}) => _send('DELETE', path, query: query);

  /// GET that answers null instead of throwing when the API says 404 (the
  /// old database said "no row" with an empty answer).
  Future<dynamic> getOrNull(String path, {Map<String, Object?>? query, bool auth = true}) async {
    try {
      return await get(path, query: query, auth: auth);
    } on ApiException catch (e) {
      if (e.notFound) return null;
      rethrow;
    }
  }

  /// Every item of a paged list (`{items, nextCursor}`), page by page.
  Future<List<Map<String, dynamic>>> getAll(String path, {Map<String, Object?>? query, int limit = 200}) async {
    final out = <Map<String, dynamic>>[];
    String? cursor;
    do {
      final page = await get(path, query: {...?query, 'limit': limit, 'cursor': ?cursor});
      if (page is List) {
        // A list that isn't paged.
        return [for (final r in page) Map<String, dynamic>.from(r as Map)];
      }
      final m = Map<String, dynamic>.from(page as Map);
      out.addAll([for (final r in (m['items'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)]);
      cursor = m['nextCursor'] as String?;
    } while (cursor != null && cursor.isNotEmpty);
    return out;
  }

  /// The bytes of a file the API serves to the signed-in person (support
  /// files, receipts).
  Future<List<int>> getBytes(String path) async {
    Future<http.Response> once(String? token) {
      final req = http.Request('GET', _uri(path, null));
      if (token != null) req.headers['authorization'] = 'Bearer $token';
      return _http.send(req).then(http.Response.fromStream).timeout(const Duration(seconds: 60));
    }

    var res = await once(await accessToken());
    if (res.statusCode == 401 && _session != null && await refresh()) res = await once(_session?.accessToken);
    if (res.statusCode >= 200 && res.statusCode < 300) return res.bodyBytes;
    _decode(res);
    return const [];
  }

  /// Sends a file as multipart/form-data (field "file").
  Future<dynamic> upload(String method, String path, List<int> bytes,
      {required String filename, required String contentType}) async {
    Future<http.StreamedResponse> once(String? token) {
      final req = http.MultipartRequest(method, _uri(path, null))
        ..files.add(http.MultipartFile.fromBytes('file', bytes,
            filename: filename, contentType: _mediaType(contentType)));
      if (token != null) req.headers['authorization'] = 'Bearer $token';
      return _http.send(req).timeout(const Duration(seconds: 60));
    }

    var res = await http.Response.fromStream(await once(await accessToken()));
    if (res.statusCode == 401 && _session != null && await refresh()) {
      res = await http.Response.fromStream(await once(_session?.accessToken));
    }
    return _decode(res);
  }

  Uri _uri(String path, Map<String, Object?>? query) {
    final q = <String, String>{
      for (final e in (query ?? const <String, Object?>{}).entries)
        if (e.value != null) e.key: '${e.value}',
    };
    final b = Uri.parse('$base/v1$path');
    return q.isEmpty ? b : b.replace(queryParameters: {...b.queryParameters, ...q});
  }

  Future<dynamic> _send(String method, String path,
      {Object? body, Map<String, Object?>? query, bool auth = true}) async {
    Future<http.Response> once(String? token) {
      final req = http.Request(method, _uri(path, query));
      req.headers['accept'] = 'application/json';
      if (token != null) req.headers['authorization'] = 'Bearer $token';
      if (body != null) {
        req.headers['content-type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      return _http.send(req).then(http.Response.fromStream).timeout(timeout);
    }

    final token = auth ? await accessToken() : null;
    var res = await once(token);
    // The token ran out between the check and the server (or the clock is
    // off): refresh once and try again.
    if (res.statusCode == 401 && token != null && await refresh()) {
      res = await once(_session?.accessToken);
    }
    return _decode(res);
  }

  dynamic _decode(http.Response res) {
    final text = utf8.decode(res.bodyBytes);
    dynamic json;
    if (text.isNotEmpty) {
      try {
        json = jsonDecode(text);
      } catch (_) {
        json = null;
      }
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return json;
    final j = json is Map ? json : const {};
    final msg = j['message'];
    final e = ApiException(
      res.statusCode,
      '${j['code'] ?? 'HTTP_${res.statusCode}'}',
      msg is List ? msg.join(', ') : '${msg ?? ''}',
      details: j['details'],
    );
    if (res.statusCode >= 500) debugPrint('API ${res.request?.method} ${res.request?.url.path}: $e');
    throw e;
  }
}

MediaType _mediaType(String type) {
  final parts = type.split('/');
  return MediaType(parts.first, parts.length > 1 ? parts[1] : 'octet-stream');
}

/// Field names: the API speaks camelCase, the app's models (made for the
/// Supabase tables) speak snake_case. Only the top level of a row is renamed:
/// JSON columns (squads, overlays, ball payloads ...) keep their keys as the
/// app wrote them.
class Keys {
  static final _upper = RegExp('[A-Z]');

  /// teamAId -> team_a_id
  static String snakeOf(String k) => k.replaceAllMapped(_upper, (m) => '_${m[0]!.toLowerCase()}');

  /// team_a_id -> teamAId
  static String camelOf(String k) {
    final parts = k.split('_');
    return parts.first +
        parts.skip(1).map((p) => p.isEmpty ? '' : p[0].toUpperCase() + p.substring(1)).join();
  }

  /// A row from the API, in the app's names.
  static Map<String, dynamic> snake(Object? row) => {
        for (final e in Map<String, dynamic>.from(row as Map).entries) snakeOf(e.key): e.value,
      };

  /// A row from the app, in the API's names, without [drop] (fields the
  /// API's request doesn't take: unknown fields are refused).
  static Map<String, dynamic> camel(Map<String, dynamic> row, {Set<String> drop = const {}}) => {
        for (final e in row.entries)
          if (!drop.contains(e.key)) camelOf(e.key): e.value,
      };

  /// Every map in [v], at any depth, in the app's names. For answers that
  /// hold no JSON columns (results of actions, lists of choices).
  static dynamic snakeDeep(Object? v) {
    if (v is Map) return {for (final e in v.entries) snakeOf('${e.key}'): snakeDeep(e.value)};
    if (v is List) return [for (final x in v) snakeDeep(x)];
    return v;
  }
}
