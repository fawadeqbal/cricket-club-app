import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../config/env.dart';
import '../../data/app_state.dart';
import '../../data/supabase_repository.dart';
import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../more/backend_screen.dart';

class _LangToggle extends StatelessWidget {
  const _LangToggle();
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return TextButton(
      onPressed: () => s.setLang(s.isUrdu ? 'en' : 'ur'),
      style: TextButton.styleFrom(foregroundColor: Colors.white),
      child: Text(s.isUrdu ? 'English' : 'اردو'),
    );
  }
}

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: C.g700,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Align(alignment: AlignmentDirectional.centerEnd, child: _LangToggle()),
              const Spacer(),
              Container(
                width: 88,
                height: 88,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: Colors.white, borderRadius: BorderRadius.circular(24)),
                child: const Icon(Icons.sports_cricket, size: 48, color: C.g700),
              ),
              const SizedBox(height: 24),
              Text(context.tr('welcome_title'), style: T.grotesk(30, 700, Colors.white)),
              const SizedBox(height: 8),
              Text(context.tr('welcome_sub'), style: T.inter(16, 400, C.tabInactive)),
              const Spacer(),
              FilledButton(
                style: FilledButton.styleFrom(
                    backgroundColor: Colors.white, foregroundColor: C.g700),
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute(builder: (_) => const BackendScreen())),
                child: Text(context.tr('get_started')),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.transparent,
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white, width: 1.5)),
                onPressed: () => context.read<AppState>().startDemo(),
                child: Text(context.tr('try_demo')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});
  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final email = TextEditingController();
  final code = TextEditingController();
  bool sent = false, busy = false;
  String? err;

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await f();
    } catch (e) {
      err = e.toString().replaceFirst('Exception: ', '');
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('sign_in')), actions: const [_LangToggle()]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (!sent) ...[
          FieldBlock(
            label: context.tr('email'),
            child: TextField(
              controller: email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy
                ? null
                : () => _run(() async {
                      await SupabaseAuth.sendCode(email.text);
                      sent = true;
                    }),
            child: Text(context.tr('send_code')),
          ),
        ] else ...[
          Text(context.tr('enter_code', {'email': email.text}), style: T.sub),
          const SizedBox(height: 12),
          TextField(
            controller: code,
            keyboardType: TextInputType.number,
            maxLength: 10,
            textAlign: TextAlign.center,
            style: T.grotesk(28, 700, C.ink).copyWith(letterSpacing: 6),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: busy
                ? null
                : () {
                    final app = context.read<AppState>();
                    _run(() async {
                      await SupabaseAuth.verify(email.text, code.text);
                      await app.afterSignIn();
                    });
                  },
            child: Text(context.tr('verify')),
          ),
          TextButton(
            onPressed: () => setState(() => sent = false),
            child: Text(context.tr('back')),
          ),
        ],
        if (err != null) ...[
          const SizedBox(height: 12),
          Text(err!, style: T.err),
        ],
        if (!Env.fromBuild) ...[
          const SizedBox(height: 32),
          TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const BackendScreen())),
            child: Text(context.tr('backend')),
          ),
        ],
      ]),
    );
  }
}

class ChooseClubScreen extends StatefulWidget {
  const ChooseClubScreen({super.key});
  @override
  State<ChooseClubScreen> createState() => _ChooseClubScreenState();
}

class _ChooseClubScreenState extends State<ChooseClubScreen> {
  final name = TextEditingController();
  final city = TextEditingController();
  final owner = TextEditingController();
  final code = TextEditingController();
  final phone = TextEditingController();
  int mode = 0;
  bool busy = false;
  String? err;

  Future<void> _run(Future<void> Function() f) async {
    setState(() {
      busy = true;
      err = null;
    });
    try {
      await f();
    } catch (e) {
      err = '$e';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('app_name')), actions: [
        IconButton(onPressed: s.signOut, icon: const Icon(Icons.logout)),
      ]),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (s.myClubs.isNotEmpty) ...[
          ListGroup(children: [
            for (final c in s.myClubs)
              ListRow(
                leading: Avatar(c.$2.isEmpty ? '?' : c.$2.substring(0, 1).toUpperCase()),
                title: c.$2,
                subtitle: c.$3,
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _run(() => s.openClub(c.$1)),
              )
          ]),
          const SizedBox(height: 24),
        ],
        Segmented(
          options: [context.tr('create_club'), context.tr('join_club')],
          index: mode,
          onChanged: (i) => setState(() => mode = i),
        ),
        const SizedBox(height: 16),
        if (mode == 0) ...[
          FieldBlock(label: context.tr('club_name'), child: TextField(controller: name)),
          const SizedBox(height: 12),
          FieldBlock(label: context.tr('city'), child: TextField(controller: city)),
          const SizedBox(height: 12),
          FieldBlock(label: context.tr('your_name'), child: TextField(controller: owner)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy
                ? null
                : () => _run(() => s.createClub(name.text.trim(), city.text.trim(), owner.text.trim())),
            child: Text(context.tr('create_club')),
          ),
        ] else ...[
          FieldBlock(label: context.tr('invite_code'), child: TextField(controller: code)),
          const SizedBox(height: 12),
          FieldBlock(label: context.tr('your_name'), child: TextField(controller: owner)),
          const SizedBox(height: 12),
          FieldBlock(
              label: context.tr('phone'),
              child: TextField(controller: phone, keyboardType: TextInputType.phone)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy
                ? null
                : () => _run(() => s.joinClub(code.text, owner.text.trim(), phone.text.trim())),
            child: Text(context.tr('join')),
          ),
        ],
        if (err != null) ...[const SizedBox(height: 12), Text(err!, style: T.err)],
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
