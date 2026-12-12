import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, StorageException;

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/motion.dart';
import 'subscription_screen.dart';

/// Pro, one step at a time:
///
///   Why Pro (benefits, the one free trial)
///   → 1 Choose plan (and a promo or invite code)
///   → 2 Pay (send the amount to an account the admin set)
///   → 3 Send proof (receipt photo, who paid)
///   → Waiting for approval → Pro is on, or Not approved (with the reason).
///
/// The admin approves the payment in the admin panel. Once the club pays,
/// this opens Subscription & billing instead of the sales page.
class ProScreen extends StatefulWidget {
  const ProScreen({super.key});
  @override
  State<ProScreen> createState() => _ProScreenState();
}

String errorText(Object e) => switch (e) {
      PostgrestException(:final message) => message,
      StorageException(:final message) => message,
      UnsupportedError(:final message) => message ?? '$e',
      _ => '$e',
    };

final _date = DateFormat('d MMM yyyy');
final _num = NumberFormat.decimalPattern('en');
String pkrText(int v) => 'PKR ${_num.format(v)}';

const _seenKey = 'pro.seen_payment';

class _ProScreenState extends State<ProScreen> {
  /// The last rejected or approved payment the club has already looked at.
  String? seen;
  bool retry = false;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) setState(() => seen = p.getString(_seenKey) ?? '');
    });
    // Pick up an approval or a new price as soon as the screen opens.
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<AppState>().refreshBilling());
  }

  Future<void> _markSeen(String id) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_seenKey, id);
    if (mounted) setState(() => seen = id);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final c = s.club;
    final last = s.payments.firstOrNull;
    final Widget page;
    if (s.pendingPayment != null) {
      page = _Waiting(p: s.pendingPayment!);
    } else if (last != null && last.rejected && !retry && seen != null && seen != last.id) {
      page = _Rejected(p: last, onRetry: () {
        _markSeen(last.id);
        setState(() => retry = true);
        startCheckout(context, period: last.period);
      });
    } else if (last != null && last.approved && c.paidPro && seen != null && seen != last.id) {
      page = _ProOn(p: last, onDone: () => _markSeen(last.id));
    } else if (c.paidPro) {
      return const SubscriptionScreen();
    } else {
      page = const _WhyPro();
    }
    return page;
  }
}

/// Opens step 1. Returns when the club has sent a payment or turned Pro on
/// with a code (or went back).
Future<void> startCheckout(BuildContext context, {String period = 'year', String code = ''}) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => ProCheckoutScreen(period: period, code: code)));

// ------------------------------------------------------------------ why pro

class _WhyPro extends StatefulWidget {
  const _WhyPro();
  @override
  State<_WhyPro> createState() => _WhyProState();
}

class _WhyProState extends State<_WhyPro> {
  bool busy = false;

