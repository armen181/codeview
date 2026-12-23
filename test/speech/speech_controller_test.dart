import 'dart:async';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/insert_script.dart';
import 'package:codeview/speech/recent_dictations.dart';
import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/speech/speech_service.dart';

import '../support/insert_via_script.dart';

/// Controllable fake: methods record calls, events are pushed by the test.
class FakeSpeechService implements SpeechService {
  final _events = StreamController<SpeechEvent>.broadcast();
  final calls = <String>[];
  int clicks = 0;

  /// The id and the preview wish of every start.
  final sessions = <int>[];
  final previews = <bool>[];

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
  Future<SpeechStartResult> start({
    required int session,
    List<String> languages = const [],
    bool preview = true,
  }) async {
    calls.add('start(${languages.join(',')})');
    sessions.add(session);
    previews.add(preview);
    await startGate?.future;
    return startResult;
  }

  /// Whether the native side still has the last clip.
  bool hasClip = true;

  @override
  Future<bool> retry(int session, List<String> languages) async {
    calls.add('retry(${languages.join(',')})');
    sessions.add(session);
    return hasClip;
  }

  @override
  Future<Map<String, String>> supportedLanguages() async => const {};

  @override
  Future<void> playClick(double volume) async => clicks++;

  @override
  Future<void> stop(int session) async => calls.add('stop');

