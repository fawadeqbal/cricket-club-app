/// Parts of the app that are built but hidden for now. Turn one back on
/// here and every screen that shows it follows.
class Features {
  Features._();

  /// The "Score strip" and "Pop-ups" switches on Go live, the camera and
  /// fan settings and Facebook live. Hidden while they are reworked: the
  /// strip and pop-ups keep whatever setting they have (on by default).
  static const overlaySwitches = false;

  /// "This phone" and "No camera, score only" under Who films? on Go live
  /// and Start match. Hidden for now: another phone or laptop films, through
  /// a one-time link, and the card shows that without a Who films? sheet.
  /// The phone camera and the score screen stay built (a live this phone
  /// had going still comes back). Not const, so tests can keep them covered.
  static bool phoneCamera = false;
}
