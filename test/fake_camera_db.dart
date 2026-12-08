import 'package:cricket_club/data/local_repository.dart';

/// Stands in for the club's database: keeps live_cameras rows in memory.
class FakeCameraDb extends LocalRepository {
  final rows = <String, Map<String, dynamic>>{};
  final updates = <Map<String, dynamic>>[];
  bool offline = false;
  int _n = 0;

  @override
  bool get supportsCameraLinks => true;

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
