import 'dart:async';

import '../../models/models.dart';
import '../account_security.dart';
import 'api_client.dart';

/// The device as the API's DeviceDto takes it (no sign-in method: the
/// server knows how this session signed in).
Future<Map<String, String>> apiDevice() async {
  final d = await ThisDevice.get();
  return {'key': d.key, 'name': d.name, 'platform': d.platform, 'os': d.os, 'appVersion': kAppVersion};
}

/// Calls that check a code (invite, promo, join): a code that can't be used
/// comes back as an error with words to show, which becomes a [CodeError]
/// (the old database answered `{error}` instead).
Future<Map<String, dynamic>> codeCall(Future<dynamic> Function() call) async {
  try {
    final r = Keys.snake(await call());
    if (r['error'] != null) throw CodeError('${r['error']}');
    return r;
  } on ApiException catch (e) {
    if (e.isRefusal) throw CodeError(e.message);
    rethrow;
  }
}

/// Sign-in and club membership on the API (what [SupabaseAuth] does on
/// Supabase). Codes sent and wrong codes go in the account's history on the
/// server by themselves.
class ApiAuth {
  static ApiClient get _api => ApiClient.instance;

  static String? get userId => _api.current?.userId;
  static String? get email => _api.current?.email;

  /// Emails a six-digit sign-in code (the account is made on first sign-in).
  static Future<void> sendCode(String email) async {
    await _api.post('/auth/otp', {'email': email.trim(), 'device': await apiDevice()}, false);
  }

  /// Signs in with the emailed code, or the reviewer's password.
  static Future<void> verify(String email, String code, {bool password = false}) async {
    final r = password
        ? await _api.post('/auth/password',
            {'email': email.trim(), 'password': code.trim(), 'device': await apiDevice()}, false)
        : await _api.post('/auth/otp/verify',
            {'email': email.trim(), 'code': code.trim(), 'device': await apiDevice()}, false);
    await _api.setSession(ApiSession.fromTokens(Map<String, dynamic>.from(r as Map)));
  }

  /// After the switch: trades this phone's Supabase sign-in (a fresh access
  /// token) for one on the API, for the same person, so nobody has to sign
  /// in again. False when the API can't (no Supabase settings, a bad or
  /// expired token): the person signs in with a code instead.
  static Future<bool> exchangeSupabase(String accessToken) async {
    try {
      final r = await _api.post('/auth/exchange-supabase', {'accessToken': accessToken, 'device': await apiDevice()}, false);
      await _api.setSession(ApiSession.fromTokens(Map<String, dynamic>.from(r as Map)));
      return true;
    } on ApiException catch (e) {
      if (e.isRefusal || e.status == 401) return false;
      rethrow;
    }
  }

  /// Ends this device's session on the server, then forgets it here (even
  /// when the server can't be reached or already ended it).
  static Future<void> signOut() async {
    try {
      if (_api.signedIn) await _api.post('/auth/sign-out').timeout(const Duration(seconds: 8));
    } finally {
      await _api.setSession(null);
    }
  }

  /// Deletes the account, and every club where this person is the only owner.
  static Future<void> deleteAccount() => _api.delete('/me');

  /// Clubs the signed-in person belongs to: (clubId, clubName, role).
  static Future<List<(String, String, String)>> myClubs() async {
    final rows = await _api.get('/clubs') as List;
    return [
      for (final r in rows.cast<Map>()) ('${r['clubId']}', '${r['name'] ?? ''}', '${r['role'] ?? 'member'}'),
    ];
  }

  static Future<String> createClub(String name, String city, String ownerName) async {
    final r = await _api.post('/clubs', {'name': name, 'city': city, 'ownerName': ownerName});
    return '${(r as Map)['id']}';
  }

  /// What a code typed while making a club is. Throws [CodeError] with a
  /// message to show when it is no code at all.
  static Future<SignupCode> checkSignupCode(String code) async {
    final r = await codeCall(() => _api.post('/signup-codes/check', {'code': code.trim()}));
    return SignupCode.fromJson(r);
  }

  static Future<String> joinClub(String code, String name, String phone) async {
    final r = await _api.post('/clubs/join', {'code': code, 'name': name, 'phone': phone});
    return '${(r as Map)['clubId'] ?? r['id']}';
  }

  static Future<Map<String, dynamic>?> _club(String clubId) async {
    final r = await _api.getOrNull('/clubs/$clubId');
    return r == null ? null : Map<String, dynamic>.from(r as Map);
  }

  static Future<String?> inviteCode(String clubId) async => (await _club(clubId))?['inviteCode'] as String?;

  /// This person's member row in the club.
  static Future<String?> myMemberId(String clubId) async =>
      ((await _club(clubId))?['membership'] as Map?)?['memberId'] as String?;
}

/// "Security & devices" on the API.
class ApiSecurity implements SecurityApi {
  ApiClient get _api => ApiClient.instance;

  @override
  Future<TouchResult> touch() async {
    final dynamic r;
    try {
      r = await _api.post('/auth/sessions/touch', {'device': await apiDevice()});
    } on ApiException catch (e) {
      // The session was ended from another device (or the person blocked).
      if (e.status == 401) return const TouchResult(ended: true);
      rethrow;
    }
    // The refresh found the session over.
    if (!_api.signedIn) return const TouchResult(ended: true);
    final j = Map<String, dynamic>.from(r as Map);
    if (j['state'] == 'ended') return const TouchResult(ended: true);
    return TouchResult(alerts: [
      for (final a in (j['alerts'] as List? ?? const [])) DeviceSession.fromJson(Keys.snake(a)),
    ]);
  }

  @override
  Future<List<DeviceSession>> sessions() async =>
      [for (final s in await _api.get('/auth/sessions') as List) DeviceSession.fromJson(Keys.snake(s))];

  @override
  Future<List<SignInEvent>> history() async =>
      [for (final s in await _api.get('/auth/history') as List) SignInEvent.fromJson(Keys.snake(s))];

  @override
  Future<bool> endSession(String id, {bool notMe = false}) async {
    final r = await _api.delete('/auth/sessions/$id', query: {'reason': notMe ? 'not_me' : 'other_device'});
    return r is Map && r['ended'] == true;
  }

  @override
  Future<int> endOtherSessions() async {
    final r = await _api.post('/auth/sessions/end-others');
    return ((r as Map)['ended'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> confirm(String id) => _api.post('/auth/sessions/$id/confirm');

  /// The sign-out itself is noted by the server.
  @override
  Future<void> noteSignOut() async {}
}
