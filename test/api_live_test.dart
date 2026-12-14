// The app against a running API (backend/), end to end: sign-in refresh,
// a new club, every kind of save through the outbox, reading it all back,
// undo, deletes, billing, live links, notifications and support.
//
// Skipped unless API_TEST_URL and API_TEST_REFRESH are set:
//
//   API_TEST_URL=http://localhost:3000 API_TEST_REFRESH=<refreshToken from /v1/auth/otp/verify> \
//     flutter test test/api_live_test.dart
//
// It runs without the widget test binding, which would block real HTTP.
import 'dart:convert';
import 'dart:io';

import 'package:cricket_club/config/env.dart';
import 'package:cricket_club/data/api/api_auth.dart';
import 'package:cricket_club/data/api/api_client.dart';
import 'package:cricket_club/data/api_repository.dart';
import 'package:cricket_club/data/repository.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/scoring/engine.dart';
import 'package:cricket_club/services/support.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

String id() => const Uuid().v4();

void main() {
  final url = Platform.environment['API_TEST_URL'] ?? '';
  final refresh = Platform.environment['API_TEST_REFRESH'] ?? '';
  final skip = url.isEmpty || refresh.isEmpty ? 'set API_TEST_URL and API_TEST_REFRESH' : null;

  late String clubId;

  setUpAll(() async {
    if (skip != null) return;
    SharedPreferences.setMockInitialValues({});
    Env.apiUrl = url;
    Env.backend = BackendKind.api;
    ApiClient.use(ApiClient(baseUrl: () => url));
    // An expired access token: the first call has to refresh.
    await ApiClient.instance.setSession(ApiSession(
      accessToken: 'expired',
      refreshToken: refresh,
      expiresAt: DateTime(2000),
      sessionId: '',
      userId: '',
      email: '',
    ));
    clubId = await ApiAuth.createClub('API Test XI ${DateTime.now().millisecondsSinceEpoch}', 'Lahore', 'Owner');
  });

  test('sign-in refreshes and the new club is listed', () async {
    expect(ApiClient.instance.current!.accessToken, isNot('expired'));
    final clubs = await ApiAuth.myClubs();
    expect(clubs.map((c) => c.$1), contains(clubId));
    expect(clubs.firstWhere((c) => c.$1 == clubId).$3, 'owner');
    expect(await ApiAuth.inviteCode(clubId), isNotEmpty);
    expect(await ApiAuth.myMemberId(clubId), isNotNull);
  }, skip: skip);

  test('every save reaches the server and reads back the same', () async {
    final repo = ApiRepository(clubId);
    final snap = await repo.load();
    expect(snap.members, hasLength(1));
    await repo.startTrial(7); // fund goals and live links are Pro

    snap.club
      ..city = 'Karachi'
      ..weeklyFee = 300;
    await repo.saveClub(snap.club);
    final ali = Member(id: id(), name: 'Ali Raza', phone: '03001234567', plans: [FeePlan(FeePeriod.weekly, 300)]);
    await repo.saveMember(ali);
    final goal = FundGoal(id: id(), title: 'New mats', target: 50000, deadline: DateTime(2027, 3, 1));
    await repo.saveGoal(goal);
    final e = MoneyEntry(
      id: id(),
      direction: Direction.inflow,
      amount: 1500,
      partyType: PartyType.member,
      memberId: ali.id,
      partyName: 'Ali Raza',
      category: 'Monthly fee',
      date: DateTime(2026, 12, 10),
      fundGoalId: goal.id,
    );
    await repo.saveEntry(e);
    final lions = Team(id: id(), name: 'Lions', isOwn: true);
    final hawks = Team(id: id(), name: 'Hawks');
    await repo.saveTeam(lions);
    await repo.saveTeam(hawks);
    final players = [
      for (final n in ['Ali', 'Bilal', 'Danish']) ClubPlayer(id: id(), teamId: lions.id, name: n),
      ClubPlayer(id: id(), teamId: hawks.id, name: 'Hamid'),
      ClubPlayer(id: id(), teamId: '', name: 'Guest'),
    ];
    await repo.savePlayers(players);

    final m = MatchRecord(
      id: id(),
      teamA: 'Lions',
      teamB: 'Hawks',
      overs: 5,
      startsAt: DateTime(2026, 12, 12, 14),
      status: MatchStatus.live,
      squadA: [for (final p in players.take(3)) Player(p.id, p.name)],
      squadB: [Player(players[3].id, 'Hamid')],
      battingFirst: 'A',
      teamAId: lions.id,
      teamBId: hawks.id,
      details: const {'umpire': 'Zafar'},
    )..availability[ali.id] = 'yes';
    snap.matches.add(m);
    final inn = Innings(m.rulesFor(0));
    m.innings.add(inn.events);
    inn
      ..add(NewBatter(players[0].id))
      ..add(NewBatter(players[1].id, striker: false))
      ..add(NewBowler(players[3].id));
    for (final b in const [Ball(runs: 1), Ball(runs: 4, boundary: true), Ball(), Ball(runs: 2)]) {
      inn.add(b);
    }
    await repo.saveMatch(m);

    final t = Tournament(id: id(), name: 'Friday Night Bash', format: 'league', startsOn: DateTime(2026, 12, 20));
    final ta = TournamentTeam(id: id(), name: 'Lions'), tb = TournamentTeam(id: id(), name: 'Hawks');
    t
      ..teams.addAll([ta, tb])
      ..fixtures.add(Fixture(id: id(), teamA: ta.id, teamB: tb.id, startsAt: DateTime(2026, 12, 20, 14), group: 'A'))
      ..fixtures.add(Fixture(id: id(), teamA: '', teamB: '', startsAt: DateTime(2026, 12, 21), group: 'A', noDate: true));
    await repo.saveTournament(t);

    expect(await repo.sync(), isTrue, reason: 'everything sent');
    expect(repo.pending, 0);

    // Undo the last ball and score a six.
    inn
      ..undo()
      ..add(const Ball(runs: 6, boundary: true));
    await repo.saveMatch(m);
    expect(await repo.sync(), isTrue);

    // A phone that has never seen the club reads it all back.
    SharedPreferences.setMockInitialValues({});
    final other = ApiRepository(clubId);
    final back = await other.load();
    expect(back.club.city, 'Karachi');
    expect(back.club.weeklyFee, 300);
    expect(back.club.isPro, isTrue);
    final ali2 = back.members.firstWhere((x) => x.id == ali.id);
    expect(ali2.phone, '03001234567');
    expect(ali2.latestPlan.period, FeePeriod.weekly);
    expect(back.goals.single.target, 50000);
    final e2 = back.entries.single;
    expect((e2.amount, e2.memberId, e2.fundGoalId), (1500, ali.id, goal.id));
    expect(back.teams.map((x) => x.name), containsAll(['Lions', 'Hawks']));
    expect(back.players.where((p) => p.name != 'Owner'), hasLength(5));
    expect(back.players.firstWhere((p) => p.name == 'Guest').teamId, '');
    final m2 = back.matches.firstWhere((x) => x.id == m.id);
    expect(m2.squadA.map((p) => p.name), ['Ali', 'Bilal', 'Danish']);
    expect(m2.details, {'umpire': 'Zafar'});
    expect(m2.availability, {ali.id: 'yes'});
    expect([for (final e in m2.innings.single) jsonEncode(e.toJson())], [for (final e in inn.events) jsonEncode(e.toJson())]);
    final t2 = back.tournaments.single;
    expect(t2.teams.map((x) => x.name), ['Lions', 'Hawks']);
    expect(t2.fixtures, hasLength(2));
    expect(t2.fixtures.firstWhere((f) => f.noDate).teamA, '');

    // Deletes, and a tournament fixture taken out.
    await other.deleteRow(DeleteKind.player, players.last.id);
    await other.deleteRow(DeleteKind.goal, goal.id);
    t2.fixtures.removeWhere((f) => f.noDate);
    await other.saveTournament(t2);
    expect(await other.sync(), isTrue);
    final again = (await other.refresh())!;
    expect(again.players.any((p) => p.id == players.last.id), isFalse);
    expect(again.goals, isEmpty);
    expect(again.tournaments.single.fixtures, hasLength(1));

    // A refusal (a fund goal with no title) doesn't hold up what comes after.
    await other.saveGoal(FundGoal(id: id(), title: '', target: 0));
    await other.saveMember(Member(id: id(), name: 'Kashif'));
    for (var i = 0; i < 7 && other.pending > 0; i++) {
      await other.sync();
    }
    expect(other.pending, 0);
    expect((await other.refresh())!.members.map((x) => x.name), contains('Kashif'));
    repo.close();
    other.close();
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('billing, plans and codes', () async {
    final repo = ApiRepository(clubId);
    await repo.load();
    final plans = (await repo.loadPlans())!;
    expect(plans['pro']!.priceMonth, greaterThan(0));
    expect(await repo.loadPayInfo(), isNotNull);
    final q = await repo.quotePro('month', '', plans['pro']!);
    expect(q.list, plans['pro']!.priceMonth);
    expect(q.amount, q.list);
    await expectLater(repo.quotePro('month', 'NOSUCHCODE', plans['pro']!), throwsA(isA<CodeError>()));
    expect(await repo.loadBillingHistory(), isNotEmpty); // the trial
    expect((await repo.loadReferrals())!.code, isNotEmpty);
    await expectLater(repo.setClubReferrer('NOSUCHCODE'), throwsA(isA<CodeError>()));
    // A 1x1 PNG as the receipt.
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
    await repo.submitPayment(
        period: 'month', method: 'JazzCash', payerName: 'Owner', payerNumber: '03001234567', receipt: png, receiptExt: 'png');
    final pays = await repo.loadPayments();
    expect(pays.single.status, 'pending');
    expect(pays.single.amount, plans['pro']!.priceMonth);
    final logo = await repo.uploadLogo('team/lions.png', png);
    expect(logo, contains('/logos/'));
    repo.close();
  }, skip: skip);

  test('live: destinations, club live and camera links', () async {
    final repo = ApiRepository(clubId);
    final snap = await repo.load();
    final dest = id();
    await repo.saveLiveDestination({'id': dest, 'name': 'Club page', 'kind': 'page', 'stream_key': 'FB-1234-abcd'});
    final dests = (await repo.loadLiveDestinations())!;
    expect(dests.single['stream_key'], 'FB-1234-abcd');
    final live = (await repo.saveClubLive({'destination_id': dest, 'auto_start': true}))!;
    expect(live['camera_token'], isNotEmpty);
    expect((await repo.loadClubLive())!['auto_start'], isTrue);

    final matchId = snap.matches.first.id;
    final link = (await repo.createCameraLink({'match_id': matchId, 'destination_id': dest, 'title': 'Lions v Hawks'}))!;
    expect(link['token'], isNotEmpty);
    expect(link['dest'], {'kind': 'page', 'name': 'Club page'});
    expect((await repo.loadCameraLink(matchId))!['id'], link['id']);
    await repo.updateCameraLink(link['id'] as String, {'note': 'Rain delay', 'show_strip': false});
    final now = (await repo.cameraLinkStatus(link['id'] as String))!;
    expect((now['note'], now['show_strip']), ('Rain delay', false));
    final d = (await repo.cameraDirect(link['id'] as String, 'phone-test-device-1', overlay: {'score': '10/0'}, seq: 1, take: true))!;
    expect(d['ok'], isTrue);
    expect(await repo.cameraDevices(link['id'] as String), isEmpty);
    expect((await repo.cameraLinksForMatch(matchId)), hasLength(1));
    expect(await repo.cameraLinkStatus(const Uuid().v4()), isNull);
    await repo.updateCameraLink(link['id'] as String, {'stop_requested': true});
    expect(await repo.loadCameraLink(matchId), isNull);
    await repo.deleteLiveDestination(dest);
    expect(await repo.loadLiveDestinations(), isEmpty);
    repo.close();
  }, skip: skip);

  test('support tickets', () async {
    final c = SupportCenter.instance;
    // As attach() leaves it for a signed-in person.
    c.debugSet(const [], isDemo: false);
    final made = await c.open(subject: 'Scores not syncing', body: 'Since this morning.', category: 'scoring', files: [
      SupportUpload(name: 'shot.png', type: 'image/png', bytes: base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')),
    ]);
    expect(made.filesFailed, isFalse);
    expect(made.thread.messages.single.files.single.name, 'shot.png');
    final r = await c.reply(made.thread, 'Still the same.');
    expect(r.messages.where((m) => m.kind != 'event'), hasLength(2));
    await c.refresh();
    expect(c.tickets.map((x) => x.id), contains(made.thread.id));
    final path = made.thread.messages.single.files.single.path;
    c.detach();
    c.debugSet(const [], isDemo: false);
    expect(await c.fileBytes(path), isNotEmpty);
    expect((await c.close(r)).closed, isTrue);
  }, skip: skip);

  test('the switch and the sign-in exchange', () async {
    final sb = Platform.environment['API_TEST_SUPABASE_TOKEN'] ?? '';
    final settings = Keys.snake(await ApiClient.instance.get('/settings', auth: false));
    expect(settings['backend'], isNotNull);
    await Env.saveRemote('moving', 'https://api.example.com');
    expect(await Env.remoteApiUrl(), isNull, reason: 'moving keeps Supabase');
    await Env.saveRemote('api', 'https://api.example.com');
    expect(await Env.remoteApiUrl(), 'https://api.example.com');
    await Env.saveRemote('', '');
    expect(await Env.remoteApiUrl(), 'https://api.example.com', reason: 'a server without the switch changes nothing');
    if (sb.isEmpty) return;
    final before = ApiClient.instance.current;
    expect(await ApiAuth.exchangeSupabase('not-a-token'), isFalse);
    expect(await ApiAuth.exchangeSupabase(sb), isTrue);
    expect(ApiClient.instance.current!.sessionId, isNot(before?.sessionId));
    expect((await ApiClient.instance.get('/me') as Map)['id'], ApiClient.instance.current!.userId);
  }, skip: skip);
}