  Future<void> _trial() async {
    final s = context.read<AppState>();
    setState(() => busy = true);
    try {
      await s.startTrial();
      if (!mounted) return;
      if (s.isPro) {
        toast(context, context.trr('trial_started'));
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) toast(context, context.trr('trial_failed', {'e': errorText(e)}));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final c = s.club;
    final pro = s.proPlan;
    final now = DateTime.now();
    final canTrial = !c.isPro && !c.trialUsed;

    String? status;
    var warn = false;
    if (c.inTrial) {
      status = context.tr('pro_status_trial', {'n': c.trialEndsAt!.difference(now).inDays + 1});
    } else if (c.plan == Plan.pro && c.planExpiresAt != null) {
      status = context.tr('pro_expired', {'d': _date.format(c.planExpiresAt!)});
      warn = true;
    } else if (c.trialUsed) {
      status = context.tr('pro_trial_ended');
      warn = true;
    }

    Widget feature(IconData icon, String t, String sub) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: C.g700, size: 19),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr(t), style: T.inter(14.5, 600, C.ink)),
                Text(context.tr(sub), style: T.sub),
              ]),
            ),
          ]),
        );

    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(children: [
        Expanded(
          child: ListView(padding: EdgeInsets.zero, children: [
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [C.g900, C.g700]),
              ),
              padding: EdgeInsets.fromLTRB(12, MediaQuery.paddingOf(context).top + 4, 24, 22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const CloseButton(color: Colors.white),
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const _ProPill('PRO'),
                    const SizedBox(height: 12),
                    Text(context.tr('pro_title2'), style: T.grotesk(25, 700, Colors.white).copyWith(height: 1.2)),
                    const SizedBox(height: 6),
                    Text(context.tr('pro_hero_sub'), style: T.inter(13.5, 400, C.tabInactive)),
                  ]),
                ),
              ]),
            ),
            if (status != null) InfoBanner(status, kind: warn ? BannerKind.warn : BannerKind.ok),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: Column(children: [
                feature(Icons.live_tv_rounded, 'pw_live_t', 'pw_live_s'),
                feature(Icons.auto_awesome_outlined, 'pw_cards_t', 'pw_cards_s'),
                feature(Icons.emoji_events_outlined, 'pw_tour_t', 'pw_tour_s'),
                feature(Icons.insights_rounded, 'pw_stats_t', 'pw_stats_s'),
                feature(Icons.account_balance_wallet_outlined, 'pw_money_t', 'pw_money_s'),
                feature(Icons.all_inclusive, 'pw_limits_t', 'pw_limits_s'),
              ]),
            ),
          ]),
        ),
        _Footer(children: [
          if (canTrial) ...[
            FilledButton(
              onPressed: busy ? null : _trial,
              child: Text(context.tr('start_trial_n', {'n': pro.trialDays})),
            ),
            TextButton(
              onPressed: busy ? null : () => startCheckout(context),
              child: Text(context.tr('pw_skip_trial')),
            ),
            Text(context.tr('pfs_trial_note'), style: T.help, textAlign: TextAlign.center),
          ] else ...[
            FilledButton(onPressed: () => startCheckout(context), child: Text(context.tr('pw_choose_plan'))),
            const SizedBox(height: 6),
            Text(
                context.tr('pfs_from', {
                  'p': _num.format(pro.priceYear > 0 ? (pro.priceYear / 12).round() : pro.priceMonth)
                }),
                style: T.help,
                textAlign: TextAlign.center),
          ],
        ]),
      ]),
    );
  }
}

class _ProPill extends StatelessWidget {
  final String text;
  const _ProPill(this.text);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
            color: C.g900,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0x33F6C453))),
        child: Text(text, style: T.inter(11, 800, C.gold).copyWith(letterSpacing: 0.4)),
      );
}

/// The bottom bar with the next move.
class _Footer extends StatelessWidget {
  final List<Widget> children;
  const _Footer({required this.children});
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: C.line))),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      );
}

// ----------------------------------------------------------------- checkout

class ProCheckoutScreen extends StatefulWidget {
  final String period, code;
  const ProCheckoutScreen({super.key, this.period = 'year', this.code = ''});
  @override
  State<ProCheckoutScreen> createState() => _ProCheckoutScreenState();
}

class _ProCheckoutScreenState extends State<ProCheckoutScreen> {
  int step = 0;
  late String period = widget.period;
  int method = 0;
  final codeText = TextEditingController();
  final payer = TextEditingController();
  final number = TextEditingController();
  bool codeOpen = false;
  String code = '';
  ProQuote? quote;
  String? codeError;
  bool quoting = false;
  Uint8List? receipt;
  String receiptExt = 'jpg';
  bool busy = false;
  String? error;

  @override
  void initState() {
    super.initState();
    // A code passed in, or a promo code typed when the club was made.
    final start = widget.code.isNotEmpty ? widget.code : context.read<AppState>().savedPromo;
    if (start.isNotEmpty) {
      codeText.text = start;
      codeOpen = true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _quote(start));
  }

  @override
  void dispose() {
    codeText.dispose();
    payer.dispose();
    number.dispose();
    super.dispose();
  }

  ProQuote _plain(AppState s) =>
      ProQuote(period: period, list: period == 'year' ? s.proPlan.priceYear : s.proPlan.priceMonth);

  /// Asks the server for the price with [c]. A bad code leaves the price
  /// as it was and says why under the code box.
  Future<void> _quote(String c) async {
    final s = context.read<AppState>();
    if (!s.connected) {
      if (c.trim().isNotEmpty) setState(() => codeError = context.trr('code_offline'));
      return;
    }
    setState(() {
      quoting = true;
      codeError = null;
    });
    try {
      final q = await s.quotePro(period, c);
      if (!mounted) return;
      setState(() {
        quote = q;
        code = c.trim().isEmpty ? '' : q.code;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        codeError = errorText(e);
        if (c.trim().isNotEmpty) code = '';
      });
      // Keep any automatic (invite) discount when a typed code fails.
      if (c.trim().isNotEmpty) await _quote('');
    } finally {
      if (mounted) setState(() => quoting = false);
    }
  }

