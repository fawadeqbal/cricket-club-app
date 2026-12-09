import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/app_state.dart';
import '../../data/repository.dart';
import '../../l10n/strings.dart';
import '../../live/club_live.dart';
import '../../live/live_stream.dart';
import '../../public/share_sheet.dart' show QrPainter;
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../matches/live_destinations.dart' show audienceLabel, destinationTitle, pickAudience;

const fbBlue = Color(0xFF1877F2);
const _kinds = ['page', 'profile', 'group'];

/// A Facebook key from Live Producer starts with "FB-"; a full RTMP address
/// works too.
bool looksLikeFbKey(String k) {
  final t = k.trim();
  return RegExp(r'^FB-[0-9A-Za-z_-]{6,}$').hasMatch(t) || t.startsWith('rtmp://') || t.startsWith('rtmps://');
}

String _last4(String k) {
  final t = k.trim();
  return t.length <= 4 ? t : t.substring(t.length - 4);
}

/// More › Facebook live: set up once (key, default page, club camera link),
/// then change it later.
class FacebookLiveScreen extends StatefulWidget {
  const FacebookLiveScreen({super.key});
  @override
  State<FacebookLiveScreen> createState() => _FacebookLiveScreenState();
}

class _FacebookLiveScreenState extends State<FacebookLiveScreen> with WidgetsBindingObserver {
  LiveSettings? s;
  ClubLive? cl;
  bool failed = false;
  bool _connecting = false; // Facebook Login is open in the browser
  bool _connectingProfile = false; // ...for the person's own profile
  Timer? _poll;

