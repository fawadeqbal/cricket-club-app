import '../models/models.dart';
import '../scoring/engine.dart';
import 'fans.dart';

/// Fans' comments from the Facebook live in the match commentary.
///
/// The scorer's phone that sends the strip picks them as they come in:
/// comments the scorer pins always go in; in "best" mode so do questions,
/// comments the club liked or answered, and ones several fans liked, at most
/// one between two balls and three an over. Bad words, links, phone
/// numbers, spam, very short or emoji-only comments, repeats and poll votes
/// stay out. Picked comments are saved with the match, so every phone and
/// the public match page show the same ones.
class FanCommentary {
  FanCommentary._();

  /// No more than this many fan comments in one match.
  static const maxNotes = 150;

  /// Several fans liked it.
  static const popularLikes = 3;

  /// Brings [m]'s fan comments up to date with [latest] (newest first, as
  /// Facebook gives them): the club's replies and like counts on comments
  /// already in, ones hidden since taken out, and in "best" mode new ones
  /// worth showing. Returns whether anything changed.
  static bool update(MatchRecord m, List<FanComment> latest, FanSettings s) {
    var changed = false;
    // The club's newest answer to each comment.
    final replies = <String, String>{};
    for (final c in latest.reversed) {
      if (c.mine && c.parent != null && !c.hidden) replies[c.parent!] = c.text;
    }
    final byId = {for (final c in latest) c.id: c};
    for (final n in m.fanNotes) {
      final r = replies[n.id];
      if (r != null && n.reply != r) {
        n.reply = r;
        changed = true;
      }
      final c = byId[n.id];
      if (c == null) continue;
      if (c.likes > n.likes) {
        n.likes = c.likes;
        changed = true;
      }
      if (c.hidden && !n.out) {
        n.out = true;
        changed = true;
      }
    }
    if (s.commentary != 'best' || m.fanNotes.length >= maxNotes) return changed;

    final have = {for (final n in m.fanNotes) n.id};
    final seen = {for (final n in m.fanNotes) _same(n.text)};
    final balls = _balls(m);
    // Oldest first: an earlier comment takes its place first.
    for (final c in latest.reversed) {
      final key = _same(c.text);
      if (have.contains(c.id)) continue;
      if (seen.contains(key)) continue; // the same words again
      seen.add(key);
      final why = reason(c, replied: replies.containsKey(c.id));
      if (why == null) continue;
      final (inn, after) = _place(balls, c.at);
      final auto = m.fanNotes.where((n) => !n.out && !n.pinned && n.inn == inn).toList();
      if (auto.any((n) => n.after == after)) continue; // one between two balls
      final over = _over(balls, inn, after, m);
      if (auto.where((n) => _over(balls, inn, n.after, m) == over).length >= 3) continue; // three an over
      m.fanNotes.add(FanNote(
        id: c.id,
        name: s.shortNames ? fanShortName(c.who) : c.who,
        text: c.text,
        at: c.at,
        inn: inn,
        after: after,
        why: why,
        likes: c.likes,
        reply: replies[c.id],
      ));
      have.add(c.id);
      changed = true;
      if (m.fanNotes.length >= maxNotes) break;
    }
    return changed;
  }

  /// Puts [c] in the commentary because the scorer asked: after the ball it
  /// came in on, whatever the rules say.
  static void pin(MatchRecord m, FanComment c, {required bool shortNames, String? reply}) {
    final old = m.fanNotes.where((n) => n.id == c.id).firstOrNull;
    if (old != null) {
      old
        ..out = false
        ..why = 'pinned';
      return;
    }
    final (inn, after) = _place(_balls(m), c.at);
    m.fanNotes.add(FanNote(
      id: c.id,
      name: shortNames ? fanShortName(c.who) : c.who,
      text: c.text,
      at: c.at,
      inn: inn,
      after: after,
      why: 'pinned',
      likes: c.likes,
      reply: reply,
    ));
  }

