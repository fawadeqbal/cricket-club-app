import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, StorageException;

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// Pro: what it gives, the club's plan now, the one free trial, and paying
/// by hand. The club sends money to an account the admin set (Easypaisa,
/// JazzCash, bank), then sends the receipt photo and the payer's name here.
/// The admin approves it in the admin panel and the club becomes Pro.
class ProScreen extends StatefulWidget {
  const ProScreen({super.key});
  @override
  State<ProScreen> createState() => _ProScreenState();
}

String errorText(Object e) => switch (e) {
      PostgrestException(:final message) => message,
      StorageException(:final message) => message,
      _ => '$e',
    };

class _ProScreenState extends State<ProScreen> {
  String period = 'year';
  int method = 0;
  final payer = TextEditingController();
  final number = TextEditingController();
  Uint8List? receipt;
  String receiptExt = 'jpg';
  bool busy = false;
  String? error;

  static final _date = DateFormat('d MMM yyyy');
  static final _num = NumberFormat.decimalPattern('en');

  @override
  void initState() {
    super.initState();
    // Pick up an approval or a new price as soon as the screen opens.
    WidgetsBinding.instance.addPostFrameCallback((_) => context.read<AppState>().refreshBilling());
  }

  @override
  void dispose() {
    payer.dispose();
    number.dispose();
    super.dispose();
  }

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