  Repository? get repo => context.read<AppState>().repo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    // The camera line shows when the filming phone has the link open.
    _poll = Timer.periodic(const Duration(seconds: 10), (_) => _refreshCamera());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _poll?.cancel();
    super.dispose();
  }

  /// Back from Facebook Login in the browser: show the connected page.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _connecting) {
      _connecting = false;
      final before = s?.destinations.where((d) => d.connected).length ?? 0;
      _load().then((_) {
        final after = s?.destinations.where((d) => d.connected).length ?? 0;
        if (mounted && after > before) {
          toast(context, context.tr(_connectingProfile ? 'fbl_profile_toast' : 'fbl_connected_toast'));
        }
      });
    }
  }

  Future<void> _load() async {
    final r = repo;
    if (r == null || !r.supportsCameraLinks) {
      setState(() => s = LiveSettings());
      return;
    }
    try {
      final settings = await LiveSettings.load(repo: r);
      var row = await r.loadClubLive();
      // Pages saved before this screen: the first one becomes the default.
      if (row == null && settings.destinations.any((d) => d.hasDbId && !d.pending)) {
        row = await r.saveClubLive({'destination_id': settings.destinations.firstWhere((d) => d.hasDbId).id});
      }
      if (!mounted) return;
      setState(() {
        s = settings;
        cl = row == null ? null : ClubLive.fromRow(row);
        failed = false;
      });
    } catch (e) {
      debugPrint('facebook live load failed: $e');
      if (mounted) setState(() => failed = true);
    }
  }

  Future<void> _refreshCamera() async {
    final r = repo;
    if (r == null || cl == null) return;
    try {
      final row = await r.loadClubLive();
      if (row != null && mounted) setState(() => cl = ClubLive.fromRow(row));
    } catch (_) {}
  }

  /// The default page: the saved one, else the first.
  LiveDestination? get _default {
    final list = s?.destinations ?? const <LiveDestination>[];
    return list.where((d) => d.id == cl?.destinationId).firstOrNull ?? list.firstOrNull;
  }

  /// Facebook Login in the browser: the server keeps the page's token (or,
  /// with [profile], the person's own login) and starts each match's live
  /// video on it, public straight away.
  Future<void> _connect({bool profile = false}) async {
    final r = repo;
    if (r == null || !await requirePro(context)) return;
    try {
      final state = await r.fbConnectStart(profile: profile);
      if (state == null || state.isEmpty) throw StateError('no code');
      _connecting = true;
      _connectingProfile = profile;
      final ok = await launchUrl(Uri.parse(r.fbConnectUrl(state, profile: profile)),
          mode: LaunchMode.externalApplication);
      if (!ok) throw StateError('no browser');
    } catch (e) {
      _connecting = false;
      debugPrint('facebook connect failed: $e');
      if (mounted) toast(context, context.tr('fbl_connect_failed'));
    }
  }

  Future<void> _addPage() async {
    if (!await requirePro(context)) return;
    if (!mounted) return;
    final saved = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => FbKeyGuideScreen(settings: s!, firstTime: s!.destinations.isEmpty)));
    if (saved == true) await _load();
  }

  Future<void> _save(Map<String, dynamic> fields) async {
    try {
      final row = await repo!.saveClubLive(fields);
      if (row != null && mounted) setState(() => cl = ClubLive.fromRow(row));
    } catch (_) {
      if (mounted) toast(context, context.tr('fbl_save_failed'));
    }
  }

  Future<void> _page(LiveDestination d) async {
    final isDefault = d.id == _default?.id;
    final act = await showAppSheet<String>(context, FbPageSheet(dest: d, isDefault: isDefault));
    if (!mounted || act == null) return;
    switch (act) {
      case 'audience':
        if (await pickAudience(context, s!, d) && mounted) setState(() {});
      case 'reconnect':
        await _connect(profile: d.kind == 'profile');
      case 'key':
        final ok = await Navigator.push<bool>(
            context, MaterialPageRoute(builder: (_) => FbKeyPasteScreen(settings: s!, dest: d)));
        if (ok == true) await _load();
      case 'rename':
        final name = await _askName(d);
        if (name == null) return;
        d.name = name;
        await s!.saveDestination(d);
        if (mounted) setState(() {});
      case 'default':
        await _save({'destination_id': d.id});
      case 'remove':
        final yes = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(context.tr('fbl_remove_q')),
            content: Text(context.tr('fbl_remove_body')),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.tr('cancel'))),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: C.danger),
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.tr('fbl_remove')),
              ),
            ],
          ),
        );
        if (yes != true) return;
        await s!.deleteDestination(d.id);
        if (isDefault) {
          final next = s!.destinations.where((x) => x.hasDbId).firstOrNull;
          await _save({'destination_id': next?.id});
        }
        if (mounted) setState(() {});
    }
  }

  Future<String?> _askName(LiveDestination d) {
    final c = TextEditingController(text: d.name);
    return showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: Text(context.tr('fbl_rename')),
        content: TextField(controller: c, autofocus: true, textCapitalization: TextCapitalization.words),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: Text(context.tr('save'))),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = repo;
    Widget body;
    if (r == null || !r.supportsCameraLinks) {
      body = EmptyState(icon: Icons.cloud_off, title: context.tr('fbl_title'), subtitle: context.tr('fbl_need_online'));
    } else if (failed) {
      body = EmptyState(
        icon: Icons.cloud_off,
        title: context.tr('fbl_title'),
        subtitle: context.tr('fbl_load_failed'),
        action: OutlinedButton(onPressed: _load, child: Text(context.tr('retry'))),
      );
    } else if (s == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (s!.destinations.isEmpty) {
      body = _intro();
    } else {
      body = _settings();
    }
    return Scaffold(appBar: AppBar(title: Text(context.tr('fbl_title'))), body: body);
  }

  Widget _intro() {
    Widget row(int n, IconData icon, String t, String sub) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _NumDot(n),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t, style: T.title),
              Text(sub, style: T.sub),
            ]),
          ),
          const SizedBox(width: 8),
          Icon(icon, size: 22, color: C.g700),
        ]);
    return ListView(padding: const EdgeInsets.all(16), children: [
      const SizedBox(height: 8),
      Center(
        child: Container(
          width: 80,
          height: 80,
          decoration: const BoxDecoration(color: Color(0xFFE7F0FE), shape: BoxShape.circle),
          child: const Icon(Icons.facebook, size: 40, color: fbBlue),
        ),
      ),
      const SizedBox(height: 12),
      Text(context.tr('fbl_hero'), style: T.grotesk(22, 600, C.ink), textAlign: TextAlign.center),
      const SizedBox(height: 6),
      Text(context.tr('fbl_hero_sub'), style: T.inter(15, 400, C.muted).copyWith(height: 1.45), textAlign: TextAlign.center),
      const SizedBox(height: 16),
      AppCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr('fbl_two').toUpperCase(), style: T.label),
          const SizedBox(height: 14),
          row(1, Icons.link, context.tr('fbl_c1'), context.tr('fbl_c1_sub')),
          const SizedBox(height: 14),
          row(2, Icons.videocam_outlined, context.tr('fbl_t3'), context.tr('fbl_t3_sub')),
        ]),
      ),
      const SizedBox(height: 14),
      _lockLine(context.tr('fbl_connect_safe')),
      const SizedBox(height: 20),
      _connectButton(),
      const SizedBox(height: 8),
      _profileButton(),
      const SizedBox(height: 4),
      Text(context.tr('fbl_connect_profile_sub'), style: T.help, textAlign: TextAlign.center),
      const SizedBox(height: 4),
      TextButton(onPressed: _addPage, child: Text(context.tr('fbl_use_key'))),
      Text(context.tr('fbl_use_key_sub'), style: T.help, textAlign: TextAlign.center),
    ]);
  }

  Widget _connectButton() => FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: fbBlue, minimumSize: const Size.fromHeight(48)),
        onPressed: _connect,
        icon: const Icon(Icons.facebook, size: 22),
        label: Text(context.tr('fbl_connect')),
      );

  /// Connects the person's own Facebook profile instead of a page.
  Widget _profileButton() => OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
            foregroundColor: fbBlue, side: const BorderSide(color: fbBlue), minimumSize: const Size.fromHeight(48)),
        onPressed: () => _connect(profile: true),
        icon: const Icon(Icons.person_outline, size: 22),
        label: Text(context.tr('fbl_connect_profile')),
      );

  /// A page with a stream key: Facebook holds the video until someone
  /// presses Go live. Connecting it makes it go live by itself.
  Widget _keyNote() => AppCard(
        color: const Color(0xFFFFF8E8),
        borderColor: const Color(0xFFF0DDAE),
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.touch_app_outlined, color: Color(0xFF8A5200), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(context.tr('fbl_key_note'), style: T.inter(13, 500, const Color(0xFF5C3600)).copyWith(height: 1.4)),
            ),
          ]),
          const SizedBox(height: 10),
          _connectButton(),
        ]),
      );

  Widget _settings() {
    final d = _default;
    final c = cl;
    final club = context.read<AppState>().club.name;
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (d != null)
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: InfoBanner(
            c?.autoStart == false
                ? context.tr('fbl_ready_off')
                : context.tr('fbl_ready', {'page': destinationTitle(context, d)}),
            kind: BannerKind.ok,
          ),
        ),
      if (d != null && !d.connected) ...[const SizedBox(height: 10), _keyNote()],
      const SizedBox(height: 14),
      SectionLabel(context.tr('fbl_posts_on')),
      const SizedBox(height: 6),
      ListGroup(children: [
        for (final x in s!.destinations)
          ListRow(
            leading: Icon(x.kind == 'profile' ? Icons.account_circle : Icons.facebook, color: fbBlue, size: 24),
            title: destinationTitle(context, x),
            subtitle: _pageLine(context, x),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (x.id == d?.id) StatusBadge(context.tr('fbl_default'), BadgeKind.paid),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right, color: C.muted),
            ]),
            onTap: () => _page(x),
          ),
      ]),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: Wrap(spacing: 4, children: [
          TextButton.icon(onPressed: _connect, icon: const Icon(Icons.add), label: Text(context.tr('fbl_add_page'))),
          if (!s!.destinations.any((x) => x.connected && x.kind == 'profile'))
            TextButton.icon(
              onPressed: () => _connect(profile: true),
              icon: const Icon(Icons.person_outline),
              label: Text(context.tr('fbl_connect_profile')),
            ),
        ]),
      ),
      if (c != null && c.cameraToken.isNotEmpty) ...[
        const SizedBox(height: 6),
        SectionLabel(context.tr('fbl_camera')),
        const SizedBox(height: 6),
        AppCard(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(border: Border.all(color: C.line), borderRadius: BorderRadius.circular(8)),
                child: SizedBox(width: 84, height: 84, child: CustomPaint(painter: QrPainter(c.cameraUrl))),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SelectableText(c.cameraUrl.replaceFirst(RegExp(r'^https?://'), ''),
                      style: T.inter(13, 600, C.ink), textDirection: TextDirection.ltr),
                  const SizedBox(height: 4),
                  Text(context.tr('fbl_camera_help'), style: T.inter(12, 400, C.muted).copyWith(height: 16 / 12)),
                ]),
              ),
            ]),
            if (c.cameraOpen()) ...[
              const SizedBox(height: 8),
              Row(children: [
                const _Dot(C.success),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(context.tr('fbl_camera_open', {'device': c.cameraDevice.isEmpty ? '—' : c.cameraDevice}),
                      style: T.inter(13, 600, C.paidFg)),
                ),
              ]),
            ],
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1E8E5A), minimumSize: const Size.fromHeight(44)),
                  onPressed: () => ExportService.whatsapp(
                      context.trr('fbl_camera_share', {'club': club, 'link': c.cameraUrl})),
                  icon: const Icon(Icons.chat_outlined, size: 18),
                  label: Text(context.tr('whatsapp')),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(44)),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: c.cameraUrl));
                    toast(context, context.tr('link_copied'));
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(context.tr('copy')),
                ),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 14),
        SectionLabel(context.tr('fbl_every_match')),
        const SizedBox(height: 6),
        ListGroup(children: [
          _switch(context.tr('fbl_auto'), null, c.autoStart, (v) {
            setState(() => c.autoStart = v);
            _save({'auto_start': v});
          }),
          _switch(context.tr('fbl_strip'), null, c.strip && c.popups, (v) {
            setState(() => c.strip = c.popups = v);
            _save({'show_strip': v, 'show_popups': v});
          }),
          _switch(context.tr('fbl_end_after'), context.tr('fbl_end_after_sub'), c.endAfterResult, (v) {
            setState(() => c.endAfterResult = v);
            _save({'end_after_result': v});
          }),
        ]),
      ],
      const SizedBox(height: 14),
      _lockLine(context.tr(d?.connected == true ? 'fbl_connect_safe' : 'fbl_key_safe')),
    ]);
  }

  Widget _switch(String title, String? sub, bool on, ValueChanged<bool> onChanged) => SwitchListTile(
        value: on,
        onChanged: onChanged,
        title: Text(title, style: T.inter(14, 600, C.ink)),
        subtitle: sub == null ? null : Text(sub, style: T.inter(12, 400, C.muted)),
      );
}