  void _setPeriod(String p) {
    setState(() => period = p);
    _quote(code);
  }

  Future<void> _redeem() async {
    final s = context.read<AppState>();
    setState(() => busy = true);
    try {
      await s.redeemPromoDays(code);
      await s.savePromo('');
      if (!mounted) return;
      toast(context, context.trr('code_days_on'));
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => codeError = errorText(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pick() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 80);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    final dot = f.name.lastIndexOf('.');
    setState(() {
      receipt = bytes;
      receiptExt = dot < 0 ? 'jpg' : f.name.substring(dot + 1);
      error = null;
    });
  }

  Future<void> _send() async {
    final s = context.read<AppState>();
    final info = s.payInfo;
    if (receipt == null) return setState(() => error = context.trr('pay_need_receipt'));
    if (payer.text.trim().length < 2) return setState(() => error = context.trr('pay_need_name'));
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await s.submitPayment(
        period: period,
        method: info.methods.isEmpty ? '' : info.methods[method.clamp(0, info.methods.length - 1)].title,
        payerName: payer.text.trim(),
        payerNumber: number.text.trim(),
        receipt: receipt!,
        receiptExt: receiptExt,
        code: code,
      );
      await s.savePromo('');
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = context.trr('pay_failed', {'e': errorText(e)}));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _back() {
    if (step == 0) {
      Navigator.pop(context);
    } else {
      setState(() {
        step--;
        error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final q = (quote != null && quote!.period == period) ? quote! : _plain(s);
    final labels = [context.tr('ck_step_plan'), context.tr('ck_step_pay'), context.tr('ck_step_proof')];
    return PopScope(
      canPop: step == 0,
      onPopInvokedWithResult: (did, _) {
        if (!did) _back();
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: C.ink,
          surfaceTintColor: Colors.white,
          leading: BackButton(onPressed: _back),
          title: Text(context.tr('ck_title'), style: T.inter(16, 600, C.ink)),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(34),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Column(children: [
                StepBar(steps: 3, current: step),
                const SizedBox(height: 6),
                Row(children: [
                  for (var i = 0; i < 3; i++)
                    Expanded(
                      child: Text(
                        '${i + 1} ${labels[i]}${i < step ? ' ✓' : ''}',
                        textAlign: i == 0 ? TextAlign.start : (i == 2 ? TextAlign.end : TextAlign.center),
                        style: i == step ? T.inter(11.5, 700, C.g700) : T.inter(11.5, 400, C.muted),
                      ),
                    ),
                ]),
              ]),
            ),
          ),
        ),
        body: Column(children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              children: switch (step) {
                0 => _planStep(s, q),
                1 => _payStep(s, q),
                _ => _proofStep(s, q),
              },
            ),
          ),
          _Footer(children: switch (step) {
            0 => [
                if (!s.connected) ...[
                  Text(context.tr('pay_demo'), style: T.help, textAlign: TextAlign.center),
                  const SizedBox(height: 8),
                ],
                if (q.freeDays)
                  FilledButton(
                      onPressed: busy ? null : _redeem,
                      child: Text(context.tr('code_days_btn', {'n': q.days})))
                else
                  FilledButton(
                    onPressed: !s.connected || quoting ? null : () => setState(() => step = 1),
                    child: Text(context.tr('ck_continue_pay')),
                  ),
              ],
            1 => [
                FilledButton(
                  onPressed: s.payInfo.methods.isEmpty ? null : () => setState(() => step = 2),
                  child: Text(context.tr('ck_sent_money')),
                ),
                if (s.payInfo.whatsapp.isNotEmpty) _whatsApp(context, s, 'pay_whatsapp'),
              ],
            _ => [
                FilledButton(
                  onPressed: busy ? null : _send,
                  child: busy
                      ? const SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : Text(context.tr('pay_send')),
                ),
                const SizedBox(height: 6),
                Text(context.tr('pay_who'), style: T.help, textAlign: TextAlign.center),
              ],
          }),
        ]),
      ),
    );
  }

  // ---------------------------------------------------------- 1 plan
  List<Widget> _planStep(AppState s, ProQuote q) {
    final pro = s.proPlan;
    final yearlySave = pro.priceMonth <= 0 ? 0 : (100 - pro.priceYear * 100 / (pro.priceMonth * 12)).round();
    final c = s.club;
    final base = c.paidPro && c.planExpiresAt != null ? c.planExpiresAt! : DateTime.now();
    final until = period == 'year'
        ? DateTime(base.year + 1, base.month, base.day)
        : DateTime(base.year, base.month + 1, base.day);

    Widget plan(String id, String title, int price, String per, {String? badge, String? sub}) {
      final on = period == id;
      return Padding(
        padding: EdgeInsets.only(top: badge != null ? 10 : 0, bottom: 10),
        child: Stack(clipBehavior: Clip.none, children: [
          AppCard(
            color: on ? C.g50 : Colors.white,
            borderColor: on ? C.g700 : C.line,
            onTap: () => _setPeriod(id),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(on ? Icons.radio_button_checked : Icons.radio_button_off, color: on ? C.g700 : C.muted, size: 22),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: T.inter(15, 700, C.ink)),
                  const SizedBox(height: 6),
                  Text.rich(TextSpan(children: [
                    TextSpan(text: pkrText(price), style: T.grotesk(24, 700, C.ink)),
                    TextSpan(text: '  $per', style: T.sub),
                  ])),
                  if (sub != null) Text(sub, style: T.inter(12.5, 600, C.g700)),
                ]),
              ),
            ]),
          ),
          if (badge != null)
            PositionedDirectional(
              top: -10,
              end: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(color: C.gold, borderRadius: BorderRadius.circular(20)),
                child: Text(badge, style: T.inter(10.5, 800, C.g900).copyWith(letterSpacing: 0.3)),
              ),
            ),
        ]),
      );
    }

    Widget row(String a, String b, {bool bold = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(a, style: bold ? T.inter(15, 700, C.ink) : T.inter(13.5, 400, C.muted))),
            const SizedBox(width: 12),
            Flexible(
              child: Text(b,
                  textAlign: TextAlign.end,
                  style: bold ? T.inter(15, 700, C.ink) : T.inter(13.5, 500, color ?? C.ink)),
            ),
          ]),
        );

    return [
      Text(context.tr('ck_choose_t'), style: T.grotesk(22, 700, C.ink)),
      const SizedBox(height: 4),
      Text(context.tr('ck_choose_s'), style: T.sub),
      const SizedBox(height: 16),
      plan('year', context.tr('pay_yearly'), pro.priceYear, context.tr('ck_per_year'),
          badge: yearlySave > 0 ? context.tr('ck_best', {'n': yearlySave}).toUpperCase() : null,
          sub: context.tr('ck_just_month', {'p': _num.format((pro.priceYear / 12).round())})),
      plan('month', context.tr('pay_monthly'), pro.priceMonth, context.tr('ck_per_month')),
      const SizedBox(height: 4),
      // Promo or invite code
      if (code.isNotEmpty || (q.kind == 'referral' && code.isEmpty))
        AppCard(
          color: C.paidBg,
          borderColor: C.paidBg,
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(children: [
            const Icon(Icons.local_offer_outlined, color: C.paidFg, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(q.code, style: T.inter(14, 700, C.paidFg)),
                Text(q.label, style: T.inter(12.5, 400, C.paidFg)),
                if (q.note.isNotEmpty) Text(q.note, style: T.inter(12, 500, C.paidFg)),
              ]),
            ),
            if (code.isNotEmpty)
              IconButton(
                tooltip: context.tr('code_remove'),
                icon: const Icon(Icons.close, size: 18, color: C.paidFg),
                onPressed: () {
                  codeText.clear();
                  setState(() => code = '');
                  _quote('');
                },
              ),
          ]),
        ),
      if (code.isEmpty && !codeOpen)
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            icon: const Icon(Icons.local_offer_outlined, size: 18),
            onPressed: () => setState(() => codeOpen = true),
            label: Text(context.tr('code_have')),
          ),
        ),
      if (codeOpen && code.isEmpty) ...[
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: TextField(
              controller: codeText,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              decoration: InputDecoration(labelText: context.tr('code_label'), errorText: codeError, errorMaxLines: 3),
              onSubmitted: _quote,
            ),
          ),
          const SizedBox(width: 8),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: OutlinedButton(
              onPressed: quoting ? null : () => _quote(codeText.text),
              child: Text(context.tr('code_apply')),
            ),
          ),
        ]),
      ],
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(R.card)),
        child: Column(children: [
          row(context.tr('ck_plan'), context.tr(period == 'year' ? 'ck_pro_year' : 'ck_pro_month')),
          if (q.freeDays) ...[
            row(context.tr('ck_starts'), context.tr('ck_now')),
            row(context.tr('ck_free_days'), context.tr('code_days_n', {'n': q.days}), color: C.g700),
          ] else ...[
            row(context.tr('ck_starts'), context.tr(c.paidPro ? 'ck_after_current' : 'ck_when_approved')),
            row(context.tr('pro_until_l'), '\u200E${_date.format(until)}\u200E'),
            if (q.hasDiscount) ...[
              row(context.tr('ck_price'), pkrText(q.list)),
              row(context.tr('ck_discount'), '− ${pkrText(q.discount)}', color: C.g700),
            ],
          ],
          const Divider(height: 16),
          row(context.tr('ck_to_pay'), q.freeDays ? pkrText(0) : pkrText(q.amount), bold: true),
        ]),
      ),
    ];
  }

  // ----------------------------------------------------------- 2 pay
  List<Widget> _payStep(AppState s, ProQuote q) {
    final info = s.payInfo;
    return [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('ck_send_exactly').toUpperCase(),
              style: T.inter(11.5, 600, const Color(0xFFA8CDBD)).copyWith(letterSpacing: 0.5)),
          const SizedBox(height: 2),
          Text(pkrText(q.amount), style: T.grotesk(32, 700, Colors.white)),
          Text(
              [
                context.tr(period == 'year' ? 'ck_pro_year' : 'ck_pro_month'),
                if (q.hasDiscount) context.tr('ck_after_code', {'c': q.code}),
              ].join(' · '),
              style: T.inter(12.5, 400, const Color(0xFFA8CDBD))),
        ]),
      ),
      const SizedBox(height: 16),
      Text(context.tr('ck_send_to'), style: T.grotesk(18, 700, C.ink)),
      const SizedBox(height: 4),
      Text(context.tr('ck_send_to_s'), style: T.sub),
      const SizedBox(height: 12),
      if (info.methods.isEmpty)
        InfoBanner(context.tr('pay_none'), kind: BannerKind.warn)
      else
        for (final (i, m) in info.methods.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: AppCard(
              padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
              color: method == i ? C.g50 : Colors.white,
              borderColor: method == i ? C.g700 : C.line,
              onTap: () => setState(() => method = i),
              child: Row(children: [
                IconCircle(m.kind == 'bank' ? Icons.account_balance_outlined : Icons.phone_android),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(m.title, style: T.title),
                    if (m.accountName.isNotEmpty) Text(m.accountName, style: T.sub),
                    SelectableText(m.accountNumber, style: T.grotesk(17, 700, C.ink)),
                  ]),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 10)),
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(context.tr('ck_copy')),
                  onPressed: () {
                    setState(() => method = i);
                    Clipboard.setData(ClipboardData(text: m.accountNumber));
                    toast(context, context.trr('pay_copied'));
                  },
                ),
              ]),
            ),
          ),
      if (info.note.isNotEmpty) Text(info.note, style: T.help),
    ];
  }

  // --------------------------------------------------------- 3 proof
  List<Widget> _proofStep(AppState s, ProQuote q) {
    final info = s.payInfo;
    return [
      Text(context.tr('ck_proof_t'), style: T.grotesk(22, 700, C.ink)),
      const SizedBox(height: 4),
      Text(context.tr('ck_proof_s'), style: T.sub),
      const SizedBox(height: 14),
      if (receipt == null)
        InkWell(
          onTap: busy ? null : _pick,
          borderRadius: BorderRadius.circular(R.card),
          child: Container(
            height: 140,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(R.card),
              border: Border.all(color: C.inputBorder, width: 1.5),
              color: C.ground,
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.add_photo_alternate_outlined, color: C.g700, size: 32),
              const SizedBox(height: 6),
              Text(context.tr('pay_add_receipt'), style: T.inter(14, 600, C.g700)),
              Text(context.tr('ck_receipt_hint'), style: T.help),
            ]),
          ),
        )
      else
        Stack(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(R.card),
            child: Image.memory(receipt!, height: 170, width: double.infinity, fit: BoxFit.cover),
          ),
          PositionedDirectional(
            bottom: 8,
            end: 8,
            child: FilledButton.tonal(
              style: FilledButton.styleFrom(
                  backgroundColor: Colors.white, minimumSize: const Size(0, 34), padding: const EdgeInsets.symmetric(horizontal: 12)),
              onPressed: busy ? null : _pick,
              child: Text(context.tr('pay_change_receipt'), style: T.inter(13, 600, C.g700)),
            ),
          ),
        ]),
      if (info.methods.isNotEmpty) ...[
        const SizedBox(height: 16),
        SectionLabel(context.tr('pay_paid_with')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final (i, m) in info.methods.indexed)
            ChoiceChip(
              label: Text(m.title),
              selected: method == i,
              onSelected: (_) => setState(() => method = i),
              selectedColor: C.g50,
              side: BorderSide(color: method == i ? C.g700 : C.line),
              labelStyle: T.inter(13, method == i ? 600 : 400, method == i ? C.g700 : C.ink),
            ),
        ]),
      ],
      const SizedBox(height: 16),
      TextField(
        controller: payer,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(labelText: context.tr('payer_name')),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: number,
        keyboardType: TextInputType.phone,
        decoration: InputDecoration(labelText: context.tr('payer_number')),
      ),
      const SizedBox(height: 14),
      Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(R.card)),
        child: Row(children: [
          Expanded(
              child: Text(
                  [context.tr(period == 'year' ? 'ck_pro_year' : 'ck_pro_month'), if (q.code.isNotEmpty) q.code].join(' · '),
                  style: T.inter(13.5, 400, C.muted))),
          Text(pkrText(q.amount), style: T.inter(15, 700, C.ink)),
        ]),
      ),
      if (error != null) ...[
        const SizedBox(height: 10),
        InfoBanner(error!, kind: BannerKind.error),
      ],
    ];
  }
}

