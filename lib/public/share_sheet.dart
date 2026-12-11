import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:qr/qr.dart';

import '../config/env.dart';
import '../data/app_state.dart';
import '../l10n/strings.dart';
import '../models/models.dart';
import '../services/app_links.dart';
import '../services/export_service.dart';
import '../theme/tokens.dart';
import '../widgets/ds.dart';
import 'public_card.dart';
import '../widgets/touch.dart' show withTick;

/// Link to a match (`kind` m) or tournament (`kind` t) on the public site.
String publicLink(String kind, String id) {
  final base = Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/';
  return '$base$kind/${shortCode(id)}';
}

Future<void> showMatchShare(BuildContext context, MatchRecord m) =>
    showAppSheet(context, _ShareSheet(matchId: m.id));

Future<void> showTournamentShare(BuildContext context, Tournament t) =>
    showAppSheet(context, _ShareSheet(tournamentId: t.id));

/// The WhatsApp message for a match link, with the score when there is one.
String matchShareText(BuildContext context, MatchRecord m) {
  final url = publicLink('m', m.id);
  final sum = (m.publicCard?['summary'] as Map?)?.cast<String, dynamic>();
  String scoreOf(Object? x) {
    if (x is! Map || (x['score'] ?? '') == '') return '';
    return '${x['name']} ${x['score']} (${x['overs']})';
  }

  switch (m.status) {
    case MatchStatus.live:
      final lead = sum == null ? null : (sum['lead'] == 'B' ? sum['b'] : sum['a']);
      final need = (m.publicCard?['live'] as Map?)?['need'] as String?;
      final parts = [scoreOf(lead), ?need].where((x) => x.isNotEmpty).join('. ');
      return context.tr('share_msg_live', {'a': m.teamA, 'b': m.teamB, 'score': parts.isEmpty ? '' : '$parts. ', 'url': url});
    case MatchStatus.completed:
      final result = m.result.isNotEmpty ? m.result : m.computeResult();
      final score = sum == null ? '' : [scoreOf(sum['a']), scoreOf(sum['b'])].where((x) => x.isNotEmpty).join(', ');
      return context.tr('share_msg_done', {'result': result, 'score': score.isEmpty ? '' : '$score. ', 'url': url});
    case MatchStatus.upcoming:
      return context.tr('share_msg_upcoming', {
        'a': m.teamA.isEmpty ? context.tr('tbd') : m.teamA,
        'b': m.teamB.isEmpty ? context.tr('tbd') : m.teamB,
        'when': m.details['no_date'] == '1' ? context.tr('date_tba') : DateFormat('EEE d MMM, h:mm a').format(m.startsAt),
        'ground': m.ground.isEmpty ? '' : ' · ${m.ground}',
        'url': url,
      });
  }
}

class _ShareSheet extends StatelessWidget {
  final String? matchId, tournamentId;
  const _ShareSheet({this.matchId, this.tournamentId});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final m = matchId == null ? null : s.data.matches.where((x) => x.id == matchId).firstOrNull;
    final t = tournamentId == null ? null : s.tournament(tournamentId);
    if (m == null && t == null) return const SizedBox(height: 120);
    final isMatch = m != null;
    final id = isMatch ? m.id : t!.id;
    final isPublic = isMatch ? m.isPublic : t!.isPublic;
    final link = publicLink(isMatch ? 'm' : 't', id);
    final canShare = isPublic && s.connected;
    // The page link first (WhatsApp previews the first link), then the app.
    final text = withAppLink(
        s.lang,
        isMatch ? matchShareText(context, m) : context.tr('share_msg_t', {'name': t!.name, 'url': link}),
        isMatch ? 'match_share' : 'tournament_share');

    void setPublic(bool v) {
      if (isMatch) {
        m.isPublic = v;
        s.saveMatch(m);
      } else {
        t!.isPublic = v;
        s.saveTournament(t);
      }
    }

    void toggleHide(String key) {
      final hide = m!.publicHide.toSet();
      hide.contains(key) ? hide.remove(key) : hide.add(key);
      m.publicHide = hide.toList()..sort();
      s.saveMatch(m);
    }

