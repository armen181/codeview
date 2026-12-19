import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/platform/keep_alive.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/keepalive');
  late List<String> calls;

  setUp(() {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(
            call.arguments == null
                ? call.method
                : '${call.method} ${call.arguments}',
          );
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('runs while something holds it, stops with the last release', () async {
    final keepAlive = BackgroundKeepAlive(channel);
    final first = keepAlive.hold('Terminal open: hp');
    await pumpEventQueue();
    expect(calls, ['start Terminal open: hp']);

    final second = keepAlive.hold('Terminal open: i5');
    await pumpEventQueue();
    expect(calls.last, 'start 2 terminals open');

    first();
    await pumpEventQueue();
    expect(calls.last, 'start Terminal open: i5');

    second();
    await pumpEventQueue();
    expect(calls.last, 'stop');
  });

  test('a release counts once', () async {
    final keepAlive = BackgroundKeepAlive(channel);
    final a = keepAlive.hold('A');
    final b = keepAlive.hold('A');
    a();
    a();
    await pumpEventQueue();
    expect(calls.last, 'start A');
    b();
    await pumpEventQueue();
    expect(calls.last, 'stop');
  });

  test('no platform side (tests, other OS): no error', () async {
    final keepAlive = BackgroundKeepAlive(const MethodChannel('test/none'));
    final release = keepAlive.hold('A');
    release();
    await pumpEventQueue();
  });
}
