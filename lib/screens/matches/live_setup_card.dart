import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/features.dart';
import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../live/camera_link.dart';
import '../../live/fans.dart';
import '../../live/live_plan.dart';
import '../../live/live_stream.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/pro_gate.dart';
import '../more/facebook_live_screen.dart' show FacebookLiveScreen, fbBlue;
import 'live_destinations.dart';
import '../../widgets/touch.dart' show withTick;

/// Where Facebook keeps the setting that caps a profile's posts from apps.
const fbAppSettingsUrl = 'https://www.facebook.com/settings?tab=applications';

const _amberBg = Color(0xFFFFF8E8),
    _amberLine = Color(0xFFF0DDAE),
    _amberInk = Color(0xFF5C3600);
const _fbTint = Color(0xFFE7F0FE);

/// What the post and its quick inserts are made from.
class LivePostInfo {
  final String teamA, teamB, format, ground, tournament;
  final String toss; // "Toss: Lions chose to bat.", or empty
  final List<String> xiA, xiB;
  final String? link; // the match's public scorecard; null when private
  const LivePostInfo({
    required this.teamA,
    required this.teamB,
    this.format = '',
    this.ground = '',
    this.tournament = '',
    this.toss = '',
    this.xiA = const [],
    this.xiB = const [],
    this.link,
  });
}

/// Fills the post from the match, unless the scorer edited it: "Lions vs
/// Eagles · T20 · LIVE", who plays where, the toss, a line for fans.
void draftPost(BuildContext context, LivePlan plan, LivePostInfo i) {
  final what = i.tournament.isNotEmpty ? i.tournament : i.format;
  plan.link = i.link;
  plan.linkLabel = i.link == null
      ? ''
      : context.trr('gl_link_label', {'url': i.link!});
  plan.draft(
    title: [
      '${i.teamA} ${context.trr('vs')} ${i.teamB}',
      if (what.isNotEmpty) what,
      context.trr('gl_live'),
    ].join(' · '),
    text: [
      i.ground.isEmpty
          ? context.trr('gl_text_vs', {'a': i.teamA, 'b': i.teamB})
          : context.trr('gl_text_vs_at', {
              'a': i.teamA,
              'b': i.teamB,
              'ground': i.ground,
            }),
      if (i.toss.isNotEmpty) i.toss,
      context.trr('gl_text_support'),
    ].join('\n'),
  );
}

/// Why Facebook won't let a page or profile go live now, in a few words.
String placeWhy(BuildContext context, LiveDestination d, [String? reason]) =>
    switch (reason ?? d.blocked) {
      'followers' =>
        d.followerCount == null
            ? context.trr('gl_why_followers0')
            : context.trr('gl_why_followers', {'n': d.followerCount!}),
      'age' => context.trr('gl_why_age'),
      'expired' => context.trr('gl_why_expired'),
      _ => context.trr('gl_why_refused'),
    };

String _count(int n) => NumberFormat.decimalPattern().format(n);

Future<void> _openUrl(String url) =>
    launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

/// A small coloured word beside a name: MAIN, CAN'T, LIVE.
class _Tag extends StatelessWidget {
  final String text;
  final Color bg, fg;
  const _Tag(this.text, this.bg, this.fg);
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      text,
      style: T.inter(10.5, 800, fg).copyWith(letterSpacing: .3),
    ),
  );
}

/// A warning under the card: red for a place that will be skipped, amber
/// for one that goes out less public than picked.
class _Note extends StatelessWidget {
  final String text;
  final bool red;
  final Widget? action;
  const _Note(this.text, {this.red = false, this.action});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: AppCard(
      color: red ? C.overBg : _amberBg,
      borderColor: red ? const Color(0xFFF5C2C0) : _amberLine,
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            red ? Icons.cancel_outlined : Icons.warning_amber_rounded,
            size: 18,
            color: red ? C.overFg : C.warn,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: T.inter(
                13,
                500,
                red ? const Color(0xFF8E1B1B) : _amberInk,
              ),
            ),
          ),
          ?action,
        ],
      ),
    ),
  );
}

/// "Live on Facebook": the same card on the last step of a new match, on a
/// tournament's Start match, and in Go live during a match. Every row opens
/// the same picker: where it goes live, who can watch, the post, who films.
class LiveSetupCard extends StatefulWidget {
  final LivePlan plan;
  final LivePostInfo info;
  final bool hint; // "Tap Start and the video goes live on ..." under it
  const LiveSetupCard({
    super.key,
    required this.plan,
    required this.info,
    this.hint = true,
  });

  @override
  State<LiveSetupCard> createState() => _LiveSetupCardState();
}

class _LiveSetupCardState extends State<LiveSetupCard> {
  LivePlan get p => widget.plan;

  @override
  void initState() {
    super.initState();
    p.addListener(_changed);
    draftPost(context, p, widget.info);
    if (!p.loaded) _load();
  }

  @override
  void didUpdateWidget(covariant LiveSetupCard old) {
    super.didUpdateWidget(old);
    if (old.plan != widget.plan) {
      old.plan.removeListener(_changed);
      widget.plan.addListener(_changed);
    }
    // The toss changed on the same step: the post follows it.
    draftPost(context, p, widget.info);
  }

