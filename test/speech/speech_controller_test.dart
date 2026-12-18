import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/speech/speech_service.dart';

/// Controllable fake: methods record calls, events are pushed by the test.
class FakeSpeechService implements SpeechService {
  final _events = StreamController<SpeechEvent>.broadcast();
  final calls = <String>[];

  bool available = true;
  bool permissionGranted = true;
  SpeechStartResult startResult = const SpeechStartResult.ok();

  /// When set, start() waits for it — models the native start still in
  /// flight while the user already released/cancelled.
  Completer<void>? startGate;

  @override
  Stream<SpeechEvent> get events => _events.stream;

  void emit(SpeechEvent event) => _events.add(event);

  @override
  Future<bool> isAvailable() async {
    calls.add('isAvailable');
    return available;
  }

  @override
  Future<bool> requestPermission() async {
    calls.add('requestPermission');
    return permissionGranted;
  }

  @override
  Future<SpeechStartResult> start({List<String> languages = const []}) async {
    calls.add('start(${languages.join(',')})');
    await startGate?.future;
    return startResult;
  }

  @override
  Future<Map<String, String>> supportedLanguages() async => const {};

  @override
  Future<void> playClick(double volume) async {}

  @override
  Future<void> stop() async => calls.add('stop');

  @override
  Future<void> done() async => calls.add('done');
}

