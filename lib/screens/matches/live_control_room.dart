import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../l10n/strings.dart';
import '../../live/camera_link.dart';
import '../../live/live_stream.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'drone_sheets.dart' show droneStage, droneStatus;
import 'live_destinations.dart';
import 'live_setup_card.dart' show placeWhy;

/// The live's control room: every source (camera, drone) and every output
/// (club website, each Facebook place) on one card each, with a small
/// status label and its own switch, like a broadcast app's output panel.
///
/// The labels are short words in a fixed-size pill next to the name, and
/// the name and the line under it shrink first, so the rows keep their
/// shape in any state, in Urdu and with large text.
class LiveControlRoom extends StatelessWidget {
  final CameraLinkController controller;
  final VoidCallback? onFans;
  final String? fansLabel; // "Facebook post · 120 watching"
  final DateTime? now;
  const LiveControlRoom({super.key, required this.controller, this.onFans, this.fansLabel, this.now});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final l = c.active;
    if (l == null) return const SizedBox.shrink();
    final at = now ?? DateTime.now();
    final web = c.websiteVideo ? l.website : null;
    final places = l.places;
    final ended = l.endedPlaces;
    final failed = places.any((p) => p.state == PlaceState.failed);
    final capped = places.any((p) {
      final d = c.placeDests[p.id];
      return d != null && d.kind == 'profile' && d.cap != null && d.audience == 'public' && p.state != PlaceState.ended;
    });
    // Outputs that are on, out of those still in play.
    final open = [
      if (web != null && l.websiteOn && web.state != PlaceState.ended) web,
      for (final p in places)
        if (p.state != PlaceState.ended) p,
    ];
    final total = (web == null ? 0 : 1) + places.where((p) => p.state != PlaceState.ended).length;
    final on = open.where((p) => p.state == PlaceState.live).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _Head(context.tr('cr_sources')),
      AppCard(
        padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
        child: Column(children: [
          _CameraRow(link: l, now: at),
          if (c.studioOn) ...[
            const Divider(height: 1),
            _DroneRow(controller: c, link: l, now: at),
          ],
        ]),
      ),
      const SizedBox(height: 14),
      _Head(
        context.tr('cr_outputs'),
        trailing: total == 0 ? null : context.tr('cr_on_n', {'n': on, 'm': total}),
      ),
      AppCard(
        padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
        child: Column(children: [
          if (web != null) _WebsiteRow(controller: c, link: l, place: web),
          for (final (i, p) in places.indexed) ...[
            if (i > 0 || web != null) const Divider(height: 1),
            _PlaceRow(controller: c, link: l, place: p, dest: c.placeDests[p.id]),
          ],
          for (final p in ended) ...[
            const Divider(height: 1),
            _PlaceRow(controller: c, link: l, place: p, dest: c.placeDests[p.id]),
          ],
          if (web == null && places.isEmpty && ended.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(context.tr('lp_no_places'), style: T.sub),
            ),
        ]),
      ),
      if (capped) ...[
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF8E8),
            border: Border.all(color: const Color(0xFFF0DDAE)),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(context.tr('gl_fix_tip'), style: T.inter(13, 500, const Color(0xFF5C3600))),
        ),
      ],
      if (failed) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('places_retry'),
          onPressed: () async {
            toast(context, context.tr('gl_retrying'));
            try {
              await c.retry();
            } catch (_) {
              if (context.mounted) toast(context, context.tr('cam_action_failed'));
            }
          },
          icon: const Icon(Icons.refresh),
          label: Text(context.tr('gl_retry')),
        ),
      ],
      if (onFans != null && l.facebookOn) ...[
        const SizedBox(height: 12),
        FilledButton.tonalIcon(
          onPressed: onFans,
          icon: const Icon(Icons.groups_outlined),
          label: Text(fansLabel ?? context.tr('fans_title'), maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      ],
    ]);
  }
}