/// "Connected · goes live by itself", or the kind and the key's last four.
String _pageLine(BuildContext context, LiveDestination d) => d.connected
    ? context.tr(d.kind == 'profile' ? 'fbl_conn_profile_aud' : 'fbl_conn_page_aud', {'aud': audienceLabel(context, d)})
    : context.tr('fbl_key_ends', {'kind': context.tr('dest_${d.kind}'), 'k': _last4(d.key)});

Widget _lockLine(String text) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Icon(Icons.lock_outline, size: 16, color: C.muted),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: T.inter(13, 400, C.muted).copyWith(height: 18 / 13))),
    ]);

class _NumDot extends StatelessWidget {
  final int n;
  const _NumDot(this.n);
  @override
  Widget build(BuildContext context) => Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: const BoxDecoration(color: C.g700, shape: BoxShape.circle),
        child: Text('$n', style: T.inter(13, 700, Colors.white)),
      );
}

class _Dot extends StatelessWidget {
  final Color color;
  const _Dot(this.color);
  @override
  Widget build(BuildContext context) => Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );
}

/// Step 1 of 2: where to find the permanent key on Facebook, with plain
/// drawings of what to look for.
class FbKeyGuideScreen extends StatelessWidget {
  final LiveSettings settings;
  final bool firstTime;
  const FbKeyGuideScreen({super.key, required this.settings, this.firstTime = false});

