import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/speech/speech_service.dart';
import 'package:codeview/widgets/voice_input_button.dart';

import '../support/insert_via_script.dart';

class _FakeService implements SpeechService {
  @override
  Future<bool> retry(int session, List<String> languages) async => false;

  final _events = StreamController<SpeechEvent>.broadcast();

  @override
  Stream<SpeechEvent> get events => _events.stream;

  final calls = <String>[];

  void emit(SpeechEvent event) => _events.add(event);

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<SpeechStartResult> start({
    required int session,
    List<String> languages = const [],
    bool preview = true,
  }) async => const SpeechStartResult.ok();

  @override
  Future<Map<String, String>> supportedLanguages() async => const {};

  @override
  Future<void> playClick(double volume) async {}

  @override
  Future<void> stop(int session) async => calls.add('stop');

  @override
  Future<void> cancel(int session) async => calls.add('cancel');

  @override
  Future<void> done() async {}
}

void main() {
  late _FakeService service;
  late SpeechController controller;
  late int starts;
  late int ends;
  late int cancels;

  setUp(() {
    service = _FakeService();
    controller = SpeechController(
      service: service,
      insert: viaScript((_) async => true),
    );
    starts = 0;
    ends = 0;
    cancels = 0;
  });

  tearDown(() => controller.dispose());

  Future<void> pumpButton(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: VoiceInputButton(
          controller: controller,
          onPressStart: () => starts++,
          onPressEnd: () => ends++,
          onPressCancel: () => cancels++,
        ),
      ),
    ),
  );

  /// The fake never answers: let the controller give up.
  Future<void> endUnanswered(WidgetTester tester) async {
    await tester.pump(controller.resultTimeout);
    await tester.pump(const Duration(seconds: 3));
    expect(controller.state, VoiceInputState.idle);
  }

  Future<void> startListening({PttMode mode = PttMode.smart}) async {
    await controller.start(autoFocus: true, autoSend: false, mode: mode);
  }

  double glow(WidgetTester tester) => tester
      .widget<FadeTransition>(find.byKey(const Key('ptt-glow')).first)
      .opacity
      .value;

  Color? padColor(WidgetTester tester, String button) =>
      (tester
                  .widget<AnimatedContainer>(
                    find.descendant(
                      of: find.byKey(Key(button)),
                      matching: find.byKey(const Key('ptt-pad')),
                    ),
                  )
                  .decoration
              as BoxDecoration)
          .color;

  testWidgets('idle shows a grey mic; press/release fire callbacks', (
    tester,
  ) async {
    await pumpButton(tester);
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump();
    expect(starts, 1);

    // A real hold (past the quick-tap guard) ends normally.
    await tester.pump(kPttQuickTapGuard + const Duration(milliseconds: 50));
    await gesture.up();
    await tester.pump();
    expect(ends, 1);
    expect(cancels, 0);
  });

  testWidgets('a quick tap cancels silently instead of ending', (tester) async {
    await pumpButton(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pump();
    // A mis-tap: the session is discarded (no "No speech detected").
    expect(starts, 1);
    expect(ends, 0);
    expect(cancels, 1);
  });

  testWidgets('the AI segment has the same quick-tap guard', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceInputButton(
            ai: true,
            controller: controller,
            onPressStart: () => starts++,
            onPressEnd: () => ends++,
            onPressCancel: () => cancels++,
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('ai-voice-input-button'))),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await gesture.up();
    await tester.pump();
    expect(ends, 0);
    expect(cancels, 1);
  });

  testWidgets('finger drift while holding still ends, never cancels', (
    tester,
  ) async {
    await pumpButton(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump();
    expect(starts, 1);

    // Way past tap touch-slop (18px): a TapGestureRecognizer would have
    // aborted the hold here — the PTT button must not.
    await gesture.moveBy(const Offset(80, 40));
    await tester.pump();
    await gesture.moveBy(const Offset(-30, 10));
    await tester.pump(kPttQuickTapGuard);

    await gesture.up();
    await tester.pump();
    expect(ends, 1);
    expect(cancels, 0);
  });

  testWidgets('system pointer cancel fires the cancel callback', (
    tester,
  ) async {
    await pumpButton(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump();
    expect(starts, 1);

    await gesture.cancel();
    await tester.pump();
    expect(cancels, 1);
    expect(ends, 0);
  });

  testWidgets('a long hold taken away by the system keeps what was said', (
    tester,
  ) async {
    var interrupts = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: VoiceInputButton(
            controller: controller,
            onPressStart: () => starts++,
            onPressEnd: () => ends++,
            onPressCancel: () => cancels++,
            onPressInterrupted: () => interrupts++,
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump(kPttQuickTapGuard + const Duration(milliseconds: 50));
    await gesture.cancel();
    await tester.pump();
    expect(interrupts, 1);
    expect([ends, cancels], [0, 0]);
  });

  testWidgets('without a callback the controller is interrupted', (
    tester,
  ) async {
    await pumpButton(tester);
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await startListening();
    await tester.pump(kPttQuickTapGuard + const Duration(milliseconds: 50));
    await gesture.cancel();
    await tester.pump();
    expect(controller.state, VoiceInputState.processing);
    expect(service.calls, ['stop']);
    await endUnanswered(tester);
  });

  testWidgets('disposed after a long hold keeps what was said', (tester) async {
    // The rest of the screen listens too: it must not be told while the
    // tree is being taken down.
    Widget host({required bool button}) => MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            ListenableBuilder(
              listenable: controller,
              builder: (_, _) => Text(controller.state.name),
            ),
            if (button)
              VoiceInputButton(
                controller: controller,
                onPressStart: () => starts++,
                onPressEnd: () => ends++,
                onPressCancel: () => cancels++,
              ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(host(button: true));
    await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await startListening();
    await tester.pump(kPttQuickTapGuard + const Duration(milliseconds: 50));
    await tester.pumpWidget(host(button: false));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('processing'), findsOneWidget);
    expect([ends, cancels], [0, 0]);
    await endUnanswered(tester);
  });

  testWidgets('listening shows the mic with a pulsing glow, no spinner', (
    tester,
  ) async {
    await pumpButton(tester);
    await startListening();
    await tester.pump();

    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('pulse glow actually animates when listening starts '
      '(no parent rebuild involved)', (tester) async {
    await pumpButton(tester);
    // Nothing rebuilds the button's parent on state changes — the pulse
    // must start purely from the controller listener.
    await startListening();
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);

    final first = glow(tester);
    await tester.pump(const Duration(milliseconds: 450)); // half period
    expect((glow(tester) - first).abs(), greaterThan(0.2));
  });

  group('hands-free', () {
    /// Holds the button of a real dictation until it listens.
    Future<TestGesture> hold(WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: VoiceInputButton(
                controller: controller,
                onPressStart: () {
                  starts++;
                  startListening();
                },
                onPressEnd: () {
                  ends++;
                  controller.stop();
                },
                onPressCancel: controller.cancel,
              ),
            ),
          ),
        ),
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('voice-input-button'))),
      );
      await tester.pump(kPttQuickTapGuard + const Duration(milliseconds: 50));
      expect(controller.state, VoiceInputState.listening);
      return gesture;
    }

    testWidgets('slide up, let go, touch to finish', (tester) async {
      final gesture = await hold(tester);
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(find.byIcon(Icons.lock_open_rounded), findsOneWidget);
      expect(controller.handsFree, isFalse);
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      expect(controller.handsFree, isTrue);
      expect(find.byIcon(Icons.stop_rounded), findsOneWidget);

      await gesture.up();
      await tester.pump(const Duration(seconds: 5));
      expect(controller.state, VoiceInputState.listening);
      expect(ends, 0);

      // The touch that ends it does not start the next one.
      await tester.tap(find.byKey(const Key('voice-input-button')));
      await tester.pump();
      expect([starts, ends], [1, 1]);
      expect(controller.state, VoiceInputState.processing);
      await endUnanswered(tester);
    });

    testWidgets('back down before the lock: an ordinary release', (
      tester,
    ) async {
      final gesture = await hold(tester);
      await gesture.moveBy(const Offset(0, -50));
      await tester.pump();
      await gesture.moveBy(const Offset(0, 50));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byIcon(Icons.lock_open_rounded), findsNothing);
      expect(find.byIcon(Icons.mic), findsOneWidget);
      await gesture.up();
      await tester.pump();
      expect(ends, 1);
      await endUnanswered(tester);
    });

    testWidgets('a slide to the side does not lock', (tester) async {
      final gesture = await hold(tester);
      await gesture.moveBy(const Offset(-120, -90));
      await tester.pump();
      expect(controller.handsFree, isFalse);
      await gesture.up();
      expect(ends, 1);
      await endUnanswered(tester);
    });

    testWidgets('the system taking the touch away does not end it', (
      tester,
    ) async {
      final gesture = await hold(tester);
      await gesture.moveBy(const Offset(0, -90));
      await gesture.cancel();
      await tester.pump();
      expect(controller.state, VoiceInputState.listening);
      await controller.cancel();
    });

    testWidgets('a tap by a screen reader starts one', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpButton(tester);
      final starting = startListening();
      tester.semantics.tap(find.semantics.byLabel('Dictate'));
      await starting;
      expect(controller.handsFree, isTrue);
      await controller.cancel();
      semantics.dispose();
    });
  });

  testWidgets('the ring grows with the voice', (tester) async {
    double scale() =>
        tester.widget<AnimatedScale>(find.byKey(const Key('ptt-level'))).scale;
    await pumpButton(tester);
    await startListening();
    await tester.pump();
    expect(scale(), 1);
    service.emit(const SpeechEvent.level(1));
    await tester.pump();
    await tester.pump();
    expect(scale(), closeTo(1.3, 0.001));
    await controller.cancel();
    await tester.pump();
    expect(scale(), 1);
  });

  testWidgets('only the segment in use lights up', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              for (final ai in [true, false])
                VoiceInputButton(
                  ai: ai,
                  controller: controller,
                  onPressStart: () => starts++,
                  onPressEnd: () => ends++,
                  onPressCancel: () => cancels++,
                ),
            ],
          ),
        ),
      ),
    );
    bool lit(String button) => padColor(tester, button)!.a > 0;

    await startListening(mode: PttMode.aiEdit);
    await tester.pump();
    expect(lit('ai-voice-input-button'), isTrue);
    expect(lit('voice-input-button'), isFalse);

    await controller.cancel();
    await tester.pump();
    expect(lit('ai-voice-input-button'), isFalse);

    await startListening(mode: PttMode.dictate);
    await tester.pump();
    expect(lit('ai-voice-input-button'), isFalse);
    expect(lit('voice-input-button'), isTrue);

    service.emit(const SpeechEvent.error('no-match'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(lit('ai-voice-input-button'), isFalse);
    expect(lit('voice-input-button'), isTrue);
  });

  testWidgets('"Remove animations": the listening state stands still', (
    tester,
  ) async {
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: VoiceInputButton(
              controller: controller,
              onPressStart: () => starts++,
              onPressEnd: () => ends++,
              onPressCancel: () => cancels++,
            ),
          ),
        ),
      ),
    );
    await startListening();
    await tester.pumpAndSettle(); // would never settle with a pulse
    expect(glow(tester), 1);
    expect(padColor(tester, 'voice-input-button')!.a, 1);
  });

  testWidgets('a screen reader hears the state and starts and ends by tap', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpButton(tester);
    SemanticsNode node() =>
        tester.getSemantics(find.byKey(const Key('voice-input-button')));
    expect(
      node(),
      matchesSemantics(label: 'Dictate', isButton: true, hasTapAction: true),
    );
    tester.semantics.tap(find.semantics.byLabel('Dictate'));
    expect([starts, ends], [1, 0]);

    await startListening();
    await tester.pump();
    expect(node().label, 'Stop listening');
    tester.semantics.tap(find.semantics.byLabel('Stop listening'));
    expect([starts, ends], [1, 1]);

    service.emit(const SpeechEvent.error('no-match'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(node().label, contains('failed'));
    semantics.dispose();
  });

  testWidgets('disposed mid-hold cancels the session', (tester) async {
    await pumpButton(tester);
    await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump();
    expect(starts, 1);

    // The button disappears from the tree while the finger is still down
    // (e.g. voice input toggled off mid-dictation) — the session must be
    // cancelled explicitly, it can never end via pointer up.
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    await tester.pump();
    expect(cancels, 1);
    expect(ends, 0);
  });

  testWidgets('processing shows a spinner instead of the mic', (tester) async {
    // A blocking evaluate keeps the controller in 'processing' so the
    // spinner is observable.
    final gate = Completer<bool>();
    controller.dispose();
    controller = SpeechController(
      service: service,
      insert: viaScript((_) => gate.future),
    );
    await pumpButton(tester);
    await startListening();
    await controller.stop();
    service.emit(const SpeechEvent.result('text'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250)); // the mic fades out

    expect(controller.state, VoiceInputState.processing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsNothing);

    gate.complete(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(controller.state, VoiceInputState.idle);
    // The live preview's text clears itself after the session.
    await tester.pump(controller.previewLinger);
    expect(controller.previewText, isNull);
  });

  testWidgets('error state shows the error-colored mic', (tester) async {
    await pumpButton(tester);
    await startListening();
    service.emit(const SpeechEvent.error('no-match'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(controller.state, VoiceInputState.error);
    expect(find.byIcon(Icons.mic), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });
}
