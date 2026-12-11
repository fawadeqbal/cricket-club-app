import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What a picture belongs to. One store for every picture in the app.
enum PicKind { club, team, tournament, sponsor, person }

extension PicKindX on PicKind {
  /// Logos sit whole on white; a person's photo fills the circle.
  bool get isLogo => this != PicKind.person;
}

/// A picture's owner: what kind of thing, and which one.
@immutable
class PicRef {
  final PicKind kind;
  final String id;
  const PicRef(this.kind, this.id);
  const PicRef.club(String id) : this(PicKind.club, id);
  const PicRef.team(String id) : this(PicKind.team, id);
  const PicRef.tournament(String id) : this(PicKind.tournament, id);

  /// A person: the member id when the player is a member, so a member and
  /// their player in every squad share one photo; else the player id.
  const PicRef.person(String id) : this(PicKind.person, id);

  /// Sponsors are names in the money book, not records, so the name is
  /// the key ("Malik Sports" and "malik  sports" are the same sponsor).
  PicRef.sponsor(String name) : this(PicKind.sponsor, sponsorKey(name));

  String get key => '${kind.name}:$id';

  /// Back from [key] ("sponsor:malik sports"); null for anything else.
  static PicRef? parse(Object? key) {
    final k = '${key ?? ''}';
    final i = k.indexOf(':');
    final kind = i < 0 ? null : PicKind.values.asNameMap()[k.substring(0, i)];
    return kind == null ? null : PicRef(kind, k.substring(i + 1));
  }

  @override
  bool operator ==(Object other) => other is PicRef && other.kind == kind && other.id == id;
  @override
  int get hashCode => Object.hash(kind, id);
  @override
  String toString() => key;
}

