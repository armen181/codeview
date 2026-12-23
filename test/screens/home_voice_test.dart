import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/ai/llm_client.dart';
import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/platform/screen_awake.dart';
import 'package:codeview/screens/home_screen.dart';
import 'package:codeview/speech/speech_service.dart';

import '../speech/speech_controller_test.dart' show FakeSpeechService;

/// Two chat pages: what stands in each message box.
class FakePages {
  final boxes = {'a': '', 'b': ''};

  /// Pages that have no message box right now.
  final without = <String>{};

  static final _text = RegExp(
    r'const text = (?:\(needsSpace\(\) \? " " : ""\) \+ )?("(?:[^"\\]|\\.)*");',
  );

  Future<Object?> run(Server server, String script) async {
    if (without.contains(server.id)) {
      return jsonEncode({'ok': false, 'reason': 'no-composer'});
    }
    final box = boxes[server.id]!;
    final text = _text.firstMatch(script)?.group(1);
    if (text == null) return jsonEncode({'ok': true, 'text': box});
    final said = jsonDecode(text) as String;
    boxes[server.id] = !script.contains('range.collapse(false)')
        ? said
        : box.isEmpty
        ? said
        : '$box $said';
    return jsonEncode({'ok': true});
  }
}

/// Answers every request with [answer], when the test completes it.
class FakeLlm implements LlmClient {
  final requests = <String>[];
  Completer<String> answer = Completer();

  @override
  Future<String> complete(LlmRequest request) {
    requests.add(request.messages.map((m) => m.content).join('\n'));
    return answer.future;
  }
}

