import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide Snapshot;

import '../config/env.dart';
import '../data/supabase_repository.dart';
import '../screens/more/backend_screen.dart';
import '../data/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/tokens.dart';
import '../widgets/ds.dart';
import '../models/models.dart' show PayInfo;
import 'admin_models.dart';
import 'admin_pages.dart';
import 'admin_repository.dart';

/// SaaS admin panel (web). Build with:
///   flutter build web -t lib/admin/admin_main.dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(MultiProvider(providers: [
    ChangeNotifierProvider(create: (_) => AppState()), // for shared screens (backend settings)
    ChangeNotifierProvider(create: (_) => AdminState()..init()),
  ], child: const AdminApp()));
}

enum AdminStage { loading, signIn, denied, ready, error }

class AdminState extends ChangeNotifier {
  AdminStage stage = AdminStage.loading;
  String? error;
  late AdminRepository repo;
  List<AdminClub> clubs = [];
  List<PlanDef> plans = [];
  List<BillingEvent> billing = [];
  List<Announcement> announcements = [];
  List<AuditRow> audit = [];
  SiteSettings? site;
  List<AdminPayment> payments = [];
  PayInfo payInfo = const PayInfo();
  int get paymentsToCheck => payments.where((p) => p.pending).length;

  Future<void> init() async {
    try {
      await Env.load();
      if (Env.hasSupabase) {
        await Supabase.initialize(url: Env.supabaseUrl, publishableKey: Env.supabaseAnonKey);
        // A sign-in link from the email lands back here and signs in on its own.
        Supabase.instance.client.auth.onAuthStateChange.listen((e) {
          if (e.event == AuthChangeEvent.signedIn && stage == AdminStage.signIn) afterSignIn();
        });
        if (SupabaseAuth.user == null) {
          stage = AdminStage.signIn;
          notifyListeners();
          return;
        }
        await afterSignIn();
      } else {
        repo = DemoAdminRepository();
        await reload();
      }
    } catch (e) {
      error = '$e';
      stage = AdminStage.error;
      notifyListeners();
    }
  }

  Future<void> afterSignIn() async {
    if (!await SupabaseAdminRepository.isAdmin()) {
      stage = AdminStage.denied;
      notifyListeners();
      return;
    }
    repo = SupabaseAdminRepository();
    await reload();
  }

  Future<void> reload() async {
    final r = await Future.wait([repo.clubs(), repo.plans(), repo.billing(), repo.announcements(), repo.audit()]);
    clubs = r[0] as List<AdminClub>;
    plans = r[1] as List<PlanDef>;
    billing = r[2] as List<BillingEvent>;
    announcements = r[3] as List<Announcement>;
    audit = r[4] as List<AuditRow>;
    try {
      site = await repo.siteSettings();
    } catch (_) {
      site = SiteSettings.missing();
    }
    try {
      payments = await repo.payments();
      payInfo = await repo.payInfo();
    } catch (_) {
      // Migration 20261225000000_pro_plans.sql not run yet.
      payments = [];
    }
    stage = AdminStage.ready;
    notifyListeners();
  }

  Future<void> run(Future<void> Function(AdminRepository r) f) async {
    await f(repo);
    await reload();
  }

  Future<void> signOut() async {
    await SupabaseAuth.signOut();
    stage = AdminStage.signIn;
    notifyListeners();
  }

  int get proPrice => plans.where((p) => p.id == 'pro').firstOrNull?.priceMonth ?? 999;
}

class AdminApp extends StatelessWidget {
  const AdminApp({super.key});
  @override
  Widget build(BuildContext context) {
    final s = context.watch<AdminState>();
    return MaterialApp(
      title: 'Cricket Club Manager · Admin',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      home: switch (s.stage) {
        AdminStage.loading => const Scaffold(body: Center(child: CircularProgressIndicator(color: C.g700))),
        AdminStage.signIn => const _AdminSignIn(),
        AdminStage.denied => _Message(
            title: 'No admin access',
            body: 'This account is not a platform admin. Add it to the platform_admins table in Supabase.',
            action: FilledButton(onPressed: s.signOut, child: const Text('Sign out')),
          ),
        AdminStage.error => _Message(
            title: 'Something went wrong',
            body: s.error ?? '',
            action: FilledButton(onPressed: s.init, child: const Text('Retry')),
          ),
        AdminStage.ready => const AdminShell(),
      },
    );
  }
}

class _Message extends StatelessWidget {
  final String title, body;
  final Widget action;
  const _Message({required this.title, required this.body, required this.action});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: EmptyState(icon: Icons.lock_outline, title: title, subtitle: body, action: action),
          ),
        ),
      );
}

class _AdminSignIn extends StatefulWidget {
  const _AdminSignIn();
  @override
  State<_AdminSignIn> createState() => _AdminSignInState();
}

class _AdminSignInState extends State<_AdminSignIn> {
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
      err = '$e';
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final admin = context.read<AdminState>();
    return Scaffold(
      backgroundColor: C.g700,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: AppCard(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const IconCircle(Icons.admin_panel_settings_outlined),
                const SizedBox(width: 12),
                Text('Admin sign in', style: T.h2),
              ]),
              const SizedBox(height: 16),
              if (!sent) ...[
                FieldBlock(label: 'Email', child: TextField(controller: email)),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: busy ? null : () => _run(() async {
                        await SupabaseAuth.sendCode(email.text);
                        sent = true;
                      }),
                  child: const Text('Send code'),
                ),
              ] else ...[
                Text('Enter the code sent to ${email.text}', style: T.sub),
                const SizedBox(height: 8),
                TextField(controller: code, keyboardType: TextInputType.number),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: busy ? null : () => _run(() async {
                        await SupabaseAuth.verify(email.text, code.text);
                        await admin.afterSignIn();
                      }),
                  child: const Text('Verify'),
                ),
              ],
              if (err != null) ...[const SizedBox(height: 8), Text(err!, style: T.err)],
              if (!Env.fromBuild)
                TextButton(
                  onPressed: () =>
                      Navigator.push(context, MaterialPageRoute(builder: (_) => const BackendScreen())),
                  child: const Text('Backend settings'),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}
