import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/features.dart';
import '../../l10n/strings.dart';
import '../../live/camera_link.dart';
import '../../live/live_stream.dart';
import '../../public/share_sheet.dart' show QrPainter;
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import 'drone_sheets.dart';
import 'live_destinations.dart';
import 'live_setup_card.dart' show LivePlacesList;
import '../../widgets/touch.dart' show withTick;

String _clock(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

String _quality(BuildContext context, CameraLink l) {
  final k = l.kbps;
  final word = k >= 1500 ? context.tr('cam_good') : k >= 700 ? context.tr('cam_fair') : context.tr('cam_weak');
  return [if (k > 0) word, if (l.height > 0) '${l.height}p'].join(' · ');
}

String _device(BuildContext context, CameraLink l) =>
    l.device.isEmpty ? context.tr('cam_the_camera') : l.device;

IconData _batteryIcon(CameraLink l) {
  final b = l.battery ?? 0;
  if (l.charging) return Icons.battery_charging_full;
  if (b >= 90) return Icons.battery_full;
  if (b >= 70) return Icons.battery_5_bar;
  if (b >= 50) return Icons.battery_4_bar;
  if (b >= 30) return Icons.battery_3_bar;
  if (b > 20) return Icons.battery_2_bar;
  return Icons.battery_alert;
}

/// The filming phone's battery as a small icon and percent. Null when its
/// browser doesn't tell.
/// Starts the live video before the camera joins (the studio shows the
/// score until then).
Future<void> _goLiveNow(BuildContext context, CameraLinkController c) async {
  HapticFeedback.mediumImpact();
  try {
    await c.goLive();
  } catch (_) {
    if (context.mounted) toast(context, context.tr('cam_go_live_failed'));
  }
}

/// Makes this phone the director after the scorer agrees.
Future<void> _takeOver(BuildContext context, CameraLinkController c) async {
  final name = c.active?.directorName ?? '';
  final yes = await confirmDialog(
    context,
    icon: Icons.swap_horiz_rounded,
    title: context.tr('cam_take_over_q'),
    body: context.trr('cam_take_over_body', {'name': name}),
    yes: context.tr('cam_take_over'),
  );
  if (!yes || !context.mounted) return;
  try {
    await c.takeOver();
    if (context.mounted) toast(context, context.tr('cam_took_over'));
  } catch (_) {
    if (context.mounted) toast(context, context.tr('cam_take_over_failed'));
  }
}

/// Allows or denies a device waiting at the camera link.
Future<void> _decide(BuildContext context, CameraLinkController c, CameraDevice d, bool allow) async {
  HapticFeedback.selectionClick();
  try {
    if (allow) {
      if (!await c.allow(d) && context.mounted) toast(context, context.tr('cam_allow_taken'));
    } else {
      await c.deny(d);
    }
  } catch (_) {
    if (context.mounted) toast(context, context.tr('cam_action_failed'));
  }
}

/// What viewers see, as the studio reports it.
String _showing(BuildContext context, CameraLink l) => context.tr(switch (l.studioBackground) {
      'camera' => 'cam_show_camera',
      'held' => 'cam_show_held',
      'drone' => 'cam_show_drone',
      _ => 'cam_show_score',
    });

Widget? _batteryBadge(CameraLink l, Color fg, Color low) {
  final b = l.battery;
  if (b == null) return null;
  final c = l.batteryLow ? low : fg;
  return Row(mainAxisSize: MainAxisSize.min, children: [
    Icon(_batteryIcon(l), size: 18, color: c),
    const SizedBox(width: 2),
    Text('$b%', style: T.inter(12, 700, c)),
  ]);
}

/// "3 places · 214 watching" when the live goes to more than one place.
String _places(BuildContext context, CameraLink l) {
  final n = l.placeIds.length;
  if (n < 2) return '';
  final v = l.fans?.allViewers ?? l.fans?.viewers;
  return v == null ? context.tr('gl_live_on_n', {'n': n}) : context.tr('gl_bar_places', {'n': n, 'v': v});
}

/// "Facebook post", with the viewer count when Facebook shares it.
String _fansLabel(BuildContext context, CameraLink l) {
  final v = l.fans?.viewers;
  return v == null ? context.tr('fans_title') : '${context.tr('fans_title')} · ${context.trr('fans_watching', {'n': '$v'})}';
}

/// The strip under the app bar: offers a camera link, then shows how the
/// camera is doing. Tapping it opens the link or the camera's controls.
class CameraLinkBar extends StatefulWidget {
  final CameraLinkController controller;
  final VoidCallback onCreate, onManage, onResend;
  final bool compact; // phone sideways: one short line
  const CameraLinkBar({
    super.key,
    required this.controller,
    required this.onCreate,
    required this.onManage,
    required this.onResend,
    this.compact = false,
  });
  @override
  State<CameraLinkBar> createState() => _CameraLinkBarState();
}

class _CameraLinkBarState extends State<CameraLinkBar> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    // The on-air clock and "last seen" move every second.
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.controller.active != null) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _tick?.cancel();
    super.dispose();
  }

  DateTime? _droneToldFor; // the cut whose drone loss the scorer was told about

  void _changed() {
    if (!mounted) return;
    setState(() {});
    // The drone was lost on screen: viewers are back on the ground camera.
    final l = widget.controller.active;
    if (l != null && l.droneCutLost && l.droneCutAt != _droneToldFor) {
      _droneToldFor = l.droneCutAt;
      toast(context, context.tr('drone_lost_toast'));
    }
  }

  Widget _pill(String text, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14)),
        child: Text(text, style: T.inter(12, 700, fg), maxLines: 1, overflow: TextOverflow.ellipsis),
      );

  Widget _bar({
    required Color bg,
    Widget? lead,
    required String title,
    String? sub,
    required Color fg,
    Color? subFg,
    Widget? badge,
    required Widget action,
    VoidCallback? onTap,
    bool leadSaysIt = true,
  }) {
    final compact = widget.compact;
    return Material(
      color: bg,
      child: InkWell(
        onTap: onTap,
        // One thin line, but never under a thumb's 48.
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.center,
          child: Padding(
          padding: EdgeInsets.fromLTRB(compact ? 10 : 14, compact ? 2 : 8, 8, compact ? 2 : 8),
          // On a narrow phone the status pill says enough: the title would be
          // squeezed to a letter or two per line, so it is left out and the
          // pill itself shortens if it must.
          child: LayoutBuilder(builder: (context, box) {
            final narrow = leadSaysIt && lead != null && box.maxWidth < 400;
            return Row(children: [
              if (narrow)
                Expanded(child: Align(alignment: AlignmentDirectional.centerStart, child: lead))
              else ...[
                if (lead != null) ...[lead, const SizedBox(width: 10)],
              ],
              if (!narrow)
                Expanded(
                  child: compact
                      ? Text(sub == null ? title : '$title · $sub',
                          maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(13, 600, fg))
                      : Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, 600, fg)),
                          if (sub != null)
                            Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: T.inter(12, 400, subFg ?? fg)),
                        ]),
                ),
              if (badge != null) ...[const SizedBox(width: 8), badge],
              const SizedBox(width: 8),
              action,
            ]);
          }),
        ),
        ),
      ),
    );
  }

  /// While the drone sends: a Drone button before Manage (cut to it), or
  /// Back while it is on screen.
  Widget _withDrone(BuildContext context, CameraLink l, DateTime now, bool small, Widget manage) {
    final c = widget.controller;
    if (!c.studioOn || !l.droneSending(now)) return manage;
    final on = l.droneView(now) != 'off';
    final weak = l.droneState(now) == 'weak';
    final drone = FilledButton.icon(
      key: const ValueKey('bar_drone'),
      style: FilledButton.styleFrom(
        backgroundColor: on || weak ? C.gold : Colors.white,
        foregroundColor: C.g900,
        minimumSize: Size(0, small ? 30 : 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        textStyle: T.inter(13, 700, C.g900),
      ),
      onPressed: on ? () => droneBack(context, c) : () => openDroneCut(context, c),
      icon: Icon(on ? Icons.videocam_outlined : Icons.flight_rounded, size: 18),
      label: Text(context.tr(on ? 'drone_back_short' : 'drone_title')),
    );
    return Row(mainAxisSize: MainAxisSize.min, children: [drone, const SizedBox(width: 6), manage]);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final l = c.active;
    final now = DateTime.now();
    final small = widget.compact;
    ButtonStyle tight(Color bg, Color fg) => FilledButton.styleFrom(
          backgroundColor: bg,
          foregroundColor: fg,
          minimumSize: Size(0, small ? 30 : 40),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: T.inter(13, 600, fg),
        );
    final textTight = small ? TextButton.styleFrom(minimumSize: const Size(0, 30)) : null;

    if (l == null) {
      return _bar(
        bg: C.g50,
        lead: small ? null : const IconCircle(Icons.videocam_outlined),
        title: context.tr('cam_bar_title'),
        sub: context.tr('cam_bar_sub'),
        fg: C.ink,
        subFg: C.muted,
        onTap: c.loading ? null : widget.onCreate,
        action: FilledButton.icon(
          style: tight(C.g700, Colors.white),
          onPressed: c.loading ? null : widget.onCreate,
          icon: const Icon(Icons.link, size: 18),
          label: Text(context.tr('cam_link')),
        ),
      );
    }

    final st = l.status(now);
    // A phone opened the link and waits for the scorer.
    final ask = c.asking;
    if (ask != null && st != CameraStatus.ended) {
      return _bar(
        bg: const Color(0xFFFFF1D6),
        lead: small ? null : const Icon(Icons.phonelink_lock_outlined, color: Color(0xFF8A5200)),
        title: context.tr('cam_wants'),
        sub: context.trr('cam_wants_sub', {
          'device': ask.name.isEmpty ? context.tr('cam_dev_unknown') : ask.name,
          'code': ask.code,
        }),
        fg: const Color(0xFF5C3600),
        subFg: const Color(0xFF8A5200),
        onTap: widget.onManage,
        leadSaysIt: false,
        action: Row(mainAxisSize: MainAxisSize.min, children: [
          TextButton(style: textTight, onPressed: () => _decide(context, c, ask, false), child: Text(context.tr('cam_deny'))),
          const SizedBox(width: 4),
          FilledButton(
            style: tight(C.g700, Colors.white),
            onPressed: () => _decide(context, c, ask, true),
            child: Text(context.tr('cam_allow')),
          ),
        ]),
      );
    }
    // Another scorer's phone runs the live: this one only watches.
    if (st != CameraStatus.ended && l.director != null && c.deviceId != null && l.director != c.deviceId) {
      final quiet = l.directorQuiet(now);
      final name = l.directorName ?? '';
      if (quiet || c.viewOnly) {
        return _bar(
          bg: quiet ? const Color(0xFFFFF1D6) : C.g50,
          lead: small ? null : Icon(quiet ? Icons.phonelink_erase_rounded : Icons.visibility_outlined,
              color: quiet ? const Color(0xFF8A5200) : C.g700),
          title: context.trr(quiet ? 'cam_director_quiet' : 'cam_view_only', {'name': name}),
          sub: small ? null : context.tr(quiet ? 'cam_director_quiet_sub' : 'cam_view_only_sub'),
          fg: quiet ? const Color(0xFF5C3600) : C.ink,
          subFg: quiet ? const Color(0xFF8A5200) : C.muted,
          onTap: widget.onManage,
          leadSaysIt: false,
          action: FilledButton(
            style: tight(quiet ? const Color(0xFF8A5200) : C.g700, Colors.white),
            onPressed: () => _takeOver(context, c),
            child: Text(context.tr('cam_take_over')),
          ),
        );
      }
    }
    // The studio holds the live: it goes on while the camera is away.
    if (c.studioOn && st != CameraStatus.live && l.studioLive(now)) {
      final away = l.liveSince != null || l.seenAt != null;
      return _bar(
        bg: C.g900,
        lead: _pill('● ${context.tr('cam_on_air')} ${_clock(now.difference(l.onAirSince ?? now))}', C.danger, Colors.white),
        title: _showing(context, l),
        sub: context.tr(away ? 'cam_studio_away' : 'cam_studio_wait'),
        fg: Colors.white,
        subFg: C.gold,
        onTap: widget.onManage,
        action: _withDrone(context, l, now, small,
            FilledButton(
                style: tight(const Color(0x33FFFFFF), Colors.white), onPressed: widget.onManage, child: Text(context.tr('cam_manage')))),
      );
    }
    if (c.studioOn && st == CameraStatus.waiting && l.onAirAt != null) {
      return _bar(
        bg: C.g900,
        lead: const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
        title: context.tr('cam_starting'),
        sub: context.tr('cam_studio_wait'),
        fg: Colors.white,
        subFg: const Color(0xFFCFE7DC),
        onTap: widget.onManage,
        leadSaysIt: false,
        action: FilledButton(
            style: tight(const Color(0x33FFFFFF), Colors.white), onPressed: widget.onManage, child: Text(context.tr('cam_manage'))),
      );
    }

    switch (st) {
      case CameraStatus.live:
        // From Go live when the studio started the live: a camera joining
        // later doesn't restart the clock.
        final onAir = now.difference(l.onAirSince ?? now);
        final failed = l.places.any((p) => p.state == PlaceState.failed);
        final warn = l.relayState == 'retrying' || l.batteryLow || failed;
        final fb = l.relayState == 'retrying'
            ? context.tr('cam_fb_retrying')
            : l.batteryLow
                ? context.tr('cam_battery_low')
                : [
                    _places(context, l),
                    if (failed) context.tr('gl_st_failed'),
                    _quality(context, l),
                    if (l.mic == false) context.tr('cam_no_sound'),
                  ].where((x) => x.isNotEmpty).join(' · ');
        return _bar(
          bg: C.g900,
          lead: _pill('● ${context.tr('cam_on_air')} ${_clock(onAir)}', C.danger, Colors.white),
          title: _device(context, l),
          sub: fb.isEmpty ? null : fb,
          fg: Colors.white,
          subFg: warn ? C.gold : const Color(0xFFCFE7DC),
          badge: _batteryBadge(l, Colors.white, C.gold),
          onTap: widget.onManage,
          action: _withDrone(context, l, now, small,
              FilledButton(
                  style: tight(const Color(0x33FFFFFF), Colors.white), onPressed: widget.onManage, child: Text(context.tr('cam_manage')))),
        );
      case CameraStatus.reconnecting:
      case CameraStatus.lost:
        final lost = st == CameraStatus.lost;
        final ago = l.seenAt == null ? '' : context.since(l.seenAt!, now: now, floor: true);
        return _bar(
          bg: const Color(0xFFFFF1D6),
          lead: _pill(
              lost
                  ? context.tr('cam_lost')
                  : context.trr('cam_reconnecting', {'n': '${l.attempt < 1 ? 1 : l.attempt}'}),
              const Color(0xFF8A5200),
              Colors.white),
          title: lost ? context.trr('cam_last_seen', {'ago': ago}) : context.tr('cam_weak_signal'),
          sub: small ? null : context.tr(lost && l.batteryLow ? 'cam_lost_battery' : 'cam_keep_scoring'),
          fg: const Color(0xFF5C3600),
          badge: _batteryBadge(l, const Color(0xFF5C3600), C.danger),
          onTap: widget.onManage,
          action: TextButton(style: textTight, onPressed: widget.onManage, child: Text(context.tr('cam_manage'))),
        );
      case CameraStatus.waiting:
        final mins = now.difference(l.createdAt).inMinutes;
        // The camera page is open but not on air yet.
        final open = l.seenAt != null && now.difference(l.seenAt!).inSeconds <= 10;
        return _bar(
          bg: C.g50,
          lead: Container(
              width: 10, height: 10, decoration: const BoxDecoration(color: C.success, shape: BoxShape.circle)),
          title: open ? context.trr('cam_opened', {'device': _device(context, l)}) : context.tr('cam_waiting'),
          sub: mins < 1 ? context.tr('cam_link_just_now') : context.trr('cam_link_ago', {'n': '$mins'}),
          fg: C.ink,
          subFg: C.muted,
          badge: open ? _batteryBadge(l, C.ink, C.danger) : null,
          onTap: widget.onManage,
          leadSaysIt: false, // the lead is only a dot
          action: c.studioOn
              ? FilledButton.icon(
                  style: tight(C.danger, Colors.white),
                  onPressed: () => _goLiveNow(context, c),
                  icon: const Icon(Icons.sensors, size: 18),
                  label: Text(context.tr('cam_go_live')),
                )
              : TextButton(style: textTight, onPressed: widget.onResend, child: Text(context.tr('cam_send_again'))),
        );
      case CameraStatus.ended:
        return const SizedBox.shrink();
    }
  }
}