void main() {
  late FakeSpeechService service;
  late List<String> evaluatedScripts;
  late List<String> errorMessages;
  late SpeechController controller;

  setUp(() {
    service = FakeSpeechService();
    evaluatedScripts = [];
    errorMessages = [];
    controller = SpeechController(
      service: service,
      evaluate: (script) async {
        evaluatedScripts.add(script);
        return true;
      },
      onError: (message) => errorMessages.add(message),
    );
  });

  tearDown(() => controller.dispose());

  test('a cancel while the native start is in flight never leaves the mic '
      'listening', () async {
    // A quick mis-tap cancels before the platform start has returned: the
    // session must abort (native stop) instead of carrying on into
    // 'listening' with nobody holding the button.
    service.startGate = Completer<void>();
    final starting = controller.start(autoFocus: true, autoSend: false);
    await Future<void>.delayed(Duration.zero);
    await controller.cancel();
    service.startGate!.complete();
    await starting;

    expect(controller.state, VoiceInputState.idle);
    expect(service.calls.where((c) => c == 'stop'), hasLength(1));
    expect(errorMessages, isEmpty);
  });

  test('press -> listening; release + result -> insert + done', () async {
    await controller.start(autoFocus: true, autoSend: false);
    expect(controller.state, VoiceInputState.listening);

    await controller.stop();
    service.emit(const SpeechEvent.result('Hello voice'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(evaluatedScripts, hasLength(1));
    expect(evaluatedScripts.single, contains('Hello voice'));
    expect(service.calls, contains('done'));
    expect(controller.state, VoiceInputState.idle);
  });

  test(
    'offline and autoSend are passed through to script and native',
    () async {
      await controller.start(autoFocus: false, autoSend: true);
      expect(service.calls, contains('start()'));

      await controller.stop();
      service.emit(const SpeechEvent.result('go'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(evaluatedScripts.single, contains("key: 'Enter'"));
      expect(evaluatedScripts.single, contains('el.blur()'));
    },
  );

  test('recognition languages are passed to the native service', () async {
    await controller.start(
      autoFocus: true,
      autoSend: false,
      languages: const ['en-US', 'hy-AM'],
    );
    expect(service.calls, contains('start(en-US,hy-AM)'));
  });

  test('preview text follows partials and the final result', () async {
    await controller.start(autoFocus: true, autoSend: false);
    expect(controller.previewText, isNull);

    service.emit(const SpeechEvent.partial('hello'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.previewText, 'hello');

    service.emit(const SpeechEvent.partial('hello world'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.previewText, 'hello world');

    await controller.stop();
    service.emit(const SpeechEvent.result('hello world'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // The final text stays visible in the preview.
    expect(controller.previewText, 'hello world');
    expect(evaluatedScripts, hasLength(1));
  });

  test('retrying event keeps the session listening without an error', () async {
    await controller.start(autoFocus: true, autoSend: false);
    expect(controller.state, VoiceInputState.listening);

    // Native fell back offline -> online: no error UI, still listening.
    service.emit(const SpeechEvent.retrying());
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.state, VoiceInputState.listening);
    expect(errorMessages, isEmpty);

    // The retried session still delivers its result.
    await controller.stop();
    service.emit(const SpeechEvent.result('text'));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(evaluatedScripts, hasLength(1));
    expect(controller.state, VoiceInputState.idle);
  });

  test('error event -> error state, message and auto-reset', () async {
    await controller.start(autoFocus: true, autoSend: false);
    service.emit(const SpeechEvent.error('no-match'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(controller.state, VoiceInputState.error);
    expect(errorMessages, hasLength(1));
    expect(errorMessages.single, contains('No speech detected'));

    // Resets to idle after the error grace period.
    await Future<void>.delayed(const Duration(milliseconds: 2600));
    expect(controller.state, VoiceInputState.idle);
  });

  test('permission denied -> error, recognition never starts', () async {
    service.permissionGranted = false;
    await controller.start(autoFocus: true, autoSend: false);
    expect(service.calls, isNot(contains('start(')));
    expect(controller.state, VoiceInputState.error);
    expect(errorMessages.single, contains('Microphone permission denied'));
  });

  test('recognizer unavailable -> error', () async {
    service.available = false;
    await controller.start(autoFocus: true, autoSend: false);
    expect(controller.state, VoiceInputState.error);
    expect(errorMessages.single, contains('not available'));
  });

  test('native start failure -> error with the native code', () async {
    service.startResult = const SpeechStartResult.failed('busy');
    await controller.start(autoFocus: true, autoSend: false);
    expect(controller.state, VoiceInputState.error);
    expect(errorMessages.single, contains('busy'));
  });

  test('cancel discards the result (no insertion)', () async {
    await controller.start(autoFocus: true, autoSend: false);
    await controller.cancel();
    service.emit(const SpeechEvent.result('discarded'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(evaluatedScripts, isEmpty);
    expect(controller.state, VoiceInputState.idle);
  });

  test(
    'quick press-release before recognition starts aborts silently',
    () async {
      final pending = controller.start(autoFocus: true, autoSend: false);
      await controller.stop(); // state still idle -> only flags the stop
      await pending;

      expect(service.calls, contains('stop'));
      expect(evaluatedScripts, isEmpty);
      expect(controller.state, VoiceInputState.idle);

      service.emit(const SpeechEvent.result('late'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(evaluatedScripts, isEmpty);
    },
  );

  test('empty result -> no-match error, still releases the keyboard', () async {
    await controller.start(autoFocus: true, autoSend: false);
    await controller.stop();
    service.emit(const SpeechEvent.result(''));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(evaluatedScripts, isEmpty);
    expect(errorMessages.single, contains('No speech detected'));
    expect(service.calls, contains('done'));
  });

  test(
    'insertion failure -> insert-failed error but keyboard released',
    () async {
      controller.dispose();
      service = FakeSpeechService();
      service.calls.clear();
      errorMessages = [];
      controller = SpeechController(
        service: service,
        evaluate: (script) async => false,
        onError: (message) => errorMessages.add(message),
      );
      await controller.start(autoFocus: true, autoSend: false);
      await controller.stop();
      service.emit(const SpeechEvent.result('text'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(errorMessages.single, contains('Could not insert'));
      expect(service.calls, contains('done'));
    },
  );

  test(
    'processResult hook receives the text and skips direct insertion',
    () async {
      controller.dispose();
      service = FakeSpeechService();
      service.calls.clear();
      errorMessages = [];
      final processed = <(String, bool, bool, PttMode)>[];
      controller = SpeechController(
        service: service,
        evaluate: (script) async {
          fail('direct insert must not run when processResult is set');
        },
        processResult: (text, autoFocus, autoSend, mode) async {
          processed.add((text, autoFocus, autoSend, mode));
          return true;
        },
        onError: (message) => errorMessages.add(message),
      );
      await controller.start(
        autoFocus: true,
        autoSend: false,
        mode: PttMode.aiEdit,
      );
      await controller.stop();
      service.emit(const SpeechEvent.result('edit this'));
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(processed, hasLength(1));
      expect(processed.single.$1, 'edit this');
      expect(processed.single.$2, isTrue);
      expect(processed.single.$3, isFalse);
      // The session's PttMode reaches the processResult callback.
      expect(processed.single.$4, PttMode.aiEdit);
      expect(controller.state, VoiceInputState.idle);
      expect(errorMessages, isEmpty);
    },
  );

  test('processResult returning false is reported as insert-failed', () async {
    controller.dispose();
    service = FakeSpeechService();
    service.calls.clear();
    errorMessages = [];
    controller = SpeechController(
      service: service,
      evaluate: (script) async => true,
      processResult: (text, autoFocus, autoSend, mode) async => false,
      onError: (message) => errorMessages.add(message),
    );
    await controller.start(autoFocus: true, autoSend: false);
    await controller.stop();
    service.emit(const SpeechEvent.result('edit this'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(errorMessages.single, contains('Could not insert'));
    expect(service.calls, contains('done'));
  });

  test('a throwing processResult does not become an uncaught error', () async {
    controller.dispose();
    service = FakeSpeechService();
    service.calls.clear();
    errorMessages = [];
    controller = SpeechController(
      service: service,
      evaluate: (script) async => true,
      processResult: (text, autoFocus, autoSend, mode) async {
        throw StateError('disposed context');
      },
      onError: (message) => errorMessages.add(message),
    );
    await controller.start(autoFocus: true, autoSend: false);
    await controller.stop();
    service.emit(const SpeechEvent.result('edit this'));
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(errorMessages.single, contains('Could not insert'));
    expect(controller.state, VoiceInputState.error);
    expect(service.calls, contains('done'));

    // Recovers to idle after the error grace period, like other errors.
    await Future<void>.delayed(const Duration(milliseconds: 2600));
    expect(controller.state, VoiceInputState.idle);
  });

  group('shouldRouteToAi', () {
    test('dictate mode never routes, even with AI enabled', () {
      expect(shouldRouteToAi(mode: PttMode.dictate, aiEnabled: true), isFalse);
      expect(shouldRouteToAi(mode: PttMode.dictate, aiEnabled: false), isFalse);
    });

    test('aiEdit and smart route only when AI is enabled', () {
      expect(shouldRouteToAi(mode: PttMode.aiEdit, aiEnabled: true), isTrue);
      expect(shouldRouteToAi(mode: PttMode.aiEdit, aiEnabled: false), isFalse);
      expect(shouldRouteToAi(mode: PttMode.smart, aiEnabled: true), isTrue);
      expect(shouldRouteToAi(mode: PttMode.smart, aiEnabled: false), isFalse);
    });
  });

  group('the live preview clears itself after the session', () {
    SpeechController lingering() => SpeechController(
      service: service,
      evaluate: (script) async => true,
      previewLinger: const Duration(milliseconds: 40),
    );

    test('the final text shows briefly, then disappears', () async {
      final c = lingering();
      addTearDown(c.dispose);
      await c.start(autoFocus: true, autoSend: false);
      await c.stop();
      service.emit(const SpeechEvent.result('Hello voice'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(c.previewText, 'Hello voice');
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(c.previewText, isNull);
    });

    test('a cancelled session leaves no partial text behind', () async {
      final c = lingering();
      addTearDown(c.dispose);
      await c.start(autoFocus: true, autoSend: false);
      service.emit(const SpeechEvent.partial('half a sen'));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      expect(c.previewText, 'half a sen');
      await c.cancel();
      service.emit(const SpeechEvent.result('half a sentence'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(c.previewText, isNull);
    });

    test('a new recording is not cleared by the previous one', () async {
      final c = lingering();
      addTearDown(c.dispose);
      await c.start(autoFocus: true, autoSend: false);
      await c.stop();
      service.emit(const SpeechEvent.result('first'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await c.start(autoFocus: true, autoSend: false);
      service.emit(const SpeechEvent.partial('second'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(c.previewText, 'second');
    });
  });
}
