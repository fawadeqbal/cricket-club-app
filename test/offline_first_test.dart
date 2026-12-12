import 'dart:async';
import 'dart:convert';

import 'package:cricket_club/data/fees.dart';
import 'package:cricket_club/data/supabase_repository.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Snapshot;

/// A tiny stand-in for the club's database: rows by table and id, and a
/// switch for the internet.
class FakeServer {
  bool online = true;

  /// A database that doesn't have the member_fees migration yet.
  bool oldSchema = false;

  /// A database that doesn't have the custom tournaments migration yet.
  bool noTournamentColumns = false;
  int requests = 0;

  /// Holds ball uploads until it completes (a slow connection).
  Future<void>? ballGate;
  final tables = <String, Map<String, Map<String, dynamic>>>{
    'clubs': {
      'c1': {'id': 'c1', 'name': 'Lions CC', 'city': 'Lahore'}
    },
  };

  Map<String, Map<String, dynamic>> table(String t) => tables.putIfAbsent(t, () => {});

  late final client = SupabaseClient(
    'https://fake.supabase.co',
    'anon',
    httpClient: MockClient((req) async {
      requests++;
      if (!online) throw http.ClientException('Failed host lookup: fake.supabase.co');
      final t = req.url.pathSegments.last;
      if (t == 'ball_events' && req.method == 'POST') await ballGate;
      switch (req.method) {
        case 'GET':
          final rows = table(t).values.toList();
          if ((req.headers['Accept'] ?? '').contains('vnd.pgrst.object')) {
            return http.Response(jsonEncode(rows.first), 200, headers: {'content-type': 'application/json'}, request: req);
          }
          return http.Response(jsonEncode(rows), 200, headers: {'content-type': 'application/json'}, request: req);
        case 'POST':
        case 'PATCH':
          final body = jsonDecode(req.body);
          const newColumns = {...Member.feeColumns, 'admission_fee_pkr', 'weekly_fee_pkr'};
          final missing = {
            if (oldSchema) ...newColumns,
            if (noTournamentColumns) ...SupabaseRepository.laterColumns,
          };
          if ((body is List ? body : [body]).any((r) => (r as Map).keys.any(missing.contains))) {
            return http.Response(
                jsonEncode({'code': 'PGRST204', 'message': "Could not find the 'fee_plans' column", 'details': null, 'hint': null}),
                400,
                headers: {'content-type': 'application/json'},
                request: req);
          }
          for (final r in body is List ? body : [body]) {
            final row = Map<String, dynamic>.from(r as Map);
            final id = row['id'] as String? ?? '${row['match_id']}/${row['member_id']}';
            table(t)[id] = {...?table(t)[id], ...row};
          }
          return http.Response('', 201, request: req);
        case 'DELETE':
          return http.Response('', 204, request: req);
      }
      return http.Response('', 404, request: req);
    }),
  );
}