/// Dictation and AI editing on the home screen: where the text goes, and
/// that none is lost.
void main() {
  late FakeSpeechService speech;
  late FakePages pages;
  late FakeLlm llm;

  Future<void> home(
    WidgetTester tester, {
    bool ai = false,
    String feedback = 'none',
  }) async {
    SharedPreferences.setMockInitialValues({});
    speech = FakeSpeechService();
    pages = FakePages();
    llm = FakeLlm();
    await const ServerStore().save([
      for (final id in ['a', 'b'])
        Server(id: id, name: 'Server $id', url: 'http://$id:1'),
    ]);
    const settings = SettingsStore();
    await settings.setVoiceEnabled(true);
    await settings.setPttFeedback(feedback);
    if (ai) {
      await settings.setAiEnabled(true);
      await settings.setAiProvider('ollama');
      await settings.setAiModel('test-model');
    }
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: const ServerStore(),
          webViewBuilder: (s, _) => Container(key: ValueKey('webview-${s.id}')),
          serverProbe: (_) async => false,
          speechService: speech,
          pageScripts: pages.run,
          llmClient: llm,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Holds the button for a moment and releases it.
  Future<void> hold(WidgetTester tester, {bool ai = false}) async {
    final button = find.byKey(
      Key(ai ? 'ai-voice-input-button' : 'voice-input-button'),
    );
    final finger = await tester.startGesture(tester.getCenter(button));
    await tester.pump(const Duration(milliseconds: 400));
    speech.emit(SpeechEvent.listening(session: speech.sessions.last));
    await tester.pump(const Duration(milliseconds: 400));
    await finger.up();
    await tester.pump(const Duration(milliseconds: 50));
  }

  Future<void> recognized(WidgetTester tester, String text) async {
    speech.emit(SpeechEvent.result(text, session: speech.sessions.last));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> say(WidgetTester tester, String text, {bool ai = false}) async {
    await hold(tester, ai: ai);
    await recognized(tester, text);
  }

  Future<void> swipeToOther(WidgetTester tester) async {
    await tester.timedDragFrom(
      const Offset(700, 580),
      const Offset(-500, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  /// Lets the timers of messages and previews run out.
  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
  }

  testWidgets('a dictation goes to the server it was started on', (
    tester,
  ) async {
    await home(tester);
    await hold(tester);
    await swipeToOther(tester);
    await recognized(tester, 'hello');
    expect(pages.boxes, {'a': 'hello', 'b': ''});
    expect(find.text('Inserted on Server a.'), findsOneWidget);

    // The next one belongs to the page that is shown now.
    await say(tester, 'and here');
    expect(pages.boxes, {'a': 'hello', 'b': 'and here'});
    await finish(tester);
  });

  testWidgets('a text without a message box is offered, not lost', (
    tester,
  ) async {
    await home(tester);
    pages.without.add('a');
    await say(tester, 'fix the bug');
    expect(find.text('fix the bug'), findsOneWidget);
    pages.without.clear();
    await tester.tap(find.byKey(const Key('dictation-offer-insert')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(pages.boxes['a'], 'fix the bug');
    await finish(tester);
  });

  testWidgets('recent dictations open from the menu, once there are some', (
    tester,
  ) async {
    await home(tester);
    Future<void> openMenu() async {
      await tester.timedDragFrom(
        const Offset(180, 100),
        const Offset(130, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await openMenu();
    expect(find.byKey(const Key('recent-dictations')), findsNothing);
    await tester.tapAt(const Offset(780, 300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    await say(tester, 'fix the bug');
    pages.boxes['a'] = '';
    await openMenu();
    await tester.tap(find.byKey(const Key('recent-dictations')));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('fix the bug'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(pages.boxes['a'], 'fix the bug');
    await finish(tester);
  });

  testWidgets('hands-free: a slide up keeps it running, a tap ends it', (
    tester,
  ) async {
    await home(tester);
    final button = tester.getCenter(
      find.byKey(const Key('voice-input-button')),
    );
    final finger = await tester.startGesture(button);
    await tester.pump(const Duration(milliseconds: 400));
    speech.emit(SpeechEvent.listening(session: speech.sessions.last));
    await tester.pump(const Duration(milliseconds: 100));
    await finger.moveBy(const Offset(0, -90));
    await finger.up();
    await tester.pump(const Duration(milliseconds: 500));
    expect(speech.calls, isNot(contains('stop')));
    await tester.tapAt(button);
    await tester.pump(const Duration(milliseconds: 500));
    expect(speech.calls, contains('stop'));
    await recognized(tester, 'a long text');
    expect(pages.boxes['a'], 'a long text');
    await finish(tester);
  });

  testWidgets('the screen stays on while it records', (tester) async {
    final awake = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      kScreenAwakeChannel,
      (call) async => awake.add(call.arguments),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        kScreenAwakeChannel,
        null,
      ),
    );
    await home(tester);
    expect(awake, [false]);
    final finger = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    speech.emit(SpeechEvent.listening(session: speech.sessions.last));
    await tester.pump(const Duration(milliseconds: 400));
    expect(awake, [false, true]);
    await finger.up();
    await tester.pump(const Duration(milliseconds: 50));
    expect(awake, [false, true, false]);
    await recognized(tester, 'done');
    await finish(tester);
  });

  testWidgets('a press while the last text is awaited does not click', (
    tester,
  ) async {
    await home(tester, feedback: 'sound');
    await hold(tester);
    expect(speech.clicks, 2); // press and release
    final again = await tester.startGesture(
      tester.getCenter(find.byKey(const Key('voice-input-button'))),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await again.up();
    await tester.pump();
    expect(speech.clicks, 2);
    await recognized(tester, 'hello');
    await finish(tester);
  });

  testWidgets('the preview is asked for only when it is shown', (tester) async {
    await home(tester);
    await say(tester, 'hello');
    expect(speech.previews, [false]);
    await finish(tester);
  });

  group('AI editing', () {
    String edit(String text) => jsonEncode({
      'action': 'modify',
      'confidence': 1.0,
      'summary': 'Changed',
      'change_type': 'grammar',
      'result': text,
    });

    testWidgets('an AI that fails gives the dictation back', (tester) async {
      await home(tester, ai: true);
      pages.boxes['a'] = 'send the report';
      await say(tester, 'make it polite', ai: true);
      expect(llm.requests, hasLength(1));
      llm.answer.completeError(const LlmFailure('The AI did not answer.'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('The AI did not answer.'), findsOneWidget);
      expect(find.text('make it polite'), findsOneWidget);
      expect(pages.boxes['a'], 'send the report');
      await finish(tester);
    });

    testWidgets('the last instruction counts only for the same text', (
      tester,
    ) async {
      await home(tester, ai: true);
      pages.boxes['a'] = 'send the reprot';
      await say(tester, 'fix the typo', ai: true);
      llm.answer.complete(edit('send the report'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(pages.boxes['a'], 'send the report');

      // A correction of the same text: the AI knows what was asked before.
      llm.answer = Completer();
      await say(tester, 'no, also the first word', ai: true);
      expect(llm.requests.last, contains('fix the typo'));
      llm.answer.complete(edit('Send the report'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Another message: that instruction has nothing to do with it.
      pages.boxes['a'] = 'lunch at noon';
      llm.answer = Completer();
      await say(tester, 'make it polite', ai: true);
      expect(llm.requests.last, isNot(contains('no, also the first word')));
      llm.answer.complete(edit('lunch at noon'));
      await tester.pump(const Duration(seconds: 1));
      await finish(tester);
    });

    testWidgets('an instruction that failed is not mixed into the next', (
      tester,
    ) async {
      await home(tester, ai: true);
      pages.boxes['a'] = 'send the report';
      await say(tester, 'translate it', ai: true);
      llm.answer.completeError(const LlmFailure('The AI did not answer.'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 13));
      llm.answer = Completer();
      await say(tester, 'make it polite', ai: true);
      expect(llm.requests.last, contains('make it polite'));
      expect(llm.requests.last, isNot(contains('translate it')));
      await finish(tester);
    });

    testWidgets('a proposal the user did not take is not mixed into the next', (
      tester,
    ) async {
      await home(tester, ai: true);
      pages.boxes['a'] = 'send the report';
      await say(tester, 'translate it', ai: true);
      llm.answer.complete(
        jsonEncode({
          'action': 'modify',
          'confidence': 1.0,
          'summary': 'Translated',
          'change_type': 'rephrase',
          'result': 'schicke den Bericht ab, bitte',
        }),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('ai-card-keep')));
      await tester.pump(const Duration(seconds: 1));
      expect(pages.boxes['a'], 'send the report');
      llm.answer = Completer();
      await say(tester, 'make it polite', ai: true);
      expect(llm.requests.last, contains('make it polite'));
      expect(llm.requests.last, isNot(contains('translate it')));
      await finish(tester);
    });

    testWidgets('an instruction for a page left meanwhile is offered', (
      tester,
    ) async {
      await home(tester, ai: true);
      pages.boxes['a'] = 'send the report';
      pages.boxes['b'] = 'other text';
      await hold(tester, ai: true);
      await swipeToOther(tester);
      await recognized(tester, 'delete the last word');
      expect(llm.requests, isEmpty);
      expect(pages.boxes, {'a': 'send the report', 'b': 'other text'});
      expect(find.text('delete the last word'), findsOneWidget);
      await finish(tester);
    });
  });
}