  @override
  Widget build(BuildContext context) {
    Widget sketch(Widget child) => Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: const Color(0xFFF7F9F8),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: C.inputBorder),
          ),
          child: child,
        );
    Widget tile(String t, bool on) => Expanded(
          child: Container(
            height: 30,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: on ? fbBlue : C.line, width: on ? 2 : 1),
            ),
            child: Text(t, style: T.inter(12, on ? 600 : 500, on ? fbBlue : C.muted), maxLines: 1),
          ),
        );
    Widget step(int n, String t, String sub, Widget below) => AppCard(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _NumDot(n),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t, style: T.title),
                  Text(sub, style: T.sub),
                ]),
              ),
            ]),
            const SizedBox(height: 8),
            below,
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('fbl_setup'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: [
        const StepBar(steps: 2, current: 0),
        const SizedBox(height: 10),
        Text(context.tr('fbl_step_of', {'n': 1}).toUpperCase(), style: T.label),
        Text(context.tr('fbl_get_key'), style: T.grotesk(20, 600, C.ink)),
        const SizedBox(height: 10),
        step(
          1,
          context.tr('fbl_g1'),
          context.tr('fbl_g1_sub'),
          OutlinedButton.icon(
            onPressed: () => launchUrl(Uri.parse('https://www.facebook.com/live/producer'),
                mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.open_in_new, size: 18),
            label: Text(context.tr('fbl_open_producer')),
          ),
        ),
        const SizedBox(height: 10),
        step(
          2,
          context.tr('fbl_g2'),
          context.tr('fbl_g2_sub'),
          sketch(Row(children: [
            tile(context.tr('fbl_sk_webcam'), false),
            const SizedBox(width: 8),
            tile(context.tr('fbl_sk_software'), true),
          ])),
        ),
        const SizedBox(height: 10),
        step(
          3,
          context.tr('fbl_g3'),
          context.tr('fbl_g3_sub'),
          sketch(Row(children: [
            Expanded(child: Text(context.tr('fbl_sk_persistent'), style: T.inter(12, 500, C.ink))),
            Container(
              width: 34,
              height: 20,
              padding: const EdgeInsets.all(3),
              alignment: AlignmentDirectional.centerEnd,
              decoration: BoxDecoration(color: fbBlue, borderRadius: BorderRadius.circular(10)),
              child: Container(width: 14, height: 14, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
            ),
          ])),
        ),
        const SizedBox(height: 10),
        step(
          4,
          context.tr('fbl_g4'),
          context.tr('fbl_g4_sub'),
          sketch(Row(children: [
            Text(context.tr('fbl_sk_key'), style: T.inter(12, 600, C.ink)),
            const SizedBox(width: 8),
            Expanded(child: Text('••••••••••••', style: T.inter(12, 500, C.muted).copyWith(letterSpacing: 2))),
            Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(color: fbBlue, borderRadius: BorderRadius.circular(6)),
              child: Text(context.tr('fbl_sk_copy'), style: T.inter(12, 600, Colors.white)),
            ),
          ])),
        ),
        const SizedBox(height: 16),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: () async {
            final ok = await Navigator.push<bool>(context,
                MaterialPageRoute(builder: (_) => FbKeyPasteScreen(settings: settings, firstTime: firstTime)));
            if (ok == true && context.mounted) Navigator.pop(context, true);
          },
          child: Text(context.tr('fbl_copied')),
        ),
      ]),
    );
  }
}