String sponsorKey(String name) => name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Every picture in the app (club, team and tournament logos, sponsors'
/// logos, players' and members' photos), kept on this phone.
///
/// Logos are also sent to the club's public "logos" storage when the
/// server has it (see [uploader]), because the live stream is drawn away
/// from the phone and needs an address. Photos of people stay on the phone.
class Pictures extends ChangeNotifier {
  Pictures._();
  static final instance = Pictures._();

  static const maxSide = 512.0;
  static const _urlsKey = 'pictures.urls';

  Directory? _dir;
  final Map<String, String> _files = {}; // key -> file on this phone
  final Map<String, String> _urls = {}; // key -> public address of a logo
  final Map<String, ImageProvider> _fixed = {}; // set by tests
  final Map<String, ui.Image> _decoded = {};
  final Set<String> _decoding = {};
  Future<void>? _loading;

  /// Sends a logo to the server: [path] is "kind/name.jpg" inside the
  /// club's folder. Returns the public address, or null (no server yet, or
  /// its "logos" storage isn't there): the logo then stays on the phone.
  Future<String?> Function(String path, Uint8List bytes)? uploader;

  /// Reads which pictures are on the phone. Safe to call more than once.
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final base = await getApplicationDocumentsDirectory();
      final dir = Directory('${base.path}/pictures');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _dir = dir;
      for (final f in dir.listSync().whereType<File>()) {
        final key = _keyOf(f.path);
        if (key != null) _files[key] = f.path;
      }
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_urlsKey);
      if (raw != null) _urls.addAll(Map<String, String>.from(jsonDecode(raw) as Map));
      notifyListeners();
    } catch (_) {
      // No storage (tests, a locked phone): pictures show as initials.
    }
  }

  bool has(PicRef r) => _fixed.containsKey(r.key) || _files.containsKey(r.key);

  /// The picture for [r], or null to show initials.
  ImageProvider? image(PicRef? r) {
    if (r == null) return null;
    final fixed = _fixed[r.key];
    if (fixed != null) return fixed;
    final f = _files[r.key];
    return f == null ? null : FileImage(File(f));
  }

  /// The public address of a logo, for the live stream. Null for photos
  /// of people and for logos the server hasn't got.
  String? url(PicRef? r) => r == null || !r.kind.isLogo ? null : _urls[r.key];

  /// The picture decoded for drawing on the stream from this phone. Null
  /// until it is ready; listeners hear when it is.
  ui.Image? decoded(PicRef? r) {
    if (r == null) return null;
    final d = _decoded[r.key];
    if (d != null || _decoding.contains(r.key)) return d;
    final f = _files[r.key];
    if (f == null) return null;
    _decoding.add(r.key);
    () async {
      try {
        final codec = await ui.instantiateImageCodec(await File(f).readAsBytes());
        _decoded[r.key] = (await codec.getNextFrame()).image;
        notifyListeners();
      } catch (_) {
        // A broken file: initials instead.
      } finally {
        _decoding.remove(r.key);
      }
    }();
    return null;
  }

  /// Keeps [bytes] (already made small by the picker) as the picture for [r].
  Future<void> save(PicRef r, Uint8List bytes) async {
    await load();
    final dir = _dir;
    if (dir == null) return;
    final old = _files[r.key];
    final f = File('${dir.path}/${r.kind.name}.${_hex(r.id)}.${DateTime.now().millisecondsSinceEpoch}.img');
    await f.writeAsBytes(bytes, flush: true);
    _files[r.key] = f.path;
    _forget(r, old);
    notifyListeners();
    if (r.kind.isLogo) unawaited(_upload(r, bytes));
  }

  Future<void> remove(PicRef r) async {
    final old = _files.remove(r.key);
    _forget(r, old);
    if (_urls.remove(r.key) != null) await _saveUrls();
    notifyListeners();
  }

  Future<void> _upload(PicRef r, Uint8List bytes) async {
    final up = uploader;
    if (up == null) return;
    try {
      final u = await up('${r.kind.name}/${_hex(r.id)}.${isPng(bytes) ? 'png' : 'jpg'}', bytes);
      if (u == null) return;
      // A new address each time, so the stream doesn't keep an old logo.
      _urls[r.key] = '$u?v=${DateTime.now().millisecondsSinceEpoch}';
      await _saveUrls();
      notifyListeners();
    } catch (_) {
      // Stays on the phone; the stream shows initials.
    }
  }

  /// Sends logos that are only on this phone, for when the server's
  /// storage arrives after they were picked.
  Future<void> uploadMissing() async {
    await load();
    for (final e in _files.entries.toList()) {
      final kind = PicKind.values.asNameMap()[e.key.split(':').first];
      if (kind == null || !kind.isLogo || _urls.containsKey(e.key)) continue;
      try {
        await _upload(PicRef(kind, e.key.substring(kind.name.length + 1)), await File(e.value).readAsBytes());
      } catch (_) {}
    }
  }

  void _forget(PicRef r, String? oldFile) {
    _decoded.remove(r.key)?.dispose();
    if (oldFile != null) {
      FileImage(File(oldFile)).evict();
      try {
        File(oldFile).deleteSync();
      } catch (_) {}
    }
  }

  Future<void> _saveUrls() async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_urlsKey, jsonEncode(_urls));
  }

  /// "person.6c696f6e.1733900000000.img" -> "person:lion".
  static String? _keyOf(String path) {
    final name = path.split(Platform.pathSeparator).last;
    final parts = name.split('.');
    if (parts.length != 4 || PicKind.values.asNameMap()[parts[0]] == null) return null;
    try {
      return '${parts[0]}:${utf8.decode(_unhex(parts[1]))}';
    } catch (_) {
      return null;
    }
  }

  static String _hex(String s) => [for (final b in utf8.encode(s)) b.toRadixString(16).padLeft(2, '0')].join();
  static List<int> _unhex(String h) => [for (var i = 0; i + 1 < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)];

  static bool isPng(List<int> b) => b.length > 4 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;

  /// For tests and screenshots: a picture without a file.
  @visibleForTesting
  void debugSet(PicRef r, ImageProvider? p) {
    if (p == null) {
      _fixed.remove(r.key);
    } else {
      _fixed[r.key] = p;
    }
    notifyListeners();
  }
}
