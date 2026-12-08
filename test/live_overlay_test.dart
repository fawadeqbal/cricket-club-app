import 'dart:typed_data';

import 'package:cricket_club/live/live_stream.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the strip is sent again after the camera is closed and opened', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('cricket_club/live'), (c) async {
      calls.add(c.method);
      return c.method == 'open' ? 7 : null;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(const EventChannel('cricket_club/live/events'), MockStreamHandler.inline(onListen: (_, __) {}));
    final live = LiveStream.instance;
    final png = Uint8List.fromList([1, 2, 3]);

    await live.open('m1', LiveSettings());
    await live.setOverlay(png);
    await live.setOverlay(png); // same picture: skipped
    await live.close();
    await live.open('m1', LiveSettings());
    await live.setOverlay(png); // new camera: must be sent again

    expect(calls.where((c) => c == 'overlay').length, 2);
    await live.close();
  });
}