/// Pick where the video goes, make the link, then send it to whoever films.
class CameraLinkSheet extends StatefulWidget {
  final CameraLinkController controller;
  final LiveSettings settings;
  final String title, subtitle;
  final Map<String, dynamic> Function() overlay;
  const CameraLinkSheet({
    super.key,
    required this.controller,
    required this.settings,
    required this.title,
    required this.subtitle,
    required this.overlay,
  });
  @override
  State<CameraLinkSheet> createState() => _CameraLinkSheetState();
}

class _CameraLinkSheetState extends State<CameraLinkSheet> {
  bool _busy = false;
  String? _error;

  CameraLink? get _link => widget.controller.active;

  @override
  void initState() {
    super.initState();
    // Sending the link again: new devices may join for another 30 minutes.
    if (_link != null) widget.controller.renewJoin();
  }

  Future<void> _make() async {
    final s = widget.settings;
    var d = s.current;
    if (d == null) {
      setState(() => _error = context.tr('cam_pick_dest'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // The link points at the destination's row in the club's database.
      if (!d.hasDbId || d.pending) {
        await s.saveDestination(d);
        await s.sync();
        d = s.destinations.where((x) => x.id == s.currentId).firstOrNull ?? d;
      }
      if (!d.hasDbId || d.pending) throw StateError('destination not saved');
      await widget.controller.create(
        destinationId: d.id,
        title: widget.title,
        subtitle: widget.subtitle,
        overlay: widget.overlay(),
      );
    } catch (e) {
      if (mounted) setState(() => _error = context.tr('cam_make_failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _message(CameraLink l) => context.trr('cam_share_text', {'match': widget.title, 'link': l.url});

  @override
  Widget build(BuildContext context) {
    final l = _link;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('cam_sheet_title'), style: T.h2),
        const SizedBox(height: 14),
        if (l == null) ...[
          SectionLabel(context.tr('cam_step1')),
          const SizedBox(height: 6),
          DestinationList(settings: widget.settings, onChanged: () => setState(() {})),
          const SizedBox(height: 14),
          if (_error != null) ...[
            Text(_error!, style: T.inter(13, 500, C.danger)),
            const SizedBox(height: 8),
          ],
          FilledButton.icon(
            onPressed: _busy || widget.settings.current == null ? null : _make,
            icon: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.link),
            label: Text(context.tr('cam_make')),
          ),
        ] else ...[
          SectionLabel(context.tr('cam_step2')),
          const SizedBox(height: 6),
          PairingQr(controller: widget.controller),
          const SizedBox(height: 14),
          Text(context.tr('cam_send_title'), style: T.inter(14, 700, C.ink)),
          const SizedBox(height: 4),
          SelectableText(l.url.replaceFirst(RegExp(r'^https?://'), ''),
              style: T.inter(13, 600, C.ink), textDirection: TextDirection.ltr),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('cam_approval')),
            value: widget.controller.approval,
            onChanged: withTick((v) async {
              setState(() {});
              try {
                await widget.controller.setApproval(v);
              } catch (_) {
                if (context.mounted) toast(context, context.tr('cam_action_failed'));
              }
              if (mounted) setState(() {});
            }),
          ),
          const SizedBox(height: 4),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1E8E5A)),
                onPressed: () => ExportService.whatsapp(_message(l)),
                icon: const Icon(Icons.chat_outlined, size: 18),
                label: Text(context.tr('whatsapp')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: l.url));
                  toast(context, context.tr('link_copied'));
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: Text(context.tr('copy')),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(context.tr('done'))),
        ],
        const SizedBox(height: 8),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.lock_outline, size: 16, color: C.muted),
          const SizedBox(width: 6),
          Expanded(child: Text(context.tr('cam_key_safe'), style: T.help)),
        ]),
      ]),
    );
  }
}