  /// Takes a comment out of the commentary. It stays out: the phone won't
  /// pick it again.
  static bool unpin(MatchRecord m, String id) {
    var changed = false;
    for (final n in m.fanNotes) {
      if (n.id == id && !n.out) {
        n.out = true;
        changed = true;
      }
    }
    return changed;
  }

  /// Whether the comment [id] shows in the commentary now.
  static bool showing(MatchRecord m, String id) => m.fanNotes.any((n) => n.id == id && !n.out);

  /// Why [c] belongs in the commentary, or null when it doesn't (or it
  /// breaks a rule): question, replied, liked or popular.
  static String? reason(FanComment c, {bool replied = false}) {
    if (c.mine || c.hidden || c.parent != null) return null;
    final t = c.text.trim();
    if (!FanFilter.clean(t)) return null;
    if (FanFilter.isQuestion(t)) return 'question';
    if (replied) return 'replied';
    if (c.liked) return 'liked';
    if (c.likes >= popularLikes) return 'popular';
    return null;
  }

  /// The Ball events of each innings, in order: their positions match the
  /// innings' ball log.
  static List<List<Ball>> _balls(MatchRecord m) => [
        for (final evs in m.innings) [for (final e in evs) if (e is Ball) e],
      ];

  /// Where a comment written at [at] goes: the innings and the ball it came
  /// in on (the newest ball scored by then), or -1 before the first ball.
  /// Balls without a time (scored before balls kept one) count as earlier.
  /// With no time at all, after the newest ball.
  static (int, int) _place(List<List<Ball>> balls, DateTime? at) {
    if (balls.isEmpty) return (0, -1);
    final t = at == null ? null : at.toUtc().millisecondsSinceEpoch ~/ 1000;
    for (var n = balls.length - 1; n >= 0; n--) {
      final b = balls[n];
      for (var i = b.length - 1; i >= 0; i--) {
        if (t == null || b[i].at == null || b[i].at! <= t) return (n, i);
      }
    }
    return (0, -1);
  }

  /// The over that ball [after] of innings [inn] belongs to (-1 before the
  /// first ball).
  static int _over(List<List<Ball>> balls, int inn, int after, MatchRecord m) {
    if (after < 0 || inn >= balls.length) return -1;
    final bpo = m.ballsPerOver <= 0 ? 6 : m.ballsPerOver;
    var legal = 0;
    final b = balls[inn];
    for (var i = 0; i < after && i < b.length; i++) {
      if (b[i].legal) legal++;
    }
    return legal ~/ bpo;
  }

  /// The words of a comment, for spotting the same comment posted again.
  static String _same(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();
}

/// "Ahsan R." from "Ahsan Raza": the first name and the last name's
/// initial, so the commentary and the public page don't carry full names.
String fanShortName(String name) {
  final p = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (p.length < 2) return p.firstOrNull ?? '';
  final initial = String.fromCharCodes(p.last.runes.take(1)).toUpperCase();
  return '${p.first} $initial.';
}

/// Two letters for a round avatar: "AR" for "Ahsan R.".
String fanInitials(String name) {
  final p = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  String first(String s) => String.fromCharCodes(s.runes.where((r) => r != 0x2E).take(1));
  if (p.isEmpty) return '?';
  if (p.length == 1) return String.fromCharCodes(p[0].runes.take(2)).toUpperCase();
  return (first(p[0]) + first(p[1])).toUpperCase();
}

/// What keeps a comment out of the commentary: bad words (English, Roman
/// Urdu and Urdu), links, phone numbers, spam, very short or emoji-only
/// comments, and poll votes.
class FanFilter {
  FanFilter._();

  /// Fit to show: none of the above.
  static bool clean(String text) =>
      !isAbusive(text) && !isSpam(text) && !isTooShort(text) && !isPollVote(text);