MoneyEntry entry(String id, int amount) => MoneyEntry(
      id: id,
      direction: Direction.inflow,
      amount: amount,
      partyType: PartyType.donor,
      partyName: 'Ali',
      category: 'Donation',
      date: DateTime(2026, 12, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a club this phone has never opened needs the internet', () async {
    final server = FakeServer()..online = false;
    final repo = SupabaseRepository('c1', client: server.client);
    await expectLater(repo.load(), throwsA(anything));
    expect(await SupabaseRepository.hasCopy('c1'), isFalse);
  });

  test('a club opened once opens again with no internet, from the phone', () async {
    final server = FakeServer();
    final first = SupabaseRepository('c1', client: server.client);
    final snap = await first.load();
    expect(snap.club.name, 'Lions CC');
    await first.cache.flush();
    expect(await SupabaseRepository.hasCopy('c1'), isTrue);

    // Next start: no internet.
    server
      ..online = false
      ..requests = 0;
    final again = SupabaseRepository('c1', client: server.client);
    final offline = await again.load();
    expect(offline.club.name, 'Lions CC');
    expect(server.requests, 0, reason: 'opening must not wait for the network');
    again.close();
  });

  test('saves return at once offline, and reach the server once it is back', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    await repo.load();
    server.online = false;

    final e = entry('e1', 500);
    await repo.saveEntry(e);
    expect(repo.cache.current!.entries.single.id, 'e1');
    expect(repo.pending, 1);
    expect(await repo.sync(), isFalse);
    expect(repo.behind, isTrue);

    // A second tap on Save sends the same entry again: still one row.
    await repo.saveEntry(e);
    expect(repo.pending, 1);

    server.online = true;
    expect(await repo.sync(), isTrue);
    expect(repo.pending, 0);
    expect(repo.behind, isFalse);
    expect(server.table('transactions').keys, ['e1']);
    expect(server.table('transactions')['e1']!['amount_pkr'], 500);
    repo.close();
  });

  test('the outbox survives the app closing', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    await repo.load();
    server.online = false;
    await repo.saveEntry(entry('e2', 200));
    await repo.sync();
    await repo.cache.flush();
    repo.close();

    server.online = true;
    final next = SupabaseRepository('c1', client: server.client);
    await next.load();
    expect(await next.sync(), isTrue);
    expect(server.table('transactions').keys, contains('e2'));
    next.close();
  });

  test('fresh data from the server keeps changes it does not have yet', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    await repo.load();

    // Someone else adds an entry on another phone.
    server.table('transactions')['other'] = entry('other', 900).toJson();
    // This phone adds one while offline.
    server.online = false;
    await repo.saveEntry(entry('mine', 100));
    await repo.sync();

    server.online = true;
    final fresh = await repo.refresh();
    expect(fresh, isNotNull);
    expect(fresh!.entries.map((e) => e.id).toSet(), {'other', 'mine'});
    expect(server.table('transactions').keys, containsAll(['other', 'mine']));
    repo.close();
  });

  test('membership fees work offline and reach the server later', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    final snap = await repo.load();
    server.online = false;

    // The owner sets the club's fees, adds a member who pays admission on
    // the spot and is on the weekly fee, all with no internet.
    snap.club
      ..admissionFee = 2000
      ..weeklyFee = 300
      ..newMemberPeriod = FeePeriod.weekly;
    await repo.saveClub(snap.club);
    final ali = Member(
      id: 'm1',
      name: 'Ali Raza',
      joinedOn: DateTime(2026, 12, 10),
      admissionFee: 2000,
      plans: [FeePlan(FeePeriod.weekly, 300)],
    );
    await repo.saveMember(ali);
    await repo.saveEntry(MoneyEntry(
      id: 'adm1',
      direction: Direction.inflow,
      amount: 2000,
      partyType: PartyType.member,
      memberId: 'm1',
      partyName: 'Ali Raza',
      category: kAdmissionFee,
      date: DateTime(2026, 12, 10),
    ));
    expect(repo.pending, 3);
    expect(await repo.sync(), isFalse);

    // The phone already knows where Ali stands.
    final onPhone = repo.cache.current!;
    expect(onPhone.club.admissionFee, 2000);
    final st = feeStatus(onPhone.members.single, onPhone.entries, DateTime(2026, 12, 10));
    expect(st.admissionDue, isFalse);
    expect(st.weeksOwed, 1);

    // A plan change while still offline joins the outbox too.
    final later = feeStatus(onPhone.members.single, onPhone.entries, DateTime(2026, 12, 10));
    applyPlan(onPhone.members.single, FeePlan(FeePeriod.monthly, 1000, from: DateTime(2027, 1, 1)), later);
    await repo.saveMember(onPhone.members.single);
    expect(repo.pending, 3); // the same member row, sent once with its newest version

    server.online = true;
    expect(await repo.sync(), isTrue);
    expect(repo.pending, 0);
    expect(server.table('clubs').values.any((r) => r['admission_fee_pkr'] == 2000 && r['weekly_fee_pkr'] == 300),
        isTrue);
    final row = server.table('club_members')['m1']!;
    expect(row['admission_fee'], 2000);
    expect((row['fee_plans'] as List).length, 2);
    expect(row['fee_period'], 'monthly');
    expect(server.table('transactions')['adm1']!['category'], kAdmissionFee);

    // Read back from the server, the member has the same timeline.
    final back = Member.fromJson(Map<String, dynamic>.from(row));
    expect(back.plans.map((p) => p.period), [FeePeriod.weekly, FeePeriod.monthly]);
    repo.close();
  });

  test('a server without the custom tournament columns still gets matches, tournaments and fixtures', () async {
    final server = FakeServer()..noTournamentColumns = true;
    final repo = SupabaseRepository('c1', client: server.client);
    await repo.load();
    final m = MatchRecord(
      id: 'mx1',
      teamA: 'Lions',
      teamB: 'Hawks',
      overs: 10,
      ground: 'Model Town ground',
      startsAt: DateTime(2026, 12, 12, 14),
      status: MatchStatus.completed,
      manualScore: const {'a_runs': 96, 'a_wkts': 5, 'a_balls': 60, 'b_runs': 81, 'b_wkts': 9, 'b_balls': 60, 'first': 'A', 'winner': 'A'},
    );
    await repo.saveMatch(m);
    final t = Tournament(id: 'tx1', name: 'Friday Night Bash', format: 'league', startsOn: DateTime(2026, 12, 12))
      ..open = true
      ..fixtures.add(Fixture(id: 'fx1', teamA: '', teamB: '', startsAt: DateTime(2026, 12, 12), group: 'A', round: '', noDate: true));
    await repo.saveTournament(t);
    expect(await repo.sync(), isTrue);
    expect(server.table('matches')['mx1']!['team_a'], 'Lions');
    expect(server.table('matches')['mx1']!.containsKey('manual_score'), isFalse);
    expect(server.table('tournaments')['tx1']!['name'], 'Friday Night Bash');
    expect(server.table('fixtures')['fx1']!.containsKey('no_date'), isFalse);
    // Once the server has the columns, everything goes.
    server.noTournamentColumns = false;
    await repo.saveMatch(m);
    expect(await repo.sync(), isTrue);
    expect(server.table('matches')['mx1']!['manual_score']['a_runs'], 96);
    repo.close();
  });

  test('a server without the fee columns still gets the rest of the member', () async {
    final server = FakeServer()..oldSchema = true;
    final repo = SupabaseRepository('c1', client: server.client);
    final snap = await repo.load();
    snap.club.admissionFee = 1500;
    await repo.saveClub(snap.club);
    await repo.saveMember(Member(id: 'm2', name: 'Bilal Khan', plans: [FeePlan(FeePeriod.weekly, 300)]));
    expect(await repo.sync(), isTrue);
    expect(server.table('club_members')['m2']!['name'], 'Bilal Khan');
    expect(server.table('club_members')['m2']!.containsKey('fee_plans'), isFalse);
    repo.close();
  });

  test('balls scored while the match is being sent all reach the server', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    final snap = await repo.load();
    final m = MatchRecord(
      id: 'mlive',
      teamA: 'Lions',
      teamB: 'Hawks',
      overs: 5,
      startsAt: DateTime(2026, 12, 12, 14),
      status: MatchStatus.live,
      squadA: [Player('a1', 'Ali'), Player('a2', 'Bilal'), Player('a3', 'Danish')],
      squadB: [Player('b1', 'Hamid'), Player('b2', 'Kashif')],
      battingFirst: 'A',
    );
    snap.matches.add(m);
    final inn = Innings(m.rulesFor(0));
    m.innings.add(inn.events);
    inn
      ..add(const NewBatter('a1'))
      ..add(const NewBatter('a2', striker: false));
    await repo.saveMatch(m);
    expect(await repo.sync(), isTrue);

    // A slow connection: the bowler and the first ball are on their way...
    final slow = Completer<void>();
    server.ballGate = slow.future;
    inn
      ..add(const NewBowler('b1'))
      ..add(const Ball(runs: 1));
    await repo.saveMatch(m);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // ...while the scorer keeps going: five more balls and a wicket.
    for (final b in const [Ball(runs: 4, boundary: true), Ball(), Ball(runs: 2), Ball(wicket: Dismissal.bowled), Ball()]) {
      if (inn.needsBatter) inn.add(const NewBatter('a3'));
      inn.add(b);
    }
    await repo.saveMatch(m);
    slow.complete();
    server.ballGate = null;
    expect(await repo.sync(), isTrue);

    final rows = server.table('ball_events').values.where((r) => r['match_id'] == 'mlive').toList()
      ..sort((a, b) => (a['seq'] as int).compareTo(b['seq'] as int));
    expect([for (final r in rows) r['seq']], List.generate(inn.events.length, (i) => i));
    expect([for (final r in rows) jsonEncode(r['payload'])], [for (final e in inn.events) jsonEncode(e.toJson())]);

    // Undo the last ball and score another: the same count, a different ball.
    inn
      ..undo()
      ..add(const Ball(runs: 6, boundary: true));
    await repo.saveMatch(m);
    expect(await repo.sync(), isTrue);
    final again = server.table('ball_events').values.where((r) => r['match_id'] == 'mlive').toList()
      ..sort((a, b) => (a['seq'] as int).compareTo(b['seq'] as int));
    expect([for (final r in again) jsonEncode(r['payload'])], [for (final e in inn.events) jsonEncode(e.toJson())]);
    repo.close();
  });

  test('balls the server lost come back from the phone that scored them', () async {
    final server = FakeServer();
    final repo = SupabaseRepository('c1', client: server.client);
    final snap = await repo.load();
    final m = MatchRecord(
      id: 'mgap',
      teamA: 'Lions',
      teamB: 'Hawks',
      overs: 5,
      startsAt: DateTime(2026, 12, 12, 14),
      status: MatchStatus.completed,
      squadA: [Player('a1', 'Ali'), Player('a2', 'Bilal')],
      squadB: [Player('b1', 'Hamid')],
      battingFirst: 'A',
    );
    snap.matches.add(m);
    final inn = Innings(m.rulesFor(0));
    m.innings.add(inn.events);
    inn
      ..add(const NewBatter('a1'))
      ..add(const NewBatter('a2', striker: false))
      ..add(const NewBowler('b1'));
    for (var i = 0; i < 4; i++) {
      inn.add(const Ball(runs: 1));
    }
    await repo.saveMatch(m);
    expect(await repo.sync(), isTrue);

    // An older app lost the bowler and a ball: the server has gaps.
    final rows = server.table('ball_events');
    rows.removeWhere((_, r) => r['seq'] == 2 || r['seq'] == 4);
    server.table('matches')['mgap']!['ball_events'] = [
      for (final r in rows.values) {'innings_no': r['innings_no'], 'seq': r['seq'], 'payload': r['payload']},
    ];

    final fresh = await repo.refresh();
    expect(fresh, isNotNull);
    expect(fresh!.matches.firstWhere((x) => x.id == 'mgap').innings[0].length, inn.events.length);
    expect(await repo.sync(), isTrue);
    final back = rows.values.toList()..sort((a, b) => (a['seq'] as int).compareTo(b['seq'] as int));
    expect([for (final r in back) r['seq']], List.generate(inn.events.length, (i) => i));
    repo.close();
  });
}
