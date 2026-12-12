import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/strings.dart';
import '../../live/camera_link.dart';
import '../../services/export_service.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// How long a drone cut lasts before the ground camera comes back by itself.
/// Null: until the scorer switches back.
const droneLengths = <Duration?>[Duration(seconds: 10), Duration(seconds: 20), Duration(seconds: 45), null];

/// The drone's state for the scorer: Not connected, Waiting, Connecting,
/// No picture, Ready, Weak, Lost or Gone (see the drone lifecycle drawing).
/// Not connected and Waiting are this phone's own: whether it gave out the
/// address.
String droneStage(CameraLinkController c, CameraLink l, [DateTime? now]) {
  final st = l.droneState(now);
  if (st != 'none') return st;
  return c.droneSharedAt.containsKey(l.id) ? 'waiting' : 'notset';
}

/// Waiting more than a minute with nothing, or connected with no picture:
/// time for the checklist.
bool droneNeedsHelp(CameraLinkController c, CameraLink l, [DateTime? now]) {
  now ??= DateTime.now();
  final st = droneStage(c, l, now);
  if (st == 'nopicture') return true;
  final at = c.droneSharedAt[l.id];
  return st == 'waiting' && at != null && now.difference(at).inSeconds >= 60;
}

/// One line on the drone: "Drone ready · 720p 30 fps", "On screen · 14s" ...
String droneStatus(BuildContext context, CameraLink l, [DateTime? now, CameraLinkController? c]) {
  now ??= DateTime.now();
  final view = l.droneView(now);
  if (view != 'off') {
    final left = l.droneUntil?.difference(now).inSeconds;
    final what = context.tr(view == 'full' ? 'drone_on_full' : 'drone_on_corner');
    return left == null || left < 0 ? what : '$what · ${left}s';
  }
  final st = c == null ? (l.droneState(now) == 'none' ? 'notset' : l.droneState(now)) : droneStage(c, l, now);
  final fps = l.droneFps;
  final detail = [if (l.droneQuality.isNotEmpty) l.droneQuality, if (fps != null) '$fps fps'].join(' ');
  return switch (st) {
    'ready' => detail.isEmpty ? context.tr('drone_st_ready') : '${context.tr('drone_st_ready')} · $detail',
    'weak' => fps == null ? context.tr('drone_st_weak') : '${context.tr('drone_st_weak')} · $fps fps',
    'connecting' => context.tr('drone_st_connecting'),
    'nopicture' => context.tr('drone_st_nopicture'),
    'lost' => context.tr('drone_st_lost'),
    'gone' => l.droneSeen == null
        ? context.tr('drone_st_lost')
        : context.trr('drone_st_gone', {'ago': context.since(l.droneSeen!, now: now, suffix: true)}),
    'waiting' => context.tr('drone_st_waiting'),
    _ => context.tr('drone_not_sending'),
  };
}

/// Colour for a drone state: green when it can go on, amber when it needs
/// a look, grey when nothing has come.
Color droneColor(String stage) => switch (stage) {
      'ready' => C.success,
      'weak' || 'nopicture' || 'lost' || 'gone' => C.warn,
      _ => C.muted,
    };

/// The checklist when nothing comes, or no picture: what to look at in DJI Fly.
class DroneHelp extends StatelessWidget {
  final bool noPicture;
  const DroneHelp({super.key, this.noPicture = false});
  @override
  Widget build(BuildContext context) {
    final items = noPicture
        ? ['drone_help_np1', 'drone_help_np2', 'drone_help_np3']
        : ['drone_help_1', 'drone_help_2', 'drone_help_3', 'drone_help_4', 'drone_help_5'];
    return Container(
      key: const ValueKey('drone_help'),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: C.dueCardBg,
        border: Border.all(color: C.dueCardLine),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr(noPicture ? 'drone_help_np_title' : 'drone_help_title'), style: T.inter(13, 700, C.dueFg)),
        const SizedBox(height: 4),
        for (final k in items)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('•  ', style: T.inter(13, 700, C.dueFg)),
              Expanded(child: Text(context.tr(k), style: T.inter(13, 500, C.dueFg))),
            ]),
          ),
      ]),
    );
  }
}

