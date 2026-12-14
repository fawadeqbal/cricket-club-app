import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../config/env.dart';
import '../models/models.dart';
import 'account_security.dart';
import 'api/api_auth.dart';
import 'api/api_client.dart';
import 'api_repository.dart';
import 'supabase_repository.dart';
import 'synced_repository.dart';

/// The server this phone uses ([Env.backend]): Supabase today, our own API
/// after the switch. Everything that signs in, opens a club or calls the
/// server goes through here, so the rest of the app doesn't care which.
class Backend {
  static bool get api => Env.useApi;

  /// The club's storage on the server in use.
  static SyncedRepository repository(String clubId) => api ? ApiRepository(clubId) : SupabaseRepository(clubId);

  static Future<bool> hasCopy(String clubId) => SyncedRepository.hasCopy(clubId);

  static SecurityApi security() => api ? ApiSecurity() : SupabaseSecurity();
}

/// Sign-in and club membership on the server in use.
class Auth {
  static bool get _api => Env.useApi;

  /// Whether the Supabase client is set up (it is only when Supabase is used).
  static bool get _supabase {
    try {
      Supabase.instance.client;
      return true;
    } catch (_) {
      return false;
    }
  }

  static String? get userId => _api ? ApiAuth.userId : (_supabase ? SupabaseAuth.user?.id : null);
  static String? get email => _api ? ApiAuth.email : (_supabase ? SupabaseAuth.user?.email : null);
  static bool get signedIn => userId != null;

  static bool isReviewer(String email) => SupabaseAuth.isReviewer(email);

  static Future<void> sendCode(String email) async {
    if (isReviewer(email)) return;
    return _api ? ApiAuth.sendCode(email) : SupabaseAuth.sendCode(email);
  }

  static Future<void> verify(String email, String code) =>
      _api ? ApiAuth.verify(email, code, password: isReviewer(email)) : SupabaseAuth.verify(email, code);

  static Future<void> signOut() => _api ? ApiAuth.signOut() : SupabaseAuth.signOut();

  static Future<void> deleteAccount() => _api ? ApiAuth.deleteAccount() : SupabaseAuth.deleteAccount();

  static Future<List<(String, String, String)>> myClubs() => _api ? ApiAuth.myClubs() : SupabaseAuth.myClubs();

  static Future<String> createClub(String name, String city, String ownerName) =>
      _api ? ApiAuth.createClub(name, city, ownerName) : SupabaseAuth.createClub(name, city, ownerName);

  static Future<SignupCode> checkSignupCode(String code) =>
      _api ? ApiAuth.checkSignupCode(code) : SupabaseAuth.checkSignupCode(code);

  static Future<String> joinClub(String code, String name, String phone) =>
      _api ? ApiAuth.joinClub(code, name, phone) : SupabaseAuth.joinClub(code, name, phone);

  static Future<String?> inviteCode(String clubId) =>
      _api ? ApiAuth.inviteCode(clubId) : SupabaseAuth.inviteCode(clubId);

  /// This person's member row in [clubId].
  static Future<String?> myMemberId(String clubId) async {
    if (_api) return ApiAuth.myMemberId(clubId);
    final uid = userId;
    if (uid == null) return null;
    final row = await Supabase.instance.client
        .from('club_members')
        .select('id')
        .eq('club_id', clubId)
        .eq('profile_id', uid)
        .maybeSingle();
    return row?['id'] as String?;
  }

  /// Notes a code sent or a wrong code in the account's history (the API
  /// does this by itself).
  static Future<void> noteCode(String email, {required bool wrong}) async {
    if (_api) return;
    await SupabaseSecurity.noteCode(email, wrong: wrong);
  }

  /// Loads the saved API sign-in (app start).
  static Future<void> start() async {
    if (_api) await ApiClient.instance.loadSession();
  }
}
