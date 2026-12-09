import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/env.dart';
import '../data/repository.dart';

/// Where a camera link stands, as the scorer sees it.
enum CameraStatus { waiting, live, reconnecting, lost, ended }

/// One camera link (a row of live_cameras): another phone or laptop opens
/// `<site>/cam/#<token>` and streams the match to Facebook through the club's
/// relay server, while this phone only scores.
class CameraLink {
  final String id, token, matchId;
  final String? destinationId;
  final DateTime createdAt;
  String state; // waiting | live | reconnecting | ended, as the camera page reports it
  Map<String, dynamic> camera; // device, height, kbps, fps, attempt, reconnects, error ...
  Map<String, dynamic> relay; // state: sending | retrying | idle, note
  DateTime? seenAt, liveSince, endedAt;
  DateTime? endAt; // set a minute after the result: the link stops by itself then
  bool stopRequested;
  bool auto; // made by Start match for the club camera
  int seq;
  bool strip, popups;

  CameraLink({
    required this.id,
    required this.token,
    required this.matchId,
    this.destinationId,
    required this.createdAt,
    this.state = 'waiting',
    this.camera = const {},
    this.relay = const {},
    this.seenAt,
    this.liveSince,
    this.endedAt,
    this.endAt,
    this.stopRequested = false,
    this.auto = false,
    this.seq = 0,
    this.strip = true,
    this.popups = true,
  });

  static DateTime? _time(Object? v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();

  factory CameraLink.fromRow(Map<String, dynamic> r) => CameraLink(
        id: '${r['id']}',
        token: '${r['token']}',
        matchId: '${r['match_id'] ?? ''}',
        destinationId: r['destination_id'] as String?,
        createdAt: _time(r['created_at']) ?? DateTime.now(),
        auto: r['auto'] == true,
      )..update(r);

  /// Takes the fresh values from a row read again from the database.
  void update(Map<String, dynamic> r) {
    state = '${r['state'] ?? state}';
    camera = r['camera'] is Map ? Map<String, dynamic>.from(r['camera'] as Map) : camera;
    relay = r['relay'] is Map ? Map<String, dynamic>.from(r['relay'] as Map) : relay;
    seenAt = _time(r['camera_seen_at']) ?? seenAt;
    liveSince = _time(r['live_since']) ?? liveSince;
    endedAt = _time(r['ended_at']) ?? endedAt;
    endAt = _time(r['end_at']) ?? endAt;
    stopRequested = r['stop_requested'] == true || stopRequested;
    if (r['overlay_seq'] is int && (r['overlay_seq'] as int) > seq) seq = r['overlay_seq'] as int;
    if (r['show_strip'] is bool) strip = r['show_strip'] as bool;
    if (r['show_popups'] is bool) popups = r['show_popups'] as bool;
  }

  /// The link the scorer sends to whoever films.
  String get url {
    final base = Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/';
    return '${base}cam/#$token';
  }

  /// The token spaced for reading out: "7KQ4M 2ABXY".
  String get shortCode => token.length == 10 ? '${token.substring(0, 5)} ${token.substring(5)}' : token;

  CameraStatus status([DateTime? now]) {
    now ??= DateTime.now();
    if (stopRequested || state == 'ended') return CameraStatus.ended;
    if (endAt != null && now.isAfter(endAt!)) return CameraStatus.ended;
    final age = seenAt == null ? null : now.difference(seenAt!).inSeconds;
    if (state == 'live' && age != null && age <= 10) return CameraStatus.live;
    if (age != null && age <= 60 && (state == 'live' || state == 'reconnecting')) return CameraStatus.reconnecting;
    if (liveSince != null) return CameraStatus.lost;
    return CameraStatus.waiting;
  }

  /// "Android phone", "iPhone", "Windows laptop" ...
  String get device => '${camera['device'] ?? ''}';
  int get height => (camera['height'] as num?)?.toInt() ?? 0;
  int get kbps => (camera['kbps'] as num?)?.toInt() ?? 0;
  int get attempt => (camera['attempt'] as num?)?.toInt() ?? 0;
  int get reconnects => (camera['reconnects'] as num?)?.toInt() ?? 0;
  int get fps => (camera['fps'] as num?)?.toInt() ?? 0;

  /// The lens the camera page films with ("Back camera" ...), when it says.
  String get lens => '${camera['camera'] ?? ''}'.trim();

  /// Whether the camera page sends sound. Null when it hasn't said.
  bool? get mic => camera['mic'] is bool ? camera['mic'] as bool : null;

  /// Battery percent of the filming phone, when its browser tells (Chrome
  /// does; iPhones don't).
  int? get battery {
    final b = camera['battery'];
    return b is Map && b['level'] is num ? (b['level'] as num).round().clamp(0, 100) : null;
  }

  bool get charging {
    final b = camera['battery'];
    return b is Map && b['charging'] == true;
  }

  /// Low enough that the camera may die before the match ends.
  bool get batteryLow => battery != null && battery! <= 20 && !charging;
  String get relayState => '${relay['state'] ?? ''}';
  String get relayNote => '${relay['note'] ?? ''}';
}

/// Keeps the scoring screen's camera link in step with the database: reads
/// how the camera is doing every few seconds, and writes the score strip
/// after every ball for the camera page to draw.
class CameraLinkController extends ChangeNotifier {
  final Repository repo;
  final String matchId;
  final Duration pollEvery;
  CameraLinkController(this.repo, this.matchId, {this.pollEvery = const Duration(seconds: 3)});