/// A section name over a card, with an optional count on the right.
class _Head extends StatelessWidget {
  final String text;
  final String? trailing;
  const _Head(this.text, {this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
        child: Row(children: [
          Expanded(
            child: Text(text.toUpperCase(), style: T.inter(12, 800, C.muted).copyWith(letterSpacing: .6),
                maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          if (trailing != null) Text(trailing!, style: T.inter(12, 700, C.muted), maxLines: 1),
        ]),
      );
}

/// The kinds of status label, each with its colours.
enum Tone { live, good, warn, bad, idle }

/// A small status label: one short word, never wraps, and grows only a
/// little with large text so it can't push the row apart.
class StatusPill extends StatelessWidget {
  final String text;
  final Tone tone;
  const StatusPill(this.text, this.tone, {super.key});

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg) = switch (tone) {
      Tone.live => (C.danger, Colors.white),
      Tone.good => (const Color(0xFFDDF3E6), const Color(0xFF14653A)),
      Tone.warn => (const Color(0xFFFFF1D6), const Color(0xFF7A4800)),
      Tone.bad => (const Color(0xFFFDE2E1), const Color(0xFFA61E1E)),
      Tone.idle => (C.segBg, C.muted),
    };
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 96),
        child: Container(
          // Urdu's script hangs lower: a little more room under it.
          padding: Directionality.of(context) == TextDirection.rtl
              ? const EdgeInsets.fromLTRB(6, 0, 6, 5)
              : const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (tone == Tone.live) ...[
              Container(width: 5, height: 5, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: T.inter(10, 800, fg).copyWith(letterSpacing: .3),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One row: a picture, the name with its label, one or two lines on how it
/// is doing, and the switch (or nothing, for the camera).
class _Row extends StatelessWidget {
  final Widget lead;
  final String name;
  final StatusPill pill;
  final String sub;
  final Color subColor;
  final String? sub2;
  final Widget? trailing;
  final Key? rowKey;
  const _Row({
    required this.lead,
    required this.name,
    required this.pill,
    required this.sub,
    this.subColor = C.muted,
    this.sub2,
    this.trailing,
    this.rowKey,
  });

  @override
  Widget build(BuildContext context) => Padding(
        key: rowKey,
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          SizedBox(width: 32, child: Center(child: lead)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(name, style: T.inter(14, 700, C.ink), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
                const SizedBox(width: 6),
                pill,
              ]),
              if (sub.isNotEmpty)
                Text(sub, style: T.inter(12, 500, subColor), maxLines: 2, overflow: TextOverflow.ellipsis),
              if (sub2 != null)
                Text(sub2!, style: T.inter(12, 600, C.warn), maxLines: 2, overflow: TextOverflow.ellipsis),
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 4), trailing!] else const SizedBox(width: 8),
        ]),
      );
}

Widget _icon(IconData i, {Color bg = C.g100, Color fg = C.g700}) => Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Icon(i, size: 18, color: fg),
    );

class _CameraRow extends StatelessWidget {
  final CameraLink link;
  final DateTime now;
  const _CameraRow({required this.link, required this.now});

  @override
  Widget build(BuildContext context) {
    final l = link;
    final st = l.status(now);
    final pill = switch (st) {
      CameraStatus.live when l.weakSignal => StatusPill(context.tr('cr_p_weak'), Tone.warn),
      CameraStatus.live => StatusPill(context.tr('cr_p_live'), Tone.good),
      CameraStatus.reconnecting => StatusPill(context.tr('cr_p_retrying'), Tone.warn),
      CameraStatus.lost => StatusPill(context.tr('cr_p_lost'), Tone.bad),
      CameraStatus.ended => StatusPill(context.tr('cr_p_ended'), Tone.idle),
      CameraStatus.waiting => StatusPill(context.tr('cr_p_waiting'), Tone.idle),
    };
    final sub = switch (st) {
      CameraStatus.live => [
          if (l.device.isNotEmpty) l.device,
          if (l.height > 0) '${l.height}p',
          if (l.kbps > 0) '${(l.kbps / 1000).toStringAsFixed(1)} Mbps',
          if (l.fps > 0) '${l.fps} fps',
        ].join(' · '),
      CameraStatus.reconnecting => context.trr('cam_reconnecting', {'n': '${l.attempt < 1 ? 1 : l.attempt}'}),
      CameraStatus.lost => context.tr('cam_lost'),
      CameraStatus.ended => context.tr('gl_st_ended'),
      CameraStatus.waiting => context.tr('cam_waiting'),
    };
    final lag = l.cameraLag;
    final warnColor = st == CameraStatus.live && (l.weakSignal || (l.kbps > 0 && l.kbps < 700));
    return _Row(
      rowKey: const ValueKey('cr_camera'),
      lead: _icon(Icons.videocam_rounded),
      name: context.tr('lp_tab_camera'),
      pill: pill,
      sub: sub,
      subColor: warnColor ? C.warn : C.muted,
      sub2: st != CameraStatus.live
          ? null
          : l.weakSignal
              ? context.tr('cr_weak', {'n': l.lossPct})
              : lag != null && lag >= 1
                  ? context.tr('cr_lag', {'s': lag.toStringAsFixed(1)})
                  : null,
    );
  }
}

