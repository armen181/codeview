import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/data/settings_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/speech/speech_controller.dart';
import 'package:codeview/widgets/voice_input_button.dart';

import 'harness.dart';

/// On-device regression for long press-and-hold dictation.
///
/// The old native session watchdog hard-capped every session at 25s: a
/// hold longer than that was cancelled mid-dictation (onError 'timeout'),
/// so the button fell back to idle with NO release click and NO text.
/// The watchdog is now a stuck-session failsafe that rolls forward on the
/// probe heartbeat (~1s), so a 35-second hold must still be listening at
/// the end and must never show the "timed out" error.
///
/// Standalone (not in all_tests.dart): it holds the button for 35 real
/// seconds and the native client POSTs silence probes to Google's free
/// endpoint throughout.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    '35-second PTT hold stays listening (no watchdog timeout)',
    timeout: const Timeout(Duration(minutes: 3)),
    (tester) async {
      final h = await DeviceHarness.boot(
        tester,
        seedSettings: () async {
          await const SettingsStore().setVoiceEnabled(true);
        },
        seedServers: (baseUrl) => [
          Server.create(
            name: 'PTT Server',
            url: baseUrl.resolve('/chat').toString(),
          ),
        ],
      );
      addTearDown(h.dispose);

      debugPrint(
        '[ptt-hold] voiceEnabled=${await const SettingsStore().loadVoiceEnabled()} '
        'servers=${(await ServerStore().load()).map((s) => s.name).toList()}',
      );
      await h.pumpUntil(
        () => find.byKey(const Key('voice-input-button')).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 30),
      );
      // The Key lives on the inner hit-target Listener (same render box as
      // the button), so look the widget itself up by type.
      final controller = tester
          .widget<VoiceInputButton>(find.byType(VoiceInputButton))
          .controller;
      expect(controller.state, VoiceInputState.idle);

      final gesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('voice-input-button'))),
      );
      // Long wait: on a fresh install the system mic-permission dialog
      // pops up here and must be allowed (the suite runs with the
      // permission pre-granted; a standalone run needs the adb babysitter
      // to tap it before the session can start).
      await h.pumpUntil(
        () => controller.state == VoiceInputState.listening,
        timeout: const Duration(seconds: 60),
      );
      debugPrint('[ptt-hold] listening at hold start');

      // Hold for 35 real seconds — past the old 25s hard cap.
      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(seconds: 1));
        if (i % 5 == 4) {
          debugPrint('[ptt-hold] t=${i + 1}s state=${controller.state}');
        }
      }
      expect(
        controller.state,
        VoiceInputState.listening,
        reason:
            'A 35s hold must stay listening — the session watchdog '
            'must not cut off an active dictation.',
      );
      expect(find.textContaining('timed out'), findsNothing);

      await gesture.up();
      // The silence clip ends the session (no-match error or plain idle).
      // The batch POST to Google's endpoint can take up to ~45s of connect
      // + read timeouts before failing over, so allow a generous window.
      await h.pumpUntil(
        () => controller.state != VoiceInputState.listening,
        timeout: const Duration(seconds: 90),
      );
      debugPrint('[ptt-hold] after release state=${controller.state}');
      expect(find.textContaining('timed out'), findsNothing);
      expect(h.errors, isEmpty);
    },
  );
}
