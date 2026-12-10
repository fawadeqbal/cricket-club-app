import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../data/repository.dart';
import '../../l10n/strings.dart';
import '../../live/club_live.dart';
import '../../live/live_stream.dart';
import '../../live/overlay.dart';
import '../../models/models.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../more/facebook_live_screen.dart' show fbBlue;
import 'live_destinations.dart' show FbAvatar, audienceLabel, destinationTitle, groupByAccount, pickAudience;

/// What the scorer chose on the Start match screen: go live on Facebook,
/// and on which page.
class FbStartChoice extends ChangeNotifier {
  bool on = false;
  LiveDestination? dest;
  ClubLive? club;
  List<LiveDestination> pages = const [];

  /// Set up in More › Facebook live, and switched on for this match.
  bool get ready => on && dest != null && club != null;

  void changed() => notifyListeners();

  /// Makes the match's camera link. The club camera page sees it and goes
  /// live by itself. Returns false when it couldn't (the match still starts).
  Future<bool> start(Repository repo, MatchRecord m, {required String clubName, String tournament = ''}) async {
    final d = dest, c = club;
    if (!ready || d == null || c == null) return true;
    String cut(String s, int n) => s.length > n ? s.substring(0, n) : s;
    try {
      await repo.createCameraLink({
        'match_id': m.id,
        'destination_id': d.id,
        'title': cut('${m.teamA} vs ${m.teamB}', 120),
        'subtitle': cut([if (tournament.isNotEmpty) tournament, m.format, if (m.ground.isNotEmpty) m.ground].join(' · '), 160),
        'auto': true,
        'show_strip': c.strip,
        'show_popups': c.popups,
        'overlay': OverlayData.fromMatch(m, 0, club: clubName).toJson(),
        'overlay_seq': 1,
      });
      return true;
    } catch (e) {
      debugPrint('facebook auto start failed: $e');
      return false;
    }
  }
}

/// "Live on Facebook" on the last step of a new match: on by default once
/// the club has set it up, with the page it posts on and whether the club
/// camera is open. Shows nothing for a club that hasn't set it up.
class FacebookStartCard extends StatefulWidget {
  final FbStartChoice choice;
  const FacebookStartCard({super.key, required this.choice});

  @override
  State<FacebookStartCard> createState() => _FacebookStartCardState();
}

class _FacebookStartCardState extends State<FacebookStartCard> {
  Timer? _poll;
  LiveSettings? _settings;
  FbStartChoice get ch => widget.choice;

  @override
  void initState() {
    super.initState();
    ch.addListener(_changed);
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    ch.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final repo = app.repo;
    if (repo == null || !repo.supportsCameraLinks) return;
    try {
      final settings = await LiveSettings.load(repo: repo);
      _settings = settings;
      final row = await repo.loadClubLive();
      final pages = settings.connected.where((d) => d.hasDbId && !d.pending).toList();
      if (row == null || pages.isEmpty) return;
      final club = ClubLive.fromRow(row);
      ch
        ..club = club
        ..pages = pages
        ..dest = pages.where((d) => d.id == club.destinationId).firstOrNull ?? pages.first
        ..on = club.autoStart && app.can('live_stream')
        ..changed();
      // The camera page reports every few seconds while it is open.
      _poll = Timer.periodic(const Duration(seconds: 8), (_) => _refreshCamera(repo));
    } catch (e) {
      debugPrint('facebook start card load failed: $e');
    }
  }

  Future<void> _refreshCamera(Repository repo) async {
    try {
      final row = await repo.loadClubLive();
      if (row != null && mounted) {
        ch
          ..club = ClubLive.fromRow(row)
          ..changed();
      }
    } catch (_) {}
  }

  Future<void> _toggle(bool v) async {
    if (v && !await requirePro(context, 'live_stream')) return;
    ch
      ..on = v
      ..changed();
  }