/// Step 2 of 2: paste the key, say where it posts, name it. With [dest] it
/// changes that page's key instead.
class FbKeyPasteScreen extends StatefulWidget {
  final LiveSettings settings;
  final LiveDestination? dest;
  final bool firstTime;
  const FbKeyPasteScreen({super.key, required this.settings, this.dest, this.firstTime = false});
  @override
  State<FbKeyPasteScreen> createState() => _FbKeyPasteScreenState();
}

class _FbKeyPasteScreenState extends State<FbKeyPasteScreen> {
  late final key = TextEditingController();
  late final name = TextEditingController(text: widget.dest?.name ?? '');
  late String kind = widget.dest?.kind ?? 'page';
  bool auto = true, showKey = false, busy = false;
  String? err;

  bool get _changing => widget.dest != null;

  @override
  void initState() {
    super.initState();
    if (!_changing && name.text.isEmpty) {
      final club = context.read<AppState>().club.name;
      if (club.isNotEmpty) name.text = '$club page';
    }
    _paste(quiet: true);
    key.addListener(() => setState(() => err = null));
  }

  /// Takes the key from the clipboard. Quietly on open: only a Facebook key.
  Future<void> _paste({bool quiet = false}) async {
    try {
      final c = await Clipboard.getData('text/plain');
      final t = c?.text?.trim() ?? '';
      if (t.isEmpty || (quiet && !looksLikeFbKey(t))) return;
      if (mounted) setState(() => key.text = t);
    } catch (_) {}
  }

