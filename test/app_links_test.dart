import 'package:cricket_club/l10n/strings.dart';
import 'package:cricket_club/services/app_links.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('messages link the download page, never an APK, and say which message it was', () {
    expect(downloadLink('member_invite'), 'https://cricket.fawadiqbal.dev/download/?via=member_invite');
    expect(withAppLink('en', 'Lions 145/6', 'scorecard'),
        'Lions 145/6\n\nGet the app (Android): https://cricket.fawadiqbal.dev/download/?via=scorecard');
    expect(withAppLink('ur', 'x', 'scorecard'), contains('https://cricket.fawadiqbal.dev/download/?via=scorecard'));
  });

  test('a club invite opens the invite page in the app language', () {
    expect(inviteLink('LAHOR7KQM', 'en'), 'https://cricket.fawadiqbal.dev/invite/?c=LAHOR7KQM');
    expect(inviteLink('LAHOR7KQM', 'ur'), 'https://cricket.fawadiqbal.dev/ur/invite/?c=LAHOR7KQM');
  });

  test('every invite message carries the download link in both languages', () {
    for (final lang in ['en', 'ur']) {
      final url = downloadLink('member_invite');
      final member = translate(lang, 'invite_text', {'club': 'Lahore Lions', 'code': 'AB12CD34', 'url': url});
      expect(member, contains(url));
      expect(member, contains('AB12CD34'));
      final player = translate(lang, 'invite_msg', {'name': 'Ali', 'club': 'Lahore Lions', 'code': '', 'url': url});
      expect(player, contains(url));
      final club = translate(lang, 'inv_share_text',
          {'club': 'Lahore Lions', 'code': 'LAHOR7KQM', 'p': 10, 'url': inviteLink('LAHOR7KQM', lang)});
      expect(club, contains(inviteLink('LAHOR7KQM', lang)));
    }
  });
}