  @override
  void dispose() {
    p.removeListener(_changed);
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
      await p.load(repo, canStream: app.can('live_stream'));
      if (!mounted) return;
      unawaited(p.refreshChecks(repo));
    } catch (e) {
      debugPrint('live card load failed: $e');
    }
  }

  Future<void> _toggle(bool v) async {
    if (v && !p.canStream) {
      if (!await requirePro(context, 'live_stream')) return;
      p.canStream = true;
    }
    p.on = v;
    p.changed();
  }

  Future<void> _setUp() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const FacebookLiveScreen()),
    );
    if (!mounted) return;
    p.loaded = false;
    await _load();
  }

  Future<void> _places() => showAppSheet(context, LivePlacesSheet(plan: p));
  Future<void> _audience() => showAppSheet(context, LiveAudienceSheet(plan: p));
  Future<void> _post() =>
      showAppSheet(context, LivePostSheet(plan: p, info: widget.info));
  Future<void> _camera() => showAppSheet(context, LiveCameraSheet(plan: p));

  Widget _header(String sub, Widget trailing) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
    child: Row(
      children: [
        const Icon(Icons.sensors, color: C.danger, size: 26),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('gl_card_title'), style: T.title),
              Text(sub, style: T.sub),
            ],
          ),
        ),
        trailing,
      ],
    ),
  );

  /// A row of the card. With no [onTap] it only says what is set: no
  /// button.
  Widget _row(
    String label,
    Widget value,
    String action,
    VoidCallback? onTap, {
    Color? bg,
    Key? key,
  }) => Material(
    key: key,
    color: bg ?? Colors.transparent,
    child: InkWell(
      onTap: onTap,
      child: Container(
        decoration: const BoxDecoration(
          border: Border(top: BorderSide(color: C.line)),
        ),
        padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (label.isNotEmpty) Text(label, style: T.help),
                  value,
                ],
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 8),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                onPressed: onTap,
                child: Text(action),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  /// The club's website: always on, whatever else is picked.
  Widget _websiteChip() => Container(
    key: const ValueKey('live_website_chip'),
    padding: const EdgeInsetsDirectional.fromSTEB(3, 3, 10, 3),
    decoration: BoxDecoration(
      color: C.g100,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.language, size: 20, color: C.g700),
        const SizedBox(width: 6),
        Text(context.tr('gl_website'), style: T.inter(12.5, 600, C.ink)),
      ],
    ),
  );

  Widget _placeChip(LiveDestination d) {
    final blocked = d.blocked != null;
    final name = destinationTitle(context, d);
    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(3, 3, 10, 3),
      decoration: BoxDecoration(
        color: blocked ? C.overBg : _fbTint,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            d.kind == 'profile' ? Icons.account_circle : Icons.facebook,
            size: 20,
            color: blocked ? C.overFg : fbBlue,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: T
                  .inter(12.5, 600, blocked ? C.overFg : C.ink)
                  .copyWith(
                    decoration: blocked ? TextDecoration.lineThrough : null,
                  ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cameraRow() {
    late final String title, sub;
    late final Widget lead;
    switch (p.cam) {
      case LiveCam.phone:
        title = context.tr('gl_cam_phone');
        sub = p.usable.length > 1 && p.main != null
            ? context.tr('gl_cam_phone_one', {
                'page': destinationTitle(context, p.main!),
              })
            : context.tr('gl_cam_phone_sub');
        lead = const Icon(Icons.phone_android, size: 18, color: C.g700);
      case LiveCam.link:
        title = context.tr('gl_cam_link');
        sub = context.tr(p.now ? 'gl_cam_link_sub_now' : 'gl_cam_link_sub');
        lead = const Icon(Icons.devices_other, size: 18, color: C.g700);
      case LiveCam.score:
        title = context.tr('gl_cam_score');
        sub = p.usable.length > 1 && p.main != null
            ? context.tr('gl_cam_phone_one', {
                'page': destinationTitle(context, p.main!),
              })
            : context.tr('gl_cam_score_sub');
        lead = const Icon(Icons.scoreboard_outlined, size: 18, color: C.g700);
    }
    return _row(
      '',
      Row(
        children: [
          lead,
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: T.inter(14, 600, C.ink)),
                Text(sub, style: T.help),
              ],
            ),
          ),
        ],
      ),
      context.tr('fbl_change'),
      // Who films? only when there is a choice (see Features.phoneCamera).
      Features.phoneCamera ? _camera : null,
      key: const ValueKey('live_camera_row'),
    );
  }

  String _hint() {
    final m = p.main;
    if (p.cam == LiveCam.link) return context.tr('gl_tap_start_link');
    if (!p.phoneStreams || m == null) return context.tr('gl_tap_start_web');
    return p.cam == LiveCam.phone
        ? context.tr('gl_tap_start_phone', {
            'page': destinationTitle(context, m),
          })
        : context.tr('gl_tap_start_score', {
            'page': destinationTitle(context, m),
          });
  }

  @override
  Widget build(BuildContext context) {
    if (!p.loaded) return const SizedBox.shrink();
    // No website live (the club's relay has no studio) and no Facebook:
    // nowhere to go live yet.
    if (!p.setUp && !p.website) {
      return Padding(
        padding: const EdgeInsets.only(top: 16),
        child: AppCard(
          padding: EdgeInsets.zero,
          child: _header(
            context.tr('gl_setup_sub'),
            OutlinedButton(
              onPressed: _setUp,
              child: Text(context.tr('gl_setup')),
            ),
          ),
        ),
      );
    }
    final sub = context.tr(p.now ? 'gl_starts_now' : 'fbl_starts_with');
    final places = p.places;
    final going = p.going;
    final audiences = {
      for (final d in going) audienceLabel(context, d),
    }.join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppCard(
            padding: EdgeInsets.zero,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(R.card),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _header(
                    p.canStream ? sub : context.tr('gl_free_sub'),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (!p.canStream) const ProTag(feature: 'live_stream'),
                        Switch(
                          value: p.on && p.canStream,
                          onChanged: withTick(_toggle),
                        ),
                      ],
                    ),
                  ),
                  if (p.on && p.canStream) ...[
                    _row(
                      context.tr('gl_goes_to'),
                      places.isEmpty && !p.website
                          ? Text(
                              context.tr('gl_pick'),
                              style: T.inter(14, 600, C.danger),
                            )
                          : Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  if (p.website) _websiteChip(),
                                  for (final d in places) _placeChip(d),
                                ],
                              ),
                            ),
                      context.tr('fbl_change'),
                      _places,
                      key: const ValueKey('live_places_row'),
                    ),
                    if (going.isNotEmpty)
                      _row(
                        context.tr('fbl_audience'),
                        Text(audiences, style: T.inter(15, 600, C.ink)),
                        context.tr('fbl_change'),
                        _audience,
                        key: const ValueKey('live_audience_row'),
                      ),
                    // The post is Facebook's: a website-only live has none.
                    if (going.isNotEmpty)
                      _row(
                        context.tr('gl_post'),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: T.inter(14, 600, C.ink),
                            ),
                            if (p.link != null && p.scoreLink)
                              Text(
                                context.tr('gl_with_link'),
                                style: T.inter(12, 600, fbBlue),
                              ),
                          ],
                        ),
                        context.tr('gl_edit'),
                        _post,
                        key: const ValueKey('live_post_row'),
                      ),
                    _cameraRow(),
                  ],
                ],
              ),
            ),
          ),
          if (p.on && p.canStream) ...[
            for (final d in p.skipped)
              _Note(
                context.tr('gl_skip', {
                  'page': destinationTitle(context, d),
                  'why': placeWhy(context, d),
                }),
                red: true,
              ),
            if (places.isNotEmpty && going.isEmpty)
              _Note(context.tr('gl_none_can'), red: true),
            for (final d in p.capped)
              _Note(
                context.tr('gl_capped', {
                  'page': destinationTitle(context, d),
                  'aud': audienceLabel(context, d, d.cap),
                }),
                action: TextButton(
                  onPressed: _audience,
                  child: Text(context.tr('gl_fix')),
                ),
              ),
            if (widget.hint && p.ready) ...[
              const SizedBox(height: 12),
              Text(_hint(), textAlign: TextAlign.center, style: T.sub),
            ],
          ],
        ],
      ),
    );
  }
}

