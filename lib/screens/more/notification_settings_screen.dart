import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/app_state.dart';
import '../../l10n/strings.dart';
import '../../services/notifications.dart';
import '../../services/push.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';
import '../../widgets/touch.dart';
import 'notifications_screen.dart' show NoticeIcon;

/// What buzzes this person's phone: one switch per kind, and quiet hours.
/// Saved to their account, so it follows them to a new phone. The inbox
/// keeps everything either way.
class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});
  @override
  State<NotificationSettingsScreen> createState() => _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen> {
  final _center = NotificationCenter.instance;
  Timer? _save;

  static const _rows = [
    ('reminders', 'match_reminder'),
    ('live', 'match_live'),
    ('money', 'payment'),
    ('club', 'member_joined'),
    ('pro', 'pro_reward'),
    ('news', 'announcement'),
  ];

  @override
  void initState() {
    super.initState();
    _center.addListener(_changed);
    Push.instance.addListener(_changed);
    unawaited(_center.loadPrefs());
  }

  @override
  void dispose() {
    _save?.cancel();
    _center.removeListener(_changed);
    Push.instance.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _set(NotifyPrefs p) {
    Haptic.tick();
    _center.prefs = p;
    setState(() {});
    // A few taps in a row save once.
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 600), () async {
      final ok = await _center.savePrefs(p);
      if (!ok && mounted) toast(context, context.trr('error'));
    });
  }

  Future<void> _pickHour(bool from) async {
    final p = _center.prefs;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: from ? p.quietFrom : p.quietTo, minute: 0),
      initialEntryMode: TimePickerEntryMode.dialOnly,
      helpText: context.trr(from ? 'nt_from' : 'nt_to'),
    );
    if (t == null) return;
    _set(from ? p.copyWith(quietFrom: t.hour) : p.copyWith(quietTo: t.hour));
  }

  @override
  Widget build(BuildContext context) {
    final lang = context.watch<AppState>().lang;
    final p = _center.prefs;
    final push = Push.instance;
    String hour(int h) => clockText(lang, DateTime(2000, 1, 1, h));

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('nt_settings'))),
      body: ListView(padding: const EdgeInsets.fromLTRB(Sp.l, Sp.s, Sp.l, Sp.xxl), children: [
        if (push.available && push.allowed == false)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Note(context.tr('nt_blocked'),
                action: TextButton(onPressed: push.ask, child: Text(context.tr('nt_ask_btn')))),
          )
        else if (!push.available && !_center.demo)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: _Note(context.tr('nt_push_off')),
          ),
        _label(context.tr('nt_send_for')),
        ListGroup(children: [
          for (final (g, kind) in _rows)
            _SwitchRow(
              leading: NoticeIcon(kind, size: 34),
              title: context.tr('nt_g_$g'),
              subtitle: context.tr('nt_g_${g}_sub'),
              value: !p.muted.contains(g),
              onChanged: (on) => _set(p.copyWith(muted: on ? (p.muted.toSet()..remove(g)) : {...p.muted, g})),
            ),
        ]),
        _label(context.tr('nt_quiet')),
        ListGroup(children: [
          _SwitchRow(
            leading: const IconCircle(Icons.bedtime_outlined, bg: Color(0xFFE3ECFB), fg: C.four),
            title: context.tr('nt_quiet_title'),
            subtitle: context.tr('nt_quiet_sub', {'a': hour(p.quietFrom), 'b': hour(p.quietTo)}),
            value: p.quiet,
            onChanged: (on) => _set(p.copyWith(quiet: on)),
          ),
          if (p.quiet) ...[
            ListRow(
              title: context.tr('nt_from'),
              trailing: Text(hour(p.quietFrom), style: T.inter(15, 600, C.g700)),
              onTap: () => _pickHour(true),
            ),
            ListRow(
              title: context.tr('nt_to'),
              trailing: Text(hour(p.quietTo), style: T.inter(15, 600, C.g700)),
              onTap: () => _pickHour(false),
            ),
          ],
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
          child: Text(context.tr('nt_inbox_note'), style: T.help.copyWith(height: 1.4)),
        ),
      ]),
    );
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text(t.toUpperCase(), style: T.inter(12, 700, C.muted).copyWith(letterSpacing: .6)),
      );
}

class _SwitchRow extends StatelessWidget {
  final Widget leading;
  final String title, subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _SwitchRow({
    required this.leading,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => MergeSemantics(
        child: InkWell(
          onTap: () => onChanged(!value),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(children: [
              leading,
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: T.title),
                  Text(subtitle, style: T.sub),
                ]),
              ),
              Switch(value: value, onChanged: onChanged),
            ]),
          ),
        ),
      );
}

/// A short amber note at the top: alerts are off on this phone, or push
/// isn't set up in this build.
class _Note extends StatelessWidget {
  final String text;
  final Widget? action;
  const _Note(this.text, {this.action});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        decoration: BoxDecoration(
          color: C.dueCardBg,
          borderRadius: BorderRadius.circular(R.card),
          border: Border.all(color: C.dueCardLine),
        ),
        child: Row(children: [
          const Icon(Icons.notifications_off_outlined, size: 20, color: C.dueFg),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: T.inter(13, 500, C.dueFg))),
          ?action,
        ]),
      );
}