Widget _whatsApp(BuildContext context, AppState s, String key) => TextButton.icon(
      icon: const Icon(Icons.chat_outlined, size: 18),
      label: Text(context.tr(key)),
      onPressed: () => ExportService.whatsapp('${s.club.name} · Pro', phone: s.payInfo.whatsapp),
    );

// --------------------------------------------------------- after sending

/// A big round icon, a title and a line under it: the top of the waiting,
/// approved and rejected screens.
class _Head extends StatelessWidget {
  final IconData icon;
  final Color bg, fg;
  final String title, body;
  const _Head({required this.icon, required this.bg, required this.fg, required this.title, required this.body});
  @override
  Widget build(BuildContext context) => Column(children: [
        const SizedBox(height: 12),
        Container(
          width: 84,
          height: 84,
          decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
          child: Icon(icon, size: 40, color: fg),
        ),
        const SizedBox(height: 14),
        Text(title, style: T.grotesk(22, 700, C.ink), textAlign: TextAlign.center),
        const SizedBox(height: 6),
        Text(body, style: T.sub.copyWith(fontSize: 14), textAlign: TextAlign.center),
      ]);
}

Scaffold _plainPage(BuildContext context, {required List<Widget> body, required List<Widget> footer}) => Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
          backgroundColor: Colors.white,
          foregroundColor: C.ink,
          surfaceTintColor: Colors.white,
          leading: const CloseButton()),
      body: Column(children: [
        Expanded(
          child: BallRefresh(
            onRefresh: context.read<AppState>().refreshBilling,
            child: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 24), children: body),
          ),
        ),
        _Footer(children: footer),
      ]),
    );

