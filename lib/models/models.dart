import '../scoring/engine.dart';

String _s(dynamic v) => v?.toString() ?? '';
int _i(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;
DateTime _d(dynamic v) =>
    v is DateTime ? v : DateTime.tryParse('$v') ?? DateTime.now();

enum Plan { free, pro }

enum Role { owner, admin, treasurer, scorer, member, supporter }

class Club {
  String id, name, city;
  Plan plan;
  DateTime? trialEndsAt;
  Club({
    required this.id,
    required this.name,
    this.city = '',
    this.plan = Plan.free,
    this.trialEndsAt,
  });
  bool get isPro =>
      plan == Plan.pro ||
      (trialEndsAt != null && trialEndsAt!.isAfter(DateTime.now()));
  String get initials => initialsOf(name);
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'city': city,
        'plan': plan.name,
        'trial_ends_at': trialEndsAt?.toIso8601String(),
      };
  factory Club.fromJson(Map<String, dynamic> j) => Club(
        id: _s(j['id']),
        name: _s(j['name']),
        city: _s(j['city']),
        plan: j['plan'] == 'pro' ? Plan.pro : Plan.free,
        trialEndsAt: j['trial_ends_at'] == null ? null : _d(j['trial_ends_at']),
      );
}

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
  if (parts.isEmpty) return '?';
  if (parts.length == 1) {
    return parts.first.substring(0, parts.first.length.clamp(1, 2)).toUpperCase();
  }
  return (parts.first[0] + parts.elementAt(1)[0]).toUpperCase();
}

class Member {
  String id, name, phone;
  Role role;
  int monthlyFee;
  bool active;
  DateTime joinedOn;
  Member({
    required this.id,
    required this.name,
    this.phone = '',
    this.role = Role.member,
    this.monthlyFee = 1000,
    this.active = true,
    DateTime? joinedOn,
  }) : joinedOn = joinedOn ?? DateTime(2026, 1, 1);
  String get initials => initialsOf(name);
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'role': role.name,
        'monthly_fee': monthlyFee,
        'status': active ? 'active' : 'inactive',
        'joined_on': joinedOn.toIso8601String().substring(0, 10),
      };
  factory Member.fromJson(Map<String, dynamic> j) => Member(
        id: _s(j['id']),
        name: _s(j['name']),
        phone: _s(j['phone']),
        role: Role.values.asNameMap()[j['role']] ?? Role.member,
        monthlyFee: _i(j['monthly_fee'] ?? 1000),
        active: j['status'] != 'inactive',
        joinedOn: _d(j['joined_on']),
      );
}

enum Direction { inflow, outflow }

enum PartyType { member, donor, sponsor, vendor, team, other }

const incomeCategories = [
  'Monthly fee',
  'Match fee',
  'Donation',
  'Sponsorship',
  'Entry fee',
  'Other income',
];
const expenseCategories = [
  'Ground rent',
  'Balls and equipment',
  'Kits',
  'Ground improvement',
  'Travel',
  'Food',
  'Tournament fees',
  'Other',
];
const paymentMethods = ['Cash', 'JazzCash', 'Easypaisa', 'Bank'];

class MoneyEntry {
  String id;
  Direction direction;
  int amount; // whole PKR
  PartyType partyType;
  String? memberId;
  String partyName;
  String category;
  String method;
  String note;
  DateTime date;
  String? fundGoalId;
  bool voided;
  String? voidReason;
  MoneyEntry({
    required this.id,
    required this.direction,
    required this.amount,
    required this.partyType,
    this.memberId,
    required this.partyName,
    required this.category,
    this.method = 'Cash',
    this.note = '',
    required this.date,
    this.fundGoalId,
    this.voided = false,
    this.voidReason,
  });
  bool get isIn => direction == Direction.inflow;
  int get signed => voided ? 0 : (isIn ? amount : -amount);
  Map<String, dynamic> toJson() => {
        'id': id,
        'direction': isIn ? 'in' : 'out',
        'amount_pkr': amount,
        'party_type': partyType.name,
        'member_id': memberId,
        'party_name': partyName,
        'category': category,
        'method': method,
        'note': note,
        'date': date.toIso8601String().substring(0, 10),
        'fund_goal_id': fundGoalId,
        'status': voided ? 'void' : 'active',
        'void_reason': voidReason,
      };
  factory MoneyEntry.fromJson(Map<String, dynamic> j) => MoneyEntry(
        id: _s(j['id']),
        direction: j['direction'] == 'out' ? Direction.outflow : Direction.inflow,
        amount: _i(j['amount_pkr']),
        partyType: PartyType.values.asNameMap()[j['party_type']] ?? PartyType.other,
        memberId: j['member_id'] as String?,
        partyName: _s(j['party_name']),
        category: _s(j['category']),
        method: _s(j['method']).isEmpty ? 'Cash' : _s(j['method']),
        note: _s(j['note']),
        date: _d(j['date']),
        fundGoalId: j['fund_goal_id'] as String?,
        voided: j['status'] == 'void',
        voidReason: j['void_reason'] as String?,
      );
}

