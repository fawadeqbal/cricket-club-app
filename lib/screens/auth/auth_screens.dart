import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthException;
import 'package:url_launcher/url_launcher.dart';

import '../../config/env.dart';
import '../../data/app_state.dart';
import '../../data/api/api_client.dart';
import '../../data/backend.dart';
import '../../l10n/strings.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../more/backend_screen.dart';

/// How many digits the emailed sign-in code has (Supabase's default).
const kCodeLength = 6;

/// Seconds before another code can be asked for (Supabase allows one a minute).
const kResendWait = 60;

class _LangToggle extends StatelessWidget {
  final Color color;
  const _LangToggle({this.color = Colors.white});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return TextButton.icon(
      onPressed: () => s.setLang(s.isUrdu ? 'en' : 'ur'),
      style: TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(48, 40),
        shape: const StadiumBorder(),
        side: color == Colors.white ? const BorderSide(color: Color(0x59FFFFFF)) : null,
      ),
      icon: const Icon(Icons.language, size: 18),
      label: Text(s.isUrdu ? 'English' : 'اردو'),
    );
  }
}

/// Friendly words for what went wrong while signing in.
String authError(BuildContext context, Object e) {
  if (e is AuthException) {
    final code = e.code ?? '';
    if (code == 'otp_expired' || code == 'invalid_credentials' || e.message.toLowerCase().contains('token')) {
      return context.trr('code_wrong');
    }
    if (e.statusCode == '429' || code.contains('rate_limit')) return context.trr('too_many_codes');
    if (code == 'email_address_invalid' || code == 'validation_failed') return context.trr('email_bad');
    return e.message;
  }
  if (e is ApiException) {
    if (e.status == 429) return context.trr('too_many_codes');
    if (e.code == 'OTP_INVALID' || e.code == 'INVALID_CREDENTIALS') return context.trr('code_wrong');
    if (e.code == 'VALIDATION_FAILED') return context.trr('email_bad');
    return e.message;
  }
  final t = '$e';
  if (t.contains('SocketException') || t.contains('ClientException') || t.contains('Failed host lookup')) {
    return context.trr('no_internet');
  }
  return t.replaceFirst('Exception: ', '');
}

bool looksLikeEmail(String v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]{2,}$').hasMatch(v.trim());

