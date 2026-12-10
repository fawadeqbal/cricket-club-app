import '../models/models.dart';
import '../scoring/engine.dart';

/// A Facebook comment on the stream, as the server keeps it.
class FanComment {
  final String id, name, text;
  final DateTime? at;
  // What the scorer did with it from the app: liked it, hid it (then it's
  // off the video too), or it's the club's own comment or reply.
  final bool liked, hidden, mine;
  final String? parent; // the comment this one answers
  final int likes; // how many liked it on Facebook, when Facebook says
  final String? page; // written on another place's video (that page's name)
  const FanComment(this.id, this.name, this.text,
      [this.at, this.liked = false, this.hidden = false, this.mine = false, this.parent, this.likes = 0, this.page]);

  /// "A fan" when Facebook doesn't share who wrote it.
  String get who => name.isEmpty ? 'A fan' : name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'text': text};

  static FanComment? fromJson(Object? j) {
    if (j is! Map) return null;
    final text = '${j['text'] ?? ''}'.trim();
    if (text.isEmpty) return null;
    final at = j['at'];
    final parent = j['parent'];
    return FanComment(
      '${j['id'] ?? ''}',
      '${j['name'] ?? ''}'.trim(),
      text,
      at is String ? DateTime.tryParse(at)?.toLocal() : null,
      j['liked'] == true,
      j['hidden'] == true,
      j['mine'] == true,
      parent is String && parent.isNotEmpty ? parent : null,
      j['likes'] is num ? (j['likes'] as num).toInt() : 0,
      j['page'] is String && (j['page'] as String).isNotEmpty ? j['page'] as String : null,
    );
  }
}

/// What Facebook says about the stream, read by the server about twice a
/// minute (live_cameras.fans). Any number can be missing when Facebook
/// doesn't share it.
class LiveFans {
  final int? viewers, peak, reactions, comments;
  final int? allViewers; // every place together, when the live is on more than one
  final List<FanComment> latest; // newest first
  final List<(String, int)> top; // name, comments
  final List<int> pollCounts;
  final int pollVotes;
  final String error;
  const LiveFans({
    this.viewers,
    this.peak,
    this.reactions,
    this.comments,
    this.allViewers,
    this.latest = const [],
    this.top = const [],
    this.pollCounts = const [],
    this.pollVotes = 0,
    this.error = '',
  });

  bool get hasNumbers => viewers != null || reactions != null || comments != null;

  static int? _int(Object? v) => v is num ? v.toInt() : null;

  static LiveFans? fromJson(Object? j) {
    if (j is! Map) return null;
    final poll = j['poll'] is Map ? j['poll'] as Map : const {};
    return LiveFans(
      viewers: _int(j['viewers']),
      peak: _int(j['peak']),
      reactions: _int(j['reactions']),
      comments: _int(j['comments']),
      allViewers: _int(j['all_viewers']),
      latest: [
        for (final c in (j['latest'] is List ? j['latest'] as List : const []))
          ?FanComment.fromJson(c),
      ],
      top: [
        for (final t in (j['top'] is List ? j['top'] as List : const []))
          if (t is Map && '${t['name'] ?? ''}'.isNotEmpty) ('${t['name']}', _int(t['n']) ?? 0),
      ],
      pollCounts: [for (final n in (poll['counts'] is List ? poll['counts'] as List : const [])) _int(n) ?? 0],
      pollVotes: _int(poll['votes']) ?? 0,
      error: '${j['error'] ?? ''}',
    );
  }
}

/// What the scorer shows from the fans: the viewer count, reactions, and
/// comments (all of them as they come, only the ones the scorer taps, or none).
/// And which comments go into the match commentary: the best ones (the phone
/// picks), only the ones the scorer pins, or none; with names shortened to
/// first name and initial.
class FanSettings {
  bool viewers, reactions;
  String comments; // all | picked | off
  String commentary; // best | pinned | off
  bool shortNames;
  FanSettings({
    this.viewers = true,
    this.reactions = false,
    this.comments = 'picked',
    this.commentary = 'best',
    this.shortNames = true,
  });

  Map<String, dynamic> toJson() => {...videoJson(), 'commentary': commentary, 'short_names': shortNames};

  /// What the video needs to know: the strip carries this.
  Map<String, dynamic> videoJson() => {'viewers': viewers, 'reactions': reactions, 'comments': comments};

