import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../config/env.dart';
import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// Connect the app to a Supabase project, or to our own API, without
/// rebuilding the APK.
class BackendScreen extends StatefulWidget {
  const BackendScreen({super.key});
  @override
  State<BackendScreen> createState() => _BackendScreenState();
}

class _BackendScreenState extends State<BackendScreen> {
  final url = TextEditingController(text: Env.supabaseUrl);
  final key = TextEditingController(text: Env.supabaseAnonKey);
  final api = TextEditingController(text: Env.apiUrl);
  String? err, apiErr;

  Future<void> _useApi(bool on) async {
    final u = api.text.trim();
    if (on && !(u.startsWith('https://') || u.startsWith('http://'))) {
      setState(() => apiErr = 'Check the address (https://api.example.com).');
      return;
    }
    await context.read<AppState>().saveApiBackend(u, use: on);
    if (!mounted) return;
    await _restartDialog();
  }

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

  Future<void> _restartDialog() => showAppDialog<void>(
        context,
        dismissible: false,
        icon: Icons.check_circle_outline,
        title: context.tr('backend'),
        body: 'Saved. Close and reopen the app to apply.',
        actions: [DialogAction(context.tr('close'), onPressed: () => SystemNavigator.pop())],
      );

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('backend'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        AppCard(
          child: Row(children: [
            Icon(Env.hasServer ? Icons.cloud_done : Icons.phone_android, color: C.g700),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                Env.hasServer ? Env.serverLabel : context.tr('backend_local'),
                style: T.title,
              ),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        // The new server (our own API). Supabase stays the default until the
        // switch; this lets one phone try the new one first.
        Text('New server (API)', style: T.title),
        const SizedBox(height: 8),
        FieldBlock(
          label: context.tr('url'),
          child: TextField(
            controller: api,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(hintText: 'https://api.example.com'),
          ),
        ),
        if (apiErr != null) ...[const SizedBox(height: 8), Text(apiErr!, style: T.err)],
        const SizedBox(height: 12),
        if (Env.useApi)
          OutlinedButton(onPressed: () => _useApi(false), child: const Text('Go back to Supabase'))
        else
          FilledButton(onPressed: () => _useApi(true), child: const Text('Use the new server')),
        const SizedBox(height: 24),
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
