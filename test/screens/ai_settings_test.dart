import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/ai/ai_connection_check.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/screens/settings_screen.dart';

/// Settings > AI Editing: what belongs to one provider stays with it.
void main() {
  const store = SettingsStore();
  late List<AiSettings> tested;
  late Completer<AiConnectionResult> answer;

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1600);
    addTearDown(tester.view.reset);
    tested = [];
    answer = Completer();
    SharedPreferences.setMockInitialValues({});
    await store.setAiEnabled(true);
    await store.setAiProvider('openai');
    await store.setAiModel('my-model');
    await store.setAiEndpoint(aiProviderById('openai').defaultEndpoint);
    await store.setAiApiKey('sk-test-openai');
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          store: store,
          initialTab: SettingsTab.aiEditing,
          aiConnectionCheck: (s) {
            tested.add(s);
            return answer.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> choose(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(const Key('ai-provider-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(aiProviderById(id).label).last);
    await tester.pumpAndSettle();
  }

  String field(WidgetTester tester, String key) =>
      tester.widget<TextField>(find.byKey(Key(key))).controller!.text;

  testWidgets("a provider never gets another one's key", (tester) async {
    await open(tester);
    await choose(tester, 'anthropic');
    expect(field(tester, 'ai-api-key-field'), isEmpty);
    expect(await store.loadAiApiKey(), isEmpty);
    await tester.tap(find.byKey(const Key('ai-test-button')));
    await tester.pump();
    expect(tested.single.providerId, 'anthropic');
    expect(tested.single.apiKey, isEmpty);
    answer.complete(const AiConnectionResult(ok: false, message: 'no key'));
    await tester.pumpAndSettle();
  });

  testWidgets('back at a provider, its key and model are there again', (
    tester,
  ) async {
    await open(tester);
    await choose(tester, 'anthropic');
    await tester.enterText(
      find.byKey(const Key('ai-api-key-field')),
      'sk-test-anthropic',
    );
    await choose(tester, 'openai');
    expect(field(tester, 'ai-api-key-field'), 'sk-test-openai');
    expect(field(tester, 'ai-model-field'), 'my-model');
    expect(await store.loadAiApiKey(), 'sk-test-openai');
    expect(await store.loadAiModel(), 'my-model');
    await choose(tester, 'anthropic');
    expect(field(tester, 'ai-api-key-field'), 'sk-test-anthropic');
  });

  testWidgets('a test result goes away when something is changed, and a late '
      'one does not appear', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('ai-test-button')));
    await tester.pump();
    answer.complete(const AiConnectionResult(ok: true, message: 'Works'));
    await tester.pumpAndSettle();
    expect(find.text('Works'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('ai-model-field')), 'other');
    await tester.pumpAndSettle();
    expect(find.text('Works'), findsNothing);

    answer = Completer();
    await tester.tap(find.byKey(const Key('ai-test-button')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('ai-model-field')), 'third');
    await tester.pump();
    answer.complete(const AiConnectionResult(ok: true, message: 'Works'));
    await tester.pumpAndSettle();
    expect(find.text('Works'), findsNothing);
    expect(find.text('Test connection'), findsOneWidget);
  });
}