class _Waiting extends StatelessWidget {
  final PaymentRequest p;
  const _Waiting({required this.p});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final plan = context.tr(p.period == 'year' ? 'ck_pro_year' : 'ck_pro_month');
    final c = s.club;
    final base = c.paidPro && c.planExpiresAt != null ? c.planExpiresAt! : DateTime.now();
    final until = p.period == 'year'
        ? DateTime(base.year + 1, base.month, base.day)
        : DateTime(base.year, base.month + 1, base.day);
    return _plainPage(context, body: [
      _Head(
        icon: Icons.hourglass_top_rounded,
        bg: C.dueBg,
        fg: C.dueFg,
        title: context.tr('wt_title'),
        body: context.tr(c.inTrial ? 'wt_body_trial' : 'wt_body', {'p': _num.format(p.amount)}),
      ),
      const SizedBox(height: 20),
      _Timeline(items: [
        (true, false, context.tr('wt_plan'), [plan, if (p.code.isNotEmpty) p.code].join(' · ')),
        (
          true,
          false,
          context.tr('wt_sent'),
          [DateFormat('d MMM, h:mm a').format(p.createdAt), if (p.method.isNotEmpty) p.method, p.payerName].join(' · ')
        ),
        (false, true, context.tr('wt_checking'), context.tr('wt_checking_s')),
        (false, false, context.tr('wt_on'), context.tr('pro_until', {'d': _date.format(until)})),
      ]),
    ], footer: [
      OutlinedButton(
        onPressed: () =>
            Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen())),
        child: Text(context.tr('sub_title')),
      ),
      if (s.payInfo.whatsapp.isNotEmpty) _whatsApp(context, s, 'wt_whatsapp'),
    ]);
  }
}