    final badge = !isMatch
        ? null
        : switch (m.status) {
            MatchStatus.live => const StatusBadge.live(),
            MatchStatus.completed => StatusBadge(context.tr('result').toUpperCase(), BadgeKind.paid),
            MatchStatus.upcoming => StatusBadge(context.tr('upcoming').toUpperCase(), BadgeKind.voided),
          };

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(context.tr(isMatch ? 'public_link_title' : 'public_tournament_link'), style: T.h2)),
          ?badge,
        ]),
        const SizedBox(height: 12),
        if (!s.connected) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: InfoBanner(context.tr('link_needs_cloud'), kind: BannerKind.offline),
          ),
          const SizedBox(height: 12),
        ],
        AppCard(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(context.tr(isMatch ? 'anyone_can_watch' : 'anyone_can_see_t'), style: T.title),
                Text(context.tr(isMatch ? 'anyone_can_watch_sub' : 'anyone_can_see_t_sub'), style: T.sub),
              ]),
            ),
            Switch(value: isPublic, onChanged: withTick(setPublic), activeTrackColor: C.g600),
          ]),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: AlignmentDirectional.centerStart,
              decoration: BoxDecoration(
                border: Border.all(color: C.inputBorder, width: 1.5),
                borderRadius: BorderRadius.circular(R.button),
              ),
              child: Text(
                '…${Uri.parse(link).path}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                style: T.inter(13, 400, canShare ? C.muted : C.disabledFg),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 48,
            child: OutlinedButton.icon(
              onPressed: canShare
                  ? () {
                      Clipboard.setData(ClipboardData(text: link));
                      toast(context, context.tr('link_copied'));
                    }
                  : null,
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text(context.tr('copy')),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _RoundAction(
            icon: Icons.chat_outlined,
            label: context.tr('whatsapp'),
            bg: const Color(0xFF1E8E5A),
            fg: Colors.white,
            onTap: canShare ? () => ExportService.whatsapp(text) : null,
          ),
          _RoundAction(
            icon: Icons.qr_code_2,
            label: context.tr('qr_code'),
            bg: C.g100,
            fg: C.g700,
            onTap: canShare ? () => _showQr(context, link, isMatch ? '${m.teamA} ${context.tr('vs')} ${m.teamB}' : t!.name) : null,
          ),
          if (isMatch)
            _RoundAction(
              icon: Icons.image_outlined,
              label: context.tr('score_image'),
              bg: const Color(0xFFE3ECFB),
              fg: C.four,
              onTap: () => _shareImage(context, s, m, text),
            ),
          _RoundAction(
            icon: Icons.share_outlined,
            label: context.tr('share_more'),
            bg: C.voidBg,
            fg: C.ink,
            onTap: canShare ? () => ExportService.shareText(text) : null,
          ),
        ]),
        if (!isPublic) ...[
          const SizedBox(height: 12),
          Text(context.tr(isMatch ? 'link_off_match' : 'link_off_t'), style: T.sub),
        ],
        if (isMatch) ...[
          const SizedBox(height: 16),
          SectionLabel(context.tr('shown_on_page')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            AppChip(
              label: context.tr('commentary'),
              selected: !m.publicHide.contains('commentary'),
              onTap: () => toggleHide('commentary'),
            ),
            AppChip(
              label: context.tr('squads'),
              selected: !m.publicHide.contains('squads'),
              onTap: () => toggleHide('squads'),
            ),
          ]),
        ],
        const SizedBox(height: 12),
        Row(children: [
          const Icon(Icons.visibility_outlined, size: 16, color: C.muted),
          const SizedBox(width: 6),
          Expanded(child: Text(context.tr('never_shown'), style: T.sub)),
        ]),
      ]),
    );
  }
}

class _RoundAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color bg, fg;
  final VoidCallback? onTap;
  const _RoundAction({required this.icon, required this.label, required this.bg, required this.fg, this.onTap});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Opacity(
          opacity: onTap == null ? 0.4 : 1,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Icon(icon, color: fg),
                ),
                const SizedBox(height: 6),
                Text(label, style: T.inter(12, 500, C.ink), textAlign: TextAlign.center, maxLines: 2),
              ]),
            ),
          ),
        ),
      );
}

