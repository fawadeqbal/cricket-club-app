import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/seed.dart' show newId;
import 'package:cricket_club/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Teams typed into a tournament become club teams, so they can be picked
/// for later matches and their squads and stats build up.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppState> boot() async {
    SharedPreferences.setMockInitialValues({'demo': true, 'lang': 'en'});
    final s = AppState();
    await s.init();
    return s;
  }

  Tournament make(List<String> names) => Tournament(
        id: newId(),
        name: 'Winter Cup',
        format: 'league',
        overs: 10,
        startsOn: DateTime.now(),
        organiser: true,
        teams: [for (final n in names) TournamentTeam(id: newId(), name: n)],
      );

  Iterable<Team> named(AppState s, String n) => s.teams.where((t) => t.name.toLowerCase() == n.toLowerCase());

  test('new tournament team names are saved as club teams', () async {
    final s = await boot();
    await s.saveTournament(make(['Falcons XI', 'Tigers Gujranwala']));
    expect(named(s, 'Falcons XI'), hasLength(1));
    expect(named(s, 'Tigers Gujranwala'), hasLength(1));
  });

  test('a club team with the same name is reused, not doubled', () async {
    final s = await boot();
    final existing = s.teams.firstWhere((t) => !t.isOwn);
    final before = s.teams.length;
    await s.saveTournament(make([existing.name.toUpperCase(), 'Brand New XI']));
    expect(named(s, existing.name), hasLength(1));
    expect(s.teams.length, before + 1);
  });

  test('teams added to a tournament later are saved too', () async {
    final s = await boot();
    final t = make(['Hawks']);
    await s.saveTournament(t);
    t.teams.add(TournamentTeam(id: newId(), name: 'Eagles'));
    await s.saveTournament(t);
    expect(named(s, 'Eagles'), hasLength(1));
    expect(named(s, 'Hawks'), hasLength(1));
  });

  test('fixing a typo renames the unused club team instead of adding one', () async {
    final s = await boot();
    final t = make(['Lahroe Qalandars']);
    await s.saveTournament(t);
    await s.renameUnusedTeam('Lahroe Qalandars', 'Lahore Qalandars');
    t.teams.first.name = 'Lahore Qalandars';
    await s.saveTournament(t);
    expect(named(s, 'Lahroe Qalandars'), isEmpty);
    expect(named(s, 'Lahore Qalandars'), hasLength(1));
  });

  test('a club team that already has players keeps its name', () async {
    final s = await boot();
    final t = make(['Rangers']);
    await s.saveTournament(t);
    await s.addPlayer(named(s, 'Rangers').single.id, 'Ali');
    await s.renameUnusedTeam('Rangers', 'Rangers CC');
    expect(named(s, 'Rangers'), hasLength(1));
  });
}