  /// A new destination keeps its id if Save is tapped again (after an error).
  late final String _newId = LiveDestination.newId();

  Future<void> _save() async {
    if (busy) return;
    final k = key.text.trim();
    if (k.isEmpty) {
      setState(() => err = context.trr('stream_key_needed'));
      return;
    }
    setState(() => busy = true);
    final repo = context.read<AppState>().repo;
    final d = widget.dest ?? LiveDestination(id: _newId);
    d
      ..name = name.text.trim()
      ..kind = kind
      ..key = k;
    try {
      await widget.settings.saveDestination(d);
      if (d.pending) throw StateError('offline');
      if (!_changing && repo != null) {
        final row = await repo.loadClubLive();
        final first = row == null || row['destination_id'] == null;
        if (first) await repo.saveClubLive({'destination_id': d.id, 'auto_start': auto});
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      debugPrint('facebook key save failed: $e');
      if (mounted) setState(() => err = context.trr('fbl_save_failed'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = key.text.trim();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(_changing ? 'fbl_change_key' : 'fbl_setup'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 16), children: [
        if (!_changing) ...[
          const StepBar(steps: 2, current: 1),
          const SizedBox(height: 10),
          Text(context.tr('fbl_step_of', {'n': 2}).toUpperCase(), style: T.label),
          Text(context.tr('fbl_paste_here'), style: T.grotesk(20, 600, C.ink)),
          const SizedBox(height: 14),
        ] else ...[
          Row(children: [
            const Icon(Icons.facebook, color: fbBlue),
            const SizedBox(width: 8),
            Expanded(child: Text(destinationTitle(context, widget.dest!), style: T.h2)),
          ]),
          const SizedBox(height: 6),
          Text(context.tr('fbl_change_key_sub'), style: T.sub),
          const SizedBox(height: 14),
        ],
        FieldBlock(
          label: context.tr('fbl_key_label'),
          child: TextField(
            controller: key,
            obscureText: !showKey,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(
              hintText: context.tr('fbl_key_hint'),
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(
                  tooltip: context.tr(showKey ? 'hide_key' : 'show_key'),
                  icon: Icon(showKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                  onPressed: () => setState(() => showKey = !showKey),
                ),
                IconButton(
                  tooltip: context.tr('fbl_paste'),
                  icon: const Icon(Icons.content_paste),
                  onPressed: _paste,
                ),
              ]),
            ),
          ),
        ),
        if (k.isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(children: [
            Icon(looksLikeFbKey(k) ? Icons.check : Icons.info_outline,
                size: 16, color: looksLikeFbKey(k) ? C.paidFg : C.warn),
            const SizedBox(width: 6),
            Expanded(
              child: Text(context.tr(looksLikeFbKey(k) ? 'fbl_key_ok' : 'fbl_key_odd'),
                  style: T.inter(13, 500, looksLikeFbKey(k) ? C.paidFg : C.warn)),
            ),
          ]),
        ],
        if (!_changing) ...[
          const SizedBox(height: 16),
          FieldBlock(
            label: context.tr('fbl_where'),
            child: Segmented(
              options: [for (final x in _kinds) context.tr('dest_$x')],
              index: _kinds.indexOf(kind).clamp(0, 2),
              onChanged: (i) => setState(() => kind = _kinds[i]),
            ),
          ),
          const SizedBox(height: 16),
          FieldBlock(
            label: context.tr('fbl_name'),
            child: TextField(controller: name, textCapitalization: TextCapitalization.words),
          ),
          const SizedBox(height: 4),
          Text(context.tr('fbl_name_help'), style: T.help),
          if (widget.firstTime) ...[
            const SizedBox(height: 14),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(R.card),
                border: Border.all(color: C.line),
              ),
              child: SwitchListTile(
                value: auto,
                onChanged: (v) => setState(() => auto = v),
                title: Text(context.tr('fbl_auto'), style: T.inter(14, 600, C.ink)),
                subtitle: Text(context.tr('fbl_auto_sub'), style: T.inter(12, 400, C.muted)),
              ),
            ),
          ],
        ],
        if (err != null) ...[
          const SizedBox(height: 12),
          Text(err!, style: T.err),
        ],
        const SizedBox(height: 20),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          onPressed: busy ? null : _save,
          child: busy
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text(context.tr('save')),
        ),
      ]),
    );
  }
}