  // Question words that start a question even without a question mark.
  // "What" and "kya" aren't here: "What a shot!" and "kya baat hai" praise.
  static const _askWords = {
    'who', 'whos', 'whose', 'which', 'when', 'where', 'why', 'how', //
    'kaun', 'kon', 'kis', 'kisne', 'kitne', 'kitna', 'kitni', 'kab', 'kahan', 'kidhar', 'kaise', 'kese',
    'kaisay', 'kyun', 'kyon', 'kyu', 'konsa', 'konsi', 'kaunsa', 'kaunsi',
    'کون', 'کس', 'کسے', 'کتنے', 'کتنا', 'کتنی', 'کب', 'کہاں', 'کیسے', 'کیوں', 'کونسا', 'کونسی',
  };

  /// Asks something: has a question mark, or starts with a question word
  /// and isn't an exclamation.
  static bool isQuestion(String text) {
    final t = text.trim();
    if (t.contains('?') || t.contains('؟')) return true;
    if (t.endsWith('!')) return false;
    final first = _words(t.toLowerCase()).firstOrNull;
    return first != null && _askWords.contains(first);
  }

  /// Fewer than three letters, or one short word: "gg", "ok", "🔥🔥", "nice".
  static bool isTooShort(String text) {
    final letters = RegExp(r'\p{L}', unicode: true).allMatches(text).length;
    if (letters < 3) return true;
    final words = _words(text);
    return words.length == 1 && letters < 5 && !isQuestion(text);
  }

  /// "1", "2 Lions": a vote in the fan poll, already counted there.
  static bool isPollVote(String text) =>
      RegExp(r'^\s*[1-9](?!\d)').hasMatch(text) && _words(text).length <= 2;

  static final _link = RegExp(
      r'(https?://|www\.|bit\.ly|t\.me/|wa\.me/|\b[a-z0-9-]+\.(com|net|org|pk|io|ly|me|tv|xyz|info|link|site|online|shop|store|app|live)\b)',
      caseSensitive: false);

  static const _spam = [
    'follow my', 'follow me', 'follow karo', 'like my page', 'visit my', 'check my', 'my channel', 'my page',
    'my profile', 'subscribe', 'giveaway', 'give away', 'free followers', 'followers free', 'inbox me', 'dm me',
    'message me', 'whatsapp', 'earn money', 'make money', 'earn from home', 'bitcoin', 'crypto', 'investment',
    'click here', 'click the link', 'link in bio', 'promo code', 'lottery', 'jackpot', 'betting', 'bet now',
    '1xbet', 'melbet', 'bet365', 'casino', 'jazzcash', 'easypaisa', 'meri id', 'mera page', 'mera channel',
    'add me', 'add karo', 'inbox karo', 'like karo', 'subscribe karo',
  ];

  /// Links, phone numbers and the usual spam lines.
  static bool isSpam(String text) {
    if (_link.hasMatch(text)) return true;
    // Ten digits or more in a row, with spaces or dashes: a phone number.
    for (final r in RegExp(r'\+?\d[\d\s-]{8,}\d').allMatches(text)) {
      if (r.group(0)!.replaceAll(RegExp(r'\D'), '').length >= 10) return true;
    }
    final t = ' ${_words(text.toLowerCase()).join(' ')} ';
    return _spam.any((s) => t.contains(' $s'));
  }