void _showQr(BuildContext context, String link, String title) {
  showAppDialog<void>(
    context,
    icon: Icons.qr_code_2,
    title: title,
    body: context.tr('scan_to_watch'),
    content: Column(mainAxisSize: MainAxisSize.min, children: [
      Center(child: SizedBox(width: 240, height: 240, child: CustomPaint(painter: QrPainter(link)))),
      const SizedBox(height: 8),
      Text(link.replaceFirst(RegExp(r'^https?://'), ''), style: T.sub, textAlign: TextAlign.center, textDirection: TextDirection.ltr),
    ]),
    actions: [DialogAction(context.tr('close'), kind: DialogButton.secondary)],
  );
}

/// Draws a QR code for [data], dark modules in the app's ink colour.
class QrPainter extends CustomPainter {
  final String data;
  QrPainter(this.data);

  @override
  void paint(Canvas canvas, Size size) {
    final qr = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
    final n = qr.moduleCount + 2; // quiet zone of one module each side
    final cell = size.shortestSide / n;
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
    final p = Paint()..color = C.ink;
    for (var y = 0; y < qr.moduleCount; y++) {
      for (var x = 0; x < qr.moduleCount; x++) {
        if (qr.isDark(y, x)) {
          canvas.drawRect(Rect.fromLTWH((x + 1) * cell, (y + 1) * cell, cell + 0.5, cell + 0.5), p);
        }
      }
    }
  }

  @override
  bool shouldRepaint(QrPainter old) => old.data != data;
}

Future<void> _shareImage(BuildContext context, AppState s, MatchRecord m, String text) async {
  // A scheduled match changes often (teams, date): draw it from the match
  // itself so the poster is never out of date.
  final card = m.status == MatchStatus.upcoming || m.publicCard == null
      ? buildMatchCard(m, clubName: s.club.name, tournament: m.tournamentId == null ? null : s.tournament(m.tournamentId!))
      : m.publicCard!;
  final bytes = await scoreImagePng(card);
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/score-${shortCode(m.id)}.png');
  await f.writeAsBytes(bytes);
  await ExportService.shareFile(f, text: m.isPublic && s.connected ? text : null, mime: 'image/png');
}

