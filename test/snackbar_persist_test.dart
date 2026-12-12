import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A SnackBar with a button (Undo, View) stays on screen forever unless it
/// says `persist: false`. Every toast in the app must go away by itself.
void main() {
  test('every SnackBar with an action hides by itself', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      final src = f.readAsStringSync();
      for (final m in RegExp(r'\bSnackBar\(').allMatches(src)) {
        // Read the SnackBar( ... ) call up to its matching bracket.
        var depth = 0, i = m.end - 1;
        for (; i < src.length; i++) {
          if (src[i] == '(') depth++;
          if (src[i] == ')' && --depth == 0) break;
        }
        final call = src.substring(m.start, i);
        if (call.contains('action:') && !call.contains('persist: false')) {
          offenders.add('${f.path}:${src.substring(0, m.start).split('\n').length}');
        }
      }
    }
    expect(offenders, isEmpty);
  });
}
