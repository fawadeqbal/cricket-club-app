import 'dart:math';

import 'package:uuid/uuid.dart';

import '../models/models.dart';
import '../scoring/engine.dart';
import 'repository.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();

/// Demo club shown when the app runs without Supabase.
Snapshot demoSnapshot() {
  final now = DateTime.now();
  final thisMonth = DateTime(now.year, now.month, 1);
  final lastMonth = DateTime(now.year, now.month - 1, 1);
  DateTime day(int d) => DateTime(now.year, now.month, d.clamp(1, 28));

  final names = [
    ('Fawad Iqbal', Role.owner),
    ('Ali Khan', Role.treasurer),
    ('Imran Shah', Role.scorer),
    ('Bilal Ahmed', Role.member),
    ('Hamza Zafar', Role.member),
    ('Saad Usman', Role.member),
    ('Usman Mir', Role.member),
    ('Kamran Ali', Role.member),
    ('Zain Raza', Role.member),
    ('Owais Butt', Role.member),
    ('Waqar Hussain', Role.member),
    ('Danish Malik', Role.member),
    ('Faisal Javed', Role.member),
    ('Junaid Akhtar', Role.member),
  ];
  final members = <Member>[
    for (var i = 0; i < names.length; i++)
      Member(
        id: 'm$i',
        name: names[i].$1,
        role: names[i].$2,
        phone: '+92300${(1234560 + i * 7919).toString().padLeft(7, '0')}',
        active: names[i].$1 != 'Owais Butt',
        joinedOn: DateTime(2025, 1 + i % 12, 1),
        // Two members moved to the weekly fee at the start of last month.
        plans: ['Hamza Zafar', 'Kamran Ali'].contains(names[i].$1)
            ? [FeePlan(FeePeriod.monthly, 1000), FeePlan(FeePeriod.weekly, 300, from: lastMonth)]
            : null,
      ),
  ];
  final weekly = {'Hamza Zafar', 'Kamran Ali'};
  // Weeks of the weekly fee that have started by today.
  final weeksSoFar = DateTime(now.year, now.month, now.day).difference(lastMonth).inDays ~/ 7 + 1;

  final goal = FundGoal(id: 'g1', title: 'Ground repair fund', target: 100000);
  final entries = <MoneyEntry>[];
  void add(Direction d, int amt, PartyType pt, String party, String cat, DateTime date,
      {String? member, String method = 'Cash', String note = '', String? goalId}) {
    entries.add(MoneyEntry(
      id: newId(),
      direction: d,
      amount: amt,
      partyType: pt,
      memberId: member,
      partyName: party,
      category: cat,
      method: method,
      note: note,
      date: date,
      fundGoalId: goalId,
    ));
  }

  // Last month: everyone but Bilal paid.
  for (final m in members.where((m) => m.active && m.name != 'Bilal Ahmed' && !weekly.contains(m.name))) {
    add(Direction.inflow, m.latestPlan.amount, PartyType.member, m.name, 'Monthly fee',
        DateTime(lastMonth.year, lastMonth.month, 3), member: m.id, method: 'JazzCash');
  }
  // Weekly: Hamza is paid a week ahead, Kamran is 3 weeks behind.
  final hamza = members.firstWhere((m) => m.name == 'Hamza Zafar');
  final kamran = members.firstWhere((m) => m.name == 'Kamran Ali');
  add(Direction.inflow, 1200, PartyType.member, hamza.name, 'Weekly fee',
      DateTime(lastMonth.year, lastMonth.month, 2), member: hamza.id, method: 'JazzCash', note: '4 weeks');
  if (weeksSoFar - 3 > 0) {
    add(Direction.inflow, 300 * (weeksSoFar - 3), PartyType.member, hamza.name, 'Weekly fee', day(2),
        member: hamza.id);
  }
  if (weeksSoFar > 3) {
    add(Direction.inflow, 300 * (weeksSoFar - 3), PartyType.member, kamran.name, 'Weekly fee',
        DateTime(lastMonth.year, lastMonth.month, 2), member: kamran.id);
  }
  add(Direction.outflow, 8000, PartyType.vendor, 'Ground rent', 'Ground rent',
      DateTime(lastMonth.year, lastMonth.month, 6), note: 'Model Town');
  add(Direction.outflow, 11900, PartyType.vendor, 'Kits', 'Kits',
      DateTime(lastMonth.year, lastMonth.month, 18), note: '14 shirts');
  // This month
  for (final n in ['Fawad Iqbal', 'Ali Khan', 'Imran Shah', 'Usman Mir', 'Waqar Hussain',
      'Danish Malik', 'Faisal Javed', 'Junaid Akhtar']) {
    final m = members.firstWhere((x) => x.name == n);
    add(Direction.inflow, 1000, PartyType.member, n, 'Monthly fee', day(2),
        member: m.id, method: n.length.isEven ? 'JazzCash' : 'Cash');
  }
  add(Direction.inflow, 10000, PartyType.donor, 'Haji Dawood', 'Donation', day(1),
      note: 'Ground repair fund', goalId: goal.id);
  add(Direction.inflow, 30000, PartyType.donor, 'Club dinner collection', 'Donation', day(1),
      goalId: goal.id);
  add(Direction.inflow, 25000, PartyType.sponsor, 'Malik Sports', 'Sponsorship', day(2),
      note: 'Kit sponsorship', method: 'Bank');
  add(Direction.outflow, 3600, PartyType.vendor, 'Balls (12 tape balls)', 'Balls and equipment',
      day(2));
  add(Direction.inflow, 300, PartyType.member, 'Imran Shah', 'Match fee', day(2), member: 'm2');
  add(Direction.inflow, 300, PartyType.member, 'Ali Khan', 'Match fee', day(2), member: 'm1');
  add(Direction.outflow, 8000, PartyType.vendor, 'Ground rent', 'Ground rent', day(now.day),
      note: 'Model Town');

  // Teams and squads.
  final lions = Team(id: 'team_lions', name: 'Lions', isOwn: true, createdAt: DateTime(2026, 1, 1));
  final eaglesTeam = Team(id: 'team_eagles', name: 'Eagles Gulberg', shortName: 'EG', color: 0xFF1F5FD1);
  final tigersTeam = Team(id: 'team_tigers', name: 'Tigers', color: 0xFFC2570C);
  final hawksTeam = Team(id: 'team_hawks', name: 'Hawks', color: 0xFF5B3FA6);
  final falconsTeam = Team(id: 'team_falcons', name: 'Falcons', color: 0xFF0B3D2E);
  const roles = [
    PlayerRole.allrounder, PlayerRole.allrounder, PlayerRole.keeper, PlayerRole.batter, PlayerRole.bowler,
    PlayerRole.bowler, PlayerRole.batter, PlayerRole.bowler, PlayerRole.allrounder, PlayerRole.batter,
    PlayerRole.bowler, PlayerRole.batter, PlayerRole.bowler, PlayerRole.batter,
  ];
  final players = <ClubPlayer>[
    for (var i = 0; i < members.length; i++)
      ClubPlayer(
          id: 'a_${members[i].id}',
          teamId: lions.id,
          name: members[i].name,
          role: roles[i],
          memberId: members[i].id,
          active: members[i].active,
          createdAt: DateTime(2026, 1, 1)),
    // A guest added once with a short name: shows the duplicate check.
    ClubPlayer(id: 'a_guest_ali', teamId: lions.id, name: 'Ali', createdAt: now.subtract(const Duration(days: 6))),
  ];
  List<ClubPlayer> opp(Team t, String prefix, List<String> names) => [
        for (var i = 0; i < names.length; i++)
          ClubPlayer(id: '$prefix$i', teamId: t.id, name: names[i], role: i == 1 ? PlayerRole.keeper : PlayerRole.none)
      ];
  final eagles = ['Usman Tariq', 'Hamza Butt', 'Saad Javed', 'Waqar Ali', 'Zeeshan', 'Rizwan Ahmed',
      'Nadeem Akhtar', 'Tariq Mehmood', 'Javed Iqbal', 'Sohail Khan', 'Arif Ali'];
  final eaglesPlayers = opp(eaglesTeam, 'b', eagles);
  final tigersPlayers = opp(tigersTeam, 't', ['Asad Ali', 'Noman Ijaz', 'Shahid Afzal', 'Kashif Raza',
      'Adnan Mir', 'Fahad Riaz', 'Imad Butt', 'Sami Aslam', 'Umar Daraz', 'Yasir Hameed', 'Rameez Raja']);
  final hawksPlayers = opp(hawksTeam, 'h', ['Waqar Younis', 'Hasan Raza', 'Atif Rauf', 'Bilal Asif',
      'Shoaib Khan', 'Nasir Jamshed', 'Rahat Ali', 'Junaid Khan', 'Taufeeq Umar', 'Zulfiqar Babar', 'Azhar Ali']);
  players.addAll([...eaglesPlayers, ...tigersPlayers, ...hawksPlayers]);
  List<Player> xi(List<ClubPlayer> l) => [for (final p in l.take(11)) Player(p.id, p.name, memberId: p.memberId)];

  // Live match: Lions v Eagles, Lions batting.
  final squadA = xi(players.where((p) => p.teamId == lions.id && p.active && p.memberId != null).toList());
  final squadB = xi(eaglesPlayers);
  final live = MatchRecord(
    id: 'match_live',
    teamAId: lions.id,
    teamBId: eaglesTeam.id,
    captainA: squadA[0].id,
    keeperA: squadA[2].id,
    captainB: squadB[0].id,
    keeperB: squadB[1].id,
    teamA: 'Lions',
    teamB: 'Eagles Gulberg',
    format: 'T20',
    overs: 20,
    ground: 'Model Town ground',
    startsAt: DateTime(now.year, now.month, now.day, 9),
    status: MatchStatus.live,
    squadA: squadA,
    squadB: squadB,
    tossWinner: 'A',
    tossDecision: 'bat',
    battingFirst: 'A',
  );
  final inn = Innings(live.rulesFor(0));
  inn.add(NewBatter(squadA[1].id));
  inn.add(NewBatter(squadA[2].id, striker: false));
  final pattern = [1, 0, 4, 1, 2, 0, 6, 1, 0, 1, 4, 2, 1, 0, 1, 1, 6, 0, 2, 1];
  var bowlerIdx = 0, k = 0, nextBat = 3;
  while (inn.legalBalls < 80 && !inn.isComplete) {
    if (inn.needsBowler) {
      inn.add(NewBowler(squadB[bowlerIdx % 4].id));
      bowlerIdx++;
    }
    if (inn.needsBatter) {
      inn.add(NewBatter(squadA[nextBat++].id));
    }
    if (k == 19 || k == 52) {
      inn.add(Ball(wicket: k == 19 ? Dismissal.lbw : Dismissal.caught, fielder: squadB[6].id));
    } else if (k == 33) {
      inn.add(const Ball(extra: Extra.wide));
    } else {
      final r = pattern[k % pattern.length];
      inn.add(Ball(
          runs: r,
          boundary: r == 4 || r == 6,
          dir: r == 0 ? null : (k * 67 + 200) % 360,
          dist: r == 0 || r >= 4 ? null : (r == 1 ? 20 + k * 13 % 30 : 55 + k * 11 % 40)));
    }
    k++;
  }
  if (inn.needsBatter) inn.add(NewBatter(squadA[nextBat++].id));
  live.innings = [inn.events];

  final upcoming = MatchRecord(
    id: 'match_next',
    teamAId: lions.id,
    teamBId: falconsTeam.id,
    teamA: 'Lions',
    teamB: 'Falcons',
    format: 'T20',
    overs: 20,
    ground: 'Model Town ground',
    startsAt: DateTime(now.year, now.month, now.day + 5, 9),
    kind: 'practice',
    availability: {for (final m in members.take(11)) m.id: 'yes'},
  );

  // Completed matches with full ball logs, so stats and awards have data.
  final lionsXI = squadA;
  MatchRecord played(String id, Team other, List<ClubPlayer> otherPlayers, int daysAgo, int seed,
      {String? tournamentId, int overs = 10, String bat = 'B'}) {
    final m = MatchRecord(
      id: id,
      teamAId: lions.id,
      teamBId: other.id,
      teamA: 'Lions',
      teamB: other.name,
      format: overs == 10 ? 'T10' : 'T20',
      overs: overs,
      ground: daysAgo.isEven ? 'Johar Town ground' : 'Model Town ground',
      startsAt: DateTime(now.year, now.month, now.day - daysAgo, 14),
      status: MatchStatus.completed,
      squadA: [for (final p in lionsXI) Player(p.id, p.name, memberId: p.memberId)],
      squadB: xi(otherPlayers),
      captainA: lionsXI[0].id,
      keeperA: lionsXI[2].id,
      captainB: otherPlayers[0].id,
      keeperB: otherPlayers[1].id,
      battingFirst: bat,
      tossWinner: bat,
      tossDecision: 'bat',
      tournamentId: tournamentId,
    );
    simulateMatch(m, seed);
    return m;
  }

  final done = played('match_done', tigersTeam, tigersPlayers, 6, 7);
  final pastMatches = [
    played('match_p1', eaglesTeam, eaglesPlayers, 13, 3, bat: 'A'),
    played('match_p2', tigersTeam, tigersPlayers, 20, 11),
    played('match_t1', hawksTeam, hawksPlayers, 3, 5, tournamentId: 'tour1', overs: 20, bat: 'A'),
  ];

  // Tournament
  final teamNames = ['Lions', 'Eagles', 'Falcons', 'Tigers', 'Hawks', 'Kings', 'Panthers', 'Rhinos'];
  final teams = [
    for (var i = 0; i < 8; i++)
      TournamentTeam(id: 'tt$i', name: teamNames[i], group: i < 4 ? 'A' : 'B', entryPaid: i < 6)
  ];
  final cup = Tournament(
    id: 'tour1',
    name: 'Lahore Winter Cup ${now.year}',
    format: 'groups_knockout',
    overs: 20,
    startsOn: thisMonth,
    organiser: true,
    organiserName: 'Lions Cricket Club',
    entryFee: 5000,
    teams: teams,
  );
  cup.fixtures = roundRobin(cup, thisMonth, ['Model Town ground', 'Johar Town ground'],
      newId: newId);
  final results = [
    (186, 6, 120, false, 152, 9, 120, false),
    (140, 10, 112, true, 141, 4, 104, false),
    (170, 5, 120, false, 150, 8, 120, false),
    (130, 10, 115, true, 133, 3, 98, false),
  ];
  var r = 0;
  for (final f in cup.fixtures.take(8)) {
    final x = results[r++ % results.length];
    f
      ..status = 'done'
      ..aRuns = x.$1
      ..aWkts = x.$2
      ..aBalls = x.$3
      ..aAllOut = x.$4
      ..bRuns = x.$5
      ..bWkts = x.$6
      ..bBalls = x.$7
      ..bAllOut = x.$8
      ..winner = x.$1 > x.$5 ? f.teamA : f.teamB;
  }
  cup.fixtures.add(Fixture(
      id: newId(), teamA: '', teamB: '', stage: 'semi', group: '',
      startsAt: thisMonth.add(const Duration(days: 20))));
  cup.fixtures.add(Fixture(
      id: newId(), teamA: '', teamB: '', stage: 'semi', group: '',
      startsAt: thisMonth.add(const Duration(days: 20, hours: 4))));
  cup.fixtures.add(Fixture(
      id: newId(), teamA: '', teamB: '', stage: 'final', group: '',
      startsAt: thisMonth.add(const Duration(days: 22))));

  final league = Tournament(
    id: 'tour2',
    name: 'Model Town Night League',
    format: 'league',
    overs: 10,
    startsOn: DateTime(now.year, now.month + 1, 10),
    organiser: false,
    organiserName: 'Falcons CC',
    entryFee: 5000,
  );

  // A new member who hasn't paid admission yet.
  members.add(Member(
    id: 'm_new',
    name: 'Haris Nawaz',
    phone: '+923001112233',
    joinedOn: now.subtract(const Duration(days: 2)),
    admissionFee: 2000,
    plans: [FeePlan(FeePeriod.weekly, 300)],
  ));

  return Snapshot(
    club: Club(
      id: 'club_demo',
      name: 'Lions Cricket Club',
      city: 'Lahore',
      trialStartedAt: now,
      trialEndsAt: now.add(const Duration(days: 7)),
      admissionFee: 2000,
      monthlyFee: 1000,
      weeklyFee: 300,
    ),
    members: members,
    entries: entries,
    goals: [goal],
    matches: [live, upcoming, done, ...pastMatches],
    tournaments: [cup, league],
    teams: [lions, eaglesTeam, tigersTeam, hawksTeam, falconsTeam],
    players: players,
  );
}

