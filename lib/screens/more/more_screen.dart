import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../config/env.dart';
import '../../data/account_security.dart' show kAppVersion;
import '../../data/app_state.dart';
import '../../data/supabase_repository.dart';
import '../../l10n/strings.dart';
import '../../live/sponsors.dart';
import '../../services/app_links.dart';
import '../../services/export_service.dart';
import '../../services/support.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../../widgets/picture_sheet.dart';
import '../money/dues_screen.dart';
import '../money/fees_screen.dart';
import '../money/fund_goals_screen.dart';
import '../money/members_screen.dart';
import '../money/sponsors_screen.dart';
import '../players/player_screens.dart';
import '../teams/teams_screens.dart';
import 'backend_screen.dart';
import 'exports_screen.dart';
import 'facebook_live_screen.dart';
import 'invite_screen.dart';
import 'pro_screen.dart';
import 'notification_settings_screen.dart';
import 'security_screen.dart';
import 'support_screens.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final owner = s.data.members.isEmpty ? null : s.data.members.first;
    final trialDays = s.club.trialEndsAt?.difference(DateTime.now()).inDays;
    void open(Widget w) => Navigator.push(context, MaterialPageRoute(builder: (_) => w));

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('more'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Row(children: [
            // The club's logo: tap to change it (the stream shows it too).
            EditableAvatar(s.club.initials, pic: PicRef.club(s.club.id), size: 48, canEdit: s.canEditPictures),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.connected ? (SupabaseAuth.user?.email ?? '') : (owner?.name ?? ''),
                    style: T.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                Text('${s.club.name}${s.club.city.isEmpty ? '' : ' · ${s.club.city}'}',
                    style: T.sub, maxLines: 1, overflow: TextOverflow.ellipsis),
              ]),
            ),
            if (s.connected)
              TextButton(onPressed: s.switchClub, child: Text(context.tr('switch_club'))),
          ]),
        ),
        const SizedBox(height: 20),
        _Section(context.tr('more_sec_club')),
        ListGroup(children: [
          ListRow(
              leading: const IconCircle(Icons.shield_outlined),
              title: context.tr('teams_players'),
              subtitle: context.tr('teams_count', {'n': '${s.teams.length}'}),
              onTap: () => open(const TeamsScreen())),
          ListRow(leading: const IconCircle(Icons.groups_outlined), title: context.tr('members'),
              onTap: () => open(const MembersScreen())),
          if (s.connected)
            ListRow(
              leading: const IconCircle(Icons.person_add_alt),
              title: context.tr('invite'),
              onTap: () async {
                final code = await SupabaseAuth.inviteCode(s.club.id);
                if (code != null) {
                  await ExportService.whatsapp(
                      translate(s.lang, 'invite_text',
                          {'club': s.club.name, 'code': code, 'url': downloadLink('member_invite')}));
                }
              },
            ),
          ListRow(
              leading: const IconCircle(Icons.leaderboard_outlined),
              title: context.tr('stats_leaderboards'),
              onTap: () => open(const LeaderboardsScreen())),
        ]),
        const SizedBox(height: 20),
        _Section(context.tr('more_sec_money')),
        ListGroup(children: [
          ListRow(
              leading: const IconCircle(Icons.tune),
              title: context.tr('fees'),
              subtitle: clubFeesLine(s.lang, s.club),
              onTap: () => open(const FeesScreen())),
          ListRow(leading: const IconCircle(Icons.payments_outlined), title: context.tr('dues'),
              onTap: () => open(const DuesScreen())),
          ListRow(
              leading: const IconCircle(Icons.flag_outlined),
              title: context.tr('fund_goals'),
              trailing: const ProTag(feature: 'fund_goals'),
              onTap: () => open(const FundGoalsScreen())),
        ]),
        const SizedBox(height: 20),
        _Section(context.tr('more_sec_live')),
        ListGroup(children: [
          ListRow(leading: const IconCircle(Icons.sensors), title: context.tr('fbl_title'),
              subtitle: context.tr('fbl_more_sub'), onTap: () => open(const FacebookLiveScreen())),
          ListRow(
              leading: const IconCircle(Icons.campaign_outlined),
              title: context.tr('sponsors'),
              subtitle: Sponsors.instance.all.isEmpty
                  ? null
                  : context.tr('sp_count', {'n': '${Sponsors.instance.onStream.length}'}),
              onTap: () => open(const SponsorsScreen())),
        ]),
        const SizedBox(height: 20),
        _Section(context.tr('more_sec_pro')),
        AppCard(
          color: C.ink,
          borderColor: C.ink,
          onTap: () => open(const ProScreen()),
          child: Row(children: [
            const StatusBadge.pro(),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  s.club.paidPro
                      ? context.tr('pro_active')
                      : (s.club.inTrial && trialDays != null)
                          ? context.tr('pro_trial_left', {'n': trialDays + 1})
                          : context.tr('try_pro'),
                  style: T.inter(15, 600, Colors.white),
                ),
                Text(
                    s.club.paidPro && s.club.planExpiresAt != null
                        ? context.tr('pro_until', {'d': DateFormat('d MMM yyyy').format(s.club.planExpiresAt!)})
                        : context.tr('pro_from', {'p': NumberFormat.decimalPattern('en').format(s.proPlan.priceMonth)}),
                    style: T.inter(13, 400, C.tabInactive)),
              ]),
            ),
            const Icon(Icons.chevron_right, color: Colors.white),
          ]),
        ),
        const SizedBox(height: 8),
        ListGroup(children: [
          ListRow(
              leading: const IconCircle(Icons.card_giftcard_rounded, bg: C.dueBg, fg: C.dueFg),
              title: context.tr('inv_title'),
              subtitle: context.tr('inv_more_sub'),
              onTap: () => open(const InviteScreen())),
        ]),
        const SizedBox(height: 20),
        _Section(context.tr('more_sec_settings')),
        ListGroup(children: [
          ListRow(
            leading: const IconCircle(Icons.translate),
            title: context.tr('language'),
            trailing: Text(s.isUrdu ? 'اردو' : 'English', style: T.sub),
            onTap: () => showAppSheet(
              context,
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  for (final (code, label) in [('en', 'English'), ('ur', 'اردو')])
                    ListTile(
                      title: Text(label, style: T.title),
                      trailing: s.lang == code ? const Icon(Icons.check, color: C.g700) : null,
                      onTap: () {
                        s.setLang(code);
                        Navigator.pop(context);
                      },
                    ),
                ]),
              ),
            ),
          ),
          if (s.connected && s.security != null)
            ListRow(
              leading: IconCircle(Icons.verified_user_outlined,
                  bg: s.signInAlerts.isEmpty ? C.g100 : C.dueBg, fg: s.signInAlerts.isEmpty ? C.g700 : C.dueFg),
              title: context.tr('sec_title'),
              subtitle: s.signInAlerts.isEmpty
                  ? context.tr('sec_row_sub')
                  : context.tr('sec_row_new', {'d': deviceTitle(context, s.signInAlerts.first)}),
              trailing: const Icon(Icons.chevron_right, color: C.muted),
              onTap: () => open(const SecurityScreen()),
            ),
          ListRow(
            leading: const IconCircle(Icons.notifications_outlined),
            title: context.tr('nt_settings'),
            subtitle: context.tr('nt_inbox_note_short'),
            trailing: const Icon(Icons.chevron_right, color: C.muted),
            onTap: () => open(const NotificationSettingsScreen()),
          ),
          ListRow(leading: const IconCircle(Icons.download_outlined), title: context.tr('exports'),
              onTap: () => open(const ExportsScreen())),
          if (!Env.fromBuild)
          ListRow(
            leading: const IconCircle(Icons.cloud_outlined),
            title: context.tr('backend'),
            subtitle: Env.hasSupabase ? Env.supabaseUrl : context.tr('backend_local'),
            onTap: () => open(const BackendScreen()),
          ),
          if (s.repo != null && s.repo!.isRemote)
            ListRow(
              leading: const IconCircle(Icons.sync),
              title: s.offline ? context.tr('offline') : context.tr('synced'),
              onTap: s.syncNow,
            ),
        ]),
        const SizedBox(height: 20),
        _Section(context.tr('more_sec_help')),
        ListGroup(children: [
          ListenableBuilder(
            listenable: SupportCenter.instance,
            builder: (context, _) {
              final n = SupportCenter.instance.unread;
              return ListRow(
                key: const ValueKey('more-support'),
                leading: const IconCircle(Icons.support_agent_rounded),
                title: context.tr('hs_title'),
                subtitle: context.tr(n > 0 ? 'hs_row_new' : 'hs_row_sub'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (n > 0) ...[_Unread(n), const SizedBox(width: 6)],
                  const Icon(Icons.chevron_right, color: C.muted),
                ]),
                onTap: () => open(const SupportScreen()),
              );
            },
          ),
        ]),
        const SizedBox(height: 12),
        if (!s.connected)
          TextButton(
            onPressed: () async {
              final ok = await confirmDialog(
                context,
                icon: Icons.restart_alt,
                title: context.tr('reset_demo'),
                body: context.tr('reset_demo_body'),
                yes: context.tr('reset_demo'),
              );
              if (ok) await s.resetDemo();
            },
            child: Text(context.tr('reset_demo')),
          ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: C.danger),
          onPressed: s.signOut,
          child: Text(context.tr('sign_out')),
        ),
        if (s.connected)
          TextButton(
            style: TextButton.styleFrom(foregroundColor: C.danger),
            onPressed: () => _deleteAccount(context, s),
            child: Text(context.tr('delete_account')),
          ),
        const SizedBox(height: 8),
        Text('Cricket Club Manager $kAppVersion', style: T.help, textAlign: TextAlign.center),
      ]),
    );
  }
}

/// A small grey heading over a group of rows.
class _Section extends StatelessWidget {
  final String text;
  const _Section(this.text);
  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8), child: SectionLabel(text));
}

/// Support's replies not read yet, as a small red count.
class _Unread extends StatelessWidget {
  final int n;
  const _Unread(this.n);
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 22),
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(color: C.danger, borderRadius: BorderRadius.circular(11)),
        alignment: Alignment.center,
        child: Text(n > 99 ? '99+' : '$n', style: T.inter(12, 700, Colors.white)),
      );
}

/// Asks once, then deletes the account (a Google Play requirement for apps
/// with sign-in).
Future<void> _deleteAccount(BuildContext context, AppState s) async {
  final ok = await confirmDialog(
    context,
    icon: Icons.delete_forever_outlined,
    danger: true,
    title: context.tr('delete_account'),
    body: context.tr('delete_account_body'),
    yes: context.tr('delete_account'),
  );
  if (!ok || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final failed = context.tr('delete_account_failed');
  try {
    await s.deleteAccount();
  } catch (_) {
    messenger.showSnackBar(SnackBar(content: Text(failed)));
  }
}