/// Where should it go live? Up to three pages and profiles, under each
/// Facebook account, the profile first. One Facebook won't let go live yet
/// is greyed out with the reason, and can be checked again.
class LivePlacesSheet extends StatefulWidget {
  final LivePlan plan;
  const LivePlacesSheet({super.key, required this.plan});
  @override
  State<LivePlacesSheet> createState() => _LivePlacesSheetState();
}

class _LivePlacesSheetState extends State<LivePlacesSheet> {
  final _checking = <String>{};
  final _said = <String, String>{}; // what the last check found, by place
  bool _full = false;
  LivePlan get p => widget.plan;

  void _tap(LiveDestination d) {
    HapticFeedback.selectionClick();
    final ok = p.toggle(d.id);
    setState(() => _full = !ok);
  }

  Future<void> _check(LiveDestination d) async {
    final repo = context.read<AppState>().repo;
    if (repo == null || _checking.contains(d.id)) return;
    setState(() => _checking.add(d.id));
    String msg;
    try {
      final v = await repo.fbCheckLive(d.id, force: true);
      await p.settings?.sync();
      p.changed();
      final now = p.byId(d.id) ?? d;
      if (!mounted) return;
      msg = v == null
          ? context.trr('gl_check_failed')
          : now.blocked == null
          ? context.trr('gl_check_ok')
          : context.trr('gl_check_no', {'why': placeWhy(context, now)});
    } catch (_) {
      if (!mounted) return;
      msg = context.trr('gl_check_failed');
    }
    setState(() {
      _checking.remove(d.id);
      _said[d.id] = msg;
    });
  }