/// Steps with a line between them: (done, now, title, line under it).
class _Timeline extends StatelessWidget {
  final List<(bool, bool, String, String)> items;
  const _Timeline({required this.items});
  @override
  Widget build(BuildContext context) => Column(children: [
        for (final (i, (done, now, title, sub)) in items.indexed)
          IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SizedBox(
                width: 24,
                child: Column(children: [
                  Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: done ? C.g600 : (now ? C.dueBg : Colors.white),
                      border: Border.all(color: done ? C.g600 : (now ? const Color(0xFFC98A1A) : C.line), width: 2),
                    ),
                    child: done ? const Icon(Icons.check, size: 13, color: Colors.white) : null,
                  ),
                  if (i < items.length - 1)
                    Expanded(child: Container(width: 2, color: done ? C.g600 : C.line)),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: T.inter(14, 600, done || now ? C.ink : C.muted)),
                    Text(sub, style: T.help),
                  ]),
                ),
              ),
            ]),
          ),
      ]);
}

class _ProOn extends StatelessWidget {
  final PaymentRequest p;
  final VoidCallback onDone;
  const _ProOn({required this.p, required this.onDone});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    Widget next(IconData icon, String t, String sub) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(10)),
              child: Icon(icon, color: C.g700, size: 19),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr(t), style: T.inter(14, 600, C.ink)),
                Text(context.tr(sub), style: T.help),
              ]),
            ),
          ]),
        );
    return _plainPage(context, body: [
      _Head(
        icon: Icons.celebration_rounded,
        bg: C.paidBg,
        fg: C.paidFg,
        title: context.tr('on_title'),
        body: context.tr('on_body', {'club': s.club.name}),
      ),
      const SizedBox(height: 18),
      CurrentPlanCard(period: p.period),
      const SizedBox(height: 10),
      next(Icons.live_tv_rounded, 'on_next_live', 'on_next_live_s'),
      next(Icons.emoji_events_outlined, 'on_next_tour', 'on_next_tour_s'),
    ], footer: [
      FilledButton(
        onPressed: () {
          onDone();
          Navigator.pop(context);
        },
        child: Text(context.tr('done')),
      ),
      TextButton(
        onPressed: () {
          onDone();
          Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
        },
        child: Text(context.tr('sub_title')),
      ),
    ]);
  }
}