class FundGoal {
  String id, title;
  int target;
  DateTime? deadline;
  FundGoal({required this.id, required this.title, required this.target, this.deadline});
  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'target_pkr': target,
        'deadline': deadline?.toIso8601String().substring(0, 10),
      };
  factory FundGoal.fromJson(Map<String, dynamic> j) => FundGoal(
        id: _s(j['id']),
        title: _s(j['title']),
        target: _i(j['target_pkr']),
        deadline: j['deadline'] == null ? null : _d(j['deadline']),
      );
}

class Player {
  final String id, name;
  final String? memberId;
  const Player(this.id, this.name, {this.memberId});
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'member_id': memberId};
  factory Player.fromJson(Map<String, dynamic> j) =>
      Player(_s(j['id']), _s(j['name']), memberId: j['member_id'] as String?);
}

enum MatchStatus { upcoming, live, completed }

class MatchRecord {
  String id;
  String teamA, teamB;
  String format; // T10, T20, ODI, Custom
  int overs, ballsPerOver;
  String ballType; // tape, hard
  String ground;
  DateTime startsAt;
  MatchStatus status;
  List<Player> squadA, squadB;
  String? tossWinner; // 'A' | 'B'
  String? tossDecision; // 'bat' | 'bowl'
  String? battingFirst; // 'A' | 'B'
  bool freeHit, lastManBats;
  List<List<ScoreEvent>> innings; // up to 2
  String result;
  String? tournamentId, fixtureId;
  bool isPublic;
  bool scoredByUs;
  Map<String, String> availability; // memberId -> yes/no/maybe
  String kind; // match, practice

  MatchRecord({
    required this.id,
    required this.teamA,
    required this.teamB,
    this.format = 'T20',
    this.overs = 20,
    this.ballsPerOver = 6,
    this.ballType = 'tape',
    this.ground = '',
    required this.startsAt,
    this.status = MatchStatus.upcoming,
    List<Player>? squadA,
    List<Player>? squadB,
    this.tossWinner,
    this.tossDecision,
    this.battingFirst,
    this.freeHit = true,
    this.lastManBats = false,
    List<List<ScoreEvent>>? innings,
    this.result = '',
    this.tournamentId,
    this.fixtureId,
    this.isPublic = true,
    this.scoredByUs = true,
    Map<String, String>? availability,
    this.kind = 'match',
  })  : squadA = squadA ?? [],
        squadB = squadB ?? [],
        innings = innings ?? [],
        availability = availability ?? {};

  String team(String side) => side == 'A' ? teamA : teamB;
  String other(String side) => side == 'A' ? 'B' : 'A';
  List<Player> squad(String side) => side == 'A' ? squadA : squadB;

  /// Side batting in innings [n] (0-based).
  String battingSide(int n) {
    final first = battingFirst ?? 'A';
    return n == 0 ? first : other(first);
  }

  String playerName(String id) {
    for (final p in [...squadA, ...squadB]) {
      if (p.id == id) return p.name;
    }
    return id;
  }