  static FanSettings fromJson(Object? j) {
    final m = j is Map ? j : const {};
    final c = '${m['comments'] ?? ''}';
    final k = '${m['commentary'] ?? ''}';
    return FanSettings(
      viewers: m['viewers'] != false,
      reactions: m['reactions'] == true,
      comments: const ['all', 'picked', 'off'].contains(c) ? c : 'picked',
      commentary: const ['best', 'pinned', 'off'].contains(k) ? k : 'best',
      shortNames: m['short_names'] != false,
    );
  }
}

/// A poll the fans answer by commenting a number.
class FanPoll {
  final String question, hint;
  final List<String> options;
  final DateTime since;
  DateTime? until; // closed: the result stays for the innings break card

  FanPoll(this.question, this.options, {String? hint, DateTime? since, this.until})
      : hint = hint ?? _hint(options),
        since = since ?? DateTime.now();

  bool get open => until == null;

  static String _hint(List<String> options) {
    if (options.length == 2) return 'Comment 1 for ${options[0]} or 2 for ${options[1]}';
    return 'Comment ${[for (var i = 0; i < options.length; i++) '${i + 1} for ${options[i]}'].join(', ')}';
  }

  static DateTime? _ms(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

  /// The poll as the strip carries it, or null.
  static FanPoll? fromJson(Object? j) {
    if (j is! Map) return null;
    final options = [for (final o in (j['options'] is List ? j['options'] as List : const [])) '$o'];
    final q = '${j['question'] ?? ''}';
    if (q.isEmpty || options.length < 2) return null;
    return FanPoll(q, options,
        hint: j['hint'] is String ? j['hint'] as String : null, since: _ms(j['since']), until: _ms(j['until']));
  }

  Map<String, dynamic> toJson() => {
        'question': question,
        'hint': hint,
        'options': options,
        'since': since.millisecondsSinceEpoch,
        if (until != null) 'until': until!.millisecondsSinceEpoch,
      };

  /// Polls that fit the match as it stands: who wins, what the batting side
  /// scores, and the player of the match from the best performers so far.
  static List<FanPoll> presets(MatchRecord m, int n) {
    final out = <FanPoll>[FanPoll('Who wins today?', [m.teamA, m.teamB])];
    if (m.innings.isEmpty) return out;
    final inn = m.inningsAt(n);
    final bat = m.team(m.battingSide(n));
    if (!inn.isComplete && inn.rules.overs > 0 && inn.rules.target == null) {
      // Ranges around the score at this run rate (or 7.5 an over at the start).
      final balls = inn.rules.overs * inn.rules.ballsPerOver;
      final rate = inn.legalBalls >= inn.rules.ballsPerOver * 2 ? inn.runRate : 7.5;
      final guess = inn.legalBalls == 0
          ? rate * inn.rules.overs
          : inn.score + rate * (balls - inn.legalBalls) / inn.rules.ballsPerOver;
      final mid = (guess / 10).round() * 10;
      final lo = mid - 10, hi = mid + 10;
      if (lo > inn.score) {
        out.add(FanPoll('What will $bat score?', ['under $lo', '$lo to $hi', 'over $hi']));
      }
    }
    final pom = _bestPlayers(m).take(4).toList();
    if (pom.length >= 2) out.add(FanPoll('Player of the match?', pom));
    return out;
  }

  /// Players with the most runs plus 20 a wicket, across both innings.
  static List<String> _bestPlayers(MatchRecord m) {
    final points = <String, int>{};
    for (var i = 0; i < m.mainInnings; i++) {
      final inn = m.inningsAt(i);
      for (final b in inn.batters.values) {
        points[b.id] = (points[b.id] ?? 0) + b.runs;
      }
      for (final w in inn.bowlers.values) {
        points[w.id] = (points[w.id] ?? 0) + w.wickets * 20;
      }
    }
    final ids = points.keys.where((id) => points[id]! > 0).toList()
      ..sort((a, b) => points[b]!.compareTo(points[a]!));
    return [for (final id in ids) m.playerName(id)];
  }
}

/// Percent of [votes] for [n], rounded.
int pollPercent(int n, int votes) => votes == 0 ? 0 : (n * 100 / votes).round();

/// Innings [inn] just finished: true when the poll should close now.
bool closesPoll(Innings inn) => inn.isComplete;