/// The camera's controls for the scorer: how it's doing, the strip, send the
/// link again, or end the stream.
class CameraManageSheet extends StatefulWidget {
  final CameraLinkController controller;
  final VoidCallback onResend;
  final VoidCallback? onFans;
  const CameraManageSheet({super.key, required this.controller, required this.onResend, this.onFans});
  @override
  State<CameraManageSheet> createState() => _CameraManageSheetState();
}

class _CameraManageSheetState extends State<CameraManageSheet> {
  Timer? _tick;
  String? _tab;
  // The drone is off until the scorer turns it on (or one is already set up).
  bool _drone = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _changed());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _tick?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _end() async {
    final yes = await confirmDialog(
      context,
      icon: Icons.stop_circle_outlined,
      danger: true,
      title: context.tr('end_stream_q'),
      body: context.tr('cam_end_body'),
      yes: context.tr('end_stream'),
    );
    if (!yes || !mounted) return;
    try {
      await widget.controller.end();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) toast(context, context.tr('cam_end_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.controller.active;
    if (l == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(context.tr('cam_ended'), style: T.title),
      );
    }
    final now = DateTime.now();
    final st = l.status(now);
    final c = widget.controller;
    final studioLive = c.studioOn && l.studioLive(now);
    final (String head, Color color) = switch (st) {
      _ when studioLive && st != CameraStatus.live =>
        ('● ${context.tr('cam_on_air')} ${_clock(now.difference(l.onAirSince ?? now))}', C.danger),
      CameraStatus.live => ('● ${context.tr('cam_on_air')} ${_clock(now.difference(l.onAirSince ?? now))}', C.danger),
      CameraStatus.reconnecting => (context.trr('cam_reconnecting', {'n': '${l.attempt < 1 ? 1 : l.attempt}'}), const Color(0xFF8A5200)),
      CameraStatus.lost => (context.tr('cam_lost'), const Color(0xFF8A5200)),
      _ => (context.tr('cam_waiting'), C.g700),
    };
    final heard = l.seenAt != null && (st != CameraStatus.waiting || now.difference(l.seenAt!).inSeconds <= 10);
    final b = l.battery;
    final otherPhone = l.director != null && c.deviceId != null && l.director != c.deviceId;
    final rows = <(String, String)>[
      if (studioLive) (context.tr('cam_now_showing'), _showing(context, l)),
      if (l.director != null)
        (context.tr('cam_directing'), otherPhone ? (l.directorName ?? '') : context.tr('cam_this_phone')),
      if (heard) (context.tr('cam_device'), [_device(context, l), if (l.lens.isNotEmpty) l.lens].join(' · ')),
      if (heard)
        (
          context.tr('cam_battery'),
          b == null
              ? context.tr('cam_battery_unknown')
              : l.charging
                  ? context.trr('cam_charging', {'n': '$b'})
                  : l.batteryLow
                      ? '$b%. ${context.tr('cam_battery_low')}'
                      : '$b%'
        ),
      if (st == CameraStatus.live) (context.tr('cam_quality'), _quality(context, l)),
      if (st == CameraStatus.live && l.kbps > 0)
        (context.tr('cam_upload'), ['${(l.kbps / 1000).toStringAsFixed(1)} Mbps', if (l.fps > 0) '${l.fps} fps'].join(' · ')),
      if (heard && l.mic != null) (context.tr('cam_sound'), context.tr(l.mic! ? 'cam_sound_on' : 'cam_no_sound')),
      if (st != CameraStatus.waiting)
        (
          context.tr('cam_facebook'),
          switch (l.relayState) {
            'sending' => context.tr('cam_fb_sending'),
            'retrying' => '${context.tr('cam_fb_retrying')}${l.relayNote.isEmpty ? '' : ': ${l.relayNote}'}',
            _ => context.tr('cam_fb_waiting'),
          }
        ),
      if (l.reconnects > 0) (context.tr('cam_reconnects'), '${l.reconnects}'),
      // How old the readings above are, in plain words ("31m ago").
      if (heard) (context.tr('cam_updated'), context.since(l.seenAt!, now: now, suffix: true)),
    ];
    final places = l.places;
    final failed = places.any((p) => p.state == PlaceState.failed);
    final capped = places.any((p) {
      final d = c.placeDests[p.id];
      return d != null && d.kind == 'profile' && d.cap != null && d.audience == 'public' && p.state != PlaceState.ended;
    });
    // The club website counts as a place too.
    final count = places.length + (l.website == null ? 0 : 1);
    final many = count > 1;
    // Three tabs, like any broadcast app: the camera, what is drawn on
    // the picture, and where it is shown. A place that failed opens on
    // the places, so the retry is the first thing seen.
    final graphics = c.studioOn || Features.overlaySwitches;
    var tab = _tab ?? (failed ? 'viewers' : 'camera');
    if (tab == 'graphics' && !graphics) tab = 'camera';
    final placesBlock = <Widget>[
      if (many) Text(context.tr('gl_live_on_n', {'n': count}), style: T.title),
      if (many) Text(context.tr('gl_one_pic'), style: T.sub),
      if (count > 0)
        AppCard(
          padding: const EdgeInsets.fromLTRB(10, 4, 4, 4),
          child: LivePlacesList(controller: c, open: true),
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
    ];
    final body = switch (tab) {
      'graphics' => <Widget>[
          if (c.studioOn) ...[
            Text(context.tr('cam_viewers_see'), style: T.inter(14, 700, C.ink)),
            const SizedBox(height: 8),
            LookChoice(
              value: l.background,
              onPick: (v) async {
                try {
                  await c.setBackground(v);
                } catch (_) {
                  if (context.mounted) toast(context, context.tr('cam_bg_failed'));
                }
              },
            ),
            const SizedBox(height: 16),
            _NoteField(controller: c, link: l),
          ],
          if (Features.overlaySwitches) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('cam_strip')),
              value: l.strip,
              onChanged: withTick((v) => widget.controller.setStrip(strip: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.tr('cam_popups')),
              value: l.popups,
              onChanged: withTick(l.strip ? (v) => widget.controller.setStrip(popups: v) : null),
            ),
          ],
        ],
      'viewers' => <Widget>[
          ...placesBlock,
          if (count == 0) Text(context.tr('lp_no_places'), style: T.sub),
          if (widget.onFans != null && l.placeIds.isNotEmpty) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: widget.onFans,
              icon: const Icon(Icons.groups_outlined),
              label: Text(_fansLabel(context, l)),
            ),
          ],
        ],
      _ => <Widget>[
          if (rows.isNotEmpty)
            AppCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Column(children: [
                for (final (k, v) in rows)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(width: 110, child: Text(k, style: T.sub)),
                      Expanded(child: Text(v, style: T.inter(14, 500, C.ink))),
                    ]),
                  ),
              ]),
            ),
          if (l.secure) ...[
            const SizedBox(height: 16),
            _Cameras(controller: c),
          ],
          if (otherPhone) ...[
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _takeOver(context, c),
              icon: const Icon(Icons.swap_horiz_rounded),
              label: Text(context.tr('cam_take_over')),
            ),
          ],
          if (c.studioOn) ...[
            const SizedBox(height: 12),
            if (_drone || droneStage(c, l, now) != 'notset')
              DroneCard(controller: c, link: l)
            else
              AppCard(
                key: const ValueKey('drone_off'),
                padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                child: Row(children: [
                  const IconCircle(Icons.flight_rounded, bg: C.segBg, fg: C.muted),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(context.tr('drone_title'), style: T.inter(14, 700, C.ink)),
                      Text(context.tr('drone_off_sub'), style: T.sub),
                    ]),
                  ),
                  Switch(
                    key: const ValueKey('drone_toggle'),
                    value: false,
                    onChanged: (_) => setState(() => _drone = true),
                  ),
                ]),
              ),
          ],
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: widget.onResend,
            icon: const Icon(Icons.link),
            label: Text(context.tr('cam_send_again')),
          ),
        ],
    };
    Widget tabLabel(String key, {bool alert = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: Text(context.tr(key), maxLines: 1, overflow: TextOverflow.ellipsis)),
          if (alert) ...[
            const SizedBox(width: 4),
            Container(width: 7, height: 7, decoration: const BoxDecoration(color: C.danger, shape: BoxShape.circle)),
          ],
        ]);
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
            child: Text(head, style: T.inter(13, 700, Colors.white)),
          ),
        ]),
        const SizedBox(height: 12),
        SegmentedButton<String>(
          key: const ValueKey('live_tabs'),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'camera', label: tabLabel('lp_tab_camera')),
            if (graphics) ButtonSegment(value: 'graphics', label: tabLabel('lp_tab_graphics')),
            ButtonSegment(value: 'viewers', label: tabLabel('lp_tab_viewers', alert: failed || capped)),
          ],
          selected: {tab},
          onSelectionChanged: (v) => setState(() => _tab = v.first),
        ),
        const SizedBox(height: 8),
        // One plain line on what this tab is for, so the panel explains itself.
        Text(context.tr('lp_hint_$tab'), style: T.sub),
        const SizedBox(height: 12),
        ...body,
        if (c.studioOn && l.onAirAt == null && l.liveSince == null) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: C.danger),
            onPressed: () => _goLiveNow(context, c),
            icon: const Icon(Icons.sensors),
            label: Text(context.tr('cam_go_live')),
          ),
          const SizedBox(height: 4),
          Text(context.tr('cam_go_live_sub'), style: T.sub, textAlign: TextAlign.center),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: C.danger),
          onPressed: _end,
          icon: const Icon(Icons.stop_rounded),
          label: Text(context.tr(many ? 'gl_end_all' : 'end_stream')),
        ),
      ]),
    );
  }
}

