import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/app_links.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';

/// Invite clubs: the club's own code to share. A club that pays with it
/// gets a discount on its first payment; this club gets free Pro days when
/// that payment is approved.
class InviteScreen extends StatefulWidget {
  const InviteScreen({super.key});
  @override
  State<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<InviteScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<AppState>().refreshBilling());
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final r = s.referrals;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('inv_title'))),
      body: BallRefresh(
        onRefresh: s.refreshBilling,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [
          if (r == null || r.code.isEmpty)
            EmptyState(
              icon: Icons.card_giftcard_rounded,
              title: context.tr('inv_title'),
              subtitle: context.tr(s.connected ? 'inv_loading' : 'inv_offline'),
            )
          else ...[
            if (!r.on) ...[
              InfoBanner(context.tr('inv_off'), kind: BannerKind.warn),
              const SizedBox(height: 12),
            ],
            _CodeCard(r: r, club: s.club.name),
            const SizedBox(height: 16),
            Row(children: [
              _Stat(n: '${r.invited.length}', label: context.tr('inv_joined')),
              const SizedBox(width: 8),
              _Stat(n: '${r.invited.where((x) => x.paid).length}', label: context.tr('inv_paid')),
              const SizedBox(width: 8),
              _Stat(n: '${r.daysEarned}', label: context.tr('inv_days')),
            ]),
            if (r.rewardsLeft != null) ...[
              const SizedBox(height: 8),
              Text(context.tr('inv_left', {'n': r.rewardsLeft!}), style: T.help),
            ],
            const SizedBox(height: 18),
            SectionLabel(context.tr('inv_how')),
            const SizedBox(height: 8),
            for (final (i, k) in ['inv_how_1', 'inv_how_2', 'inv_how_3'].indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(color: C.g100, shape: BoxShape.circle),
                    child: Text('${i + 1}', style: T.inter(12, 700, C.g700)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(context.tr(k, {'p': r.discountPct, 'n': r.rewardDays}),
                        style: T.inter(14, 400, C.ink)),
                  ),
                ]),
              ),
            if (r.invited.isNotEmpty) ...[
              const SizedBox(height: 18),
              SectionLabel(context.tr('inv_clubs')),
              const SizedBox(height: 4),
              for (final x in r.invited)
                ListRow(
                  leading: Avatar(initialsOf(x.name), size: 36),
                  title: x.name,
                  subtitle: DateFormat('d MMM yyyy').format(x.at),
                  trailing: x.paid
                      ? Text(context.tr('inv_plus_days', {'n': x.days}), style: T.inter(13, 700, C.g700))
                      : Text(context.tr('inv_waiting'), style: T.help),
                ),
            ],
          ],
        ]),
      ),
    );
  }
}

class _CodeCard extends StatelessWidget {
  final ReferralInfo r;
  final String club;
  const _CodeCard({required this.r, required this.club});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [C.g900, C.g700]),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('inv_hero', {'n': r.rewardDays}), style: T.grotesk(20, 700, Colors.white)),
          const SizedBox(height: 4),
          Text(context.tr('inv_hero_s', {'p': r.discountPct}), style: T.inter(13, 400, C.tabInactive)),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0x1AFFFFFF),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0x66F6C453), width: 1.5),
            ),
            child: Column(children: [
              Text(context.tr('inv_your_code').toUpperCase(),
                  style: T.inter(11, 600, C.tabInactive).copyWith(letterSpacing: 0.6)),
              SelectableText(r.code, style: T.grotesk(30, 700, C.gold).copyWith(letterSpacing: 2)),
            ]),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Color(0x80FFFFFF))),
                icon: const Icon(Icons.copy, size: 18),
                label: Text(context.tr('ck_copy')),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: r.code));
                  toast(context, context.trr('pay_copied'));
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: C.g700),
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: Text(context.tr('inv_share')),
                onPressed: () => ExportService.whatsapp(context.trr('inv_share_text', {
                  'club': club,
                  'code': r.code,
                  'p': r.discountPct,
                  'url': inviteLink(r.code, context.read<AppState>().lang),
                })),
              ),
            ),
          ]),
        ]),
      );
}

class _Stat extends StatelessWidget {
  final String n, label;
  const _Stat({required this.n, required this.label});
  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
          decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(R.card)),
          child: Column(children: [
            Text(n, style: T.grotesk(22, 700, C.ink)),
            Text(label, style: T.help, textAlign: TextAlign.center),
          ]),
        ),
      );
}