  Future<void> _connect() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const FacebookLiveScreen()),
    );
    await p.settings?.sync();
    p.changed();
    if (mounted) setState(() {});
  }

  Widget _place(LiveDestination d) {
    final on = p.picked.contains(d.id);
    final blocked = d.blocked != null;
    final canTick = on || !blocked;
    final name = destinationTitle(context, d);
    final sub = blocked
        ? placeWhy(context, d)
        : d.kind == 'profile'
        ? context.tr('gl_profile_sub')
        : d.followerCount == null
        ? context.tr('fbl_kind_page')
        : context.tr('gl_page_n', {'n': _count(d.followerCount!)});
    final said = _said[d.id];
    return InkWell(
      key: ValueKey('place_${d.id}'),
      onTap: canTick ? () => _tap(d) : null,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
        child: Row(
          children: [
            Checkbox(
              value: on,
              onChanged: withTick(canTick ? (_) => _tap(d) : null),
            ),
            Opacity(
              opacity: blocked ? .5 : 1,
              child: FbAvatar(name, profile: d.kind == 'profile', size: 36),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: T.inter(15, 600, blocked ? C.muted : C.ink),
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    sub,
                    style: blocked ? T.inter(12.5, 500, C.overFg) : T.sub,
                  ),
                  if (blocked && d.blocked != 'expired')
                    _checking.contains(d.id)
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8),
                            child: SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : TextButton(
                            style: TextButton.styleFrom(
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(0, 36),
                              alignment: AlignmentDirectional.centerStart,
                              textStyle: T.inter(13.5, 700),
                            ),
                            onPressed: () => _check(d),
                            child: Text(context.tr('gl_check_again')),
                          ),
                  if (said != null) Text(said, style: T.help),
                ],
              ),
            ),
            if (d.id == p.main?.id && on)
              _Tag(context.tr('gl_main'), C.g100, C.g700)
            else if (blocked)
              _Tag(context.tr('gl_cant'), C.overBg, C.overFg),
          ],
        ),
      ),
    );
  }

  /// The club's website: always ticked, and can't be unticked.
  Widget _website() => Padding(
    key: const ValueKey('place_website'),
    padding: const EdgeInsets.fromLTRB(8, 4, 16, 4),
    child: Row(
      children: [
        const Checkbox(value: true, onChanged: null),
        Container(
          width: 36,
          height: 36,
          decoration: const BoxDecoration(
            color: C.g100,
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.language, size: 20, color: C.g700),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('gl_website'), style: T.inter(15, 600, C.ink)),
              Text(context.tr('gl_website_sub'), style: T.sub),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final groups = groupByAccount(
      p.pages,
      other: context.tr('fbl_account_other'),
    );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 2),
                    child: Text(context.tr('gl_where'), style: T.h2),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                    child: Text(
                      context.tr('gl_where_sub'),
                      style: _full ? T.inter(13, 600, C.danger) : T.sub,
                    ),
                  ),
                  if (p.website) _website(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 2),
                    child: Text(
                      context.tr('gl_facebook').toUpperCase(),
                      style: T.label,
                    ),
                  ),
                  if (groups.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Text(context.tr('gl_no_fb'), style: T.sub),
                    ),
                  for (final g in groups) ...[
                    if (groups.length > 1)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 2),
                        child: Text(g.name, style: T.help),
                      ),
                    for (final d in g.items) _place(d),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _connect,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(context.tr('gl_connect')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(
                      p.picked.isEmpty
                          ? context.tr('done')
                          : context.tr('gl_done_n', {'n': p.picked.length}),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Who can watch, for each place picked. A profile Facebook keeps below
/// Public says so, and where to change it once.
class LiveAudienceSheet extends StatefulWidget {
  final LivePlan plan;
  const LiveAudienceSheet({super.key, required this.plan});
  @override
  State<LiveAudienceSheet> createState() => _LiveAudienceSheetState();
}

class _LiveAudienceSheetState extends State<LiveAudienceSheet> {
  LivePlan get p => widget.plan;

  Future<void> _set(LiveDestination d, String a) async {
    if (d.audience == a) return;
    HapticFeedback.selectionClick();
    setState(() => d.audience = a);
    p.changed();
    try {
      // Kept for the club: every scorer's next live uses it.
      await p.settings?.saveDestination(d);
    } catch (_) {
      if (mounted) toast(context, context.tr('fbl_save_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = p.going;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('fbl_audience'), style: T.h2),
            Text(
              list.map((d) => destinationTitle(context, d)).join(' · '),
              style: T.sub,
            ),
            for (final d in list) ...[
              const SizedBox(height: 14),
              Text(
                d.kind == 'profile'
                    ? '${destinationTitle(context, d)} (${context.tr('fbl_kind_profile')})'
                          .toUpperCase()
                    : destinationTitle(context, d).toUpperCase(),
                style: T.label,
              ),
              for (final a in audiencesFor(d))
                InkWell(
                  key: ValueKey('aud_${d.id}_$a'),
                  onTap: () => _set(d, a),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Icon(
                          a == d.audience
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          color: a == d.audience ? C.g700 : C.muted,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                audienceLabel(context, d, a),
                                style: T.inter(15, 600, C.ink),
                              ),
                              Text(
                                context.tr(
                                  a == 'only_me' && d.kind != 'profile'
                                      ? 'fbl_aud_admins_sub'
                                      : 'fbl_aud_${a}_sub',
                                ),
                                style: T.help,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (d.kind == 'profile' && d.cap != null)
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                  decoration: BoxDecoration(
                    color: _amberBg,
                    border: Border.all(color: _amberLine),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            size: 18,
                            color: C.warn,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.tr('gl_cap_warn', {
                                'aud': audienceLabel(context, d, d.cap),
                              }),
                              style: T.inter(13, 500, _amberInk),
                            ),
                          ),
                        ],
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: TextButton(
                          onPressed: () => _openUrl(fbAppSettingsUrl),
                          child: Text(context.tr('gl_open_fb_settings')),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('done')),
            ),
          ],
        ),
      ),
    );
  }
}

/// The Facebook post: title, text, quick inserts from the match, the live
/// scorecard link, and the link as a page's first comment.
class LivePostSheet extends StatefulWidget {
  final LivePlan plan;
  final LivePostInfo info;
  const LivePostSheet({super.key, required this.plan, required this.info});
  @override
  State<LivePostSheet> createState() => _LivePostSheetState();
}

class _LivePostSheetState extends State<LivePostSheet> {
  late final _title = TextEditingController(text: widget.plan.title);
  late final _text = TextEditingController(text: widget.plan.text);
  late bool _link = widget.plan.scoreLink, _comment = widget.plan.firstComment;

  LivePlan get p => widget.plan;
  LivePostInfo get i => widget.info;

  @override
  void dispose() {
    _title.dispose();
    _text.dispose();
    super.dispose();
  }

  bool get _hasPage => p.going.any((d) => d.kind != 'profile');

  String get _linkLine => _link && p.link != null ? p.linkLabel : '';

  int get _length {
    final t = _text.text.trim();
    final l = _linkLine;
    return [
      if (t.isNotEmpty) t,
      if (l.isNotEmpty && !t.contains(p.link!)) l,
    ].join('\n\n').length;
  }

  void _insert(String s) {
    final t = _text.text;
    final sel = _text.selection;
    final at = sel.isValid ? sel.end : t.length;
    final before = t.substring(0, at), after = t.substring(at);
    final add = '${before.isEmpty || before.endsWith('\n') ? '' : '\n'}$s';
    _text.value = TextEditingValue(
      text: before + add + after,
      selection: TextSelection.collapsed(offset: (before + add).length),
    );
    setState(() {});
  }

  List<(String, String)> get _inserts => [
    (context.tr('gl_ins_teams'), '${i.teamA} ${context.tr('vs')} ${i.teamB}'),
    if (i.toss.isNotEmpty) (context.tr('gl_ins_toss'), i.toss),
    if (i.xiA.isNotEmpty || i.xiB.isNotEmpty)
      (
        context.tr('gl_ins_xi'),
        [
          if (i.xiA.isNotEmpty)
            context.tr('gl_xi', {'team': i.teamA, 'names': i.xiA.join(', ')}),
          if (i.xiB.isNotEmpty)
            context.tr('gl_xi', {'team': i.teamB, 'names': i.xiB.join(', ')}),
        ].join('\n'),
      ),
    if (i.tournament.isNotEmpty)
      (context.tr('gl_ins_tour'), '🏆 ${i.tournament}'),
    if (i.ground.isNotEmpty) (context.tr('gl_ins_ground'), '📍 ${i.ground}'),
  ];

  void _save() {
    final title = _title.text.trim();
    p.titleEdited = title.isNotEmpty && title != p.title
        ? true
        : p.titleEdited && title.isNotEmpty;
    p.textEdited = _text.text != p.text || p.textEdited;
    if (title.isNotEmpty) p.title = title;
    p.text = _text.text;
    p.scoreLink = _link;
    p.firstComment = _comment;
    // An emptied title goes back to the one made from the match.
    if (title.isEmpty) draftPost(context, p, i);
    p.changed();
    Navigator.pop(context);
  }

  void _preview() => showAppSheet(
    context,
    LivePostPreview(
      place: p.main,
      title: _title.text.trim().isEmpty ? p.title : _title.text.trim(),
      text: [
        _text.text.trim(),
        if (_linkLine.isNotEmpty && !_text.text.contains(p.link!)) _linkLine,
      ].where((x) => x.isNotEmpty).join('\n\n'),
      comment: _comment && p.link != null && _hasPage ? p.linkLabel : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final over = _length > LivePlan.textMax;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('gl_post_title'), style: T.h2),
            Text(context.tr('gl_post_sub'), style: T.sub),
            const SizedBox(height: 14),
            Text(context.tr('gl_title'), style: T.inter(13, 600, C.muted)),
            const SizedBox(height: 4),
            TextField(
              key: const ValueKey('post_title'),
              controller: _title,
              maxLength: 120,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(counterText: '', isDense: true),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.tr('gl_text'),
                    style: T.inter(13, 600, C.muted),
                  ),
                ),
                Text(
                  '$_length / ${LivePlan.textMax}',
                  style: T.inter(12, 600, over ? C.danger : C.muted),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              decoration: BoxDecoration(
                border: Border.all(color: C.inputBorder),
                borderRadius: BorderRadius.circular(R.button),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    key: const ValueKey('post_text'),
                    controller: _text,
                    minLines: 3,
                    maxLines: 8,
                    inputFormatters: [
                      LengthLimitingTextInputFormatter(LivePlan.textMax),
                    ],
                    textCapitalization: TextCapitalization.sentences,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 8),
                    ),
                  ),
                  if (_linkLine.isNotEmpty)
                    Text(_linkLine, style: T.inter(13.5, 500, fbBlue)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (label, value) in _inserts)
                  ActionChip(
                    label: Text(label, style: T.inter(12.5, 600, C.g700)),
                    visualDensity: VisualDensity.compact,
                    backgroundColor: C.g50,
                    side: const BorderSide(color: C.g100),
                    onPressed: () => _insert(value),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('gl_sw_link'), style: T.title),
              subtitle: Text(
                context.tr(
                  p.link == null ? 'gl_sw_link_private' : 'gl_sw_link_sub',
                ),
                style: T.sub,
              ),
              value: _link && p.link != null,
              onChanged: withTick(
                p.link == null ? null : (v) => setState(() => _link = v),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('gl_sw_comment'), style: T.title),
              subtitle: Text(context.tr('gl_sw_comment_sub'), style: T.sub),
              value: _comment && p.link != null && _hasPage,
              onChanged: withTick(
                p.link == null || !_hasPage
                    ? null
                    : (v) => setState(() => _comment = v),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _preview,
                    child: Text(context.tr('gl_preview')),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton(
                    onPressed: over ? null : _save,
                    child: Text(context.tr('save')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The post as fans see it on Facebook: the page, LIVE, the title and
/// text, the video, and the first comment.
class LivePostPreview extends StatelessWidget {
  final LiveDestination? place;
  final String title, text;
  final String? comment;
  const LivePostPreview({
    super.key,
    this.place,
    required this.title,
    required this.text,
    this.comment,
  });

  @override
  Widget build(BuildContext context) {
    final name = place == null
        ? context.read<AppState>().club.name
        : destinationTitle(context, place!);
    final profile = place?.kind == 'profile';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('gl_preview_title'), style: T.h2),
            const SizedBox(height: 12),
            AppCard(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      FbAvatar(name, profile: profile, size: 38),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    name,
                                    style: T.inter(14, 700, C.ink),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                _Tag(
                                  context.tr('gl_live'),
                                  C.danger,
                                  Colors.white,
                                ),
                              ],
                            ),
                            Text(
                              place == null
                                  ? ''
                                  : audienceLabel(context, place!),
                              style: T.help,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(title, style: T.inter(15, 700, C.ink)),
                  const SizedBox(height: 4),
                  Text(
                    text,
                    style: T.inter(14, 400, C.ink).copyWith(height: 1.35),
                  ),
                  const SizedBox(height: 10),
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Container(
                      decoration: BoxDecoration(
                        color: C.g900,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.videocam_outlined,
                        color: Colors.white54,
                        size: 40,
                      ),
                    ),
                  ),
                  if (comment != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FbAvatar(name, profile: profile, size: 28),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Container(
                            padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0F2F5),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(name, style: T.inter(12.5, 700, C.ink)),
                                Text(comment!, style: T.inter(13, 400, fbBlue)),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr('done')),
            ),
          ],
        ),
      ),
    );
  }
}