// ------------------------------------------------------------------ welcome

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    return Scaffold(
      backgroundColor: C.g700,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: box.maxHeight - 36),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Align(alignment: AlignmentDirectional.centerEnd, child: _LangToggle()),
                    const Spacer(),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        width: 88,
                        height: 88,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                            color: Colors.white, borderRadius: BorderRadius.circular(24)),
                        child: const Icon(Icons.sports_cricket, size: 50, color: C.g700),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text(context.tr('welcome_title'),
                        style: T.grotesk(34, 700, Colors.white).copyWith(height: s.isUrdu ? 1.7 : 1.12)),
                    const SizedBox(height: 12),
                    Text(context.tr('welcome_sub'),
                        style: T.inter(16, 400, C.tabInactive).copyWith(height: 1.5)),
                    const SizedBox(height: 24),
                    for (final k in const ['feat_money', 'feat_live', 'feat_tourn'])
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Row(children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: const BoxDecoration(color: C.g600, shape: BoxShape.circle),
                            child: const Icon(Icons.check, size: 18, color: Colors.white),
                          ),
                          const SizedBox(width: 12),
                          Expanded(child: Text(context.tr(k), style: T.inter(15, 500, Colors.white))),
                        ]),
                      ),
                    const Spacer(),
                    if (s.signedOutElsewhere) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(12)),
                        child: Row(children: [
                          const Icon(Icons.logout, color: C.gold, size: 20),
                          const SizedBox(width: 10),
                          Expanded(child: Text(context.tr('sec_signed_out_elsewhere'), style: T.inter(14, 500, Colors.white))),
                        ]),
                      ),
                    ],
                    const SizedBox(height: 24),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: C.g700,
                        minimumSize: const Size.fromHeight(52),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        textStyle: T.inter(16, 700),
                      ),
                      onPressed: () => s.supabaseReady
                          ? s.goSignIn()
                          : Navigator.of(context)
                              .push(MaterialPageRoute(builder: (_) => const BackendScreen())),
                      child: Text(context.tr('sign_in_or_create')),
                    ),
                    const SizedBox(height: 14),
                    InkWell(
                      onTap: () => launchUrl(Uri.parse('${Env.publicUrl}privacy/'),
                          mode: LaunchMode.externalApplication),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          context.tr('privacy_agree'),
                          textAlign: TextAlign.center,
                          style: T.inter(12, 400, C.tabInactive).copyWith(
                              decoration: TextDecoration.underline,
                              decorationColor: C.tabInactive),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ shared pieces

/// Back button, "Step n of 3" and the language switch, with the step bar under.
class _StepHeader extends StatelessWidget {
  final int step;
  final VoidCallback? onBack;
  final Widget? trailing;
  const _StepHeader({required this.step, this.onBack, this.trailing});

  @override
  Widget build(BuildContext context) => Column(children: [
        SizedBox(
          height: 56,
          child: Row(children: [
            if (onBack != null)
              IconButton(
                onPressed: onBack,
                tooltip: context.tr('back'),
                icon: const BackButtonIcon(),
              )
            else
              const SizedBox(width: 20),
            Expanded(
              child: Text(context.tr('step_of', {'a': step, 'b': 3}),
                  textAlign: onBack != null ? TextAlign.center : TextAlign.start,
                  style: T.inter(13, 600, C.muted)),
            ),
            trailing ?? const _LangToggle(color: C.g700),
            const SizedBox(width: 8),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: StepBar(steps: 3, current: step - 1),
        ),
      ]);
}

class _Heading extends StatelessWidget {
  final String title;
  final Widget sub;
  const _Heading(this.title, this.sub);
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: T.grotesk(28, 700, C.ink)
                  .copyWith(height: context.watch<AppState>().isUrdu ? 1.7 : 1.15)),
          const SizedBox(height: 8),
          DefaultTextStyle(style: T.inter(15, 400, C.muted).copyWith(height: 1.5), child: sub),
        ],
      );
}

class _ErrorNote extends StatelessWidget {
  final String text;
  const _ErrorNote(this.text);
  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: C.overBg, borderRadius: BorderRadius.circular(10)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.error_outline, size: 20, color: Color(0xFF8E1B1B)),
            const SizedBox(width: 10),
            Expanded(
                child: Text(text, style: T.inter(14, 500, const Color(0xFF8E1B1B)).copyWith(height: 1.45))),
          ]),
        ),
      );
}

ButtonStyle _bigButton() => FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(52),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: T.inter(16, 700),
    );

Widget _spinner() => const SizedBox(
    width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white));

// ------------------------------------------------------------------ email and code

