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
      ),
  ];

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
  for (final m in members.where((m) => m.active && m.name != 'Bilal Ahmed')) {
    add(Direction.inflow, m.monthlyFee, PartyType.member, m.name, 'Monthly fee',
        DateTime(lastMonth.year, lastMonth.month, 3), member: m.id, method: 'JazzCash');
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

  // Live match: Lions v Eagles, Lions batting.
  final squadA = [for (final m in members.take(11)) Player('a_${m.id}', m.name, memberId: m.id)];
  final eagles = ['Hamza', 'Saad', 'Waqar', 'Zain', 'Asif', 'Rizwan', 'Nadeem', 'Tariq', 'Javed',
      'Sohail', 'Arif'];
  final squadB = [for (var i = 0; i < eagles.length; i++) Player('b$i', eagles[i])];
  final live = MatchRecord(
    id: 'match_live',
    teamA: 'Lions',
    teamB: 'Eagles',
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
      inn.add(Ball(runs: r, boundary: r == 4 || r == 6));
    }
    k++;
  }
  if (inn.needsBatter) inn.add(NewBatter(squadA[nextBat++].id));
  live.innings = [inn.events];

  final upcoming = MatchRecord(
    id: 'match_next',
    teamA: 'Lions',
    teamB: 'Falcons',
    format: 'T20',
    overs: 20,
    ground: 'Model Town ground',
    startsAt: DateTime(now.year, now.month, now.day + 5, 9),
    kind: 'practice',
    availability: {for (final m in members.take(11)) m.id: 'yes'},
  );

  final done = MatchRecord(
    id: 'match_done',
    teamA: 'Lions',
    teamB: 'Tigers',
    format: 'T10',
    overs: 10,
    ground: 'Johar Town ground',
    startsAt: DateTime(now.year, now.month, now.day - 6, 14),
    status: MatchStatus.completed,
    squadA: squadA,
    squadB: [for (var i = 0; i < 11; i++) Player('t$i', 'Tiger ${i + 1}')],
    battingFirst: 'B',
    tossWinner: 'B',
    tossDecision: 'bat',
    result: 'Lions won by 6 wickets (9 balls left)',
  );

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

  return Snapshot(
    club: Club(
      id: 'club_demo',
      name: 'Lions Cricket Club',
      city: 'Lahore',
      trialEndsAt: now.add(const Duration(days: 14)),
    ),
    members: members,
    entries: entries,
    goals: [goal],
    matches: [live, upcoming, done],
    tournaments: [cup, league],
  );
}
