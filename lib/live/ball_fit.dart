/// Fitting an over's balls into a fixed width.
///
/// Wides and no-balls can stretch an over to 10 or more balls, and labels
/// such as `nb+4lbW` are wide. Every place that shows an over uses this, so
/// the chips shrink first and past that the oldest fold into a "+n" chip:
/// the newest ball is always shown. web_public/pub/strip.js has the same
/// rule in `fitBalls`.
library;

const ballScales = [1.0, .86, .74];

/// [chipWidth] gives a chip's width for a label at a scale; [gap] is the
/// space between chips at scale 1.
({double scale, int hidden}) fitBalls(
  List<String> labels,
  double avail,
  double gap,
  double Function(String label, double scale) chipWidth,
) {
  double total(Iterable<String> ls, double s, [String? lead]) {
    var t = lead == null ? 0.0 : chipWidth(lead, s) + gap * s;
    var i = 0;
    for (final l in ls) {
      t += chipWidth(l, s) + (i++ > 0 ? gap * s : 0);
    }
    return t;
  }

  for (final s in ballScales) {
    if (total(labels, s) <= avail) return (scale: s, hidden: 0);
  }
  final s = ballScales.last;
  for (var h = 1; h < labels.length; h++) {
    if (total(labels.skip(h), s, '+$h') <= avail) return (scale: s, hidden: h);
  }
  return (scale: s, hidden: labels.isEmpty ? 0 : labels.length - 1);
}

/// Whether a ball label counts towards the over (not a wide or no-ball).
bool legalLabel(String l) => !l.contains('wd') && !l.contains('nb');