/// Step 1 (email) and step 2 (the emailed code) in one screen, so the
/// typed email and the resend timer survive going back and forth.
class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final email = TextEditingController();
  final code = TextEditingController();
  final codeFocus = FocusNode();
  bool sent = false, busy = false, wrong = false;
  String? err;
  int wait = 0;
  Timer? _tick;

  @override
  void dispose() {
    _tick?.cancel();
    email.dispose();
    code.dispose();
    codeFocus.dispose();
    super.dispose();
  }

  void _startTimer() {
    _tick?.cancel();
    wait = kResendWait;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => wait--);
      if (wait <= 0) t.cancel();
    });
  }

  Future<void> _send({bool again = false}) async {
    FocusScope.of(context).unfocus();
    if (!looksLikeEmail(email.text)) {
      setState(() => err = context.trr('email_bad'));
      return;
    }
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await Auth.sendCode(email.text);
      unawaited(Auth.noteCode(email.text, wrong: false));
      if (!mounted) return;
      code.clear();
      setState(() {
        sent = true;
        wrong = false;
      });
      _startTimer();
      if (again) toast(context, context.trr('code_resent'));
      WidgetsBinding.instance.addPostFrameCallback((_) => codeFocus.requestFocus());
    } catch (e) {
      if (mounted) setState(() => err = authError(context, e));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _verify() async {
    if (busy || code.text.length < kCodeLength) return;
    final app = context.read<AppState>();
    setState(() {
      busy = true;
      err = null;
      wrong = false;
    });
    try {
      await Auth.verify(email.text, code.text);
      await app.afterSignIn();
    } catch (e) {
      if (!mounted) return;
      final msg = authError(context, e);
      if (msg == context.trr('code_wrong')) unawaited(Auth.noteCode(email.text, wrong: true));
      setState(() {
        err = msg;
        wrong = msg == context.trr('code_wrong');
      });
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final digits = (d?.text ?? '').replaceAll(RegExp(r'\D'), '');
    if (digits.length < kCodeLength) return;
    code.text = digits.substring(0, kCodeLength);
    setState(() => wrong = false);
    _verify();
  }

  void _back() {
    if (sent) {
      setState(() {
        sent = false;
        err = null;
        wrong = false;
      });
    } else {
      context.read<AppState>().goWelcome();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        backgroundColor: C.ground,
        body: SafeArea(
          child: Column(children: [
            _StepHeader(
              step: sent ? 2 : 1,
              onBack: busy ? null : _back,
              trailing: sent ? const SizedBox(width: 40) : null,
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: sent ? _codeStep(context) : _emailStep(context),
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _emailStep(BuildContext context) => AutofillGroup(
        key: const ValueKey('email'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _Heading(context.tr('email_title'), Text(context.tr('email_sub'))),
          const SizedBox(height: 24),
          FieldBlock(
            label: context.tr('email'),
            child: TextField(
              controller: email,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.send,
              autocorrect: false,
              enableSuggestions: false,
              autofillHints: const [AutofillHints.email],
              onSubmitted: (_) => _send(),
              onChanged: (_) {
                if (err != null) setState(() => err = null);
              },
              style: T.inter(16, 400, C.ink),
              decoration: const InputDecoration(
                hintText: 'name@gmail.com',
                prefixIcon: Icon(Icons.mail_outline, color: C.muted),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(context.tr('email_help'), style: T.help),
          if (err != null) ...[const SizedBox(height: 16), _ErrorNote(err!)],
          const SizedBox(height: 24),
          FilledButton(
            style: _bigButton(),
            onPressed: busy ? null : _send,
            child: busy ? _spinner() : Text(context.tr('send_code')),
          ),
          const SizedBox(height: 32),
          Text(context.tr('new_here'), textAlign: TextAlign.center, style: T.inter(13, 400, C.muted)),
          if (!Env.fromBuild) ...[
            const SizedBox(height: 16),
            TextButton(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute(builder: (_) => const BackendScreen())),
              child: Text(context.tr('backend')),
            ),
          ],
        ]),
      );

  Widget _codeStep(BuildContext context) {
    final m = wait ~/ 60, sec = (wait % 60).toString().padLeft(2, '0');
    return Column(
      key: const ValueKey('code'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Heading(
          context.tr('code_title'),
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text(context.tr('code_sent_to', {'email': email.text.trim()})),
            const SizedBox(width: 4),
            InkWell(
              onTap: busy ? null : _back,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(context.tr('change'), style: T.inter(15, 700, C.g700)),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 24),
        CodeBoxes(
          controller: code,
          focusNode: codeFocus,
          error: wrong,
          enabled: !busy,
          label: context.tr('code_label'),
          onChanged: (_) {
            if (wrong || err != null) {
              setState(() {
                wrong = false;
                err = null;
              });
            }
          },
          onCompleted: _verify,
        ),
        const SizedBox(height: 16),
        if (err != null) ...[_ErrorNote(err!), const SizedBox(height: 8)],
        Row(children: [
          Expanded(
            child: wait > 0
                ? Text(context.tr('resend_in', {'t': '$m:$sec'}), style: T.inter(14, 500, C.muted))
                : Row(children: [
                    Text(context.tr('resend_q'), style: T.inter(14, 400, C.muted)),
                    TextButton(
                      onPressed: busy ? null : () => _send(again: true),
                      child: Text(context.tr('resend'), style: T.inter(14, 700, C.g700)),
                    ),
                  ]),
          ),
          OutlinedButton.icon(
            onPressed: busy ? null : _paste,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const StadiumBorder(),
              side: const BorderSide(color: C.line),
              backgroundColor: Colors.white,
              foregroundColor: C.g700,
            ),
            icon: const Icon(Icons.content_paste, size: 16),
            label: Text(context.tr('paste'), style: T.inter(13, 600, C.g700)),
          ),
        ]),
        const SizedBox(height: 20),
        FilledButton(
          style: _bigButton(),
          onPressed: busy || code.text.length < kCodeLength ? null : _verify,
          child: busy ? _spinner() : Text(context.tr(wrong ? 'retry' : 'verify')),
        ),
        const SizedBox(height: 32),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(color: C.g50, borderRadius: BorderRadius.circular(12)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.info_outline, size: 20, color: C.g700),
            const SizedBox(width: 10),
            Expanded(
                child: Text(context.tr('code_tip'), style: T.inter(13, 400, C.g900).copyWith(height: 1.5))),
          ]),
        ),
      ],
    );
  }
}

/// Six boxes, one digit each, over a single hidden text field so the phone's
/// keyboard, paste and SMS/email code autofill all work as normal.
class CodeBoxes extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool error, enabled;
  final String label;
  final ValueChanged<String>? onChanged;
  final VoidCallback onCompleted;
  const CodeBoxes({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.onCompleted,
    required this.label,
    this.error = false,
    this.enabled = true,
    this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        height: 60,
        child: Stack(children: [
          ListenableBuilder(
            listenable: Listenable.merge([controller, focusNode]),
            builder: (context, _) {
              final t = controller.text;
              return Row(children: [
                for (var i = 0; i < kCodeLength; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  Expanded(child: _box(i < t.length ? t[i] : '', focusNode.hasFocus && i == t.length)),
                ],
              ]);
            },
          ),
          Positioned.fill(
            child: Opacity(
              opacity: 0,
              child: TextField(
                controller: controller,
                focusNode: focusNode,
                enabled: enabled,
                keyboardType: TextInputType.number,
                autofillHints: const [AutofillHints.oneTimeCode],
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(kCodeLength),
                ],
                showCursor: false,
                enableInteractiveSelection: false,
                decoration: InputDecoration(
                  labelText: label,
                  border: InputBorder.none,
                  filled: false,
                  counterText: '',
                ),
                onChanged: (v) {
                  onChanged?.call(v);
                  if (v.length == kCodeLength) onCompleted();
                },
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _box(String ch, bool active) {
    final border = error
        ? Border.all(color: C.danger, width: 2)
        : active
            ? Border.all(color: C.g700, width: 2)
            : Border.all(color: C.inputBorder, width: ch.isEmpty ? 1.5 : 2);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: error ? const Color(0xFFFDF3F2) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: border,
        boxShadow: active && !error
            ? const [BoxShadow(color: Color(0x26157A5C), spreadRadius: 4)]
            : null,
      ),
      child: ch.isEmpty && active
          ? Container(width: 2, height: 26, color: C.g700)
          : Text(ch, style: T.grotesk(28, 700, C.ink)),
    );
  }
}

// ------------------------------------------------------------------ choose club

class ChooseClubScreen extends StatefulWidget {
  const ChooseClubScreen({super.key});
  @override
  State<ChooseClubScreen> createState() => _ChooseClubScreenState();
}

class _ChooseClubScreenState extends State<ChooseClubScreen> {
  final code = TextEditingController();
  bool busy = false;
  String? err;

  @override
  void dispose() {
    code.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await f();
    } catch (e) {
      if (mounted) err = authError(context, e);
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _join() async {
    final c = code.text.trim();
    if (c.isEmpty) return;
    final s = context.read<AppState>();
    final r = await showAppSheet<(String, String)>(
      context,
      _DetailsSheet(
        title: context.trr('join_details'),
        fields: [context.trr('your_name'), context.trr('phone')],
        button: context.trr('join'),
      ),
    );
    if (r == null) return;
    await _run(() => s.joinClub(c, r.$1, r.$2));
  }

  Future<void> _create() async {
    final s = context.read<AppState>();
    final r = await showAppSheet<_NewClub>(
      context,
      _CreateSheet(inviteCode: s.pendingInviteCode),
    );
    if (r == null || !mounted) return;
    if (r.join != null) {
      // A join code typed in the invite box: join that club instead.
      code.text = r.join!;
      return _join();
    }
    if (r.promo.isNotEmpty) await s.savePromo(r.promo);
    String? note;
    await _run(() async {
      note = await s.createClub(r.name, r.city, r.owner, inviteCode: r.invite);
    });
    if (r.invite.isNotEmpty) s.setPendingInviteCode('');
    if (note != null && mounted) {
      toast(context, context.trr('su_invite_later', {'e': note!}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final mail = s.supabaseReady ? Auth.email ?? '' : '';
    return Scaffold(
      backgroundColor: C.ground,
      body: SafeArea(
        child: Column(children: [
          _StepHeader(
            step: 3,
            trailing: TextButton.icon(
              onPressed: busy ? null : s.signOut,
              icon: const Icon(Icons.logout, size: 18),
              label: Text(context.tr('sign_out')),
            ),
          ),
          Expanded(
            child: ListView(padding: const EdgeInsets.fromLTRB(24, 28, 24, 24), children: [
              _Heading(
                context.tr('choose_club'),
                Text(context.tr('signed_in_as', {'email': mail})),
              ),
              if (s.pendingInviteCode.isNotEmpty) ...[
                const SizedBox(height: 16),
                AppCard(
                  color: C.dueCardBg,
                  borderColor: C.dueCardLine,
                  padding: const EdgeInsets.all(12),
                  onTap: busy ? null : _create,
                  child: Row(children: [
                    const Icon(Icons.card_giftcard_rounded, color: C.dueFg, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(context.tr('su_link_banner', {'c': s.pendingInviteCode}),
                          style: T.inter(13, 500, C.dueFg)),
                    ),
                    const Icon(Icons.chevron_right, color: C.dueFg),
                  ]),
                ),
              ],
              if (busy) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
              if (err != null) ...[const SizedBox(height: 16), _ErrorNote(err!)],
              if (s.myClubs.isNotEmpty) ...[
                const SizedBox(height: 20),
                SectionLabel(context.tr('your_clubs')),
                const SizedBox(height: 8),
                ListGroup(children: [
                  for (final c in s.myClubs)
                    ListRow(
                      leading: Avatar(
                        c.$2.isEmpty ? '?' : c.$2.substring(0, 1).toUpperCase(),
                        bg: C.g700,
                        fg: Colors.white,
                        size: 44,
                      ),
                      title: c.$2,
                      subtitle: translate(s.lang, 'role_${c.$3}') == 'role_${c.$3}'
                          ? c.$3
                          : translate(s.lang, 'role_${c.$3}'),
                      trailing: const Icon(Icons.chevron_right, color: C.muted),
                      onTap: busy ? null : () => _run(() => s.openClub(c.$1)),
                    ),
                ]),
              ],
              const SizedBox(height: 20),
              SectionLabel(context.tr('add_club')),
              const SizedBox(height: 8),
              AppCard(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    const _SquareIcon(Icons.group_add_outlined),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(context.tr('join_club'), style: T.inter(16, 700, C.ink)),
                        Text(context.tr('join_ask_owner'), style: T.sub),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: code,
                        textCapitalization: TextCapitalization.characters,
                        textInputAction: TextInputAction.go,
                        onSubmitted: (_) => _join(),
                        style: T.grotesk(16, 600, C.ink).copyWith(letterSpacing: 1.2),
                        decoration: InputDecoration(hintText: context.tr('invite_code')),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: busy ? null : _join,
                      child: Text(context.tr('join')),
                    ),
                  ]),
                ]),
              ),
              const SizedBox(height: 8),
              ListGroup(children: [
                ListRow(
                  leading: const _SquareIcon(Icons.add),
                  title: context.tr('create_new_club'),
                  titleStyle: T.inter(16, 700, C.ink),
                  subtitle: context.tr('you_owner'),
                  trailing: const Icon(Icons.chevron_right, color: C.muted),
                  onTap: busy ? null : _create,
                ),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _SquareIcon extends StatelessWidget {
  final IconData icon;
  const _SquareIcon(this.icon);
  @override
  Widget build(BuildContext context) => Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(color: C.g100, borderRadius: BorderRadius.circular(12)),
        child: Icon(icon, color: C.g700, size: 22),
      );
}

/// Name and phone for joining a club.
class _DetailsSheet extends StatefulWidget {
  final String title, button;
  final List<String> fields;
  const _DetailsSheet({required this.title, required this.fields, required this.button});
  @override
  State<_DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<_DetailsSheet> {
  final name = TextEditingController();
  final phone = TextEditingController();

  @override
  void dispose() {
    name.dispose();
    phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.title, style: T.h2),
          const SizedBox(height: 16),
          FieldBlock(
            label: widget.fields[0],
            child: TextField(
                controller: name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                autofillHints: const [AutofillHints.name]),
          ),
          const SizedBox(height: 12),
          FieldBlock(
            label: widget.fields[1],
            child: TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                autofillHints: const [AutofillHints.telephoneNumber]),
          ),
          const SizedBox(height: 20),
          ListenableBuilder(
            listenable: name,
            builder: (context, _) => FilledButton(
              style: _bigButton(),
              onPressed: name.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(context, (name.text.trim(), phone.text.trim())),
              child: Text(widget.button),
            ),
          ),
        ]),
      );
}

/// What the Create club sheet returns.
class _NewClub {
  final String name, city, owner;

  /// An invite code from another club (checked), a promo code to keep for
  /// checkout, or a club join code typed by mistake (join that club).
  final String invite, promo;
  final String? join;
  const _NewClub(this.name, this.city, this.owner, {this.invite = '', this.promo = '', this.join});
}

/// Club name, city and the owner's name for a new club, and an optional
/// invite code from the club that invited them. The code is checked when
/// Apply is tapped, before the club is made, and the club can always be
/// made without it.
class _CreateSheet extends StatefulWidget {
  final String inviteCode;
  const _CreateSheet({this.inviteCode = ''});
  @override
  State<_CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<_CreateSheet> {
  final c = [TextEditingController(), TextEditingController(), TextEditingController()];
  final codeText = TextEditingController();
  bool codeOpen = false, checking = false;
  SignupCode? found;
  String? codeError;

  @override
  void initState() {
    super.initState();
    if (widget.inviteCode.isNotEmpty) {
      codeOpen = true;
      codeText.text = widget.inviteCode;
      WidgetsBinding.instance.addPostFrameCallback((_) => _check());
    }
  }

  @override
  void dispose() {
    for (final x in c) {
      x.dispose();
    }
    codeText.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final v = codeText.text.trim();
    if (v.isEmpty) return;
    setState(() {
      checking = true;
      codeError = null;
      found = null;
    });
    try {
      final r = await context.read<AppState>().checkSignupCode(v);
      if (mounted) setState(() => found = r);
    } catch (e) {
      if (!mounted) return;
      final text = e is CodeError ? e.message : context.trr('su_code_offline');
      setState(() => codeError = text);
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = (d?.text ?? '').replaceAll(RegExp(r'\s'), '').toUpperCase();
    if (t.isEmpty) return;
    codeText.text = t.length > 20 ? t.substring(0, 20) : t;
    await _check();
  }

  Future<void> _done() async {
    // A code typed but not checked yet: check it first, and stay here if it
    // needs a look (a join code, or a reason it doesn't work).
    if (codeOpen && codeText.text.trim().isNotEmpty && found == null && codeError == null) {
      await _check();
      if (!mounted || found == null || found!.join) return;
    }
    final f = found;
    final v = [for (final x in c) x.text.trim()];
    Navigator.pop(
      context,
      _NewClub(v[0], v[1], v[2],
          invite: f != null && f.referral ? f.code : '', promo: f != null && f.promo ? f.code : ''),
    );
  }

  Widget _result() {
    final f = found;
    if (codeError != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(codeError!, style: T.inter(12.5, 500, C.danger)),
      );
    }
    if (f == null) return const SizedBox.shrink();
    if (f.join) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(context.tr('su_is_join'), style: T.inter(12.5, 500, C.danger)),
          const SizedBox(height: 6),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, _NewClub('', '', '', join: f.code)),
            child: Text(context.tr('su_join_instead', {'c': f.club})),
          ),
        ]),
      );
    }
    final (title, body, ok) = f.referral
        ? (context.tr('su_invited_by', {'c': f.club}), context.tr('su_invite_saved', {'p': f.discountPct}), true)
        : (context.tr('su_is_promo', {'c': f.code}), context.tr('su_promo_saved'), false);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: ok ? C.paidBg : C.dueCardBg,
          border: ok ? null : Border.all(color: C.dueCardLine),
          borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: T.inter(13, 700, ok ? C.paidFg : C.dueFg)),
        Text(body, style: T.inter(12.5, 400, ok ? C.paidFg : C.dueFg)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final labels = [context.trr('club_name'), context.trr('city'), context.trr('your_name')];
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.trr('create_new_club'), style: T.h2),
        const SizedBox(height: 16),
        for (var i = 0; i < 3; i++) ...[
          FieldBlock(
            label: labels[i],
            child: TextField(
              controller: c[i],
              autofocus: i == 0 && widget.inviteCode.isEmpty,
              textCapitalization: TextCapitalization.words,
              textInputAction: i < 2 ? TextInputAction.next : TextInputAction.done,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (!codeOpen)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: () => setState(() => codeOpen = true),
              icon: const Icon(Icons.card_giftcard_rounded, size: 18),
              label: Text(context.tr('su_have_invite')),
            ),
          )
        else ...[
          FieldBlock(
            label: context.tr('su_invite_label'),
            child: Row(children: [
              Expanded(
                child: TextField(
                  controller: codeText,
                  autofocus: widget.inviteCode.isEmpty,
                  textCapitalization: TextCapitalization.characters,
                  textInputAction: TextInputAction.go,
                  onChanged: (_) {
                    if (found != null || codeError != null) {
                      setState(() {
                        found = null;
                        codeError = null;
                      });
                    }
                  },
                  onSubmitted: (_) => _check(),
                  style: T.grotesk(16, 600, C.ink).copyWith(letterSpacing: 1.2),
                  decoration: InputDecoration(
                    hintText: context.tr('su_invite_hint'),
                    suffixIcon: found != null && found!.referral
                        ? const Icon(Icons.check_circle, color: C.success)
                        : IconButton(
                            tooltip: context.tr('su_paste'),
                            icon: const Icon(Icons.content_paste_rounded),
                            onPressed: checking ? null : _paste,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: checking ? null : _check,
                child: checking
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Text(context.tr('code_apply')),
              ),
            ]),
          ),
          _result(),
        ],
        const SizedBox(height: 16),
        ListenableBuilder(
          listenable: Listenable.merge([...c, codeText]),
          builder: (context, _) => FilledButton(
            style: _bigButton(),
            onPressed: c[0].text.trim().isEmpty || c[2].text.trim().isEmpty || checking ? null : _done,
            child: Text(context.trr('create_club')),
          ),
        ),
      ]),
    );
  }
}

class ErrorScreen extends StatelessWidget {
  final String message;
  const ErrorScreen({super.key, required this.message});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: EmptyState(
              icon: Icons.error_outline,
              title: context.tr('error'),
              subtitle: message,
              action: Column(children: [
                FilledButton(
                  onPressed: () => context.read<AppState>().init(),
                  child: Text(context.tr('retry')),
                ),
                if (!Env.fromBuild)
                  TextButton(
                    onPressed: () => Navigator.of(context)
                        .push(MaterialPageRoute(builder: (_) => const BackendScreen())),
                    child: Text(context.tr('backend')),
                  ),
              ]),
            ),
          ),
        ),
      );
}
