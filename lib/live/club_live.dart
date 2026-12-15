import '../config/env.dart';

/// The club's live setup (a row of club_live), saved once by an
/// owner or admin: the page every match posts on, what happens when a match
/// starts and ends, and the club camera link that the filming phone keeps.
class ClubLive {
  String? destinationId; // the default page
  List<String> extraDestinations; // up to two more places a new match goes live on
  bool autoStart; // a new match goes live by itself
  bool websiteOnly; // the club's last choice: the club website, no Facebook
  bool websiteOn; // new lives show on the club website too (the club's default)
  bool strip, popups;
  bool endAfterResult; // the video ends a minute after the result
  final String cameraToken;
  Map<String, dynamic> camera; // device, battery ... as the camera page reports it
  DateTime? cameraSeenAt;

  ClubLive({
    this.destinationId,
    this.extraDestinations = const [],
    this.autoStart = true,
    this.websiteOnly = false,
    this.websiteOn = true,
    this.strip = true,
    this.popups = true,
    this.endAfterResult = true,
    this.cameraToken = '',
    this.camera = const {},
    this.cameraSeenAt,
  });

  factory ClubLive.fromRow(Map<String, dynamic> r) => ClubLive(
        destinationId: r['destination_id'] as String?,
        extraDestinations: [for (final x in (r['extra_destinations'] as List?) ?? const []) '$x'],
        autoStart: r['auto_start'] as bool? ?? true,
        strip: r['show_strip'] as bool? ?? true,
        popups: r['show_popups'] as bool? ?? true,
    websiteOnly: r['website_only'] as bool? ?? false,
        websiteOn: r['website_on'] as bool? ?? true,
        endAfterResult: r['end_after_result'] as bool? ?? true,
        cameraToken: '${r['camera_token'] ?? ''}',
        camera: r['camera'] is Map ? Map<String, dynamic>.from(r['camera'] as Map) : const {},
        cameraSeenAt: r['camera_seen_at'] == null ? null : DateTime.tryParse('${r['camera_seen_at']}')?.toLocal(),
      );

  /// The settings an owner changes (not the camera's own reports).
  Map<String, dynamic> toRow() => {
        'destination_id': destinationId,
        'auto_start': autoStart,
        'show_strip': strip,
        'show_popups': popups,
        'end_after_result': endAfterResult,
      };

  /// The link the filming phone or laptop opens once and keeps.
  String get cameraUrl {
    final base = Env.publicUrl.endsWith('/') ? Env.publicUrl : '${Env.publicUrl}/';
    return '${base}cam/#$cameraToken';
  }

  /// The camera page reports every few seconds while it is open.
  bool cameraOpen([DateTime? now]) =>
      cameraSeenAt != null && (now ?? DateTime.now()).difference(cameraSeenAt!).inSeconds <= 15;

  /// "Android phone", "iPhone", "Windows laptop" ...
  String get cameraDevice => '${camera['device'] ?? ''}';

  /// Battery percent, when the browser tells.
  int? get cameraBattery {
    final b = camera['battery'];
    return b is Map && b['level'] is num ? (b['level'] as num).round() : null;
  }
}
