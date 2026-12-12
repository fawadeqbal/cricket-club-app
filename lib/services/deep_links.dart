import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/env.dart';

/// Where a link or a tapped notification should take the app.
sealed class AppTarget {
  const AppTarget();
}

/// A match: by its id (notifications) or the short code in /m/<code>.
class MatchTarget extends AppTarget {
  final String? id;
  final String? code;
  const MatchTarget({this.id, this.code});
}

class TournamentTarget extends AppTarget {
  final String? id;
  final String? code;
  const TournamentTarget({this.id, this.code});
}

class EntryTarget extends AppTarget {
  final String id;
  const EntryTarget(this.id);
}

class MemberTarget extends AppTarget {
  final String id;
  const MemberTarget(this.id);
}

/// Simple screens: money (dues), pro, invite, notifications.
class ScreenTarget extends AppTarget {
  final String name;
  const ScreenTarget(this.name);
}

/// A club's invite page (/invite/?c=CODE): the code for a new club's sign-up.
class InviteTarget extends AppTarget {
  final String code;
  const InviteTarget(this.code);
}

/// Somewhere the app has no screen for: open it in the browser.
class UrlTarget extends AppTarget {
  final Uri url;
  const UrlTarget(this.url);
}

/// Reads a notification's link: `match:<id>`, `tournament:<id>`,
/// `entry:<id>`, `member:<id>`, money, pro, invite, `news:<id>`,
/// `url:<https link>`.
AppTarget? targetOfLink(String link) {
  if (link.isEmpty) return null;
  final i = link.indexOf(':');
  final kind = i < 0 ? link : link.substring(0, i);
  final rest = i < 0 ? '' : link.substring(i + 1);
  return switch (kind) {
    'match' when rest.isNotEmpty => MatchTarget(id: rest),
    'tournament' when rest.isNotEmpty => TournamentTarget(id: rest),
    'entry' when rest.isNotEmpty => EntryTarget(rest),
    'member' when rest.isNotEmpty => MemberTarget(rest),
    'money' || 'pro' || 'invite' => ScreenTarget(kind),
    'news' => const ScreenTarget('notifications'),
    'url' => switch (Uri.tryParse(rest)) {
        final u? when u.scheme == 'https' => targetOfUri(u) ?? UrlTarget(u),
        _ => null,
      },
    _ => null,
  };
}

/// Reads a link someone opened: the public site's pages
/// (`https://cricket.fawadiqbal.dev/m/<code>`, `/t/<code>`,
/// `/invite/?c=CODE`, also under /ur/) or the app's own scheme
/// (`cricketclub://match/<id>`).
AppTarget? targetOfUri(Uri u) {
  if (u.scheme == 'cricketclub') {
    // cricketclub://match/ID → host "match", path "/<id>"
    final id = u.pathSegments.isEmpty ? '' : u.pathSegments.first;
    return targetOfLink(id.isEmpty ? u.host : '${u.host}:$id') ??
        (u.host == 'invite' && (u.queryParameters['c'] ?? '').isNotEmpty ? InviteTarget(u.queryParameters['c']!) : null);
  }
  final site = Uri.parse(Env.publicUrl);
  if (u.scheme != 'https' || u.host != site.host) return null;
  var segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
  if (segs.isNotEmpty && segs.first == 'ur') segs = segs.sublist(1);
  if (segs.isEmpty) return null;
  final code = segs.length > 1 ? segs[1] : '';
  final valid = RegExp(r'^[0-9a-fA-F]{6,32}$');
  return switch (segs.first) {
    'm' when valid.hasMatch(code) => MatchTarget(code: code.toLowerCase()),
    't' when valid.hasMatch(code) => TournamentTarget(code: code.toLowerCase()),
    'invite' => switch ((u.queryParameters['c'] ?? '').trim().toUpperCase()) {
        final c when RegExp(r'^[A-Z0-9]{4,16}$').hasMatch(c) => InviteTarget(c),
        _ => null,
      },
    _ => null,
  };
}

/// Links that open the app (Android App Links for the public site, and
/// the cricketclub:// scheme), and taps on notifications. Each becomes a
/// [pending] target that the app shell opens once a club is ready.
class DeepLinks {
  DeepLinks._();
  static final instance = DeepLinks._();

  /// The next place to open. The shell takes it and sets it back to null.
  final pending = ValueNotifier<AppTarget?>(null);

  StreamSubscription<Uri>? _sub;
  bool _started = false;

  static const kInvite = 'pending_invite_code';

  Future<void> start() async {
    if (_started || kIsWeb) return;
    _started = true;
    try {
      final links = AppLinks();
      _sub = links.uriLinkStream.listen(openUri, onError: (_) {});
    } catch (e) {
      debugPrint('app links: $e');
    }
  }

  void openUri(Uri u) {
    final t = targetOfUri(u);
    if (t != null) open(t);
  }

  void openLink(String link) {
    final t = targetOfLink(link);
    if (t != null) open(t);
  }

  void open(AppTarget t) {
    if (t is InviteTarget) {
      // Kept for the sign-up screen too, in case the person has no club yet.
      SharedPreferences.getInstance().then((p) => p.setString(kInvite, t.code));
    }
    pending.value = t;
  }

  /// An invite code from a link opened before sign-up, once.
  static Future<String?> takeInviteCode() async {
    final p = await SharedPreferences.getInstance();
    final c = p.getString(kInvite);
    if (c != null) await p.remove(kInvite);
    return c;
  }

  void dispose() {
    _sub?.cancel();
    _sub = null;
    _started = false;
  }
}