/// What viewers see, as three pictures to tap: Auto, Camera, Score. Each
/// box draws a small version of the video, so the choice explains itself.
class LookChoice extends StatelessWidget {
  final String value;
  final ValueChanged<String> onPick;
  const LookChoice({super.key, required this.value, required this.onPick});

  @override
  Widget build(BuildContext context) {
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final (i, m) in const ['auto', 'camera', 'score'].indexed) ...[
        if (i > 0) const SizedBox(width: 8),
        Expanded(child: _box(context, m)),
      ],
    ]);
  }

  Widget _box(BuildContext context, String m) {
    final on = value == m;
    return Semantics(
      selected: on,
      button: true,
      child: InkWell(
        key: ValueKey('look_$m'),
        borderRadius: BorderRadius.circular(12),
        onTap: on
            ? null
            : () {
                HapticFeedback.selectionClick();
                onPick(m);
              },
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: on ? C.g50 : Colors.white,
            border: Border.all(color: on ? C.g700 : C.line, width: on ? 2 : 1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: AspectRatio(
                aspectRatio: 16 / 10,
                child: switch (m) {
                  'score' => const _ScorePic(),
                  'camera' => const _CameraPic(),
                  _ => const Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(child: _CameraPic(strip: false)),
                      SizedBox(width: 2),
                      Expanded(child: _ScorePic(small: true)),
                    ]),
                },
              ),
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: Text(context.tr('cam_bg_$m'), style: T.inter(14, 700, C.ink), maxLines: 1)),
              if (on) const Icon(Icons.check_circle, size: 18, color: C.g700),
            ]),
            const SizedBox(height: 2),
            Text(context.tr('look_${m}_sub'), style: T.inter(12, 500, C.muted)),
          ]),
        ),
      ),
    );
  }
}

