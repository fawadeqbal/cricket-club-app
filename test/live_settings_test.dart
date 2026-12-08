import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('destinations are saved to the club database and shared', () async {
    SharedPreferences.setMockInitialValues({});
    final db = _FakeDb();
    final s = await LiveSettings.load(repo: db);
    await s.saveDestination(LiveDestination(id: LiveDestination.newId(), name: 'Lions page', key: ' KEY-A '));
    expect(db.rows.values.single['stream_key'], 'KEY-A');
    expect(s.current!.pending, isFalse);

    // Another scorer's phone gets it from the database.
    SharedPreferences.setMockInitialValues({});
    final other = await LiveSettings.load(repo: db);
    expect(other.streamKey, 'KEY-A');
    expect(other.current!.name, 'Lions page');

    // Deleted there, gone here on the next load.
    await other.deleteDestination(other.current!.id);
    expect(db.rows, isEmpty);
  });

  test('offline changes wait on the phone, then reach the database', () async {
    SharedPreferences.setMockInitialValues({});
    final db = _FakeDb()..offline = true;
    final s = await LiveSettings.load(repo: db);
    await s.saveDestination(LiveDestination(id: LiveDestination.newId(), key: 'KEY-B'));
    expect(db.rows, isEmpty);
    expect(s.current!.pending, isTrue);
    expect((await LiveSettings.load(repo: db)).streamKey, 'KEY-B');

    db.offline = false;
    final back = await LiveSettings.load(repo: db);
    expect(db.rows.values.single['stream_key'], 'KEY-B');
    expect(back.current!.pending, isFalse);
  });

  test('keys saved before the database are uploaded with a proper id', () async {
    SharedPreferences.setMockInitialValues({
      'live.dests': '[{"id":"d123","name":"Old","kind":"group","key":"OLD"}]',
      'live.destId': 'd123',
    });
    final db = _FakeDb();
    final s = await LiveSettings.load(repo: db);
    expect(s.current!.hasDbId, isTrue);
    expect(s.streamKey, 'OLD');
    expect(db.rows.values.single['kind'], 'group');
  });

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

/// Stands in for the club's database.
class _FakeDb extends LocalRepository {
  final rows = <String, Map<String, dynamic>>{};
  bool offline = false;
  _FakeDb() : super(key: 'fake');

  @override
  bool get isRemote => true;

  void _check() {
    if (offline) throw Exception('offline');
  }

  @override
  Future<List<Map<String, dynamic>>?> loadLiveDestinations() async {
    _check();
    return rows.values.map(Map<String, dynamic>.from).toList();
  }

  @override
  Future<void> saveLiveDestination(Map<String, dynamic> row) async {
    _check();
    rows[row['id'] as String] = Map.of(row);
  }

  @override
  Future<void> deleteLiveDestination(String id) async {
    _check();
    rows.remove(id);
  }
}