  InningsRules rulesFor(int n) {
    int? target;
    if (n == 1 && innings.isNotEmpty) {
      target = Innings(rulesFor(0), List.of(innings[0])).score + 1;
    }
    final side = battingSide(n);
    return InningsRules(
      overs: overs,
      ballsPerOver: ballsPerOver,
      players: squad(side).isEmpty ? 11 : squad(side).length,
      freeHit: freeHit,
      lastManBats: lastManBats,
      target: target,
    );
  }

  Innings inningsAt(int n) =>
      Innings(rulesFor(n), n < innings.length ? innings[n] : []);

  String get yourSideSummary {
    if (innings.isEmpty) return '';
    final i = inningsAt(innings.length - 1);
    return '${i.score}/${i.wickets} (${i.oversText})';
  }

  /// Result text such as "Lions won by 34 runs" or "by 5 wickets (8 balls left)".
  String computeResult() {
    if (innings.length < 2) return '';
    final a = inningsAt(0), b = inningsAt(1);
    if (!b.isComplete) return '';
    final first = team(battingSide(0)), second = team(battingSide(1));
    if (b.score > a.score) {
      final wl = b.wicketLimit - b.wickets;
      final left = b.ballsLeft;
      return '$second won by $wl wicket${wl == 1 ? '' : 's'}'
          '${left != null && left > 0 ? ' ($left balls left)' : ''}';
    }
    if (b.score < a.score) {
      final d = a.score - b.score;
      return '$first won by $d run${d == 1 ? '' : 's'}';
    }
    return 'Match tied';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'team_a': teamA,
        'team_b': teamB,
        'format': format,
        'overs': overs,
        'balls_per_over': ballsPerOver,
        'ball_type': ballType,
        'venue': ground,
        'starts_at': startsAt.toIso8601String(),
        'status': status.name,
        'squad_a': squadA.map((p) => p.toJson()).toList(),
        'squad_b': squadB.map((p) => p.toJson()).toList(),
        'toss_winner': tossWinner,
        'toss_decision': tossDecision,
        'batting_first': battingFirst,
        'free_hit': freeHit,
        'last_man_bats': lastManBats,
        'innings': innings
            .map((evs) => evs.map((e) => e.toJson()).toList())
            .toList(),
        'result': result,
        'tournament_id': tournamentId,
        'fixture_id': fixtureId,
        'is_public': isPublic,
        'scored_by_us': scoredByUs,
        'availability': availability,
        'kind': kind,
      };