/// A small camera picture: grass, the pitch, and the score strip.
class _CameraPic extends StatelessWidget {
  final bool strip;
  const _CameraPic({this.strip = true});
  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF8FB8D8), Color(0xFF8FB8D8), Color(0xFF3F8F4A), Color(0xFF2E7A3C)],
            stops: [0, 0.28, 0.3, 1],
          ),
        ),
        child: Stack(children: [
          Align(
            alignment: const Alignment(0, 0.35),
            child: Container(width: 10, height: 26, color: const Color(0xFFD8C79A)),
          ),
          const Align(
            alignment: Alignment(0, 0.05),
            child: Icon(Icons.sports_cricket, size: 18, color: Colors.white),
          ),
          if (strip)
            Positioned(
              left: 4,
              right: 4,
              bottom: 4,
              child: Container(
                height: 10,
                decoration: BoxDecoration(color: C.g900, borderRadius: BorderRadius.circular(2)),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                alignment: Alignment.centerLeft,
                child: Text('120/3', style: T.inter(7, 700, Colors.white)),
              ),
            ),
        ]),
      );
}

/// A small score screen: the club colour and a big score.
class _ScorePic extends StatelessWidget {
  final bool small;
  const _ScorePic({this.small = false});
  @override
  Widget build(BuildContext context) => Container(
        color: C.g900,
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('120/3', style: T.inter(small ? 11 : 16, 800, Colors.white)),
          Text('14.2 ov', style: T.inter(small ? 7 : 9, 500, const Color(0xFFBFE0D2))),
        ]),
      );
}