  CameraLink? link;
  bool loading = false;
  Object? error;
  Timer? _poll, _push;
  Map<String, dynamic>? _pending; // strip not written yet
  bool _disposed = false;

  bool get available => repo.supportsCameraLinks;

  /// The link to show: none once it has ended.
  CameraLink? get active => link == null || link!.status() == CameraStatus.ended ? null : link;

  Future<void> init() async {
    if (!available) return;
    try {
      final row = await repo.loadCameraLink(matchId);
      if (row != null) {
        link = CameraLink.fromRow(row);
        _startPolling();
        _notify();
      }
    } catch (e) {
      debugPrint('camera link load failed: $e');
    }
  }

  Future<CameraLink> create({
    required String destinationId,
    required String title,
    String subtitle = '',
    Map<String, dynamic>? overlay,
  }) async {
    loading = true;
    error = null;
    _notify();
    try {
      // One link at a time for a match: stop an older one first.
      final old = link;
      if (old != null && old.status() != CameraStatus.ended) {
        await repo.updateCameraLink(old.id, {'stop_requested': true});
      }
      final row = await repo.createCameraLink({
        'match_id': matchId,
        'destination_id': destinationId,
        'title': title.length > 120 ? title.substring(0, 120) : title,
        'subtitle': subtitle.length > 160 ? subtitle.substring(0, 160) : subtitle,
        'overlay': ?overlay,
        if (overlay != null) 'overlay_seq': 1,
      });
      if (row == null) throw StateError('no camera links here');
      link = CameraLink.fromRow(row);
      _startPolling();
      return link!;
    } catch (e) {
      error = e;
      rethrow;
    } finally {
      loading = false;
      _notify();
    }
  }

  /// Sends the strip to the camera page, at most a few times a second.
  void pushOverlay(Map<String, dynamic> json) {
    if (active == null) return;
    _pending = json;
    _push ??= Timer(const Duration(milliseconds: 250), _flush);
  }

  Future<void> _flush() async {
    _push = null;
    final l = active, json = _pending;
    if (l == null || json == null) return;
    _pending = null;
    final seq = l.seq + 1;
    try {
      await repo.updateCameraLink(l.id, {'overlay': json, 'overlay_seq': seq});
      l.seq = seq;
    } catch (e) {
      // Offline: try again shortly with the newest strip.
      _pending ??= json;
      if (!_disposed) _push ??= Timer(const Duration(seconds: 3), _flush);
    }
  }

  Future<void> setStrip({bool? strip, bool? popups}) async {
    final l = active;
    if (l == null) return;
    if (strip != null) l.strip = strip;
    if (popups != null) l.popups = popups;
    _notify();
    await repo.updateCameraLink(l.id, {
      'show_strip': ?strip,
      'show_popups': ?popups,
    });
  }

  /// Ends the link [after] from now (a minute after the result), even if
  /// this phone is closed by then: the camera page stops at that time.
  Future<void> endAfter(Duration after) async {
    final l = active;
    if (l == null) return;
    l.endAt = DateTime.now().add(after);
    await repo.updateCameraLink(l.id, {'end_at': l.endAt!.toUtc().toIso8601String()});
  }

  /// Stops the camera: its page ends the stream within a couple of seconds.
  Future<void> end() async {
    final l = link;
    if (l == null) return;
    final neverCame = l.status() == CameraStatus.waiting;
    l.stopRequested = true;
    _notify();
    await repo.updateCameraLink(l.id, {
      'stop_requested': true,
      if (neverCame) 'state': 'ended',
      if (neverCame) 'ended_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(pollEvery, (_) => refresh());
  }

  Future<void> refresh() async {
    final l = link;
    if (l == null || _disposed) return;
    try {
      final row = await repo.cameraLinkStatus(l.id);
      if (row == null) {
        link = null;
        _poll?.cancel();
      } else {
        l.update(row);
        if (l.status() == CameraStatus.ended && l.endedAt != null) _poll?.cancel();
      }
      _notify();
    } catch (_) {
      // Keep the last known state; the next poll tries again.
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _push?.cancel();
    if (_pending != null) unawaited(_flush());
    super.dispose();
  }
}