  @override
  Future<void> cancel(int session) async => calls.add('cancel($session)');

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
      insert: viaScript((script) async {
        evaluatedScripts.add(script);
        return true;
      }),
      onError: (message) => errorMessages.add(message),
      systemLocale: () => const Locale('uk', 'UA'),
    );
  });

  tearDown(() => controller.dispose());

  test('a cancel while the native start is in flight never leaves the mic '
      'listening', () async {
    // A quick mis-tap cancels before the platform start has returned: the
    // session must abort (native cancel) instead of carrying on into
    // 'listening' with nobody holding the button.
    service.startGate = Completer<void>();
    final starting = controller.start(autoFocus: true, autoSend: false);
    await Future<void>.delayed(Duration.zero);
    await controller.cancel();
    service.startGate!.complete();
    await starting;

    expect(controller.state, VoiceInputState.idle);
    expect(service.calls.where((c) => c == 'cancel(1)'), hasLength(1));
    expect(errorMessages, isEmpty);
  });

  group('a press right after another one', () {
    Future<void> press({PttMode mode = PttMode.smart}) =>
        controller.start(autoFocus: true, autoSend: false, mode: mode);

    test('the button shows "working" from the release on', () async {
      await press();
      await controller.stop();
      expect(controller.state, VoiceInputState.processing);
      expect(controller.canStart, isFalse);
    });

    test('right after a mis-tap it records again', () async {
      await press();
      await controller.cancel();
      expect(controller.state, VoiceInputState.idle);
      await press();
      expect(controller.state, VoiceInputState.listening);
      expect(service.sessions, [1, 2]);
      expect(service.calls, contains('cancel(1)'));
      expect(service.calls, isNot(contains('stop')));
    });

    test('a mis-tap during a slow native start frees the button', () async {
      service.startGate = Completer<void>();
      final first = press();
      await Future<void>.delayed(Duration.zero);
      await controller.cancel();
      expect(controller.canStart, isTrue);
      final second = press();
      service.startGate!.complete();
      await Future.wait([first, second]);
      expect(controller.state, VoiceInputState.listening);
      expect(service.sessions, [1, 2]);
    });

    test('right after an error it records again and stays on', () async {
      await press();
      service.emit(const SpeechEvent.error('no-match'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.state, VoiceInputState.error);
      await press();
      expect(controller.state, VoiceInputState.listening);
      // The error's own timer must not touch the new dictation.
      await Future<void>.delayed(const Duration(milliseconds: 2600));
      expect(controller.state, VoiceInputState.listening);
    });

    test('while the last one is recognized it is refused, visibly', () async {
      await press();
      await controller.stop();
      await press();
      expect(errorMessages, [kStillWorkingMessage]);
      expect(service.sessions, [1]);

      // Letting go of that press (or a mis-tap) must not lose the text.
      await controller.cancel();
      await controller.stop();
      service.emit(const SpeechEvent.result('still there'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(evaluatedScripts.single, contains('still there'));
      expect(controller.canStart, isTrue);
    });

    test('a late event of the old session does not touch the new', () async {
      await press();
      await controller.cancel();
      await press();
      service.emit(const SpeechEvent.error('no-match', session: 1));
      service.emit(const SpeechEvent.result('old text', session: 1));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(controller.state, VoiceInputState.listening);
      expect(evaluatedScripts, isEmpty);

      await controller.stop();
      service.emit(const SpeechEvent.listening(session: 2)); // late
      await Future<void>.delayed(Duration.zero);
      expect(controller.state, VoiceInputState.processing);
      service.emit(const SpeechEvent.result('new text', session: 2));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(evaluatedScripts.single, contains('new text'));
    });
  });

  group('nothing blocks the button for good', () {
    SpeechController limited({
      Future<bool> Function(String)? evaluate,
      Future<bool> Function(String, bool, bool, PttMode)? processResult,
    }) => SpeechController(
      service: service,
      insert: viaScript(evaluate ?? (_) async => true),
      processResult: processResult,
      onError: errorMessages.add,
      insertTimeout: const Duration(milliseconds: 40),
      resultTimeout: const Duration(milliseconds: 60),
    );

    test('a page that never answers is an insert error', () async {
      for (final c in [
        limited(evaluate: (_) => Completer<bool>().future),
        limited(processResult: (_, _, _, _) => Completer<bool>().future),
      ]) {
        errorMessages.clear();
        await c.start(autoFocus: true, autoSend: false);
        await c.stop();
        service.emit(const SpeechEvent.result('text'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(errorMessages, ['Could not insert the recognized text.']);
        expect(c.canStart, isTrue);
        c.dispose();
      }
    });

    test('no answer from the native side ends with a time-out', () async {
      final c = limited();
      addTearDown(c.dispose);
      await c.start(autoFocus: true, autoSend: false);
      await c.stop();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(errorMessages.single, contains('timed out'));
      expect(service.calls, contains('cancel(1)'));
      expect(c.canStart, isTrue);
    });
  });

  group('a recognized text is never lost', () {
    late List<DictationOffer> offers;
    late Future<bool> Function(String script) page;

    setUp(() {
      offers = [];
      page = (_) async => true;
      controller.dispose();
      controller = SpeechController(
        service: service,
        insert: viaScript((script) {
          evaluatedScripts.add(script);
          return page(script);
        }),
        onError: errorMessages.add,
        onOffer: offers.add,
        insertTimeout: const Duration(milliseconds: 20),
      );
    });

    Future<void> dictate(String text) async {
      await controller.start(autoFocus: true, autoSend: true);
      await controller.stop();
      service.emit(SpeechEvent.result(text));
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }

    test('a failed insert offers the text, with the reason', () async {
      page = (_) async => throw const InsertFailure('no-composer');
      await dictate('one');
      expect(offers.single.text, 'one');
      expect(offers.single.message, 'Chat input not found. Open a chat first.');
      page = (_) async => false;
      await dictate('two');
      expect(offers.last.text, 'two');
      expect(offers.last.message, contains('Could not insert'));
      page = (_) => Completer<bool>().future;
      await dictate('three');
      expect(offers.last.text, 'three');
      // The offer carries the message: no second one.
      expect(errorMessages, isEmpty);
    });

    test('the offered text goes in as it is, and is never sent', () async {
      page = (_) async => false;
      await dictate('one');
      page = (_) async => true;
      expect(await controller.insertAsText(offers.single.text), isTrue);
      expect(evaluatedScripts, hasLength(2));
      expect(evaluatedScripts.first, contains("key: 'Enter'"));
      expect(evaluatedScripts.last, isNot(contains("key: 'Enter'")));

      page = (_) async => false;
      expect(await controller.insertAsText('one'), isFalse);
      expect(offers, hasLength(2));
    });

    test('the last texts are kept, inserted or not', () async {
      await dictate('one');
      page = (_) async => false;
      await dictate('two');
      await dictate('  ');
      expect(controller.recent.entries.map((e) => e.text), ['two', 'one']);
    });

    test('a dictation that did not get through can be sent again', () async {
      await controller.start(
        autoFocus: true,
        autoSend: false,
        languages: ['de-DE'],
      );
      service.emit(const SpeechEvent.partial('half of'));
      await Future<void>.delayed(Duration.zero);
      await controller.stop();
      service.emit(const SpeechEvent.error('network'));
      await Future<void>.delayed(Duration.zero);
      final offer = offers.single;
      expect(offer.text, 'half of', reason: 'the preview is better than none');
      expect(offer.message, kUnsentMessage);
      expect(controller.recent.entries.single.text, 'half of');

      offer.onRetry!();
      await Future<void>.delayed(Duration.zero);
      expect(service.calls.last, 'retry(de-DE)');
      expect(controller.state, VoiceInputState.processing);
      service.emit(
        SpeechEvent.result('half of the text', session: service.sessions.last),
      );
      await Future<void>.delayed(Duration.zero);
      expect(evaluatedScripts.single, contains('half of the text'));
      expect(offers, hasLength(1));
      expect(controller.state, VoiceInputState.idle);
    });

    test('sent again without success it is offered again; an interrupted one '
        'is still only offered', () async {
      await controller.start(autoFocus: true, autoSend: true);
      await controller.interrupt();
      service.emit(const SpeechEvent.error('timeout'));
      await Future<void>.delayed(Duration.zero);
      expect(offers.single.text, '');
      offers.single.onRetry!();
      await Future<void>.delayed(Duration.zero);
      service.emit(const SpeechEvent.error('network'));
      await Future<void>.delayed(Duration.zero);
      expect(offers, hasLength(2));
      offers.last.onRetry!();
      await Future<void>.delayed(Duration.zero);
      service.emit(const SpeechEvent.result('here it is'));
      await Future<void>.delayed(Duration.zero);
      expect(evaluatedScripts, isEmpty);
      expect(offers.last.text, 'here it is');
      expect(offers.last.message, kInterruptedMessage);
    });

    test('a clip that is gone says so, and the button is free', () async {
      await controller.start(autoFocus: true, autoSend: false);
      await controller.stop();
      service.emit(const SpeechEvent.error('network'));
      await Future<void>.delayed(Duration.zero);
      service.hasClip = false;
      offers.single.onRetry!();
      await Future<void>.delayed(Duration.zero);
      expect(errorMessages.last, kClipGoneMessage);
      expect(controller.canStart, isTrue);

      // Not while the next one is recorded.
      await controller.start(autoFocus: true, autoSend: false);
      final before = service.calls.length;
      offers.single.onRetry!();
      await Future<void>.delayed(Duration.zero);
      expect(service.calls, hasLength(before));
      expect(controller.state, VoiceInputState.listening);
    });

    test(
      'nothing was recorded, or nothing understood: only the error',
      () async {
        await controller.start(autoFocus: true, autoSend: false);
        service.emit(const SpeechEvent.error('network'));
        await Future<void>.delayed(Duration.zero);
        await controller.start(autoFocus: true, autoSend: false);
        await controller.stop();
        service.emit(const SpeechEvent.error('no-match'));
        await Future<void>.delayed(Duration.zero);
        expect(offers, isEmpty);
        expect(errorMessages, hasLength(2));
      },
    );

    test('the microphone breaks off while the button is held: what was said '
        'is offered, not inserted under the finger', () async {
      await controller.start(autoFocus: true, autoSend: true);
      service.emit(const SpeechEvent.result('until here'));
      await Future<void>.delayed(Duration.zero);
      expect(evaluatedScripts, isEmpty);
      expect(offers.single.text, 'until here');
      expect(offers.single.message, kMicStoppedMessage);
    });

    test('an interrupted hold is recognized, then only offered', () async {
      await controller.start(autoFocus: true, autoSend: true);
      await controller.interrupt();
      expect(service.calls, contains('stop'));
      expect(controller.state, VoiceInputState.processing);
      service.emit(const SpeechEvent.result('half a thought'));
      await Future<void>.delayed(Duration.zero);
      expect(evaluatedScripts, isEmpty);
      expect(offers.single.text, 'half a thought');
      expect(offers.single.message, kInterruptedMessage);
      expect(controller.state, VoiceInputState.idle);
    });

    test('an interruption after the release changes nothing', () async {
      await controller.start(autoFocus: true, autoSend: true);
      await controller.stop();
      await controller.interrupt();
      service.emit(const SpeechEvent.result('done'));
      await Future<void>.delayed(Duration.zero);
      expect(evaluatedScripts, hasLength(1));
      expect(offers, isEmpty);
    });

    test('an interruption before the recording records nothing', () async {
      service.startGate = Completer<void>();
      final starting = controller.start(autoFocus: true, autoSend: true);
      await Future<void>.delayed(Duration.zero);
      await controller.interrupt();
      service.startGate!.complete();
      await starting;
      expect(controller.state, VoiceInputState.idle);
      expect(service.calls, contains('cancel(1)'));
    });

    test('at most ten texts are kept, newest first', () {
      final recent = RecentDictations();
      for (var i = 1; i <= 12; i++) {
        recent.add('text $i');
      }
      expect(recent.entries, hasLength(RecentDictations.limit));
      expect(recent.entries.first.text, 'text 12');
      expect(recent.entries.last.text, 'text 3');
      recent.clear();
      expect(recent.entries, isEmpty);
    });
  });

  group('hands-free', () {
    test('goes on until stop, then inserts as usual', () async {
      await controller.start(autoFocus: true, autoSend: false);
      expect(controller.handsFree, isFalse);
      controller.lockHandsFree();
      expect(controller.handsFree, isTrue);
      await controller.stop();
      expect(controller.handsFree, isFalse);
      service.emit(const SpeechEvent.result('a long story'));
      await Future<void>.delayed(Duration.zero);
      expect(evaluatedScripts, hasLength(1));
    });

    test('a forgotten one ends by itself, and only offers the text', () async {
      final offers = <DictationOffer>[];
      final c = SpeechController(
        service: service,
        insert: viaScript((script) async {
          evaluatedScripts.add(script);
          return true;
        }),
        onOffer: offers.add,
        handsFreeLimit: const Duration(milliseconds: 20),
      );
      addTearDown(c.dispose);
      await c.start(autoFocus: true, autoSend: true);
      c.lockHandsFree();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(service.calls, contains('stop'));
      service.emit(const SpeechEvent.result('television'));
      await Future<void>.delayed(Duration.zero);
      expect(evaluatedScripts, isEmpty);
      expect(offers.single.message, kHandsFreeLimitMessage);

      // The limit of an ended one does not touch the next dictation.
      await c.start(autoFocus: true, autoSend: true);
      c.lockHandsFree();
      await c.cancel();
      await c.start(autoFocus: true, autoSend: true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(c.state, VoiceInputState.listening);
    });

    test('there is nothing to lock without a recording', () async {
      controller.lockHandsFree();
      expect(controller.handsFree, isFalse);
      await controller.start(autoFocus: true, autoSend: false);
      await controller.stop();
      controller.lockHandsFree();
      expect(controller.handsFree, isFalse);
    });
  });

  test('the level follows the voice while listening, and only then', () async {
    var rebuilds = 0;
    Future<void> hear(double level) async {
      service.emit(SpeechEvent.level(level));
      await Future<void>.delayed(Duration.zero);
    }

    await hear(0.5);
    expect(controller.level.value, 0);
    await controller.start(autoFocus: true, autoSend: false);
    controller.addListener(() => rebuilds++);
    await hear(0.5);
    expect(controller.level.value, 0.5);
    await hear(7);
    expect(controller.level.value, 1);
    expect(rebuilds, 0);
    await controller.stop();
    expect(controller.level.value, 0);
    await hear(0.5);
    expect(controller.level.value, 0);
  });

  test('the language tag of the phone', () {
    String tag(String language, [String? country, String? script]) =>
        speechLanguageTag(
          Locale.fromSubtags(
            languageCode: language,
            countryCode: country,
            scriptCode: script,
          ),
        );
    expect(tag('de', 'DE'), 'de-DE');
    expect(tag('zh', 'CN', 'Hans'), 'zh-CN');
    expect(tag('uk'), 'uk');
    expect(tag('und'), 'en-US');
  });

  test(
    'the active mode follows the dictation, also through an error',
    () async {
      expect(controller.activeMode, isNull);
      await controller.start(
        autoFocus: true,
        autoSend: false,
        mode: PttMode.aiEdit,
      );
      expect(controller.activeMode, PttMode.aiEdit);
      service.emit(const SpeechEvent.error('no-match'));
      await Future<void>.delayed(Duration.zero);
      expect(controller.state, VoiceInputState.error);
      expect(controller.activeMode, PttMode.aiEdit);
      await controller.start(
        autoFocus: true,
        autoSend: false,
        mode: PttMode.dictate,
      );
      expect(controller.activeMode, PttMode.dictate);
      await controller.cancel();
      expect(controller.activeMode, isNull);
    },
  );

  test('the messages name only what exists', () {
    expect(voiceErrorMessage('network'), isNot(contains('Settings')));
    expect(voiceErrorMessage('network'), contains('internet'));
    expect(voiceErrorMessage('no-composer'), isNot(contains('OpenCode')));
  });

  test('dispose turns the microphone off', () async {
    final c = SpeechController(
      service: service,
      insert: viaScript((_) async => true),
    );
    await c.start(autoFocus: true, autoSend: false);
    c.dispose();
    expect(service.calls, contains('cancel(1)'));
  });

  test('the live preview is only asked for when it is shown', () async {
    await controller.start(autoFocus: true, autoSend: false, preview: false);
    expect(service.previews, [false]);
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
      // No language chosen: the phone's, not English.
      expect(service.calls, contains('start(uk-UA)'));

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

      expect(service.calls, isNot(contains('start()')));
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
        insert: viaScript((script) async => false),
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
        insert: viaScript((script) async {
          fail('direct insert must not run when processResult is set');
        }),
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
      insert: viaScript((script) async => true),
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
      insert: viaScript((script) async => true),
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
      insert: viaScript((script) async => true),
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
