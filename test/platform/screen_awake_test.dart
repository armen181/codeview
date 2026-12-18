import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/platform/screen_awake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kScreenAwakeChannel, (call) async {
          calls.add(call);
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kScreenAwakeChannel, null);
  });

  test('asks the platform to keep the screen on, and to stop', () async {
    await const ScreenAwake().setKeepScreenOn(true);
    await const ScreenAwake().setKeepScreenOn(false);
    expect(calls.map((c) => '${c.method}(${c.arguments})'), [
      'setKeepScreenOn(true)',
      'setKeepScreenOn(false)',
    ]);
  });

  test('a missing platform side never throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(kScreenAwakeChannel, null);
    await const ScreenAwake().setKeepScreenOn(true); // no exception
  });
}
