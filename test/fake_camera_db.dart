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

  /// The admin panel's switch for live video on club websites.
  bool website = true;
  @override
  Future<bool> cameraWebsite() async => website;

  /// The club's connected accounts and when each login ends (live_accounts).
  List<Map<String, dynamic>> logins = [];

  @override
  Future<List<Map<String, dynamic>>> liveAccounts(String clubId) async => logins;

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
  String fbConnectElsewhereUrl(String state) => 'https://example.org/functions/v1/fb-oauth?state=$state.r';

  /// What fbConnectResult answers, one per ask; the last one repeats.
  List<Map<String, dynamic>> fbResults = [
    {'state': 'ok', 'choice': 'c1'},
  ];
  int fbResultAsks = 0;

  @override
  Future<Map<String, dynamic>?> fbConnectResult(String state) async =>
      fbResults[(fbResultAsks++).clamp(0, fbResults.length - 1)];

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

  /// camera_direct() as the database runs it: one director at a time, a
  /// quiet minute frees the link, the newest strip wins.
  @override
  Future<Map<String, dynamic>?> cameraDirect(String id, String device,
      {Map<String, dynamic>? overlay, int? seq, bool take = false}) async {
    if (offline) throw StateError('offline');
    final r = rows[id]!;
    final now = DateTime.now().toUtc();
    var fresh = false;
    if (r['director'] != device) {
      final seen = DateTime.tryParse('${r['director_seen_at']}');
      final quiet = seen == null || now.difference(seen).inSeconds > 60;
      if (r['director'] != null && !take && !quiet) {
        return {'ok': false, 'director_name': r['director_name'], 'director_seen_at': r['director_seen_at'], 'seq': r['overlay_seq']};
      }
      fresh = true;
      r['director'] = device;
      r['director_name'] = 'Scorer $device';
    }
    r['director_seen_at'] = now.toIso8601String();
    final have = (r['overlay_seq'] as int?) ?? 0;
    if (overlay != null && (fresh || (seq ?? 0) > have)) {
      r['overlay'] = overlay;
      r['overlay_seq'] = fresh ? have + 1 : seq;
    }
    directs.add({'device': device, 'overlay': ?overlay, 'take': take});
    return {'ok': true, 'director_name': r['director_name'], 'seq': r['overlay_seq']};
  }

  final directs = <Map<String, dynamic>>[];

  // camera_devices, by id.
  final devices = <String, Map<String, dynamic>>{};
  int pairs = 0;

  @override
  Future<List<Map<String, dynamic>>> cameraDevices(String linkId) async =>
      [for (final d in devices.values.toList().reversed) if (d['link_id'] == linkId) Map.of(d)];

  @override
  Future<Map<String, dynamic>?> cameraPairCode(String linkId) async {
    if (offline) throw StateError('offline');
    rows[linkId]!['secure'] = true;
    return {'code': 'PAIR${++pairs}XYZ'.substring(0, 8), 'until': DateTime.now().add(const Duration(minutes: 2)).toUtc().toIso8601String()};
  }

  @override
  Future<Map<String, dynamic>?> cameraDecide(String deviceId, bool allow) async {
    if (offline) throw StateError('offline');
    final d = devices[deviceId]!;
    if (allow && devices.values.any((o) => o['link_id'] == d['link_id'] && o['status'] == 'allowed' && o['id'] != deviceId)) {
      return {'ok': false, 'reason': 'taken'};
    }
    d['status'] = allow ? 'allowed' : 'denied';
    d['decided_name'] = 'Fawad';
    return {'ok': true};
  }

  @override
  Future<void> cameraRemove(String deviceId) async {
    if (offline) throw StateError('offline');
    devices[deviceId]!['status'] = 'removed';
  }

  /// fan_act() as the server runs it, with Facebook always saying yes.
  final fanActs = <String>[];
  @override
  Future<Map<String, dynamic>?> fanAct(String linkId, String action, {String? comment, String? message}) async {
    if (offline) throw StateError('offline');
    fanActs.add(action);
    final fans = Map<String, dynamic>.from((rows[linkId]!['fans'] as Map?) ?? {});
    final latest = [for (final c in (fans['latest'] as List? ?? const [])) Map<String, dynamic>.from(c as Map)];
    for (final c in latest) {
      if (c['id'] != comment) continue;
      if (action == 'like' || action == 'unlike') c['liked'] = action == 'like';
      if (action == 'hide' || action == 'unhide') c['hidden'] = action == 'hide';
      if (action == 'edit') c['text'] = message;
    }
    if (action == 'delete') latest.removeWhere((c) => c['id'] == comment);
    if (action == 'post' || action == 'reply') {
      latest.insert(0, {
        'id': 'mine${fanActs.length}',
        'name': 'Lions CC',
        'text': message,
        'at': DateTime.now().toUtc().toIso8601String(),
        'mine': true,
        'parent': ?comment,
      });
    }
    rows[linkId]!['fans'] = {...fans, 'latest': latest};
    return {'ok': true};
  }

  @override
  Future<String?> fanLiveUrl(String linkId) async => 'https://www.facebook.com/lionscc/videos/987654/';

  /// A phone opens the link (camera_join with its key).
  Map<String, dynamic> opens(String linkId, String name, {String status = 'waiting', String via = 'link'}) {
    final id = 'dev${devices.length + 1}';
    return devices[id] = {
      'id': id,
      'link_id': linkId,
      'name': name,
      'code': '48${devices.length}1',
      'via': via,
      'status': status,
      'created_at': DateTime.now().toUtc().toIso8601String(),
    };
  }

  /// Every link a match made, oldest first (the videos after the match).
  @override
  Future<List<Map<String, dynamic>>> cameraLinksForMatch(String matchId) async =>
      [for (final r in rows.values) if (r['match_id'] == matchId) Map.of(r)];

  /// Retry: the server asks Facebook again for the places that failed.
  int retries = 0;
  @override
  Future<void> cameraRetry(String id) async {
    if (offline) throw StateError('offline');
    retries++;
    rows[id]!['retry_at'] = DateTime.now().toUtc().toIso8601String();
  }

  /// fb_check_live(): what Facebook says now, by destination id.
  final liveChecks = <String, Map<String, dynamic>>{};
  @override
  Future<Map<String, dynamic>?> fbCheckLive(String destinationId, {bool force = false}) async {
    if (offline) throw StateError('offline');
    return liveChecks[destinationId] ?? {'ok': true};
  }

  @override
  Future<Map<String, dynamic>?> droneAddress(String id) async => {
        'server': 'rtmp://cam.145-241-156-60.sslip.io/live',
        'key': 'k7qx2m9plar4tw8e',
        'url': 'rtmp://cam.145-241-156-60.sslip.io/live/k7qx2m9plar4tw8e',
      };

  @override
  Future<void> updateCameraLink(String id, Map<String, dynamic> fields) async {
    if (offline) throw StateError('offline');
    updates.add(fields);
    rows[id]!.addAll(fields);
  }
}
