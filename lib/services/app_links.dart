import '../config/env.dart';
import '../l10n/strings.dart';

/// The download and invite links that go into every message the app sends.
///
/// They point at the website, never straight at an APK: /download/ starts
/// the download with the link set in the admin panel (Website and download),
/// so a new link there reaches every message already sent. `via` names the
/// kind of message, so the admin panel's Marketing site page counts the
/// visits and downloads each one brings (source "app", campaign = via).
String _site() => Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/';

/// The download page, e.g. https://cricket.fawadiqbal.dev/download/?via=member_invite
String downloadLink(String via) => '${_site()}download/?via=$via';

/// The invite page for a club's invite code: who invited, the discount, the
/// code to copy and the download button. In Urdu when the app is.
String inviteLink(String code, String lang) => '${_site()}${lang == 'ur' ? 'ur/' : ''}invite/?c=$code';

/// [text] with a last line that says where to get the app.
String withAppLink(String lang, String text, String via) =>
    '$text\n\n${translate(lang, 'get_app_line', {'url': downloadLink(via)})}';