/// Fills a match with a believable ball-by-ball log (deterministic per seed),
/// sets the result and suggests the player of the match.
void simulateMatch(MatchRecord m, int seed) {
  final rnd = Random(seed);
  // Shot directions for the wagon wheel, from their own dice so the scores stay the same.
  final aim = Random(seed + 7);
  int dir() => (aim.nextDouble() < .55 ? 200 + aim.nextInt(140) : 20 + aim.nextInt(150)) % 360;
  m.innings = [];
  for (var n = 0; n < 2; n++) {
    m.innings.add([]);
    final inn = Innings(m.rulesFor(n));
    final batSide = m.battingSide(n), bowlSide = m.other(batSide);
    final batters = m.eleven(batSide);
    final field = m.eleven(bowlSide);
    final bowlers = field.reversed.take(5).toList();
    final keeper = m.keeper(bowlSide) ?? field[1].id;
    var next = 0, over = 0, guard = 0;
    while (!inn.isComplete && guard++ < 2000) {
      if (inn.needsBatter) {
        if (next >= batters.length) break;
        inn.add(NewBatter(batters[next++].id, striker: inn.striker == null));
        continue;
      }
      if (inn.needsBowler) {
        var b = bowlers[over % bowlers.length].id;
        if (b == inn.lastOverBowler) b = bowlers[(over + 1) % bowlers.length].id;
        inn.add(NewBowler(b));
        over++;
        continue;
      }
      final x = rnd.nextDouble();
      Ball ball;
      if (x < 0.055) {
        final k = rnd.nextInt(10);
        final fielder = field[rnd.nextInt(field.length)].id;
        ball = switch (k) {
          0 || 1 || 2 => const Ball(wicket: Dismissal.bowled),
          3 || 4 || 5 || 6 => Ball(wicket: Dismissal.caught, fielder: fielder),
          7 => const Ball(wicket: Dismissal.lbw),
          8 => Ball(wicket: Dismissal.stumped, fielder: keeper),
          _ => Ball(wicket: Dismissal.runOut, fielder: fielder),
        };
      } else if (x < 0.09) {
        ball = const Ball(extra: Extra.wide);
      } else if (x < 0.43) {
        ball = const Ball();
      } else if (x < 0.75) {
        // How far it went comes from the direction, so the random draws
        // (and every demo score) stay as they were.
        final d = dir();
        ball = Ball(runs: 1, dir: d, dist: 18 + d * 7 % 34);
      } else if (x < 0.84) {
        final d = dir();
        ball = Ball(runs: 2, dir: d, dist: 52 + d * 5 % 44);
      } else if (x < 0.95) {
        ball = Ball(runs: 4, boundary: true, dir: dir());
      } else {
        ball = Ball(runs: 6, boundary: true, dir: dir());
      }
      try {
        inn.add(ball);
      } on StateError {
        inn.add(const Ball());
      }
    }
    m.innings[n] = inn.events;
  }
  m.status = MatchStatus.completed;
  m.result = m.computeResult();
}
