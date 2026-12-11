import 'package:cricket_club/live/graphics.dart';
import 'package:cricket_club/live/sponsors.dart';
import 'package:cricket_club/models/models.dart';
import 'package:cricket_club/screens/matches/stream_graphics.dart';
import 'package:cricket_club/services/pictures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'live_graphics_test.dart' as sample;

MoneyEntry _e(String id, int amount, PartyType type, String name,
        {Direction dir = Direction.inflow, bool voided = false, int day = 1}) =>
    MoneyEntry(
      id: id,
      direction: dir,
      amount: amount,
      partyType: type,
      partyName: name,
      category: 'Sponsorship',
      date: DateTime(2026, 12, day),
      voided: voided,
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Sponsors.instance.debugReset();
  });

  final book = [
    _e('1', 25000, PartyType.sponsor, 'Malik Sports', day: 2),
    _e('2', 5000, PartyType.sponsor, ' malik  sports ', day: 9),
    _e('3', 10000, PartyType.sponsor, 'Haji Dawood'),
    _e('4', 99000, PartyType.sponsor, 'Voided Co', voided: true),
    _e('5', 4000, PartyType.sponsor, 'Refund Ltd', dir: Direction.outflow),
    _e('6', 7000, PartyType.donor, 'A Donor'),
  ];

  group('Sponsors', () {
    test('one sponsor per name from the money book, biggest first', () {
      Sponsors.instance.book = () => book;
      final all = Sponsors.instance.all;
      expect([for (final s in all) s.name], ['Malik Sports', 'Haji Dawood']);
      expect(all.first.given, 30000);
      expect(all.first.last, DateTime(2026, 12, 9));
    });

    test('take turns on the stream; one turned off is skipped', () async {
      Sponsors.instance.book = () => book;
      expect(Sponsors.instance.current?.name, 'Malik Sports');
      Sponsors.instance.advance();
      expect(Sponsors.instance.current?.name, 'Haji Dawood');
      Sponsors.instance.advance();
      expect(Sponsors.instance.current?.name, 'Malik Sports');

      await Sponsors.instance.set(Sponsors.instance.all.first, on: false);
      expect([for (final s in Sponsors.instance.onStream) s.name], ['Haji Dawood']);
      expect(Sponsors.instance.current?.name, 'Haji Dawood');
    });

    test('the card carries the name, the line and the picture key', () async {
      Sponsors.instance.book = () => book;
      await Sponsors.instance.set(Sponsors.instance.all.first, line: '  Sports goods · Model Town ');
      final g = Sponsors.instance.card()!;
      expect(g['name'], 'Malik Sports');
      expect(g['line'], 'Sports goods · Model Town');
      expect(g['initials'], 'MS');
      expect(g['pic'], 'sponsor:malik sports');
      expect(g['logo'], isNull); // not on the server yet: initials on the stream
    });

    test('settings are kept on the phone', () async {
      Sponsors.instance.book = () => book;
      await Sponsors.instance.set(Sponsors.instance.all.last, on: false, line: 'Builders');
      Sponsors.instance.debugReset();
      Sponsors.instance.book = () => book;
      await Sponsors.instance.load();
      final haji = Sponsors.instance.all.last;
      expect(Sponsors.instance.isOn(haji), isFalse);
      expect(Sponsors.instance.line(haji), 'Builders');
    });
  });

  group('Sponsor card', () {
    test('available only when a sponsor shows, even before the first ball', () {
      final m = sample.match();
      expect(OverlayGraphic.available(GraphicKind.sponsor, m, 0), isFalse);
      Sponsors.instance.book = () => book;
      expect(OverlayGraphic.available(GraphicKind.sponsor, m, 0), isTrue);
      final g = OverlayGraphic.build(GraphicKind.sponsor, m, 0)!.toJson();
      expect(g['kind'], 'sponsor');
      expect(g['name'], 'Malik Sports');
    });

    test('on air for 5 seconds at most, never kept, then the next sponsor', () {
      Sponsors.instance.book = () => book;
      final d = GraphicsDirector(onAir: () {})..settings.seconds = 30;
      d.show(GraphicKind.sponsor);
      expect(d.secondsLeft, lessThanOrEqualTo(Sponsors.cardSeconds));
      expect(d.canKeep, isFalse);
      d.keep();
      expect(d.kept, isFalse);
      d.hide();
      expect(Sponsors.instance.current?.name, 'Haji Dawood');

      // Other cards still use the scorer's time and can be kept.
      d.show(GraphicKind.batting);
      expect(d.secondsLeft, greaterThan(Sponsors.cardSeconds));
      expect(d.canKeep, isTrue);
      d.dispose();
    });

    test('comes on every 5 overs by default', () {
      expect(GraphicsSettings.defaults[GraphicKind.sponsor], AutoRule.every5Overs);
      expect(GraphicsSettings.autoFor(GraphicKind.sponsor), AutoRule.every5Overs);
    });
  });

  group('Pictures', () {
    test('a key reads back to what it belongs to', () {
      for (final r in [
        const PicRef.club('c1'),
        const PicRef.team('t:9'),
        const PicRef.person('m2'),
        PicRef.sponsor('Malik Sports'),
      ]) {
        expect(PicRef.parse(r.key), r);
      }
      expect(PicRef.parse('nothing'), isNull);
      expect(PicRef.parse(null), isNull);
    });

    test('a sponsor is the same however the name is written', () {
      expect(PicRef.sponsor(' Malik  Sports'), PicRef.sponsor('malik sports'));
    });

    test('only logos have a public address; photos stay on the phone', () {
      expect(PicKind.person.isLogo, isFalse);
      for (final k in [PicKind.club, PicKind.team, PicKind.tournament, PicKind.sponsor]) {
        expect(k.isLogo, isTrue);
      }
      expect(Pictures.instance.url(const PicRef.person('m2')), isNull);
    });
  });
}
