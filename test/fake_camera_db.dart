import 'package:cricket_club/data/local_repository.dart';

/// Stands in for the club's database: keeps live_cameras rows, and the
/// club's Facebook live settings (club_live), in memory.
class FakeCameraDb extends LocalRepository {
  final rows = <String, Map<String, dynamic>>{};
  final updates = <Map<String, dynamic>>[];
  Map<String, dynamic>? clubLive;
  bool offline = false;
  int _n = 0;

  @override
  Future<Map<String, dynamic>?> loadClubLive() async => clubLive == null ? null : Map.of(clubLive!);

  @override
  Future<Map<String, dynamic>?> saveClubLive(Map<String, dynamic> fields) async {
    if (offline) throw StateError('offline');
    clubLive = {
      'auto_start': true,
      'show_strip': true,
      'show_popups': true,
      'end_after_result': true,
      'camera_token': 'LIONS7K2345A',
      'camera': <String, dynamic>{},
      ...?clubLive,
      ...fields,
    };
    return Map.of(clubLive!);
  }

  @override
  bool get supportsCameraLinks => true;

  bool studio = false;

  @override
  Future<bool> cameraStudio() async => studio;

  // Facebook Login: what the server keeps aside for the owner to pick from.
  Map<String, dynamic> fbOptions = {
    'state': 'ok',
    'account': {'id': '100012345678901', 'name': 'Bilal Ahmed'},
    'items': [
      {'id': '100012345678901', 'name': 'Bilal Ahmed', 'kind': 'profile', 'category': '', 'on': false},
      {'id': '104729388812345', 'name': 'Lions CC', 'kind': 'page', 'category': 'Sports team', 'on': false},
      {'id': '104729388855555', 'name': 'Lions CC Juniors', 'kind': 'page', 'category': 'Amateur sports team', 'on': false},
      {'id': '104729388877777', 'name': 'Model Town Ground', 'kind': 'page', 'category': 'Sports venue', 'on': false},
    ],
  };
  List<String>? fbChosen;

  @override
  Future<String?> fbConnectStart() async => 'state1';

  @override
  String fbConnectUrl(String state) => 'https://example.org/functions/v1/fb-oauth?state=$state.x';

  @override
  Future<Map<String, dynamic>?> fbConnectOptions(String choice) async => fbOptions;

  @override
  Future<Map<String, dynamic>?> fbConnectChoose(String choice, List<String> ids) async {
    fbChosen = ids;
    return {'state': 'ok', 'names': ids};
  }

  @override
  Future<Map<String, dynamic>?> createCameraLink(Map<String, dynamic> row) async {
    if (offline) throw StateError('offline');
    final id = 'cam${++_n}';
    rows[id] = {
      'id': id,
      'token': 'ABCDE2345$_n',
      'state': 'waiting',
      'stop_requested': false,
      'overlay_seq': 0,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      ...row,
    };
    return Map.of(rows[id]!);
  }

  @override
  Future<Map<String, dynamic>?> loadCameraLink(String matchId) async => rows.values
      .where((r) => r['match_id'] == matchId && r['stop_requested'] != true && r['state'] != 'ended')
      .lastOrNull;

  @override
  Future<Map<String, dynamic>?> cameraLinkStatus(String id) async => rows[id] == null ? null : Map.of(rows[id]!);

  @override
  Future<void> updateCameraLink(String id, Map<String, dynamic> fields) async {
    if (offline) throw StateError('offline');
    updates.add(fields);
    rows[id]!.addAll(fields);
  }
}
