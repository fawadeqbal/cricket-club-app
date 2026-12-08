import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/env.dart';
import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// Connect the app to a Supabase project without rebuilding the APK.
class BackendScreen extends StatefulWidget {
  const BackendScreen({super.key});
  @override
  State<BackendScreen> createState() => _BackendScreenState();
}

class _BackendScreenState extends State<BackendScreen> {
  final url = TextEditingController(text: Env.supabaseUrl);
  final key = TextEditingController(text: Env.supabaseAnonKey);
  String? err;

  Future<void> _connect() async {
    final u = url.text.trim();
    if (!u.startsWith('https://') || key.text.trim().length < 20) {
      setState(() => err = 'Check the URL (https://…supabase.co) and the anon key.');
      return;
    }
    await context.read<AppState>().saveBackend(u, key.text);
    if (!mounted) return;
    await _restartDialog();
  }

  Future<void> _restartDialog() => showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => AlertDialog(
          title: Text(context.tr('backend')),
          content: const Text('Saved. Close and reopen the app to apply.'),
          actions: [
            FilledButton(
              onPressed: () => SystemNavigator.pop(),
              child: Text(context.tr('close')),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('backend'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Row(children: [
            Icon(Env.hasSupabase ? Icons.cloud_done : Icons.phone_android, color: C.g700),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                Env.hasSupabase ? Env.supabaseUrl : context.tr('backend_local'),
                style: T.title,
              ),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        if (Env.fromBuild)
          Text(context.tr('backend_build'), style: T.sub)
        else ...[
          Text(context.tr('backend_help'), style: T.sub),
          const SizedBox(height: 16),
          FieldBlock(
            label: context.tr('url'),
            child: TextField(
              controller: url,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://xxxx.supabase.co'),
            ),
          ),
          const SizedBox(height: 12),
          FieldBlock(
            label: context.tr('anon_key'),
            child: TextField(controller: key, maxLines: 3, minLines: 1),
          ),
          if (err != null) ...[const SizedBox(height: 8), Text(err!, style: T.err)],
          const SizedBox(height: 16),
          FilledButton(onPressed: _connect, child: Text(context.tr('connect'))),
          if (Env.hasSupabase) ...[
            const SizedBox(height: 8),
            TextButton(
              onPressed: () async {
                await s.clearBackend();
                if (mounted) await _restartDialog();
              },
              child: Text(context.tr('disconnect')),
            ),
          ],
        ],
      ]),
    );
  }
}