/// The drone's card in the camera's manage sheet: its state, the cut, and
/// how to connect it.
class DroneCard extends StatelessWidget {
  final CameraLinkController controller;
  final CameraLink link;
  const DroneCard({super.key, required this.controller, required this.link});

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final stage = droneStage(controller, link, now);
    final sending = link.droneSending(now);
    final view = link.droneView(now);
    final on = view != 'off';
    final color = droneColor(stage);
    return AppCard(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          stage == 'connecting'
              ? const SizedBox(
                  width: 40, height: 40, child: Padding(padding: EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2.4)))
              : IconCircle(Icons.flight_rounded,
                  bg: stage == 'ready' ? C.g100 : (color == C.warn ? C.dueBg : C.segBg), fg: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(context.tr('drone_title'), style: T.inter(14, 700, C.ink)),
              Text(droneStatus(context, link, now, controller),
                  key: const ValueKey('drone_status'), style: T.inter(13, 500, color)),
            ]),
          ),
          TextButton(
            key: const ValueKey('drone_connect'),
            onPressed: () => openDroneSetup(context, controller),
            child: Text(context.tr(stage == 'notset' ? 'drone_connect' : 'drone_address')),
          ),
        ]),
        if (droneNeedsHelp(controller, link, now)) ...[
          const SizedBox(height: 8),
          DroneHelp(noPicture: stage == 'nopicture'),
        ],
        if (on) ...[
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('drone_swap'),
                onPressed: () => droneSwap(context, controller),
                icon: Icon(view == 'full' ? Icons.picture_in_picture_alt_outlined : Icons.fullscreen_rounded),
                label: Text(context.tr(view == 'full' ? 'drone_to_corner' : 'drone_to_full')),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('drone_back'),
                onPressed: () => droneBack(context, controller),
                icon: const Icon(Icons.videocam_outlined),
                label: Text(context.tr('drone_back_short')),
              ),
            ),
          ]),
        ] else if (sending) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('drone_cut'),
            style: stage == 'weak' ? FilledButton.styleFrom(backgroundColor: C.warn) : null,
            onPressed: () => openDroneCut(context, controller),
            icon: const Icon(Icons.flight_rounded),
            label: Text(context.tr('drone_show')),
          ),
        ],
      ]),
    );
  }
}

Future<void> droneSwap(BuildContext context, CameraLinkController c) async {
  HapticFeedback.selectionClick();
  try {
    await c.swapDrone();
  } catch (_) {
    if (context.mounted) toast(context, context.tr('cam_action_failed'));
  }
}

Future<void> droneBack(BuildContext context, CameraLinkController c) async {
  HapticFeedback.selectionClick();
  try {
    await c.droneBack();
  } catch (_) {
    if (context.mounted) toast(context, context.tr('cam_action_failed'));
  }
}

Future<void> openDroneCut(BuildContext context, CameraLinkController c) =>
    showAppSheet<void>(context, DroneCutSheet(controller: c));

Future<void> openDroneSetup(BuildContext context, CameraLinkController c) =>
    showAppSheet<void>(context, DroneSetupSheet(controller: c));

/// Cut to the drone: how long, then full screen or small in the corner.
class DroneCutSheet extends StatefulWidget {
  final CameraLinkController controller;
  const DroneCutSheet({super.key, required this.controller});
  @override
  State<DroneCutSheet> createState() => _DroneCutSheetState();
}

class _DroneCutSheetState extends State<DroneCutSheet> {
  int _length = 1; // 20 s

  Future<void> _show(String view) async {
    HapticFeedback.mediumImpact();
    try {
      await widget.controller.showDrone(view, droneLengths[_length]);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) toast(context, context.tr('cam_action_failed'));
    }
  }

  @override
  Widget build(BuildContext context) {
    String label(Duration? d) => d == null ? context.tr('drone_until_switch') : '${d.inSeconds}s';
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.xl),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('drone_title'), style: T.h2),
        const SizedBox(height: 4),
        Text(context.tr('drone_cut_sub'), style: T.sub),
        const SizedBox(height: 12),
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: [
            for (var i = 0; i < droneLengths.length; i++)
              ButtonSegment(value: i, label: Text(label(droneLengths[i]), maxLines: 1)),
          ],
          selected: {_length},
          onSelectionChanged: (v) => setState(() => _length = v.first),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            flex: 3,
            child: FilledButton.icon(
              key: const ValueKey('drone_full'),
              onPressed: () => _show('full'),
              icon: const Icon(Icons.fullscreen_rounded),
              label: Text(context.tr('drone_full')),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 2,
            child: OutlinedButton.icon(
              key: const ValueKey('drone_corner'),
              onPressed: () => _show('corner'),
              icon: const Icon(Icons.picture_in_picture_alt_outlined),
              label: Text(context.tr('drone_corner')),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Text(context.tr('drone_drop_note'), style: T.help),
      ]),
    );
  }
}

/// How to send the drone's picture: the RTMP address, and the steps in the
/// drone's app for a phone on the controller or a controller with a screen.
class DroneSetupSheet extends StatefulWidget {
  final CameraLinkController controller;
  const DroneSetupSheet({super.key, required this.controller});
  @override
  State<DroneSetupSheet> createState() => _DroneSetupSheetState();
}

