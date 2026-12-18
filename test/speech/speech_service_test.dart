import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/speech_service.dart';

const _channel = MethodChannel('codeview/speech');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  testWidgets('native start/stop pass through the channel', (tester) async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call.method);
          if (call.method == 'start') return {'ok': true};
          if (call.method == 'supportedLanguages') return {'en-US': 'English'};
          return null;
        });

    final service = NativeSpeechService();
    expect(await service.isAvailable(), isFalse); // no mock -> false
    expect(await service.requestPermission(), isFalse);
    final start = await service.start(languages: const ['hy-AM']);
    expect(start.ok, isTrue);
    await service.stop();
    await service.done();
    expect(calls, containsAll(['start', 'stop', 'done']));
    expect(await service.supportedLanguages(), {'en-US': 'English'});
  });

  testWidgets('multiple service instances share the same native events', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    // Mock the platform side (otherwise invokeMethod never completes once
    // the Dart-side handler is registered).
    messenger.setMockMethodCallHandler(_channel, (call) async {
      if (call.method == 'supportedLanguages') return const <String, String>{};
      return null;
    });

    // Instance A — the one HomeScreen's controller listens to.
    final a = NativeSpeechService();
    final received = <SpeechEvent>[];
    final sub = a.events.listen(received.add);
    addTearDown(sub.cancel);

    // Instance B — e.g. the settings screen querying languages. It must
    // NOT steal the channel handler from A (regression: settings used to
    // replace the handler and PTT results were lost afterwards).
    final b = NativeSpeechService();
    await b.supportedLanguages();

    await messenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onResult', 'hello from native'),
      ),
      (_) {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));

    expect(received.map((e) => e.text), contains('hello from native'));
  });
}
