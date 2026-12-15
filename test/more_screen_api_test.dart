import 'package:cricket_club/data/app_state.dart';
import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/screens/more/more_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A club on a server (so More shows the signed-in account), kept on the
/// phone for the test.
class _Remote extends LocalRepository {
  @override
  bool get isRemote => true;
}

void main() {
  // On our own API the Supabase client is never set up. More used to ask
  // Supabase for the signed-in email; that threw, and in a release build
  // the whole tab drew nothing.
  testWidgets('More draws when signed in and Supabase is not set up', (t) async {
    SharedPreferences.setMockInitialValues({'demo': true});
    final app = AppState();
    await t.runAsync(() => app.init());
    final r = _Remote();
    await t.runAsync(() => r.load());
    app.repo = r;
    expect(app.connected, isTrue);

    await t.pumpWidget(ChangeNotifierProvider.value(value: app, child: const MaterialApp(home: MoreScreen())));
    await t.pump();

    expect(t.takeException(), isNull);
    expect(find.byType(AppBar), findsOneWidget);
    expect(find.text('Switch club'), findsOneWidget);
  });
}
