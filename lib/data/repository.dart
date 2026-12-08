import '../models/models.dart';

class Snapshot {
  Club club;
  List<Member> members;
  List<MoneyEntry> entries;
  List<FundGoal> goals;
  List<MatchRecord> matches;
  List<Tournament> tournaments;
  Snapshot({
    required this.club,
    List<Member>? members,
    List<MoneyEntry>? entries,
    List<FundGoal>? goals,
    List<MatchRecord>? matches,
    List<Tournament>? tournaments,
  })  : members = members ?? [],
        entries = entries ?? [],
        goals = goals ?? [],
        matches = matches ?? [],
        tournaments = tournaments ?? [];

  Map<String, dynamic> toJson() => {
        'club': club.toJson(),
        'members': members.map((e) => e.toJson()).toList(),
        'entries': entries.map((e) => e.toJson()).toList(),
        'goals': goals.map((e) => e.toJson()).toList(),
        'matches': matches.map((e) => e.toJson()).toList(),
        'tournaments': tournaments.map((e) => e.toJson()).toList(),
      };

  factory Snapshot.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> l(String k) => ((j[k] as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    return Snapshot(
      club: Club.fromJson(Map<String, dynamic>.from(j['club'] as Map)),
      members: l('members').map(Member.fromJson).toList(),
      entries: l('entries').map(MoneyEntry.fromJson).toList(),
      goals: l('goals').map(FundGoal.fromJson).toList(),
      matches: l('matches').map(MatchRecord.fromJson).toList(),
      tournaments: l('tournaments').map(Tournament.fromJson).toList(),
    );
  }
}

/// Storage behind the app. [LocalRepository] keeps everything on the phone;
/// [SupabaseRepository] keeps a local cache and writes through to Supabase.
abstract class Repository {
  String get label;
  bool get isRemote;

  /// Number of writes waiting to reach the server (0 for local storage).
  int get pending => 0;

  Future<Snapshot> load();
  Future<void> saveClub(Club c);
  Future<void> saveMember(Member m);
  Future<void> saveEntry(MoneyEntry e);
  Future<void> saveGoal(FundGoal g);
  Future<void> saveMatch(MatchRecord m);
  Future<void> deleteMatch(String id);
  Future<void> saveTournament(Tournament t);

  /// Retry queued writes. Returns true when everything is synced.
  Future<bool> sync() async => true;
}