/// Who films: this phone, or another phone or laptop.
class LiveCameraSheet extends StatefulWidget {
  final LivePlan plan;
  const LiveCameraSheet({super.key, required this.plan});
  @override
  State<LiveCameraSheet> createState() => _LiveCameraSheetState();
}

class _LiveCameraSheetState extends State<LiveCameraSheet> {
  LivePlan get p => widget.plan;

  void _pick(LiveCam c) {
    HapticFeedback.selectionClick();
    setState(() => p.cam = c);
    p.changed();
  }

  Future<void> _done() async {
    final s = p.settings;
    if (p.cam == LiveCam.phone && s != null) {
      s
        ..strip = p.strip
        ..popups = p.strip && p.popups;
      await s.save();
    }
    if (mounted) Navigator.pop(context);
  }

  Widget _option(
    LiveCam c,
    IconData icon,
    String title,
    String sub, {
    bool enabled = true,
    Widget? extra,
  }) {
    final on = p.cam == c;
    return InkWell(
      key: ValueKey('cam_${c.name}'),
      onTap: enabled ? () => _pick(c) : null,
      child: Opacity(
        opacity: enabled ? 1 : .5,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: on ? C.g700 : C.muted,
              ),
              const SizedBox(width: 12),
              Icon(icon, size: 20, color: C.g700),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: T.inter(15, 600, C.ink)),
                    Text(sub, style: T.help),
                    ?extra,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = p.settings;
    final phoneOk = LiveStream.supported;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('gl_cam_title'), style: T.h2),
            Text(context.tr('gl_cam_sub'), style: T.sub),
            const SizedBox(height: 8),
            _option(
              LiveCam.phone,
              Icons.phone_android,
              context.tr('gl_cam_phone_t'),
              !phoneOk
                  ? context.tr('live_android_only')
                  : p.usable.length > 1
                  ? '${context.tr('gl_cam_phone_d')} ${context.tr('gl_cam_phone_one', {'page': destinationTitle(context, p.usable.first)})}'
                  : context.tr('gl_cam_phone_d'),
              enabled: phoneOk,
            ),
            _option(
              LiveCam.link,
              Icons.devices_other,
              context.tr('gl_cam_link'),
              context.tr('gl_cam_link_d'),
            ),
            // No camera: the club's relay sends the score screen to the live.
            if (p.studio)
              _option(
                LiveCam.score,
                Icons.scoreboard_outlined,
                context.tr('gl_cam_score'),
                !phoneOk
                    ? context.tr('live_android_only')
                    : context.tr('gl_cam_score_d'),
                enabled: phoneOk,
              ),
            if (p.cam == LiveCam.phone && s != null) ...[
              const SizedBox(height: 10),
              SectionLabel(context.tr('picture')),
              const SizedBox(height: 6),
              Segmented(
                options: [context.tr('sideways'), context.tr('upright')],
                index: s.upright ? 1 : 0,
                onChanged: (v) => setState(() => s.upright = v == 1),
              ),
              const SizedBox(height: 8),
              ChoiceChips<int>(
                options: [
                  (480, context.tr('res_480')),
                  (720, '720p'),
                  (1080, '1080p'),
                ],
                value: s.res,
                onChanged: (v) => setState(() => s.res = v),
              ),
            ],
            const SizedBox(height: 6),
            // The score screen is all score: no strip to choose.
            if (Features.overlaySwitches && p.cam != LiveCam.score)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr('gl_strip'), style: T.title),
                subtitle: Text(context.tr('gl_strip_sub'), style: T.sub),
                value: p.strip,
                onChanged: withTick((v) {
                  setState(
                    () => p
                      ..strip = v
                      ..popups = v,
                  );
                  p.changed();
                }),
              ),
            const SizedBox(height: 10),
            FilledButton(onPressed: _done, child: Text(context.tr('done'))),
          ],
        ),
      ),
    );
  }
}

