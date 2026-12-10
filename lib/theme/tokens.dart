import 'package:flutter/material.dart';

/// Design tokens from the Cricket Club Manager design system (pitch green).
class C {
  static const g900 = Color(0xFF0B3D2E);
  static const g700 = Color(0xFF0F5C46);
  static const g600 = Color(0xFF157A5C);
  static const g100 = Color(0xFFDCEFE6);
  static const g50 = Color(0xFFEFF7F3);
  static const ink = Color(0xFF13201B);
  static const muted = Color(0xFF53625C);
  static const line = Color(0xFFD9E1DC);
  static const ground = Color(0xFFF4F6F5);
  static const four = Color(0xFF1F5FD1);
  static const six = Color(0xFFC2570C);
  static const danger = Color(0xFFC62828);
  static const success = Color(0xFF1B7F47);
  static const warn = Color(0xFF8A5200);
  static const gold = Color(0xFFF6C453);
  static const inputBorder = Color(0xFFB9C6C0);
  static const tabInactive = Color(0xFFBFE0D2);
  static const keypadBg = Color(0xFFE4EAE7);
  static const keyDefault = Color(0xFF43534D);
  static const keyExtra = Color(0xFF5D6E67);
  static const disabledBg = Color(0xFFD3DBD7);
  static const disabledFg = Color(0xFF5E6B66);
  static const segBg = Color(0xFFE2E9E5);
  static const skel = Color(0xFFE1E8E4);
  // Status badges
  static const paidBg = Color(0xFFDDF3E6), paidFg = Color(0xFF14653A);
  static const dueBg = Color(0xFFFFF1D6), dueFg = Color(0xFF7A4800);
  static const overBg = Color(0xFFFDE2E1), overFg = Color(0xFFA61E1E);
  static const voidBg = Color(0xFFE6ECE9);
  static const dueCardBg = Color(0xFFFFF8E8), dueCardLine = Color(0xFFEBCB8B);
  static const extraBallBorder = Color(0xFFE9C98A);
}

/// Spacing scale (4pt grid).
class Sp {
  static const xs = 4.0, s = 8.0, m = 12.0, l = 16.0, xl = 24.0, xxl = 32.0;

  /// Room under a list for the floating + button (56) and its margin, so the
  /// last row can scroll clear of it.
  static const fabClear = 96.0;
}

/// Paddings shared by many screens.
class Insets {
  /// A list on a screen with a floating + button.
  static const fabList = EdgeInsets.fromLTRB(Sp.l, Sp.l, Sp.l, Sp.fabClear);

  /// The same under tabs or chips, where the list starts a little higher.
  static const fabListTight = EdgeInsets.fromLTRB(Sp.l, Sp.m, Sp.l, Sp.fabClear);
}

class R {
  static const card = 12.0, button = 10.0, chip = 18.0, sheet = 20.0, dialog = 16.0;
}

/// Text styles. The bundled fonts are variable fonts, so weight is set on the
/// `wght` axis as well as with [FontWeight].
class T {
  static TextStyle inter(double size, [int w = 400, Color? color]) => TextStyle(
        fontFamily: 'Inter',
        fontFamilyFallback: const ['NotoNastaliqUrdu'],
        fontSize: size,
        fontWeight: FontWeight.values[(w ~/ 100) - 1],
        fontVariations: [FontVariation.weight(w.toDouble())],
        color: color,
      );
  static TextStyle grotesk(double size, [int w = 600, Color? color]) =>
      TextStyle(
        fontFamily: 'SpaceGrotesk',
        fontFamilyFallback: const ['NotoNastaliqUrdu'],
        fontSize: size,
        fontWeight: FontWeight.values[(w ~/ 100) - 1],
        fontVariations: [FontVariation.weight(w.toDouble())],
        color: color,
      );

  static final appbar = grotesk(19, 600, Colors.white);
  static final big = grotesk(30, 700, C.ink).copyWith(letterSpacing: -0.3);
  static final h2 = grotesk(17, 600, C.ink);
  static final title = inter(15, 600, C.ink);
  static final body = inter(15, 400, C.ink);
  static final sub = inter(13, 400, C.muted).copyWith(height: 18 / 13);
  static final label =
      inter(12, 600, C.muted).copyWith(letterSpacing: 0.72);
  static final button = inter(16, 600);
  static final help = inter(12, 400, C.muted);
  static final err = inter(12, 500, C.danger);
  static final num = grotesk(15, 600, C.ink);
}