class _DroneRow extends StatelessWidget {
  final CameraLinkController controller;
  final CameraLink link;
  final DateTime now;
  const _DroneRow({required this.controller, required this.link, required this.now});

  @override
  Widget build(BuildContext context) {
    final c = controller, l = link;
    final stage = droneStage(c, l, now);
    final view = l.droneView(now);
    final asked = l.droneAsked(now);
    final pill = view != 'off'
        ? StatusPill(context.tr('cr_p_on_air'), Tone.live)
        : switch (stage) {
            'ready' => StatusPill(context.tr('cr_p_ready'), Tone.good),
            'weak' => StatusPill(context.tr('cr_p_weak'), Tone.warn),
            'nopicture' => StatusPill(context.tr('cr_p_nopic'), Tone.warn),
            'lost' || 'gone' => StatusPill(context.tr('cr_p_lost'), Tone.bad),
            'connecting' || 'waiting' => StatusPill(context.tr('cr_p_waiting'), Tone.idle),
            _ => StatusPill(context.tr('cr_p_off'), Tone.idle),
          };
    final can = asked || l.droneSending(now);
    return _Row(
      rowKey: const ValueKey('cr_drone'),
      lead: _icon(Icons.flight_rounded),
      name: context.tr('drone_title'),
      pill: pill,
      sub: stage == 'notset' && view == 'off' ? context.tr('cr_drone_setup') : droneStatus(context, l, now, c),
      trailing: Switch(
        key: const ValueKey('cr_drone_switch'),
        value: asked,
        onChanged: !can
            ? null
            : (v) async {
                HapticFeedback.selectionClick();
                try {
                  if (v) {
                    await c.showDrone('full', null);
                  } else {
                    await c.droneBack();
                  }
                } catch (_) {
                  if (context.mounted) toast(context, context.tr('cam_action_failed'));
                }
              },
      ),
    );
  }
}

class _WebsiteRow extends StatelessWidget {
  final CameraLinkController controller;
  final CameraLink link;
  final LivePlace place;
  const _WebsiteRow({required this.controller, required this.link, required this.place});

  @override
  Widget build(BuildContext context) {
    final l = link;
    final ended = place.state == PlaceState.ended;
    final (StatusPill pill, String sub, Color subColor) = ended
        ? (StatusPill(context.tr('cr_p_ended'), Tone.idle), context.tr('gl_st_ended'), C.muted)
        : !l.websiteOn
            ? (StatusPill(context.tr('cr_p_off'), Tone.idle), context.tr('cr_web_off'), C.muted)
            : switch (place.state) {
                PlaceState.live => (StatusPill(context.tr('cr_p_live'), Tone.live), context.tr('gl_st_web_live'), C.muted),
                PlaceState.failed => (StatusPill(context.tr('cr_p_failed'), Tone.bad), context.tr('gl_st_web_retry'), C.danger),
                _ => (StatusPill(context.tr('cr_p_waiting'), Tone.idle), context.tr('gl_st_waiting'), C.muted),
              };
    return _Row(
      rowKey: const ValueKey('cr_website'),
      lead: _icon(Icons.language),
      name: context.tr('gl_website'),
      pill: pill,
      sub: sub,
      subColor: subColor,
      trailing: Switch(
        key: const ValueKey('cr_website_switch'),
        value: l.websiteOn && !ended,
        onChanged: ended
            ? null
            : (v) async {
                HapticFeedback.selectionClick();
                try {
                  await controller.setWebsite(v);
                  if (context.mounted) toast(context, context.tr(v ? 'cr_web_on_done' : 'cr_web_off_done'));
                } catch (_) {
                  if (context.mounted) toast(context, context.tr('cam_action_failed'));
                }
              },
      ),
    );
  }
}

