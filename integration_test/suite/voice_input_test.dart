import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'harness.dart';
import 'steps/server_steps.dart';
import 'steps/webview_steps.dart';

const _speechChannel = MethodChannel('codeview/speech');

/// Push-to-talk voice input, end to end on the real device.
///
/// The native speech recognizer is faked at the method-channel boundary:
/// everything is available and, ~300ms after 'start', a listening + final
/// result event arrive (exactly what the native side sends after a
/// press -> speak -> release cycle). The recognized text must then be
/// inserted into the OpenCode composer inside the real webview — the mock
/// chat page mirrors the composer content back to the server on every
/// input event, which is what the assertions read.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'voice input: press-and-hold inserts recognized text into the composer',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(tester);
      addTearDown(h.dispose);

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_speechChannel, (call) async {
        switch (call.method) {
          case 'isAvailable':
            return true;
          case 'requestPermission':
            return true;
          case 'start':
            // Simulate the native session: listening starts, then the
            // final result arrives (as if the user spoke and released).
            Future.delayed(const Duration(milliseconds: 300), () async {
              final codec = const StandardMethodCodec();
              await messenger.handlePlatformMessage(
                _speechChannel.name,
                codec.encodeMethodCall(const MethodCall('onListening')),
                (_) {},
              );
              await messenger.handlePlatformMessage(
                _speechChannel.name,
                codec.encodeMethodCall(
                  const MethodCall('onResult', 'Hello from voice'),
                ),
                (_) {},
              );
            });
            return {'ok': true};
          case 'stop':
          case 'done':
            return null;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(_speechChannel, null),
      );

      // An opencode-type server whose page has the real composer element.
      final chatUrl = h.mock.baseUrl.resolve('/chat').toString();
      await addServer(h, name: 'Voice Chat', url: chatUrl);
      await waitForServerHit(h, h.mock, '/chat');
      expectNoErrorOverlay(tester);

      // Enable voice input via Settings.
      await openDrawer(h);
      await h.pumpUntil(
        () => find.byKey(const Key('settings-button')).evaluate().isNotEmpty,
      );
      await h.tester.tap(find.byKey(const Key('settings-button')));
      await h.pumpUntil(
        () =>
            find.byKey(const Key('voice-enabled-toggle')).evaluate().isNotEmpty,
      );
      await h.tester.tap(find.byKey(const Key('voice-enabled-toggle')));
      await h.tester.pump(const Duration(milliseconds: 300));
      await h.tester.pageBack();

      // The mic button appears (voice enabled + active server is opencode).
      await h.pumpUntil(
        () => find.byKey(const Key('voice-input-button')).evaluate().isNotEmpty,
      );

      // Press-and-hold, then release.
      final gesture = await h.tester.startGesture(
        h.tester.getCenter(find.byKey(const Key('voice-input-button'))),
      );
      await h.tester.pump(const Duration(milliseconds: 700));
      await gesture.up();
      await h.tester.pump(const Duration(milliseconds: 300));

      // The recognized text must have landed in the composer (the mock
      // page POSTs the composer content on every input event).
      await h.pumpUntil(() => h.mock.composerTexts.isNotEmpty);
      expect(h.mock.composerTexts.last, contains('Hello from voice'));
      expect(h.errors, isEmpty);
    },
  );
}