/// Tap a page: change its key (or connect it again), rename it, make it the
/// default, remove it. Pops 'key', 'audience', 'reconnect', 'rename', 'default'
/// or 'remove'.
class FbPageSheet extends StatelessWidget {
  final LiveDestination dest;
  final bool isDefault;
  const FbPageSheet({super.key, required this.dest, required this.isDefault});

  @override
  Widget build(BuildContext context) {
    Widget act(String id, IconData icon, String t, {String? sub, bool danger = false, bool enabled = true}) => ListTile(
          enabled: enabled,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          leading: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: danger ? C.overBg : C.g50,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 20, color: danger ? C.danger : C.g700),
          ),
          title: Text(t, style: T.inter(15, 600, danger ? C.danger : C.ink)),
          subtitle: sub == null ? null : Text(sub, style: T.inter(12, 400, C.muted)),
          onTap: () => Navigator.pop(context, id),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.facebook, color: fbBlue, size: 26),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(destinationTitle(context, dest), style: T.h2),
                Text(_pageLine(context, dest), style: T.sub),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          if (dest.connected)
            act('audience', Icons.visibility_outlined, context.tr('fbl_audience'), sub: audienceLabel(context, dest)),
          if (dest.connected)
            act('reconnect', Icons.link, context.tr('fbl_reconnect'),
                sub: context.tr(dest.kind == 'profile' ? 'fbl_reconnect_profile_sub' : 'fbl_reconnect_sub'))
          else
            act('key', Icons.key_outlined, context.tr('fbl_change_key'), sub: context.tr('fbl_change_key_sub')),
          act('rename', Icons.edit_outlined, context.tr('fbl_rename')),
          act('default', Icons.star_outline, context.tr('fbl_make_default'),
              sub: isDefault ? context.tr('fbl_is_default') : null, enabled: !isDefault),
          act('remove', Icons.delete_outline, context.tr('fbl_remove'), danger: true),
          const SizedBox(height: 4),
          _lockLine(context.tr('fbl_changes_everywhere')),
        ]),
      ),
    );
  }
}