class _Rejected extends StatelessWidget {
  final PaymentRequest p;
  final VoidCallback onRetry;
  const _Rejected({required this.p, required this.onRetry});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    Widget row(String a, String b) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(a, style: T.inter(13.5, 400, C.muted))),
            Flexible(child: Text(b, textAlign: TextAlign.end, style: T.inter(13.5, 500, C.ink))),
          ]),
        );
    return _plainPage(context, body: [
      _Head(
        icon: Icons.back_hand_outlined,
        bg: C.overBg,
        fg: C.overFg,
        title: context.tr('rj_title'),
        body: context.tr('rj_body', {'p': _num.format(p.amount), 'd': DateFormat('d MMM').format(p.createdAt)}),
      ),
      const SizedBox(height: 18),
      if (p.rejectReason.isNotEmpty)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: C.overBg, borderRadius: BorderRadius.circular(10)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('rj_reason'), style: T.inter(13, 700, C.overFg)),
            const SizedBox(height: 2),
            Text(p.rejectReason, style: T.inter(13, 400, C.overFg)),
          ]),
        ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(R.card)),
        child: Column(children: [
          row(context.tr('ck_plan'), context.tr(p.period == 'year' ? 'ck_pro_year' : 'ck_pro_month')),
          if (p.method.isNotEmpty) row(context.tr('pay_paid_with'), p.method),
          row(context.tr('rj_sent'), _date.format(p.createdAt)),
        ]),
      ),
    ], footer: [
      FilledButton(onPressed: onRetry, child: Text(context.tr('rj_retry'))),
      if (s.payInfo.whatsapp.isNotEmpty) _whatsApp(context, s, 'wt_whatsapp'),
    ]);
  }
}