/// Go live during a match: the same card, and a red Go live now.
class GoLiveSheet extends StatefulWidget {
  final LivePlan plan;
  final LivePostInfo info;

  /// Starts the live. True when it did: the sheet closes.
  final Future<bool> Function() onGo;
  const GoLiveSheet({
    super.key,
    required this.plan,
    required this.info,
    required this.onGo,
  });

  @override
  State<GoLiveSheet> createState() => _GoLiveSheetState();
}

class _GoLiveSheetState extends State<GoLiveSheet> {
  bool _busy = false;

  Future<void> _go() async {
    HapticFeedback.mediumImpact();
    setState(() => _busy = true);
    final ok = await widget.onGo();
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('go_live_fb'), style: T.h2),
            const SizedBox(height: 2),
            Text(context.tr('gl_sheet_sub'), style: T.sub),
            LiveSetupCard(plan: widget.plan, info: widget.info, hint: false),
            const SizedBox(height: 16),
            ListenableBuilder(
              listenable: widget.plan,
              builder: (context, _) => FilledButton.icon(
                key: const ValueKey('go_live_now'),
                style: FilledButton.styleFrom(
                  backgroundColor: C.danger,
                  minimumSize: const Size.fromHeight(50),
                ),
                onPressed: widget.plan.ready && !_busy ? _go : null,
                icon: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.circle, size: 12),
                label: Text(context.tr('gl_go_now')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One place's status while live: the post being made, live with its
/// viewers, or what Facebook said.
class LivePlaceRow extends StatelessWidget {
  final LivePlace place;
  final CameraLink link;
  final LiveDestination? dest;
  final bool open; // offer Open for the video on Facebook
  const LivePlaceRow({
    super.key,
    required this.place,
    required this.link,
    this.dest,
    this.open = false,
  });

  @override
  Widget build(BuildContext context) {
    final d = dest;
    final web = place.id == 'website';
    final name = web
        ? context.tr('gl_website')
        : d == null
        ? (place.main && link.destinationName.isNotEmpty
              ? link.destinationName
              : context.tr('fbl_live_on_fb'))
        : destinationTitle(context, d);
    final profile =
        d?.kind == 'profile' || (d == null && place.main && link.onProfile);
    final aud = d == null ? '' : audienceLabel(context, d);
    final capped =
        d != null &&
        d.kind == 'profile' &&
        d.cap != null &&
        d.audience == 'public';
    late final Widget lead;
    String sub;
    var subColor = C.muted;
    Widget? tag;
    switch (place.state) {
      case PlaceState.live:
        lead = const Icon(Icons.check_circle, size: 20, color: C.success);
        sub = web
            ? context.tr('gl_st_web_live')
            : place.viewers == null
            ? context.tr('gl_st_live0', {'aud': aud})
            : context.tr('gl_st_live', {'aud': aud, 'n': place.viewers!});
        tag = _Tag(context.tr('gl_live'), C.danger, Colors.white);
      case PlaceState.made:
        lead = const Icon(
          Icons.check_circle_outline,
          size: 20,
          color: C.success,
        );
        sub = context.tr('gl_st_made', {'aud': aud});
      case PlaceState.waiting:
        lead = const SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        );
        sub = context.tr(
          link.status() == CameraStatus.waiting && link.onAirAt == null
              ? 'gl_st_waiting'
              : 'gl_st_making',
        );
      case PlaceState.failed:
        lead = const Icon(Icons.error, size: 20, color: C.danger);
        sub = web
            ? context.tr('gl_st_web_retry')
            : place.reason != null && d != null
            ? placeWhy(context, d, place.reason)
            : place.error.isNotEmpty
            ? place.error
            : context.tr('gl_st_failed');
        subColor = C.danger;
      case PlaceState.ended:
        lead = const Icon(Icons.stop_circle_outlined, size: 20, color: C.muted);
        sub = context.tr('gl_st_ended');
    }
    if (capped &&
        (place.state == PlaceState.live || place.state == PlaceState.made)) {
      sub = context.tr(
        d.cap == 'only_me' ? 'gl_cap_only_me' : 'gl_cap_friends',
      );
      subColor = C.warn;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(width: 22, child: Center(child: lead)),
          const SizedBox(width: 8),
          if (web)
            Container(
              width: 28,
              height: 28,
              decoration: const BoxDecoration(
                color: C.g100,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.language, size: 17, color: C.g700),
            )
          else
            FbAvatar(name, profile: profile, size: 28),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: T.inter(14, 600, C.ink),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  sub,
                  style: T.inter(12, 500, subColor),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (open && place.url != null)
            TextButton(
              onPressed: () => _openUrl(place.url!),
              child: Text(context.tr('gl_open')),
            )
          else
            ?tag,
        ],
      ),
    );
  }
}

