import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/ai/ai_connection_check.dart';
import 'package:codeview/ai/ai_providers.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/screens/settings_screen.dart';

class _Fake extends GoProxyClient {
  _Fake() : super(adminUrl: 'http://gp');

  @override
  Future<GpState> state() async => GpState.fromJson({'version': '1.0'});
}

const _conn = GoProxyConnection(
  adminUrl: 'http://192.168.5.144:4881',
  proxyUrl: 'http://192.168.5.144:4880',
  deviceToken: 'gpx_1',
);

/// Bug: "Use GoProxy for AI editing" rewrote the stored AI settings, but
/// the AI Editing tab of the same Settings screen kept the OLD provider,
/// endpoint and key — its Test connection (and any edit there) then ran
/// with a key GoProxy does not know (401 "Invalid API key provided").
void main() {
  late SettingsStore store;
  late GoProxyController gp;
  final tested = <AiSettings>[];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = SettingsStore();
    await store.setAiEnabled(true);
    await store.setAiProvider('deepseek');
    await store.setAiApiKey('sk-old-deepseek');
    await store.setGoProxy(_conn);
    gp = GoProxyController(store: store, clientFor: (_) => _Fake());
    await gp.load();
    tested.clear();
  });

  Future<void> pump(WidgetTester tester) async {
    // Wide enough for every settings tab (like settings_screen_test).
    tester.view.physicalSize = const Size(800, 2200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          store: store,
          goProxy: gp,
          aiConnectionCheck: (settings) async {
            tested.add(settings);
            return const AiConnectionResult(ok: true, message: 'ok');
          },
          goProxyConfigureAi: (connection) async {
            // What configureAiEditingFromGoProxy stores.
            await store.setAiProvider('goproxy');
            await store.setAiEndpoint(connection.proxyUrl);
            await store.setAiApiKey('goproxy-user-token');
            await store.setAiModel('deepseek-v4.1-flash');
            await store.setAiEnabled(true);
            return 'deepseek-v4.1-flash';
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('after "Use GoProxy for AI editing" the AI Editing tab shows '
      'and tests the GoProxy settings', (tester) async {
    await pump(tester);
    await tester.tap(find.text('GoProxy'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-ai')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('AI Editing'));
    await tester.pumpAndSettle();
    final key = tester.widget<TextField>(
      find.byKey(const Key('ai-api-key-field')),
    );
    expect(key.controller!.text, 'goproxy-user-token');
    final endpoint = tester.widget<TextField>(
      find.byKey(const Key('ai-endpoint-field')),
    );
    expect(endpoint.controller!.text, 'http://192.168.5.144:4880');

    await tester.ensureVisible(find.byKey(const Key('ai-test-button')));
    await tester.tap(find.byKey(const Key('ai-test-button')));
    await tester.pumpAndSettle();
    expect(tested.single.providerId, 'goproxy');
    expect(tested.single.apiKey, 'goproxy-user-token');
    expect(
      tested.single.effectiveEndpoint,
      'http://192.168.5.144:4880/v1/chat/completions',
    );
  });

  testWidgets('choosing the GoProxy provider fills in the connected '
      'GoProxy\'s address instead of blanking it', (tester) async {
    await pump(tester);
    await tester.tap(find.text('AI Editing'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ai-provider-dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GoProxy').last);
    await tester.pumpAndSettle();
    expect(await store.loadAiEndpoint(), 'http://192.168.5.144:4880');
  });
}