  factory MatchRecord.fromJson(Map<String, dynamic> j) => MatchRecord(
        id: _s(j['id']),
        teamA: _s(j['team_a']),
        teamB: _s(j['team_b']),
        format: _s(j['format']),
        overs: _i(j['overs']),
        ballsPerOver: _i(j['balls_per_over'] ?? 6),
        ballType: _s(j['ball_type'] ?? 'tape'),
        ground: _s(j['venue']),
        startsAt: _d(j['starts_at']),
        status: MatchStatus.values.asNameMap()[j['status']] ?? MatchStatus.upcoming,
        squadA: ((j['squad_a'] as List?) ?? [])
            .map((e) => Player.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        squadB: ((j['squad_b'] as List?) ?? [])
            .map((e) => Player.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        tossWinner: j['toss_winner'] as String?,
        tossDecision: j['toss_decision'] as String?,
        battingFirst: j['batting_first'] as String?,
        freeHit: j['free_hit'] as bool? ?? true,
        lastManBats: j['last_man_bats'] as bool? ?? false,
        innings: ((j['innings'] as List?) ?? [])
            .map((inn) => (inn as List)
                .map((e) => ScoreEvent.fromJson(Map<String, dynamic>.from(e)))
                .toList())
            .toList(),
        result: _s(j['result']),
        tournamentId: j['tournament_id'] as String?,
        fixtureId: j['fixture_id'] as String?,
        isPublic: j['is_public'] as bool? ?? true,
        scoredByUs: j['scored_by_us'] as bool? ?? true,
        availability: Map<String, String>.from(j['availability'] as Map? ?? {}),
        kind: _s(j['kind'] ?? 'match'),
      );
}

class TournamentTeam {
  String id, name, group;
  bool entryPaid;
  TournamentTeam({required this.id, required this.name, this.group = 'A', this.entryPaid = false});
  Map<String, dynamic> toJson() =>
      {'id': id, 'name': name, 'group_name': group, 'entry_paid': entryPaid};
  factory TournamentTeam.fromJson(Map<String, dynamic> j) => TournamentTeam(
        id: _s(j['id']),
        name: _s(j['name']),
        group: _s(j['group_name'] ?? 'A'),
        entryPaid: j['entry_paid'] as bool? ?? false,
      );
}

class Fixture {
  String id, teamA, teamB; // TournamentTeam ids
  DateTime startsAt;
  String ground, stage, group; // stage: group, semi, final
  String status; // scheduled, live, done
  int aRuns, aWkts, aBalls, bRuns, bWkts, bBalls;
  bool aAllOut, bAllOut;
  String? winner; // team id, 'tie', 'nr'
  String? matchId;
  Fixture({
    required this.id,
    required this.teamA,
    required this.teamB,
    required this.startsAt,
    this.ground = '',
    this.stage = 'group',
    this.group = 'A',
    this.status = 'scheduled',
    this.aRuns = 0,
    this.aWkts = 0,
    this.aBalls = 0,
    this.bRuns = 0,
    this.bWkts = 0,
    this.bBalls = 0,
    this.aAllOut = false,
    this.bAllOut = false,
    this.winner,
    this.matchId,
  });
  Map<String, dynamic> toJson() => {
        'id': id,
        'team_a': teamA,
        'team_b': teamB,
        'starts_at': startsAt.toIso8601String(),
        'ground': ground,
        'stage': stage,
        'group_name': group,
        'status': status,
        'a_runs': aRuns,
        'a_wkts': aWkts,
        'a_balls': aBalls,
        'b_runs': bRuns,
        'b_wkts': bWkts,
        'b_balls': bBalls,
        'a_all_out': aAllOut,
        'b_all_out': bAllOut,
        'winner': winner,
        'match_id': matchId,
      };
  factory Fixture.fromJson(Map<String, dynamic> j) => Fixture(
        id: _s(j['id']),
        teamA: _s(j['team_a']),
        teamB: _s(j['team_b']),
        startsAt: _d(j['starts_at']),
        ground: _s(j['ground']),
        stage: _s(j['stage'] ?? 'group'),
        group: _s(j['group_name'] ?? 'A'),
        status: _s(j['status'] ?? 'scheduled'),
        aRuns: _i(j['a_runs']),
        aWkts: _i(j['a_wkts']),
        aBalls: _i(j['a_balls']),
        bRuns: _i(j['b_runs']),
        bWkts: _i(j['b_wkts']),
        bBalls: _i(j['b_balls']),
        aAllOut: j['a_all_out'] as bool? ?? false,
        bAllOut: j['b_all_out'] as bool? ?? false,
        winner: j['winner'] as String?,
        matchId: j['match_id'] as String?,
      );
}

class Tournament {
  String id, name, format; // league, groups_knockout, knockout
  int overs;
  String ballType;
  DateTime startsOn;
  bool organiser;
  String organiserName;
  int entryFee;
  bool isPublic;
  List<TournamentTeam> teams;
  List<Fixture> fixtures;
  Tournament({
    required this.id,
    required this.name,
    this.format = 'groups_knockout',
    this.overs = 20,
    this.ballType = 'tape',
    required this.startsOn,
    this.organiser = true,
    this.organiserName = '',
    this.entryFee = 0,
    this.isPublic = false,
    List<TournamentTeam>? teams,
    List<Fixture>? fixtures,
  })  : teams = teams ?? [],
        fixtures = fixtures ?? [];

  String status(DateTime now) {
    if (fixtures.isNotEmpty && fixtures.every((f) => f.status == 'done')) {
      return 'past';
    }
    if (startsOn.isAfter(now)) return 'upcoming';
    return 'active';
  }

  String teamName(String id) =>
      teams.firstWhere((t) => t.id == id, orElse: () => TournamentTeam(id: id, name: 'TBD')).name;

  List<String> get groups =>
      (teams.map((t) => t.group).toSet().toList()..sort());

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'format': format,
        'overs': overs,
        'ball_type': ballType,
        'start_date': startsOn.toIso8601String().substring(0, 10),
        'organiser': organiser,
        'organiser_name': organiserName,
        'entry_fee_pkr': entryFee,
        'is_public': isPublic,
        'teams': teams.map((t) => t.toJson()).toList(),
        'fixtures': fixtures.map((f) => f.toJson()).toList(),
      };
  factory Tournament.fromJson(Map<String, dynamic> j) => Tournament(
        id: _s(j['id']),
        name: _s(j['name']),
        format: _s(j['format']),
        overs: _i(j['overs']),
        ballType: _s(j['ball_type'] ?? 'tape'),
        startsOn: _d(j['start_date']),
        organiser: j['organiser'] as bool? ?? true,
        organiserName: _s(j['organiser_name']),
        entryFee: _i(j['entry_fee_pkr']),
        isPublic: j['is_public'] as bool? ?? false,
        teams: ((j['teams'] as List?) ?? [])
            .map((e) => TournamentTeam.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
        fixtures: ((j['fixtures'] as List?) ?? [])
            .map((e) => Fixture.fromJson(Map<String, dynamic>.from(e)))
            .toList(),
      );
}

class StandingRow {
  final TournamentTeam team;
  int p = 0, w = 0, l = 0, nr = 0, t = 0;
  final NrrTally tally = NrrTally();
  StandingRow(this.team);
  int get pts => w * 2 + t + nr;
}

/// Points table for one group, ICC method: 2 for a win, 1 for tie or no
/// result, ordered by points then net run rate. A side bowled out is
/// treated as having faced its full quota of overs.
List<StandingRow> standings(Tournament t, String group, {int bpo = 6}) {
  final rows = {
    for (final tm in t.teams.where((x) => x.group == group)) tm.id: StandingRow(tm)
  };
  final quota = t.overs * bpo;
  for (final f in t.fixtures.where((f) => f.stage == 'group' && f.status == 'done')) {
    final a = rows[f.teamA], b = rows[f.teamB];
    if (a == null || b == null) continue;
    a.p++;
    b.p++;
    if (f.winner == 'nr') {
      a.nr++;
      b.nr++;
      continue;
    }
    if (f.winner == 'tie') {
      a.t++;
      b.t++;
    } else if (f.winner == f.teamA) {
      a.w++;
      b.l++;
    } else {
      b.w++;
      a.l++;
    }
    final aBalls = f.aAllOut ? quota : f.aBalls;
    final bBalls = f.bAllOut ? quota : f.bBalls;
    a.tally
      ..runsFor += f.aRuns
      ..ballsFaced += aBalls
      ..runsAgainst += f.bRuns
      ..ballsBowled += bBalls;
    b.tally
      ..runsFor += f.bRuns
      ..ballsFaced += bBalls
      ..runsAgainst += f.aRuns
      ..ballsBowled += aBalls;
  }
  final list = rows.values.toList()
    ..sort((x, y) {
      final c = y.pts.compareTo(x.pts);
      return c != 0 ? c : y.tally.nrr.compareTo(x.tally.nrr);
    });
  return list;
}

/// Round-robin fixtures (circle method) for the teams of each group.
List<Fixture> roundRobin(Tournament t, DateTime first, List<String> grounds,
    {required String Function() newId}) {
  final out = <Fixture>[];
  var day = first;
  for (final g in t.groups) {
    final ids = t.teams.where((x) => x.group == g).map((x) => x.id).toList();
    if (ids.length.isOdd) ids.add('BYE');
    final n = ids.length;
    for (var round = 0; round < n - 1; round++) {
      for (var k = 0; k < n ~/ 2; k++) {
        final a = ids[k], b = ids[n - 1 - k];
        if (a == 'BYE' || b == 'BYE') continue;
        final slot = out.length;
        out.add(Fixture(
          id: newId(),
          teamA: a,
          teamB: b,
          startsAt: DateTime(day.year, day.month, day.day, slot.isEven ? 9 : 13, slot.isEven ? 0 : 30),
          ground: grounds.isEmpty ? '' : grounds[slot % grounds.length],
          group: g,
        ));
        if (slot.isOdd) day = day.add(const Duration(days: 1));
      }
      ids.insert(1, ids.removeLast());
    }
  }
  return out;
}
