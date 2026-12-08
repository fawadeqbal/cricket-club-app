import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';

import 'data/app_state.dart';
import 'screens/auth/auth_screens.dart';
import 'screens/shell.dart';
import 'theme/app_theme.dart';
import 'theme/tokens.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: C.g900,
    statusBarIconBrightness: Brightness.light,
  ));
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