  Future<void> _send(PayInfo info) async {
    final s = context.read<AppState>();
    if (payer.text.trim().length < 2) return setState(() => error = context.trr('pay_need_name'));
    if (receipt == null) return setState(() => error = context.trr('pay_need_receipt'));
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
      );
      if (!mounted) return;
      setState(() => receipt = null);
      toast(context, context.trr('pay_sent'));
    } catch (e) {
      if (mounted) setState(() => error = context.trr('pay_failed', {'e': errorText(e)}));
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

    Widget feature(String k) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [
            const Icon(Icons.check_circle, color: C.g600, size: 22),
            const SizedBox(width: 12),
            Expanded(child: Text(context.tr(k), style: T.body)),
          ]),
        );

    // Where the club stands now.
    final Widget status;
    if (c.paidPro) {
      status = InfoBanner(
          c.planExpiresAt == null ? context.tr('pro_active') : context.tr('pro_until', {'d': _date.format(c.planExpiresAt!)}),
          kind: BannerKind.ok);
    } else if (c.inTrial) {
      final left = c.trialEndsAt!.difference(now).inDays + 1;
      status = InfoBanner(context.tr('pro_status_trial', {'n': left}), kind: BannerKind.ok);
    } else if (c.plan == Plan.pro && c.planExpiresAt != null) {
      status = InfoBanner(context.tr('pro_expired', {'d': _date.format(c.planExpiresAt!)}), kind: BannerKind.warn);
    } else if (c.trialUsed) {
      status = InfoBanner(context.tr('pro_trial_ended'), kind: BannerKind.warn);
    } else {
      status = const SizedBox.shrink();
    }

    final last = s.payments.firstOrNull;
    final pending = s.pendingPayment;
    final yearlySave = pro.priceMonth <= 0 ? 0 : (100 - pro.priceYear * 100 / (pro.priceMonth * 12)).round();

    Widget periodOption(String id, String title, String price, String? sub) => Expanded(
          child: AppCard(
            padding: const EdgeInsets.all(12),
            borderColor: period == id ? C.g700 : C.line,
            onTap: () => setState(() => period = id),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Icon(period == id ? Icons.radio_button_checked : Icons.radio_button_off,
                    color: period == id ? C.g700 : C.muted, size: 20),
                const SizedBox(width: 6),
                Expanded(child: Text(title, style: T.title)),
              ]),
              const SizedBox(height: 4),
              Text(price, style: T.body),
              if (sub != null) Text(sub, style: T.inter(12, 600, C.g700)),
            ]),
          ),
        );

    final info = s.payInfo;
    final amount = period == 'year' ? pro.priceYear : pro.priceMonth;

    List<Widget> payForm() => [
          Text(context.tr('pay_step1', {'p': _num.format(amount)}), style: T.title),
          const SizedBox(height: 8),
          if (info.methods.isEmpty)
            InfoBanner(context.tr('pay_none'), kind: BannerKind.warn)
          else
            for (final (i, m) in info.methods.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: AppCard(
                  padding: const EdgeInsets.all(12),
                  borderColor: method == i ? C.g700 : C.line,
                  onTap: () => setState(() => method = i),
                  child: Row(children: [
                    IconCircle(m.kind == 'bank' ? Icons.account_balance_outlined : Icons.phone_android),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(m.title, style: T.title),
                        if (m.accountName.isNotEmpty) Text(m.accountName, style: T.sub),
                        SelectableText(m.accountNumber, style: T.grotesk(16, 700, C.ink)),
                      ]),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy, size: 20),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: m.accountNumber));
                        toast(context, context.trr('pay_copied'));
                      },
                    ),
                  ]),
                ),
              ),
          if (info.note.isNotEmpty) ...[
            Text(info.note, style: T.help),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 8),
          Text(context.tr('pay_step2'), style: T.title),
          const SizedBox(height: 8),
          TextField(
            controller: payer,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(labelText: context.tr('payer_name')),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: number,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(labelText: context.tr('payer_number')),
          ),
          const SizedBox(height: 12),
          if (receipt != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(R.card),
              child: Image.memory(receipt!, height: 180, width: double.infinity, fit: BoxFit.cover),
            ),
          OutlinedButton.icon(
            icon: const Icon(Icons.receipt_long_outlined),
            label: Text(context.tr(receipt == null ? 'pay_add_receipt' : 'pay_change_receipt')),
            onPressed: busy ? null : _pick,
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            InfoBanner(error!, kind: BannerKind.error),
          ],
          const SizedBox(height: 12),
          FilledButton(
            onPressed: busy || info.methods.isEmpty ? null : () => _send(info),
            child: Text(context.tr('pay_send')),
          ),
          const SizedBox(height: 6),
          Text(context.tr('pay_who'), style: T.help, textAlign: TextAlign.center),
        ];

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: C.ink,
        leading: const CloseButton(),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 32), children: [
        const Align(alignment: AlignmentDirectional.centerStart, child: StatusBadge.pro()),
        const SizedBox(height: 12),
        Text(context.tr('pro_title2'), style: T.grotesk(26, 700, C.ink)),
        const SizedBox(height: 12),
        status,
        const SizedBox(height: 8),
        for (final k in ['pf_live', 'pf_cards', 'pf_tour', 'pf_stats', 'pf_money', 'pf_limits']) feature(k),
        const SizedBox(height: 16),
        if (!c.isPro && !c.trialUsed) ...[
          FilledButton(
            onPressed: busy ? null : _trial,
            child: Text(context.tr('start_trial_n', {'n': pro.trialDays})),
          ),
          const SizedBox(height: 6),
          Text(context.tr('trial_note', {'n': pro.trialDays}), style: T.help, textAlign: TextAlign.center),
          const SizedBox(height: 24),
        ],
        SectionLabel(c.paidPro ? context.tr('pay_renew') : context.tr('pay_title')),
        const SizedBox(height: 8),
        Row(children: [
          periodOption('month', context.tr('pay_monthly'), context.tr('pay_per_month', {'p': _num.format(pro.priceMonth)}), null),
          const SizedBox(width: 8),
          periodOption('year', context.tr('pay_yearly'), context.tr('pay_per_year', {'p': _num.format(pro.priceYear)}),
              yearlySave > 0 ? context.tr('pay_save', {'n': yearlySave}) : null),
        ]),
        const SizedBox(height: 16),
        if (last != null && last.status == 'approved' && last.proUntil != null && c.paidPro) ...[
          InfoBanner(context.tr('pay_approved', {'d': _date.format(last.proUntil!)}), kind: BannerKind.ok),
          const SizedBox(height: 12),
        ],
        if (last != null && last.status == 'rejected') ...[
          InfoBanner(context.tr('pay_rejected', {'d': _date.format(last.createdAt), 'r': last.rejectReason}),
              kind: BannerKind.error),
          const SizedBox(height: 12),
        ],
        if (!s.connected)
          InfoBanner(context.tr('pay_demo'), kind: BannerKind.warn)
        else if (pending != null)
          InfoBanner(
              context.tr('pay_pending', {'p': _num.format(pending.amount), 'd': _date.format(pending.createdAt)}),
              kind: BannerKind.warn)
        else
          ...payForm(),
        if (info.whatsapp.isNotEmpty) ...[
          const SizedBox(height: 12),
          TextButton.icon(
            icon: const Icon(Icons.chat_outlined),
            label: Text(context.tr('pay_whatsapp')),
            onPressed: () => ExportService.whatsapp('${c.name} · Pro', phone: info.whatsapp),
          ),
        ],
      ]),
    );
  }
}
