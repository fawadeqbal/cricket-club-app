import 'package:cricket_club/live/live_stream.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('an old single stream key becomes a saved destination', () async {
    SharedPreferences.setMockInitialValues({'live.key': 'OLD-KEY', 'live.dest': 'group'});
    final s = await LiveSettings.load();
    expect(s.destinations, hasLength(1));
    expect(s.current!.kind, 'group');
    expect(s.streamKey, 'OLD-KEY');
    await s.save();
    final p = await SharedPreferences.getInstance();
    expect(p.getString('live.key'), isNull);
    expect((await LiveSettings.load()).streamKey, 'OLD-KEY');
  });

  test('picture size: old 1080p choice carries over, 480p saves', () async {
    SharedPreferences.setMockInitialValues({'live.hd': true});
    final s = await LiveSettings.load();
    expect(s.res, 1080);
    expect(s.width, 1920);
    s.res = 480;
    await s.save();
    final r = await LiveSettings.load();
    expect([r.width, r.height, r.bitrate], [848, 480, 1200000]);
  });

  test('destinations are saved, switched and removed', () async {
    SharedPreferences.setMockInitialValues({});
    final s = await LiveSettings.load();
    expect(s.current, isNull);
    s.put(LiveDestination(id: 'a', name: 'Club page', key: 'KEY-A'));
    s.put(LiveDestination(id: 'b', kind: 'profile', key: ' KEY-B '));
    await s.save();
    var r = await LiveSettings.load();
    expect(r.destinations.map((d) => d.id), ['a', 'b']);
    expect(r.streamKey, 'KEY-B');
    expect(r.url, '${facebookServer}KEY-B');
    r.currentId = 'a';
    await r.save();
    r = await LiveSettings.load();
    expect(r.streamKey, 'KEY-A');
    r.remove('a');
    expect(r.current!.id, 'b');
    expect(LiveDestination(id: 'x', key: 'abcdef').masked, '•••• cdef');
  });
}
