import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

import 'package:codeview/models/server.dart';

import 'harness.dart';
import 'steps/webview_steps.dart';

/// Measures how smooth switching pages is: ten swipes over three real pages,
/// the time each frame took on Flutter's two threads. Standalone, and only a
/// profile build says something (AGENTS.md, "Frame times").
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'frame times while switching pages',
    timeout: const Timeout(Duration(minutes: 5)),
    (tester) async {
      final h = await DeviceHarness.boot(
        tester,
        seedServers: (base) => [
          for (final page in ['page', 'page2', 'backtest'])
            Server(id: page, name: page, url: '${base.resolve('/$page')}'),
        ],
      );
      addTearDown(h.dispose);
      for (final page in ['/page', '/page2', '/backtest']) {
        await waitForServerHit(h, h.mock, page);
      }
      await Future<void>.delayed(const Duration(seconds: 5));

      final timings = <FrameTiming>[];
      void collect(List<FrameTiming> more) => timings.addAll(more);
      final size = tester.view.physicalSize / tester.view.devicePixelRatio;
      var waits = Duration.zero;
      for (var i = 0; i < 10; i++) {
        binding.addTimingsCallback(collect);
        final from = Offset(size.width * 0.8, size.height * 0.93);
        final watch = Stopwatch()..start();
        final finger = await tester.startGesture(from);
        for (var step = 0; step < 24; step++) {
          await finger.moveBy(Offset(-size.width * 0.6 / 24, 0));
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        waits += watch.elapsed;
        await finger.up();
        await Future<void>.delayed(const Duration(milliseconds: 900));
        binding.removeTimingsCallback(collect);
        // A moment between two swipes, as people have.
        await Future<void>.delayed(const Duration(milliseconds: 1500));
      }

      double ms(Duration d) => d.inMicroseconds / 1000;
      Map<String, Object> summary(Duration Function(FrameTiming t) of) {
        final all = [for (final t in timings) ms(of(t))]..sort();
        double at(double share) => all[(all.length * share).floor()];
        return {
          'p50': at(0.5),
          'p90': at(0.9),
          'p99': at(0.99),
          'worst': all.last,
          'over 8.3 ms': all.where((t) => t > 8.3).length,
          'over 16.7 ms': all.where((t) => t > 16.7).length,
        };
      }

      final build = summary((t) => t.buildDuration);
      final raster = summary((t) => t.rasterDuration);
      debugPrint(
        '[frames] ${kProfileMode ? 'profile' : 'NOT A PROFILE BUILD'} '
        'frames=${timings.length} drag=${waits.inMilliseconds ~/ 10}ms',
      );
      debugPrint('[frames] ui     $build');
      debugPrint('[frames] raster $raster');
      binding.reportData = {'ui': build, 'raster': raster};
      expect(timings, isNotEmpty);
    },
  );
}
