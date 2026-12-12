import 'package:cricket_club/data/supabase_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only the Play review email skips the emailed code', () {
    expect(SupabaseAuth.isReviewer('play-review@cricket.fawadiqbal.dev'), isTrue);
    expect(SupabaseAuth.isReviewer('  Play-Review@Cricket.FawadIqbal.dev '), isTrue);
    expect(SupabaseAuth.isReviewer('someone@gmail.com'), isFalse);
    expect(SupabaseAuth.isReviewer(''), isFalse);
  });
}