/// The 1200 x 630 score image: the same layout as the link preview that the
/// public site draws (web_public/pub/og.js).
Future<List<int>> scoreImagePng(Map<String, dynamic> card) async {
  const w = 1200.0, h = 630.0;
  final sum = (card['summary'] as Map).cast<String, dynamic>();
  final status = sum['status'] as String? ?? 'upcoming';
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = C.g700);
  const sub = Color(0xFFCFE7DC), dim = Color(0xFF9FC9B7);

  TextPainter tp(String text, TextStyle style, {double max = w - 128}) =>
      TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, maxLines: 1, ellipsis: '…')
        ..layout(maxWidth: max);

  // Header: club initials, competition, status pill.
  c.drawCircle(const Offset(96, 88), 32, Paint()..color = Colors.white);
  final club = (card['club'] as Map?)?['initials'] as String? ?? '';
  final ini = tp(club, T.inter(22, 700, C.g700));
  ini.paint(c, Offset(96 - ini.width / 2, 88 - ini.height / 2));
  final (pillText, pillBg, pillFg) = switch (status) {
    'live' => ('● LIVE', C.danger, Colors.white),
    'completed' => ('RESULT', Colors.white, C.g700),
    _ => ('UPCOMING', Colors.white, C.g700),
  };
  final pill = tp(pillText, T.inter(24, 700, pillFg));
  final pw = pill.width + 44;
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w - 64 - pw, 64, pw, 48), const Radius.circular(24)), Paint()..color = pillBg);
  pill.paint(c, Offset(w - 64 - pw + 22, 88 - pill.height / 2));
  final comp = tp(sum['comp'] as String? ?? '', T.inter(26, 500, sub), max: w - 144 - 64 - pw - 24);
  comp.paint(c, Offset(144, 88 - comp.height / 2));

  final a = (sum['a'] as Map).cast<String, dynamic>(), b = (sum['b'] as Map).cast<String, dynamic>();
  final first = sum['lead'] == 'B' ? b : a, second = sum['lead'] == 'B' ? a : b;

  void row(double midY, Map<String, dynamic> t, bool big) {
    final score = (t['score'] as String?) ?? '';
    final overs = score.isEmpty ? '' : ' (${t['overs']})';
    final ov = tp(overs, T.inter(big ? 32 : 26, 400, big ? sub : dim));
    final sc = tp(score.isEmpty ? 'Yet to bat' : score, T.grotesk(big ? 88 : 48, big ? 700 : 600, big ? Colors.white : dim));
    final right = w - 64;
    sc.paint(c, Offset(right - ov.width - sc.width, midY - sc.height / 2));
    ov.paint(c, Offset(right - ov.width, midY + sc.height / 2 - ov.height - (big ? 14 : 8)));
    final name = tp(t['name'] as String? ?? '', T.grotesk(big ? 56 : 40, big ? 700 : 600, big ? Colors.white : dim),
        max: right - ov.width - sc.width - 40 - 64);
    name.paint(c, Offset(64, midY - name.height / 2));
  }

  String line = sum['line'] as String? ?? '';
  if (status == 'upcoming' || ((a['score'] ?? '') == '' && (b['score'] ?? '') == '')) {
    // Match poster: the two teams, and the overs and ball on the right.
    final overs = card['overs'];
    final poster = status == 'upcoming' && overs is num && overs > 0;
    final nameMax = poster ? w - 128 - 236 : w - 128;
    if (poster) {
      final bpo = card['bpo'];
      final n = tp('$overs', T.grotesk(92, 700, Colors.white), max: 180);
      final ov = tp('OVERS', T.inter(24, 700, sub), max: 180);
      final notes = [
        tp(card['ball'] == 'hard' ? 'Hard ball' : 'Tape ball', T.inter(20, 500, dim), max: 180),
        if (bpo is num && bpo != 6) tp('$bpo balls an over', T.inter(20, 500, dim), max: 180),
      ];
      final boxH = 44 + n.height + ov.height + 6 + notes.fold(0.0, (a, x) => a + x.height);
      // Centred on the two team names.
      final box = Rect.fromLTWH(w - 64 - 200, 282 - boxH / 2, 200, boxH);
      c.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(20)), Paint()..color = C.g900);
      var y = box.top + 22;
      for (final x in [n, ov, ...notes]) {
        x.paint(c, Offset(box.center.dx - x.width / 2, y));
        y += x.height + (x == ov ? 6 : 0);
      }
    }
    final an = tp(a['name'] as String? ?? '', T.grotesk(64, 700, Colors.white), max: nameMax);
    an.paint(c, const Offset(64, 180));
    final vs = tp('vs', T.inter(30, 600, sub));
    vs.paint(c, const Offset(64, 272));
    final bn = tp(b['name'] as String? ?? '', T.grotesk(64, 700, Colors.white), max: nameMax);
    bn.paint(c, const Offset(64, 316));
    final at = DateTime.tryParse(sum['starts_at'] as String? ?? '')?.toLocal();
    line = [
      if (sum['no_date'] == true) 'Date to be announced' else if (at != null) DateFormat('EEE d MMM · h:mm a').format(at),
      if ((sum['venue'] ?? '') != '') sum['venue'],
    ].join(' · ');
  } else {
    row(235, first, true);
    row(337, second, false);
    if (status == 'completed' && (sum['pom'] ?? '') != '') line = '$line · Player of the match: ${sum['pom']}';
  }
  if (line.isNotEmpty) {
    c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(64, 430, w - 128, 88), const Radius.circular(16)),
        Paint()..color = C.g900);
    final l = tp(line, T.inter(32, 600, Colors.white), max: w - 128 - 56);
    l.paint(c, Offset(92, 474 - l.height / 2));
  }
  tp('Club Manager · live scores for club cricket', T.inter(20, 400, dim)).paint(c, const Offset(64, 552));

  final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}