class _PlaceRow extends StatelessWidget {
  final CameraLinkController controller;
  final CameraLink link;
  final LivePlace place;
  final LiveDestination? dest;
  const _PlaceRow({required this.controller, required this.link, required this.place, this.dest});

  @override
  Widget build(BuildContext context) {
    final l = link, d = dest, p = place;
    final name = d == null
        ? (p.main && l.destinationName.isNotEmpty ? l.destinationName : context.tr('fbl_live_on_fb'))
        : destinationTitle(context, d);
    final profile = d?.kind == 'profile' || (d == null && p.main && l.onProfile);
    final aud = d == null ? '' : audienceLabel(context, d);
    final capped = d != null && d.kind == 'profile' && d.cap != null && d.audience == 'public';
    var subColor = C.muted;
    final StatusPill pill;
    String sub;
    switch (p.state) {
      case PlaceState.live:
        pill = StatusPill(context.tr('cr_p_live'), Tone.live);
        sub = p.viewers == null ? context.tr('gl_st_live0', {'aud': aud}) : context.tr('gl_st_live', {'aud': aud, 'n': p.viewers!});
      case PlaceState.made:
        pill = StatusPill(context.tr('cr_p_starting'), Tone.warn);
        sub = context.tr('gl_st_made', {'aud': aud});
      case PlaceState.waiting:
        pill = StatusPill(context.tr('cr_p_waiting'), Tone.idle);
        sub = context.tr(l.status() == CameraStatus.waiting && l.onAirAt == null ? 'gl_st_waiting' : 'gl_st_making');
      case PlaceState.failed:
        pill = StatusPill(context.tr('cr_p_failed'), Tone.bad);
        sub = p.reason != null && d != null
            ? placeWhy(context, d, p.reason)
            : p.error.isNotEmpty
                ? p.error
                : context.tr('gl_st_failed');
        subColor = C.danger;
      case PlaceState.ended:
        pill = StatusPill(context.tr('cr_p_ended'), Tone.idle);
        sub = p.ended == null ? context.tr('gl_st_ended') : context.since(p.ended!, suffix: true);
    }
    if (capped && (p.state == PlaceState.live || p.state == PlaceState.made)) {
      sub = context.tr(d.cap == 'only_me' ? 'gl_cap_only_me' : 'gl_cap_friends');
      subColor = C.warn;
    }
    final ended = p.state == PlaceState.ended;
    return _Row(
      rowKey: ValueKey('cr_place_${p.id}'),
      lead: FbAvatar(name, profile: profile, size: 30),
      name: name,
      pill: pill,
      sub: sub,
      subColor: subColor,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (p.url != null)
          IconButton(
            tooltip: context.tr('gl_open'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.open_in_new_rounded, size: 18, color: C.muted),
            onPressed: () => launchUrl(Uri.parse(p.url!), mode: LaunchMode.externalApplication),
          ),
        Switch(
          key: ValueKey('cr_place_switch_${p.id}'),
          value: !ended,
          onChanged: ended ? null : (v) => v ? null : _end(context, name),
        ),
      ]),
    );
  }

  Future<void> _end(BuildContext context, String name) async {
    final c = controller, l = link;
    if (!c.canEndPlace(place.id)) {
      toast(context, context.tr('cr_main_last'));
      return;
    }
    final started = l.onAirAt != null || l.liveSince != null;
    final yes = await confirmDialog(
      context,
      icon: Icons.stop_circle_outlined,
      danger: started,
      title: context.tr(started ? 'cr_end_q' : 'cr_skip_q', {'name': name}),
      body: context.tr(started ? 'cr_end_body' : 'cr_skip_body'),
      yes: context.tr(started ? 'cr_end_yes' : 'cr_skip_yes'),
    );
    if (!yes || !context.mounted) return;
    try {
      await c.endPlace(place.id);
      if (context.mounted && started) toast(context, context.tr('cr_ended_done', {'name': name}));
    } catch (_) {
      if (context.mounted) toast(context, context.tr('cam_action_failed'));
    }
  }
}
