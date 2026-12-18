import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/debug_overlay.dart';

const _channel = MethodChannel('codeview/metrics');

void _mockMetrics(Map<String, Object?> data) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async => data);
}

void _mockFailure() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        _channel,
        (call) async => throw PlatformException(code: 'unavailable'),
      );
}

Widget _host() => const MaterialApp(
  home: Scaffold(
    body: Align(alignment: Alignment.topRight, child: DebugOverlay()),
  ),
);

void main() {
  testWidgets('renders CPU, system RAM and app RAM once metrics arrive', (
    tester,
  ) async {
    _mockMetrics({
      'cpuPercent': 12.4,
      'totalRamMb': 8192,
      'usedRamMb': 4300,
      'appRamMb': 312,
    });
    await tester.pumpWidget(_host());
    // First snapshot is still in flight -> nothing yet.
    expect(find.byType(DebugOverlay), findsOneWidget);
    expect(find.textContaining('CPU'), findsNothing);

    await tester.pump();
    expect(find.textContaining('CPU 12%'), findsOneWidget);
    expect(find.textContaining('RAM 4.2/8.0G'), findsOneWidget);
    expect(find.textContaining('App 312M'), findsOneWidget);

    // Dispose the tree so the periodic timer is cancelled.
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hides itself when the channel fails', (tester) async {
    _mockFailure();
    await tester.pumpWidget(_host());
    await tester.pump();
    expect(find.textContaining('CPU'), findsNothing);
    expect(find.byType(Container), findsNothing);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('out-of-range CPU values are clamped to 0-100%', (tester) async {
    // Regression: the overlay must never render e.g. "CPU 245%".
    _mockMetrics({
      'cpuPercent': 245.0,
      'totalRamMb': 8192,
      'usedRamMb': 4300,
      'appRamMb': 312,
    });
    await tester.pumpWidget(_host());
    await tester.pump();
    expect(find.textContaining('CPU 100%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());

    _mockMetrics({
      'cpuPercent': -12.0,
      'totalRamMb': 8192,
      'usedRamMb': 4300,
      'appRamMb': 312,
    });
    await tester.pumpWidget(_host());
    await tester.pump();
    expect(find.textContaining('CPU 0%'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
