import 'package:flutter/material.dart';
import 'tokens.dart';

class AppTheme {
  static ThemeData light({bool urdu = false}) {
    final base = ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
        seedColor: C.g700,
        primary: C.g700,
        onPrimary: Colors.white,
        secondary: C.g600,
        error: C.danger,
        surface: Colors.white,
        onSurface: C.ink,
      ),
      scaffoldBackgroundColor: C.ground,
      fontFamily: 'Inter',
      fontFamilyFallback: const ['NotoNastaliqUrdu'],
    );
    TextStyle f(TextStyle s) =>
        urdu ? s.copyWith(fontFamilyFallback: const ['NotoNastaliqUrdu']) : s;
    return base.copyWith(
      textTheme: base.textTheme.copyWith(
        headlineSmall: f(T.big),
        titleLarge: f(T.appbar.copyWith(color: C.ink)),
        titleMedium: f(T.h2),
        titleSmall: f(T.title),
        bodyLarge: f(T.body),
        bodyMedium: f(T.inter(14)),
        bodySmall: f(T.sub),
        labelLarge: f(T.button),
        labelSmall: f(T.label),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: C.g700,
        foregroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: T.appbar,
        toolbarHeight: 56,
      ),
      cardTheme: CardThemeData(
        color: Colors.white,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(R.card),
          side: const BorderSide(color: C.line),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: C.g700,
          foregroundColor: Colors.white,
          disabledBackgroundColor: C.disabledBg,
          disabledForegroundColor: C.disabledFg,
          minimumSize: const Size(64, 48),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(R.button)),
          textStyle: T.button,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: C.g700,
          backgroundColor: Colors.white,
          minimumSize: const Size(64, 48),
          side: const BorderSide(color: C.g700, width: 1.5),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(R.button)),
          textStyle: T.button,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: C.g700,
          textStyle: T.button,
          minimumSize: const Size(48, 48),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.button),
          borderSide: const BorderSide(color: C.inputBorder, width: 1.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.button),
          borderSide: const BorderSide(color: C.inputBorder, width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.button),
          borderSide: const BorderSide(color: C.g600, width: 2),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.button),
          borderSide: const BorderSide(color: C.danger, width: 1.5),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(R.button),
          borderSide: const BorderSide(color: C.danger, width: 2),
        ),
        errorStyle: T.err,
        helperStyle: T.help,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: C.ink,
        contentTextStyle: T.inter(14, 400, Colors.white),
        actionTextColor: C.gold,
        behavior: SnackBarBehavior.floating,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.white,
        showDragHandle: true,
        dragHandleColor: C.line,
        dragHandleSize: Size(40, 4),
        shape: RoundedRectangleBorder(
            borderRadius:
                BorderRadius.vertical(top: Radius.circular(R.sheet))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: Colors.white,
        // Dialog body text is dark on white everywhere (it was inheriting a
        // light colour and could vanish).
        contentTextStyle: T.inter(15, 400, C.ink).copyWith(height: 1.4),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(R.dialog)),
      ),
      dividerTheme: const DividerThemeData(color: C.line, space: 1),
      // Every ⋮ menu: a white card with a hairline border, below its button.
      popupMenuTheme: PopupMenuThemeData(
        color: Colors.white,
        surfaceTintColor: Colors.transparent,
        elevation: 6,
        shadowColor: const Color(0x3313201B),
        position: PopupMenuPosition.under,
        menuPadding: const EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: C.line),
        ),
        textStyle: T.inter(15, 500, C.ink),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? C.g700 : null),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? C.g700 : C.muted),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? Colors.white : null),
        trackColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? C.g700 : null),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: Colors.white,
        height: 64,
        indicatorColor: C.g100,
        surfaceTintColor: Colors.transparent,
        labelTextStyle: WidgetStateProperty.resolveWith((s) => T.inter(
            11,
            s.contains(WidgetState.selected) ? 700 : 500,
            s.contains(WidgetState.selected) ? C.g700 : C.muted)),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
            color: s.contains(WidgetState.selected) ? C.g700 : C.muted)),
      ),
    );
  }
}
