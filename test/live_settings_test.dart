import 'package:cricket_club/data/local_repository.dart';
import 'package:cricket_club/live/live_stream.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('destinations are saved to the club database and shared', () async {
    SharedPreferences.setMockInitialValues({});
    final db = _FakeDb();
    final s = await LiveSettings.load(repo: db);
    await s.saveDestination(LiveDestination(id: LiveDestination.newId(), name: 'Lions page', fbPageId: '1047'));
    expect(db.rows.values.single['fb_page_id'], '1047');
    expect(s.current!.pending, isFalse);

    // Another scorer's phone gets it from the database.
    SharedPreferences.setMockInitialValues({});
    final other = await LiveSettings.load(repo: db);
    expect(other.current!.fbPageId, '1047');
    expect(other.current!.name, 'Lions page');

    // Deleted there, gone here on the next load.
    await other.deleteDestination(other.current!.id);
    expect(db.rows, isEmpty);
  });

  test('offline changes wait on the phone, then reach the database', () async {
    SharedPreferences.setMockInitialValues({});
    final db = _FakeDb()..offline = true;
    final s = await LiveSettings.load(repo: db);
    await s.saveDestination(LiveDestination(id: LiveDestination.newId(), fbPageId: '2002'));
    expect(db.rows, isEmpty);
    expect(s.current!.pending, isTrue);
    expect((await LiveSettings.load(repo: db)).current!.fbPageId, '2002');

    db.offline = false;
    final back = await LiveSettings.load(repo: db);
    expect(db.rows.values.single['fb_page_id'], '2002');
    expect(back.current!.pending, isFalse);
  });

  test('keys saved before the database are uploaded with a proper id', () async {
    SharedPreferences.setMockInitialValues({
      'live.dests': '[{"id":"d123","name":"Old","kind":"group","key":"OLD"}]',
      'live.destId': 'd123',
    });
    final db = _FakeDb();
    final s = await LiveSettings.load(repo: db);
    // Kept and uploaded, though a key isn't offered for streaming now.
    expect(s.destinations.single.hasDbId, isTrue);
    expect(s.destinations.single.key, 'OLD');
    expect(s.current, isNull);
    expect(db.rows.values.single['kind'], 'group');
  });

  test('an old single stream key becomes a saved destination', () async {
    SharedPreferences.setMockInitialValues({'live.key': 'OLD-KEY', 'live.dest': 'group'});
    final s = await LiveSettings.load();
    expect(s.destinations, hasLength(1));
    expect(s.destinations.single.kind, 'group');
    expect(s.destinations.single.key, 'OLD-KEY');
    expect(s.current, isNull);
    await s.save();
    final p = await SharedPreferences.getInstance();
    expect(p.getString('live.key'), isNull);
    expect((await LiveSettings.load()).destinations.single.key, 'OLD-KEY');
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
    s.put(LiveDestination(id: 'a', name: 'Club page', fbPageId: '1047'));
    s.put(LiveDestination(id: 'b', kind: 'profile', fbPageId: '1000'));
    s.put(LiveDestination(id: 'k', name: 'Old key', key: 'KEY-K'));
    await s.save();
    var r = await LiveSettings.load();
    expect(r.destinations.map((d) => d.id), ['a', 'b', 'k']);
    // The key one was picked last but isn't offered: the first connected one is used.
    expect(r.connected.map((d) => d.id), ['a', 'b']);
    expect(r.current!.id, 'a');
    r.currentId = 'b';
    await r.save();
    r = await LiveSettings.load();
    expect(r.current!.kind, 'profile');
    r.remove('b');
    expect(r.current!.id, 'a');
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