/// Each place a link goes live on, with its status. On the scoring screen
/// while the places are still starting; in the camera sheet always.
class LivePlacesList extends StatelessWidget {
  final CameraLinkController controller;
  final bool open;
  const LivePlacesList({
    super.key,
    required this.controller,
    this.open = false,
  });

  /// Whether the scoring screen shows the list: more than one place and
  /// not all live yet, or a place Facebook refused.
  static bool worthShowing(CameraLink l) {
    final places = l.places;
    if (places.any((p) => p.state == PlaceState.failed)) return true;
    return places.length > 1 &&
        places.any(
          (p) => p.state != PlaceState.live && p.state != PlaceState.ended,
        );
  }

  @override
  Widget build(BuildContext context) {
    final l = controller.active;
    if (l == null) return const SizedBox.shrink();
    final web = l.website;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (web != null) LivePlaceRow(place: web, link: l),
        for (final p in l.places)
          LivePlaceRow(
            place: p,
            link: l,
            dest: controller.placeDests[p.id],
            open: open,
          ),
      ],
    );
  }
}

/// The Facebook videos a match made, one per place, after the match: how
/// long, the most watching at once, reactions, and Open.
class MatchVideos extends StatefulWidget {
  final String matchId;
  const MatchVideos({super.key, required this.matchId});
  @override
  State<MatchVideos> createState() => _MatchVideosState();
}

