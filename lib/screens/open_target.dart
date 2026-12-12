import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/env.dart';
import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../models/models.dart';
import '../services/deep_links.dart';
import '../widgets/ds.dart';
import '../widgets/motion.dart';
import 'matches/availability_screen.dart';
import 'matches/follow_match.dart';
import 'matches/awards_screens.dart' show MatchResultScreen;
import 'matches/scorecard_screen.dart';
import 'money/dues_screen.dart';
import 'money/entry_detail_screen.dart';
import 'money/members_screen.dart';
import 'more/invite_screen.dart';
import 'more/notifications_screen.dart';
import 'more/subscription_screen.dart';
import 'more/support_chat_screen.dart';
import 'tournaments/tournament_screen.dart';

/// Opens what a tapped notification or an opened link is about, in the
/// club that's open. Something this club doesn't have opens on the web.
Future<void> openTarget(BuildContext context, AppTarget t, {String? clubId}) async {
  final s = context.read<AppState>();
  if (s.stage != Stage.ready) return;

  // From another of this person's clubs: offer to switch to it first.
  // Support tickets are the person's own, whichever club is open.
  if (t is! SupportTarget && clubId != null && clubId.isNotEmpty && s.connected && clubId != s.club.id) {
    final other = s.myClubs.where((c) => c.$1 == clubId).firstOrNull;
    if (other != null) {
      final ok = await confirmDialog(context,
          title: other.$2, body: context.trr('nt_other_club', {'club': other.$2}), yes: context.trr('nt_open'));
      if (!ok) return;
      await s.openClub(clubId);
      DeepLinks.instance.open(t); // the shell opens it once the club is ready
      return;
    }
  }
  if (!context.mounted) return;

  void push(Widget w, {bool grow = false}) => Navigator.push(
      context, grow ? GrowRoute<void>(builder: (_) => w) : MaterialPageRoute<void>(builder: (_) => w));

  switch (t) {
    case MatchTarget(:final id, :final code, :final answer):
      final m = s.data.matches.where((m) => id != null ? m.id == id : shortCode(m.id) == code).firstOrNull;
      if (m == null) {
        // Another club's match from a shared link: its score, and Follow.
        if (code != null) return showPublicMatchSheet(context, code);
        return toast(context, context.trr('nt_not_found'));
      }
      if (m.status == MatchStatus.upcoming) {
        // I'm playing / Can't make it on a reminder.
        if (answer != null) {
          final ok = await s.answerAvailability(m.id, answer);
          if (!context.mounted) return;
          final vs = '${m.teamA} vs ${m.teamB}';
          toast(context, ok ? context.trr(answer == 'yes' ? 'pt_said_yes' : 'pt_said_no', {'match': vs}) : context.trr('pt_said_failed'));
        }
        return push(AvailabilityScreen(matchId: m.id));
      }
      if (m.status == MatchStatus.live && !m.isManual && m.innings.isNotEmpty) {
        return push(ScorecardScreen(matchId: m.id), grow: true);
      }
      return push(MatchResultScreen(matchId: m.id), grow: true);
    case TournamentTarget(:final id, :final code):
      final tt = s.data.tournaments.where((x) => id != null ? x.id == id : shortCode(x.id) == code).firstOrNull;
      if (tt == null) {
        if (code != null) return _web(context, 't/$code');
        return toast(context, context.trr('nt_not_found'));
      }
      return push(TournamentScreen(tournamentId: tt.id));
    case EntryTarget(:final id):
      if (!s.data.entries.any((e) => e.id == id)) return toast(context, context.trr('nt_not_found'));
      return push(EntryDetailScreen(entryId: id));
    case MemberTarget(:final id):
      if (!s.data.members.any((m) => m.id == id)) return toast(context, context.trr('nt_not_found'));
      return push(MemberProfileScreen(memberId: id));
    case ScreenTarget(:final name):
      return switch (name) {
        'money' => push(const DuesScreen()),
        'pro' => push(const SubscriptionScreen()),
        'invite' => push(const InviteScreen()),
        _ => push(const NotificationsScreen()),
      };
    case SupportTarget(:final id):
      return push(SupportChatScreen(ticketId: id));
    case InviteTarget():
      // Already in a club: invite codes are for a new club's first payment,
      // so show this club's own invite screen instead.
      return push(const InviteScreen());
    case UrlTarget(:final url):
      await launchUrl(url, mode: LaunchMode.externalApplication);
  }
}

Future<void> _web(BuildContext context, String path) async {
  final base = Uri.parse(Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/');
  // In the in-app browser: the system would hand the public link straight
  // back to this app.
  await launchUrl(base.resolve(path), mode: LaunchMode.inAppBrowserView);
}
