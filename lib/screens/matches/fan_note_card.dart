import 'package:flutter/material.dart';

import '../../l10n/strings.dart';
import '../../live/fan_commentary.dart';
import '../../models/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/ds.dart';

/// The way a fan's own words read: right to left when they start in Urdu
/// (or another right-to-left script), left to right when they start in
/// English, and as the page goes when they start with neither.
TextDirection? textDirectionOf(String s) {
  for (final r in s.runes) {
    if ((r >= 0x0590 && r <= 0x08FF) || (r >= 0xFB1D && r <= 0xFDFF) || (r >= 0xFE70 && r <= 0xFEFF)) {
      return TextDirection.rtl;
    }
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) return TextDirection.ltr;
  }
  return null;
}

/// [s] kept whole inside text in the other direction: "Club: Hamza is in."
/// keeps its full stop at the end in Urdu.
String isolate(String s) => '\u2068$s\u2069';

// A fan comment is pale blue, so it never looks like a ball.
const fanBg = Color(0xFFF2F6FC);
const fanEdge = Color(0xFF8FA9D6);
const fanInk = Color(0xFF2B4C8C);
const fanAvatarBg = Color(0xFFDDE6F5);

/// A fan's comment between the balls in the commentary: who wrote it, why
/// it's there, the words, and the club's answer under a question.
class FanNoteCard extends StatelessWidget {
  final FanNote note;

  /// "12.5" when the card stands without the balls around it (the Fans
  /// filter); null between the balls.
  final String? after;
  const FanNoteCard({super.key, required this.note, this.after});

  @override
  Widget build(BuildContext context) => Container(
        decoration: const BoxDecoration(
          color: fanBg,
          border: BorderDirectional(
            start: BorderSide(color: fanEdge, width: 4),
            bottom: BorderSide(color: Color(0xFFE3EAF5)),
          ),
        ),
        padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 14, 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Avatar(fanInitials(note.name), size: 30, bg: fanAvatarBg, fg: fanInk),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 2, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(note.name, style: T.inter(13, 700, fanInk)),
                FanWhyTag(note: note),
                if (after != null)
                  Text(after!.isEmpty ? context.tr('fan_before') : context.tr('fan_after', {'over': after!}),
                      style: T.help),
              ]),
              const SizedBox(height: 3),
              Text(note.text,
                  textDirection: textDirectionOf(note.text), style: T.inter(14, 400, C.ink).copyWith(height: 1.4)),
              if (note.reply != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: C.line),
                  ),
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${context.tr('fans_club')}: ', style: T.inter(13, 700, C.g700)),
                      TextSpan(text: isolate(note.reply!)),
                    ]),
                    style: T.inter(13, 400, C.ink).copyWith(height: 1.35),
                  ),
                ),
              ],
            ]),
          ),
        ]),
      );
}

/// Why a fan comment is in the commentary: Pinned, Question, 12 likes,
/// Liked by the club, Club replied.
class FanWhyTag extends StatelessWidget {
  final FanNote note;
  const FanWhyTag({super.key, required this.note});
  @override
  Widget build(BuildContext context) {
    final (String text, Color bg, Color fg, IconData? icon) = switch (note.why) {
      'pinned' => (context.tr('fan_why_pinned'), C.g700, Colors.white, Icons.push_pin),
      'question' => (context.tr('fan_why_question'), C.dueBg, C.dueFg, null),
      'popular' => (context.tr('fan_why_popular', {'n': note.likes}), const Color(0xFFE3ECFB), C.four, Icons.thumb_up_alt_rounded),
      'liked' => (context.tr('fan_why_liked'), C.g50, C.g700, Icons.thumb_up_alt_rounded),
      _ => (context.tr('fan_why_replied'), C.g50, C.g700, Icons.reply_rounded),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 10.5, color: fg), const SizedBox(width: 3)],
        Text(text, style: T.inter(10.5, 700, fg)),
      ]),
    );
  }
}