class _DroneSetupSheetState extends State<DroneSetupSheet> {
  Map<String, dynamic>? _address;
  bool _loading = true;
  String _how = 'phone'; // phone | screen
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _load();
    widget.controller.markDroneShared();
    widget.controller.addListener(_changed);
    _tick = Timer.periodic(const Duration(seconds: 2), (_) => _changed());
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

  Future<void> _load() async {
    try {
      _address = await widget.controller.droneAddress();
    } catch (_) {
      _address = null;
    }
    if (mounted) setState(() => _loading = false);
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.selectionClick();
    toast(context, context.tr('drone_copied'));
  }

  Widget _field(String label, String value, {Key? key}) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: T.help),
          const SizedBox(height: 2),
          Row(children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(color: C.ground, borderRadius: BorderRadius.circular(8)),
                child: SelectableText(value, style: T.inter(13, 500, C.ink)),
              ),
            ),
            IconButton(
              key: key,
              tooltip: context.tr('drone_copy'),
              onPressed: () => _copy(value),
              icon: const Icon(Icons.copy_rounded, size: 20),
            ),
          ]),
        ]),
      );

  Widget _step(int n, String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: const BoxDecoration(color: C.g100, shape: BoxShape.circle),
            child: Text('$n', style: T.inter(12, 700, C.g700)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: T.inter(14, 400, C.ink))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final l = widget.controller.active;
    final a = _address;
    final now = DateTime.now();
    final stage = l == null ? 'notset' : droneStage(widget.controller, l, now);
    final sending = l != null && l.droneSending(now);
    final warn = droneColor(stage) == C.warn;
    final steps = _how == 'phone'
        ? ['drone_p1', 'drone_p2', 'drone_p3', 'drone_p4', 'drone_p5']
        : ['drone_s1', 'drone_s2', 'drone_s3', 'drone_s4', 'drone_s5'];
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(context.tr('drone_setup_title'), style: T.h2),
        const SizedBox(height: 4),
        Text(context.tr('drone_setup_sub'), style: T.sub),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            color: sending && !warn ? C.paidBg : warn ? C.dueBg : C.g50,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(children: [
            Icon(
                sending && !warn
                    ? Icons.check_circle_rounded
                    : warn
                        ? Icons.warning_amber_rounded
                        : Icons.hourglass_empty_rounded,
                size: 18,
                color: sending && !warn ? C.paidFg : warn ? C.dueFg : C.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                  key: const ValueKey('drone_banner'),
                  l == null
                      ? context.tr('drone_waiting')
                      : sending
                          ? '${droneStatus(context, l, now, widget.controller)}. ${context.tr('drone_sending_tail')}'
                          : stage == 'waiting' || stage == 'notset'
                              ? context.tr('drone_waiting')
                              : droneStatus(context, l, now, widget.controller),
                  style: T.inter(13, 600, sending && !warn ? C.paidFg : warn ? C.dueFg : C.muted)),
            ),
          ]),
        ),
        if (l != null && droneNeedsHelp(widget.controller, l, now)) ...[
          const SizedBox(height: 8),
          DroneHelp(noPicture: stage == 'nopicture'),
        ],
        const SizedBox(height: 12),
        if (_loading)
          const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator()))
        else if (a == null)
          Text(context.tr('drone_no_address'), style: T.err)
        else ...[
          _field(context.tr('drone_full_url'), '${a['url']}', key: const ValueKey('drone_copy_url')),
          _field(context.tr('drone_server'), '${a['server']}'),
          _field(context.tr('drone_key'), '${a['key']}'),
          OutlinedButton.icon(
            onPressed: () => ExportService.shareText('${context.tr('drone_share_text')}\n${a['url']}'),
            icon: const Icon(Icons.share_outlined),
            label: Text(context.tr('drone_share')),
          ),
        ],
        const SizedBox(height: 16),
        Text(context.tr('drone_how'), style: T.inter(14, 700, C.ink)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'phone', icon: const Icon(Icons.smartphone_rounded), label: Text(context.tr('drone_how_phone'))),
            ButtonSegment(value: 'screen', icon: const Icon(Icons.settings_remote_rounded), label: Text(context.tr('drone_how_screen'))),
          ],
          selected: {_how},
          onSelectionChanged: (v) => setState(() => _how = v.first),
        ),
        const SizedBox(height: 6),
        Text(context.tr(_how == 'phone' ? 'drone_how_phone_sub' : 'drone_how_screen_sub'), style: T.sub),
        const SizedBox(height: 6),
        for (var i = 0; i < steps.length; i++) _step(i + 1, context.tr(steps[i])),
        const SizedBox(height: 10),
        Text(context.tr('drone_any_app'), style: T.help),
      ]),
    );
  }
}