  Future<void> _pickPage() async {
    final picked = await showModalBottomSheet<LiveDestination>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(ctx.tr('fbl_pick_page'), style: T.title),
            ),
            // Under each Facebook account, its profile first.
            for (final g in groupByAccount(ch.pages, other: ctx.tr('fbl_account_other'))) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
                child: Text(g.name, style: T.inter(12, 700, C.muted)),
              ),
              for (final d in g.items)
                ListTile(
                  leading: FbAvatar(destinationTitle(ctx, d), profile: d.kind == 'profile', size: 36),
                  title: Text(destinationTitle(ctx, d)),
                  subtitle: Text(ctx.tr(d.kind == 'profile' ? 'fbl_kind_profile' : 'fbl_kind_page'), style: T.sub),
                  trailing: d.id == ch.dest?.id ? const Icon(Icons.check, color: C.g700) : null,
                  onTap: () => Navigator.pop(ctx, d),
                ),
            ],
            const SizedBox(height: 8),
          ]),
        ),
      ),
    );
    if (picked != null) {
      ch
        ..dest = picked
        ..changed();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ch.club, d = ch.dest;
    if (c == null || d == null) return const SizedBox.shrink();
    final divider = const BorderSide(color: C.line);
    final battery = c.cameraBattery;
    final device = c.cameraDevice.isEmpty ? context.tr('fbl_camera') : c.cameraDevice;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              child: Row(children: [
                const Icon(Icons.facebook, color: fbBlue, size: 26),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(context.tr('fbl_live_on_fb'), style: T.title),
                    Text(context.tr('fbl_starts_with'), style: T.sub),
                  ]),
                ),
                Switch(value: ch.on, onChanged: _toggle),
              ]),
            ),
            if (ch.on) ...[
              Container(
                decoration: BoxDecoration(border: Border(top: divider)),
                padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(context.tr('fbl_posts_on'), style: T.help),
                      Text(destinationTitle(context, d), style: T.inter(15, 600, C.ink)),
                    ]),
                  ),
                  if (ch.pages.length > 1)
                    OutlinedButton(onPressed: _pickPage, child: Text(context.tr('fbl_change'))),
                ]),
              ),
              // Who can watch a connected page or profile; a stream key's
              // audience is set in Facebook.
              if (d.connected && _settings != null)
                Container(
                  decoration: BoxDecoration(border: Border(top: divider)),
                  padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(context.tr('fbl_audience'), style: T.help),
                        Text(audienceLabel(context, d), style: T.inter(15, 600, C.ink)),
                      ]),
                    ),
                    OutlinedButton(
                      onPressed: () async {
                        if (await pickAudience(context, _settings!, d)) ch.changed();
                      },
                      child: Text(context.tr('fbl_change')),
                    ),
                  ]),
                ),
              if (c.cameraOpen())
                Container(
                  decoration: BoxDecoration(color: C.g50, border: Border(top: divider)),
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(children: [
                    Container(
                      width: 10,
                      height: 10,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: const BoxDecoration(color: C.success, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(context.tr('fbl_cam_ready'), style: T.inter(14, 600, C.ink)),
                        Text(
                            battery == null
                                ? device
                                : context.trr('fbl_cam_ready_sub', {'device': device, 'n': '$battery'}),
                            style: T.help),
                      ]),
                    ),
                  ]),
                ),
            ],
          ]),
        ),
        if (ch.on && !c.cameraOpen()) ...[
          const SizedBox(height: 10),
          AppCard(
            color: const Color(0xFFFFF8E8),
            borderColor: const Color(0xFFF0DDAE),
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Icon(Icons.videocam_outlined, color: Color(0xFF8A5200), size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(context.tr('fbl_cam_not_open'),
                      style: T.inter(13, 500, const Color(0xFF5C3600))),
                ),
              ]),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton.icon(
                  onPressed: () => ExportService.whatsapp(context.trr(
                      'fbl_camera_share', {'club': context.read<AppState>().club.name, 'link': c.cameraUrl})),
                  icon: const Icon(Icons.send_outlined, size: 18),
                  label: Text(context.tr('fbl_send_link')),
                ),
              ),
            ]),
          ),
        ],
        if (ch.on) ...[
          const SizedBox(height: 12),
          Text(context.trr('fbl_tap_start', {'page': destinationTitle(context, d)}),
              textAlign: TextAlign.center, style: T.sub),
        ],
      ]),
    );
  }
}
