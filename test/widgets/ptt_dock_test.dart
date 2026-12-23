import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/speech/speech_service.dart';
import 'package:codeview/widgets/ai_sparkles.dart';
import 'package:codeview/widgets/ptt_dock.dart';
import 'package:codeview/widgets/voice_input_button.dart';

import '../support/insert_via_script.dart';

class _FakeService implements SpeechService {
  @override
  Future<bool> retry(int session, List<String> languages) async => false;

  final _events = StreamController<SpeechEvent>.broadcast();

  @override
  Stream<SpeechEvent> get events => _events.stream;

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
  Future<void> stop(int session) async {}

  @override
  Future<void> cancel(int session) async {}

  @override
  Future<void> done() async {}
}

void main() {
  late SpeechController controller;
  late int micStarts, aiStarts, ends, cancels;

  setUp(() {
    controller = SpeechController(
      service: _FakeService(),
      insert: viaScript((_) async => true),
    );
    micStarts = aiStarts = ends = cancels = 0;
  });

  tearDown(() => controller.dispose());

  Widget dock({bool showAi = false, bool aiThinking = false}) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: PttDock(
          controller: controller,
          showAi: showAi,
          aiThinking: aiThinking,
          onMicStart: () => micStarts++,
          onAiStart: () => aiStarts++,
          onPressEnd: () => ends++,
          onPressCancel: () => cancels++,
        ),
      ),
    ),
  );

  testWidgets('while the mic is held, other fingers on the dock are ignored', (
    tester,
  ) async {
    await tester.pumpWidget(dock(showAi: true));
    final mic = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
      pointer: 1,
    );
    await tester.pump(kPttQuickTapGuard + const Duration(milliseconds: 50));
    expect(micStarts, 1);

    // Quick tap on the AI segment: must not cancel the dictation.
    final ai = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('ai-voice-input-button'))),
      pointer: 2,
    );
    await tester.pump(const Duration(milliseconds: 50));
    await ai.up();
    await tester.pump();

    // Long hold on the AI segment: must not end the session early.
    final hold = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('ai-voice-input-button'))),
      pointer: 4,
    );
    await tester.pump(const Duration(milliseconds: 600));
    await hold.up();
    await tester.pump();

    expect(aiStarts, 0);
    expect(cancels, 0);
    expect(ends, 0);
    expect(micStarts, 1);

    await mic.up();
    await tester.pump();
    expect(ends, 1);
  });

  testWidgets('no bar button: opencode\'s bar follows the composer text', (
    tester,
  ) async {
    await tester.pumpWidget(dock(showAi: true));
    expect(find.byKey(const Key('opencode-bar-toggle')), findsNothing);
    expect(find.byIcon(Icons.keyboard_double_arrow_down), findsNothing);
    expect(find.byIcon(Icons.keyboard_double_arrow_up), findsNothing);
  });

  testWidgets('mic always, AI segment only when enabled; each starts its own', (
    tester,
  ) async {
    await tester.pumpWidget(dock());
    expect(find.byKey(const Key('voice-input-button')), findsOneWidget);
    expect(find.byKey(const Key('ai-voice-input-button')), findsNothing);

    await tester.pumpWidget(dock(showAi: true));
    expect(find.byKey(const Key('ai-voice-input-button')), findsOneWidget);

    final mic = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await mic.up();
    await tester.pump();
    final ai = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('ai-voice-input-button'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await ai.up();
    await tester.pump();
    expect(micStarts, 1);
    expect(aiStarts, 1);
    expect(ends, 2);
  });

  testWidgets('the app going to the background ends the recording', (
    tester,
  ) async {
    await tester.pumpWidget(dock());
    await controller.start(autoFocus: true, autoSend: false);
    expect(controller.state, VoiceInputState.listening);
    // A permission question or the notification shade: still recording.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(controller.state, VoiceInputState.listening);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(controller.state, VoiceInputState.processing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    // The fake never answers: let the controller give up.
    await tester.pump(controller.resultTimeout);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('a hands-free recording never goes on out of sight', (
    tester,
  ) async {
    Widget host({required bool hidden, bool shown = true}) => MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            // Listeners elsewhere must not be told during a build.
            ListenableBuilder(
              listenable: controller,
              builder: (_, _) => Text(controller.state.name),
            ),
            if (shown)
              DockAutoHide(
                hidden: hidden,
                child: PttDock(
                  controller: controller,
                  showAi: false,
                  onMicStart: () => micStarts++,
                  onAiStart: () => aiStarts++,
                  onPressEnd: () => ends++,
                  onPressCancel: () => cancels++,
                ),
              ),
          ],
        ),
      ),
    );
    Future<void> record() async {
      await controller.start(autoFocus: true, autoSend: false);
      controller.lockHandsFree();
      await tester.pump();
      expect(find.text('listening'), findsOneWidget);
    }

    Future<void> endsWith(Widget next) async {
      await tester.pumpWidget(next);
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('processing'), findsOneWidget);
      // The fake never answers: let the controller give up.
      await tester.pump(controller.resultTimeout);
      await tester.pump(const Duration(seconds: 3));
    }

    await tester.pumpWidget(host(hidden: false));
    await record();
    await endsWith(host(hidden: true));
    await tester.pumpWidget(host(hidden: false));
    await record();
    await endsWith(host(hidden: false, shown: false));
  });

  Finder thinkingIn(String key) => find.descendant(
    of: find.byKey(Key(key)),
    matching: find.byWidgetPredicate((w) => w is AiSparkles && w.animate),
  );

  testWidgets('while the AI works, the AI segment animates its sparkles', (
    tester,
  ) async {
    await tester.pumpWidget(dock(showAi: true, aiThinking: true));
    expect(thinkingIn('ai-voice-input-button'), findsOneWidget);
    expect(thinkingIn('voice-input-button'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('voice-input-button')),
        matching: find.byIcon(Icons.mic),
      ),
      findsOneWidget,
    );
  });

  testWidgets('one-button mode: the mic morphs into the thinking sparkles', (
    tester,
  ) async {
    await tester.pumpWidget(dock(aiThinking: true));
    await tester.pump(const Duration(milliseconds: 400));
    expect(thinkingIn('voice-input-button'), findsOneWidget);
    expect(find.byIcon(Icons.mic), findsNothing);

    // Done thinking: the mic comes back.
    await tester.pumpWidget(dock());
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.mic), findsOneWidget);
  });

  testWidgets('DockAutoHide slides the dock away and blocks touches while '
      'an opencode bottom sheet is open', (tester) async {
    var taps = 0;
    Widget host({required bool hidden}) => MaterialApp(
      home: Scaffold(
        body: Center(
          child: DockAutoHide(
            hidden: hidden,
            child: GestureDetector(
              key: const Key('dock-probe'),
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox(width: 60, height: 120),
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(host(hidden: false));
    await tester.tap(find.byKey(const Key('dock-probe')));
    await tester.pump();
    expect(taps, 1);

    await tester.pumpWidget(host(hidden: true));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      0,
    );
    await tester.tap(find.byKey(const Key('dock-probe')), warnIfMissed: false);
    await tester.pump();
    expect(taps, 1); // no touches while hidden

    await tester.pumpWidget(host(hidden: false));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('dock-probe')));
    await tester.pump();
    expect(taps, 2);
  });

  testWidgets('nothing moves in a hidden dock', (tester) async {
    Widget host({required bool hidden}) => MaterialApp(
      home: Scaffold(
        body: DockAutoHide(
          hidden: hidden,
          child: const AiSparkles(animate: true),
        ),
      ),
    );
    await tester.pumpWidget(host(hidden: false));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(host(hidden: true));
    await tester.pumpAndSettle(); // never settles while the sparkles move
    await tester.pumpWidget(host(hidden: false));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isTrue);
  });
}
