import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/speech/speech_service.dart';
import 'package:codeview/widgets/voice_input_button.dart';

class _FakeService implements SpeechService {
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
      evaluate: (_) async => true,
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

  Future<void> startListening() async {
    await controller.start(autoFocus: true, autoSend: false);
  }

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

    double glowBlur() =>
        ((tester.widget<Container>(find.byKey(const Key('ptt-glow'))).decoration
                    as BoxDecoration)
                .boxShadow!
                .first)
            .blurRadius;

    final first = glowBlur();
    await tester.pump(const Duration(milliseconds: 450)); // half period
    final second = glowBlur();
    expect((second - first).abs(), greaterThan(4));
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
      evaluate: (_) => gate.future,
    );
    await pumpButton(tester);
    await startListening();
    service.emit(const SpeechEvent.result('text'));
    await tester.pump();
    await tester.pump();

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