/// The club's plan now, as a dark card: Pro (yearly or monthly) with its end
/// date and how much is left, the free trial, or Free.
class CurrentPlanCard extends StatelessWidget {
  final String? period;
  final List<Widget> actions;
  const CurrentPlanCard({super.key, this.period, this.actions = const []});

  // Green when all is well, amber when it ends soon, red in the grace days,
  // grey when Pro is off.
  static const _green = [C.g900, C.g700];
  static const _amber = [Color(0xFF5C3A00), Color(0xFF8A5200)];
  static const _red = [Color(0xFF6B1414), Color(0xFFA61E1E)];
  static const _grey = [Color(0xFF2C3833), Color(0xFF43534D)];

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final c = s.club;
    final now = DateTime.now();
    final lastPaid = s.payments.where((p) => p.approved).firstOrNull;
    final per = period ?? lastPaid?.period;
    final alert = s.planAlert;
    String tag, title, line;
    double? done;
    var colors = _green;
    final perTag = per == 'month'
        ? 'PRO · ${context.tr('pay_monthly').toUpperCase()}'
        : per == 'year'
            ? 'PRO · ${context.tr('pay_yearly').toUpperCase()}'
            : 'PRO';
    if (c.paidPro) {
      tag = perTag;
      if (c.planExpiresAt == null) {
        title = context.tr('pro_active');
        line = '';
      } else {
        final end = c.planExpiresAt!;
        final left = end.difference(now).inDays + 1;
        final len = per == 'month' ? 31 : 365;
        done = (1 - left / len).clamp(0.02, 1).toDouble();
        if (alert?.kind == PlanAlertKind.proEnding) {
          colors = _amber;
          title = context.tr('cp_ends', {'d': _date.format(end)});
          line = context.tr('cp_ending_line', {'n': alert!.days, 'd': DateFormat('d MMM').format(end)});
        } else {
          title = context.tr('cp_until', {'d': _date.format(end)});
          line = '${context.tr('cp_days_left', {'n': left})} · ${context.tr('cp_no_auto')}';
        }
      }
    } else if (s.keptForReview) {
      tag = perTag;
      title = context.tr('cp_ended', {'d': _date.format(c.planExpiresAt!)});
      line = context.tr('cp_kept_review');
    } else if (s.graceUntil != null) {
      colors = _red;
      tag = 'PRO · ${context.tr('cp_overdue').toUpperCase()}';
      title = context.tr('cp_ended', {'d': _date.format(c.planExpiresAt!)});
      line = context.tr('cp_grace_line', {'d': _date.format(s.graceUntil!)});
    } else if (c.inTrial) {
      final end = c.trialEndsAt!;
      final left = end.difference(now).inDays + 1;
      tag = context.tr('cp_trial').toUpperCase();
      title = context.tr('cp_trial_ends', {'d': _date.format(end)});
      done = (1 - left / s.proPlan.trialDays.clamp(1, 90)).clamp(0.02, 1).toDouble();
      if (alert?.kind == PlanAlertKind.trialEnding) {
        colors = _amber;
        line = context.tr('cp_trial_ending_line', {'n': alert!.days});
      } else {
        line = context.tr('cp_days_left', {'n': left});
      }
    } else {
      colors = _grey;
      tag = 'FREE';
      if (c.planExpiresAt != null) {
        title = context.tr('cp_ended', {'d': _date.format(c.planExpiresAt!)});
        line = context.tr('cp_ended_line');
      } else {
        title = context.tr('cp_free');
        line = c.trialUsed ? context.tr('pro_trial_ended') : context.tr('cp_free_sub_trial', {'n': s.proPlan.trialDays});
      }
    }
    final on = s.isPro;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          _ProPill(tag),
          const Spacer(),
          Text(context.tr(on ? 'cp_active' : 'cp_inactive'), style: T.inter(12, 500, C.tabInactive)),
        ]),
        const SizedBox(height: 10),
        Text(title, style: T.grotesk(21, 700, Colors.white)),
        if (done != null) ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
                value: done, minHeight: 6, backgroundColor: const Color(0x33FFFFFF), color: C.gold),
          ),
        ],
        if (line.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(line, style: T.inter(12.5, 400, const Color(0xE6FFFFFF))),
        ],
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ]),
    );
  }
}