  // Bad words, kept to whole words unless they can't be part of a clean
  // word. Spelt as typed; [_norm] treats "fuuuck", "f*ck" and "sh1t" alike.
  static const _badWords = [
    // English
    'dick', 'dicks', 'cock', 'cocks', 'prick', 'tits', 'boobs', 'sex', 'sexy', 'nude', 'nudes', 'horny', 'stfu',
    'wtf', 'idiot', 'idiots', 'moron', 'morons', 'retard', 'retards', 'fag', 'fags', 'porn', 'xxx', 'boob',
    'nigger', 'niggers', 'nigga', 'niggas',
    // Roman Urdu
    'bc', 'mc', 'bsdk', 'bkl', 'mkc', 'tmkc', 'randi', 'lun', 'lund', 'lul', 'loda', 'lauda', 'lawde',
    'lavde', 'lodu', 'kutta', 'kutte', 'kuttay', 'kutti', 'kuty', 'kutay', 'suar', 'soor', 'suwar', 'dalla',
    'dallay', 'gashti', 'kameena', 'kamina', 'kamine', 'kameeni', 'kamini', 'zaleel', 'zalil', 'zaleal', 'tatti',
    'gaand', 'gand', 'terimaki', 'terimaaki', 'terimaka',
    // Urdu
    'حرامی', 'حرامزادہ', 'حرامزادے', 'حرامخور', 'کتا', 'کتے', 'کتی', 'کنجر', 'کنجری', 'چوتیا', 'چوتیے', 'گانڈو',
    'گانڈ', 'رنڈی', 'لن', 'لنڈ', 'بھڑوا', 'بھڑوے', 'سور', 'خنزیر', 'کمینہ', 'کمینے', 'کمینی', 'ذلیل', 'دلا',
    'بہنچود', 'بہنچوڈ', 'مادرچود', 'پھدی', 'گشتی',
  ];

  // Bad anywhere in a word: "fucking", "bullshit", "bhenchod".
  static const _badParts = [
    'fuck', 'fck', 'fuk', 'shit', 'bitch', 'cunt', 'whore', 'slut', 'bastard', 'asshole', 'motherf',
    'pussy', 'wank', 'twat', 'dickhead',
    'chutiy', 'chutia', 'chootiy', 'chootia', 'bhenchod', 'behnchod', 'behenchod', 'bhanchod', 'benchod',
    'bhnchod', 'penchod', 'pencho', 'madarchod', 'maderchod', 'madrchod', 'mdrchod', 'bhosd', 'bhosr', 'gandu',
    'gaandu', 'harami', 'haramzad', 'haramkhor', 'kanjar', 'kanjr', 'phuddi', 'fuddi', 'bhadwa', 'bharwa',
    'bhadwe', 'bharwe',
  ];

  static final Set<String> _bad = {for (final w in _badWords) _norm(w)};
  static final List<String> _parts = [for (final w in _badParts) _norm(w)];

  /// Has a bad word in English, Roman Urdu or Urdu.
  static bool isAbusive(String text) {
    final words = _words(_norm(text));
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      if (_bad.contains(w)) return true;
      for (final p in _parts) {
        if (w.contains(p)) return true;
      }
      // Spelt apart: "bhen chod", "teri maa ki".
      if (i + 1 < words.length) {
        final two = w + words[i + 1];
        if (_bad.contains(two) || _parts.any(two.contains)) return true;
        if (i + 2 < words.length && _bad.contains(two + words[i + 2])) return true;
      }
    }
    return false;
  }

  static const _leet = {'@': 'a', r'$': 's', '0': 'o', '1': 'i', '3': 'e', '4': 'a', '5': 's', '7': 't'};

  /// Lower case, look-alike digits and symbols as letters, "*", "." and "-"
  /// inside words dropped, Urdu letters in one form, and any letter typed
  /// several times in a row once.
  static String _norm(String s) {
    final b = StringBuffer();
    for (final r in s.toLowerCase().runes) {
      final ch = String.fromCharCode(r);
      if (_leet.containsKey(ch)) {
        b.write(_leet[ch]);
      } else if (ch == '*' || ch == '.' || ch == '-' || ch == '_') {
        continue;
      } else if ((r >= 0x064B && r <= 0x065F) || r == 0x0670 || r == 0x0640 || r == 0x200C || r == 0x200D) {
        continue; // Urdu vowel marks, tatweel, joiners
      } else {
        b.write(switch (r) {
          0x064A || 0x0649 => 'ی',
          0x0643 => 'ک',
          0x0647 => 'ہ',
          _ => ch,
        });
      }
    }
    return b.toString().replaceAllMapped(RegExp(r'(\p{L})\1+', unicode: true), (m) => m[1]!);
  }

  static List<String> _words(String s) =>
      s.split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true)).where((w) => w.isNotEmpty).toList();
}
