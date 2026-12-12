import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'data/app_state.dart';
import 'screens/auth/auth_screens.dart';
import 'services/deep_links.dart';
import 'screens/shell.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // A part of a screen that fails to draw leaves a gap, not a big grey box.
  if (kReleaseMode) ErrorWidget.builder = (_) => const SizedBox.shrink();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: C.g900,
    statusBarIconBrightness: Brightness.light,
    // Phones with on-screen back/home buttons: a white bar with dark icons.
    systemNavigationBarColor: Colors.white,
    systemNavigationBarIconBrightness: Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  ));
  // Links that open the app, and taps on push alerts. Both wait in
  // DeepLinks.pending until a club is open (see Shell).
  DeepLinks.instance.start();
  runApp(ChangeNotifierProvider(
    create: (_) => AppState()..init(),
    child: const CricketApp(),
  ));
}

class CricketApp extends StatelessWidget {
  const CricketApp({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return MaterialApp(
      title: 'Cricket Club Manager',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(urdu: s.isUrdu),
      locale: Locale(s.lang),
      supportedLocales: const [Locale('en'), Locale('ur')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // Keep every screen, sheet and dialog clear of the Android navigation
      // bar (the back/home buttons at the bottom, or at the side when the phone
      // is sideways). The app bars still reach up under the status bar.
      builder: (context, child) => ColoredBox(
        color: Colors.white,
        child: SafeArea(top: false, child: child ?? const SizedBox()),
      ),
      home: switch (s.stage) {
        Stage.loading => const _Splash(),
        Stage.welcome => const WelcomeScreen(),
        Stage.signIn => const SignInScreen(),
        Stage.chooseClub => const ChooseClubScreen(),
        Stage.error => ErrorScreen(message: s.error ?? ''),
        Stage.ready => const Shell(),
      },
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();
  @override
  Widget build(BuildContext context) => const Scaffold(
        backgroundColor: C.g700,
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
}