class _MatchVideosState extends State<MatchVideos> {
  List<(String name, bool profile, LivePlace place, LiveFans? fans)>? _rows;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = context.read<AppState>().repo;
    if (repo == null || !repo.supportsCameraLinks) return;
    final fallback = context.trr('fbl_live_on_fb');
    try {
      final rows = await repo.cameraLinksForMatch(widget.matchId);
      if (rows.isEmpty) return;
      final s = await LiveSettings.load(repo: repo);
      final byId = {for (final d in s.destinations) d.id: d};
      final out = <(String, bool, LivePlace, LiveFans?)>[];
      for (final r in rows) {
        final l = CameraLink.fromRow(r);
        for (final id in l.placeIds) {
          final p = l.place(id);
          // Only places that went out on Facebook.
          final since = p.since ?? (p.main ? l.onAirSince : null);
          if (since == null && p.url == null) continue;
          final d = byId[id];
          final name = d == null ? (p.main ? l.destinationName : '') : d.name;
          final placed = LivePlace(
            id: p.id,
            main: p.main,
            state: p.state,
            url: p.url,
            viewers: p.viewers,
            peak: p.peak ?? (p.main ? l.fans?.peak : null),
            reactions: p.reactions ?? (p.main ? l.fans?.reactions : null),
            comments: p.comments,
            since: since,
            ended: p.ended ?? (p.main ? l.endedAt : null),
          );
          out.add((
            name.isEmpty ? fallback : name,
            d?.kind == 'profile' || (d == null && p.main && l.onProfile),
            placed,
            p.main ? l.fans : null,
          ));
        }
      }
      if (mounted && out.isNotEmpty) setState(() => _rows = out);
    } catch (e) {
      debugPrint('match videos failed: $e');
    }
  }

  String _length(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60;
    return h > 0 ? '${h}h ${m}m' : '${d.inMinutes.clamp(1, 59)}m';
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    if (rows == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: AppCard(
        padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.tr('gl_videos'), style: T.title),
            Text(context.tr('gl_videos_sub'), style: T.help),
            const SizedBox(height: 6),
            for (final (name, profile, p, _) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    FbAvatar(name, profile: profile, size: 32),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: T.inter(14, 600, C.ink),
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            [
                              p.ended == null
                                  ? context.tr('gl_still_live')
                                  : _length(p.length ?? Duration.zero),
                              if (p.peak != null)
                                context.tr('gl_peak', {'n': p.peak!}),
                              if (p.reactions != null)
                                context.tr('gl_reactions', {'n': p.reactions!}),
                              if (p.peak == null && p.reactions == null)
                                context.tr('gl_no_numbers'),
                            ].join(' · '),
                            style: T.help,
                          ),
                        ],
                      ),
                    ),
                    if (p.url != null)
                      TextButton(
                        onPressed: () => _openUrl(p.url!),
                        child: Text(context.tr('gl_open')),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Shown once on a phone, right before Facebook Login: Facebook asks who
/// can see the posts this app makes, and only Public keeps lives public.
/// Pops true to carry on to Facebook.
class FbPublicTipSheet extends StatelessWidget {
  const FbPublicTipSheet({super.key});

  static const seenKey = 'fb_public_tip_seen';

  @override
  Widget build(BuildContext context) {
    Widget choice(IconData icon, String label, bool on) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            on ? Icons.radio_button_checked : Icons.radio_button_unchecked,
            size: 20,
            color: on ? C.ink : C.muted,
          ),
          const SizedBox(width: 10),
          Icon(icon, size: 18, color: on ? fbBlue : C.muted),
          const SizedBox(width: 6),
          Text(label, style: T.inter(14, on ? 700 : 500, on ? C.ink : C.muted)),
        ],
      ),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.public, size: 40, color: fbBlue),
            const SizedBox(height: 8),
            Text(
              context.tr('gl_tip_title'),
              style: T.h2,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              context.tr('gl_tip_ask'),
              style: T.sub,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              decoration: BoxDecoration(
                color: const Color(0xFFF0F2F5),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('gl_tip_pick'),
                    style: T.inter(13, 700, fbBlue),
                  ),
                  const SizedBox(height: 6),
                  choice(Icons.public, context.tr('fbl_aud_public'), true),
                  choice(
                    Icons.people_outline,
                    context.tr('fbl_aud_friends'),
                    false,
                  ),
                  choice(
                    Icons.lock_outline,
                    context.tr('fbl_aud_only_me'),
                    false,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(context.tr('gl_tip_else'), style: T.sub),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: fbBlue,
                minimumSize: const Size.fromHeight(48),
              ),
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.tr('gl_tip_go')),
            ),
          ],
        ),
      ),
    );
  }
}