class _NoteField extends StatefulWidget {
  final CameraLinkController controller;
  final CameraLink link;
  const _NoteField({required this.controller, required this.link});
  @override
  State<_NoteField> createState() => _NoteFieldState();
}

class _NoteFieldState extends State<_NoteField> {
  late final TextEditingController _text = TextEditingController(text: widget.link.note);
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await widget.controller.setNote(_text.text);
      if (mounted) {
        FocusScope.of(context).unfocus();
        toast(context, context.tr('cam_note_saved'));
      }
    } catch (_) {
      if (mounted) toast(context, context.tr('cam_note_failed'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final changed = _text.text.trim() != widget.link.note;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(context.tr('cam_note'), style: T.inter(14, 700, C.ink)),
      const SizedBox(height: 8),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: TextField(
            controller: _text,
            maxLength: 80,
            textInputAction: TextInputAction.done,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              hintText: context.tr('cam_note_hint'),
              isDense: true,
              counterText: '',
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _saving || !changed ? null : _save,
          child: Text(context.tr('cam_note_save')),
        ),
      ]),
    ]);
  }
}

/// The pairing QR: a code that works once and changes every 2 minutes. Where
/// pairing isn't there yet, the camera link itself.
class PairingQr extends StatefulWidget {
  final CameraLinkController controller;
  /// In a sheet of its own: a big code in the middle, the words around it.
  /// Otherwise a compact row with the code on the left.
  final bool large;
  const PairingQr({super.key, required this.controller, this.large = false});
  @override
  State<PairingQr> createState() => _PairingQrState();
}

