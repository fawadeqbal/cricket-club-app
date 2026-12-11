import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import '../services/pictures.dart';

/// A sponsor: someone the money book has a sponsorship from.
class Sponsor {
  final String name; // as first written in the money book
  final int given; // all their sponsorship so far, PKR
  final DateTime last;
  const Sponsor(this.name, this.given, this.last);
  String get key => sponsorKey(name);
  PicRef get pic => PicRef.sponsor(name);
}

/// The club's sponsors and how each shows on the live stream.
///
/// The list comes from the money book ([book]): every sponsorship entry,
/// one sponsor per name. What shows on the stream (on or off, a line under
/// the name) is kept on this phone. The sponsor card shows one sponsor at
/// a time, in turn ([advance]), never longer than [cardSeconds].
class Sponsors extends ChangeNotifier {
  Sponsors._();
  static final instance = Sponsors._();

  /// Facebook's branded content rules: a sponsor on screen for no more
  /// than five seconds at a time, and never as a lasting banner.
  static const cardSeconds = 5;
  static const _prefsKey = 'sponsors.v1';

  /// The money book, set by the app once a club is open.
  Iterable<MoneyEntry> Function()? book;

  final Map<String, ({bool on, String line})> _prefs = {};
  int _turn = 0;

  Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_prefsKey);
      if (raw == null) return;
      for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries) {
        final v = e.value as Map<String, dynamic>;
        _prefs[e.key] = (on: v['on'] != false, line: '${v['line'] ?? ''}');
      }
      notifyListeners();
    } catch (_) {}
  }

  /// Every sponsor, the biggest first.
  List<Sponsor> get all {
    final by = <String, Sponsor>{};
    for (final e in book?.call() ?? const <MoneyEntry>[]) {
      if (e.voided || e.partyType != PartyType.sponsor || e.direction != Direction.inflow) continue;
      final name = e.partyName.trim();
      if (name.isEmpty) continue;
      final k = sponsorKey(name);
      final had = by[k];
      by[k] = had == null
          ? Sponsor(name, e.amount, e.date)
          : Sponsor(had.name, had.given + e.amount, e.date.isAfter(had.last) ? e.date : had.last);
    }
    return by.values.toList()..sort((a, b) => b.given.compareTo(a.given));
  }

  /// The sponsors that show on the stream (all of them unless turned off).
  List<Sponsor> get onStream => [for (final s in all) if (isOn(s)) s];

  bool isOn(Sponsor s) => _prefs[s.key]?.on ?? true;
  String line(Sponsor s) => _prefs[s.key]?.line ?? '';

  Future<void> set(Sponsor s, {bool? on, String? line}) async {
    final was = _prefs[s.key];
    _prefs[s.key] = (on: on ?? was?.on ?? true, line: (line ?? was?.line ?? '').trim());
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_prefsKey, jsonEncode({
        for (final e in _prefs.entries) e.key: {'on': e.value.on, 'line': e.value.line},
      }));
    } catch (_) {}
  }

  /// The sponsor whose turn it is, or null when none shows on the stream.
  Sponsor? get current {
    final l = onStream;
    return l.isEmpty ? null : l[_turn % l.length];
  }

  /// The next sponsor's turn: called each time the card goes on air.
  void advance() => _turn++;

  /// The card's data ([OverlayGraphic.toJson]) for the sponsor whose turn
  /// it is. [logo] is the logo's public address, when it has one.
  Map<String, dynamic>? card() {
    final s = current;
    if (s == null) return null;
    return {
      'tag': 'SPONSOR',
      'name': s.name,
      'line': line(s),
      'initials': initialsOf(s.name),
      'pic': s.pic.key,
      'logo': Pictures.instance.url(s.pic),
    };
  }

  @visibleForTesting
  void debugReset() {
    _prefs.clear();
    _turn = 0;
    book = null;
  }
}
