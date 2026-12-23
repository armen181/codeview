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
    final arguments = <String, Object?>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call.method);
          arguments[call.method] = call.arguments;
          if (call.method == 'start') return {'ok': true};
          if (call.method == 'supportedLanguages') return {'en-US': 'English'};
          return null;
        });

    final service = NativeSpeechService();
    expect(await service.isAvailable(), isFalse); // no mock -> false
    expect(await service.requestPermission(), isFalse);
    final start = await service.start(
      session: 7,
      languages: const ['hy-AM'],
      preview: false,
    );
    expect(start.ok, isTrue);
    expect(arguments['start'], {
      'session': 7,
      'languages': ['hy-AM'],
      'preview': false,
    });
    await service.stop(7);
    await service.cancel(7);
    await service.done();
    expect(calls, containsAll(['start', 'stop', 'cancel', 'done']));
    expect(arguments['stop'], {'session': 7});
    expect(arguments['cancel'], {'session': 7});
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

  testWidgets('native events carry the id of their session', (tester) async {
    final received = <SpeechEvent>[];
    final sub = NativeSpeechService().events.listen(received.add);
    addTearDown(sub.cancel);
    for (final (method, value) in const [
      ('onListening', null),
      ('onLevel', 0.25),
      ('onPartial', 'hel'),
      ('onResult', 'hello'),
      ('onError', 'network'),
    ]) {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            _channel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(method, {'session': 3, 'value': value}),
            ),
            (_) {},
          );
    }
    await tester.pump(const Duration(milliseconds: 10));
    expect(received.map((e) => e.session), [3, 3, 3, 3, 3]);
    expect(received.map((e) => e.text), [null, null, 'hel', 'hello', null]);
    expect(received.map((e) => e.level), [null, 0.25, null, null, null]);
    expect(received.last.errorCode, 'network');
  });
}