class _PairingQrState extends State<PairingQr> {
  String? _url;
  DateTime? _until;
  bool _fallback = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _next();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final u = _until;
      if (u != null && DateTime.now().isAfter(u.subtract(const Duration(seconds: 3)))) {
        _until = null;
        _next();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _next() async {
    try {
      final p = await widget.controller.pairing();
      if (!mounted) return;
      setState(() {
        if (p == null) {
          _fallback = true;
          _url = widget.controller.active?.url;
        } else {
          _url = p.url;
          _until = p.until;
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _fallback = true;
          _url = widget.controller.active?.url;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final url = _url;
    final left = _until?.difference(DateTime.now()).inSeconds.clamp(0, 120);
    Widget code(double size) => SizedBox(
          width: size,
          height: size,
          child: url == null
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : CustomPaint(painter: QrPainter(url)),
        );
    // The code's countdown says enough; only the scanner needs help.
    final words = <Widget>[
      if (_fallback) ...[
        const SizedBox(height: 4),
        Text(context.tr('cam_scan_help'), style: T.sub, textAlign: widget.large ? TextAlign.center : null),
      ],
      if (left != null) ...[
        const SizedBox(height: 6),
        Text(context.trr('cam_pair_new', {'s': '$left'}), style: T.inter(widget.large ? 14 : 12, 600, C.g700)),
      ],
    ];
    if (widget.large) {
      return Column(mainAxisSize: MainAxisSize.min, children: [
        Text(context.tr('cam_pair_title'), style: T.h2, textAlign: TextAlign.center),
        const SizedBox(height: Sp.l),
        code(240),
        const SizedBox(height: Sp.s),
        ...words,
      ]);
    }
    // Every column sizes to what it holds: without that it stretches to
    // the space around it and the card grows empty (see showAppSheet).
    return AppCard(
      padding: const EdgeInsets.all(12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        code(132),
        const SizedBox(width: 12),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(context.tr('cam_pair_title'), style: T.inter(14, 700, C.ink)),
            ...words,
          ]),
        ),
      ]),
    );
  }
}

/// The devices that opened a secure link: allow, deny or remove them, and
/// show the pairing QR again.
class _Cameras extends StatelessWidget {
  final CameraLinkController controller;
  const _Cameras({required this.controller});

