import 'package:firebase_core/firebase_core.dart';

/// Firebase, used only for push alerts (Firebase Cloud Messaging).
///
/// The values come from the Android app's google-services.json in the
/// Firebase console (project cricket-club-manager-82628). They are not
/// secret: they ship in every app. Override at build time with
///   --dart-define=FIREBASE_API_KEY=... --dart-define=FIREBASE_APP_ID=...
///   --dart-define=FIREBASE_SENDER_ID=... --dart-define=FIREBASE_PROJECT_ID=...
/// With them empty the app runs as before: the inbox works, nothing is pushed.
class FirebaseConfig {
  static const apiKey = String.fromEnvironment('FIREBASE_API_KEY', defaultValue: 'AIzaSyAoiSJ8LoMIX9YpXHUGDBfi4zjn66buYkQ');
  static const appId = String.fromEnvironment('FIREBASE_APP_ID',
      defaultValue: '1:468893289783:android:d3e301727601783728deb2');
  static const senderId = String.fromEnvironment('FIREBASE_SENDER_ID', defaultValue: '468893289783');
  static const projectId = String.fromEnvironment('FIREBASE_PROJECT_ID', defaultValue: 'cricket-club-manager-82628');

  static bool get ready => apiKey.isNotEmpty && appId.isNotEmpty && senderId.isNotEmpty && projectId.isNotEmpty;

  static FirebaseOptions get options => const FirebaseOptions(
        apiKey: apiKey,
        appId: appId,
        messagingSenderId: senderId,
        projectId: projectId,
      );
}