  String _line(BuildContext context, CameraDevice d) => switch (d.status) {
        'allowed' => d.via == 'qr'
            ? context.tr('cam_dev_qr')
            : d.decidedName.isEmpty
                ? context.tr('cam_dev_open')
                : context.trr('cam_dev_by', {'name': d.decidedName}),
        'waiting' => context.trr('cam_dev_waiting', {'code': d.code}),
        'denied' => context.tr('cam_dev_denied'),
        _ => context.tr('cam_dev_removed'),
      };

  Future<void> _remove(BuildContext context, CameraDevice d) async {
    final yes = await confirmDialog(
      context,
      icon: Icons.phonelink_erase_rounded,
      danger: true,
      title: context.tr('cam_remove_q'),
      body: context.tr('cam_remove_body'),
      yes: context.tr('cam_remove'),
    );
    if (!yes || !context.mounted) return;
    try {
      await controller.remove(d);
    } catch (_) {
      if (context.mounted) toast(context, context.tr('cam_action_failed'));
    }
  }

  void _qr(BuildContext context) => showAppSheet<void>(
        context,
        Padding(
          padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.xl),
          child: PairingQr(controller: controller, large: true),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final shown = controller.devices.where((d) => d.status != 'denied').take(6).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(context.tr('cam_cameras'), style: T.inter(14, 700, C.ink))),
        TextButton.icon(
          onPressed: () => _qr(context),
          icon: const Icon(Icons.qr_code_2_rounded, size: 18),
          label: Text(context.tr('cam_show_qr')),
        ),
      ]),
      for (final d in shown)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Icon(
              d.allowed ? Icons.videocam_rounded : d.waiting ? Icons.hourglass_top_rounded : Icons.videocam_off_outlined,
              size: 20,
              color: d.allowed ? C.g700 : d.waiting ? const Color(0xFF8A5200) : C.muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.name.isEmpty ? context.tr('cam_dev_unknown') : d.name,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: T.inter(14, 600, C.ink)),
                Text(_line(context, d), maxLines: 1, overflow: TextOverflow.ellipsis, style: T.sub),
              ]),
            ),
            if (d.allowed)
              TextButton(onPressed: () => _remove(context, d), child: Text(context.tr('cam_remove'))),
            if (d.waiting) ...[
              TextButton(onPressed: () => _decide(context, controller, d, false), child: Text(context.tr('cam_deny'))),
              FilledButton(onPressed: () => _decide(context, controller, d, true), child: Text(context.tr('cam_allow'))),
            ],
          ]),
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(context.tr('cam_approval')),
        value: controller.approval,
        onChanged: withTick((v) => controller.setApproval(v).catchError((Object _) {
          if (context.mounted) toast(context, context.tr('cam_action_failed'));
        })),
      ),
    ]);
  }
}
