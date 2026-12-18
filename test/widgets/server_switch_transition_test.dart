import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/server_switch_transition.dart';

void main() {
  // Translation X of a Transform.translate is in storage[12].
  double translateX(WidgetTester tester, int index) => tester
      .widgetList<Transform>(find.byType(Transform))
      .toList()[index]
      .transform
      .storage[12];

  testWidgets('slide moves the current screen out and the target in', (
    tester,
  ) async {
    const width = 800.0; // default test surface width
    await tester.pumpWidget(
      const SizedBox(
        width: width,
        height: 600,
        child: MaterialApp(
          home: Scaffold(
            body: ServerSwitchTransition(
              currentSnapshot: null,
              targetSnapshot: null,
              progress: 0,
            ),
          ),
        ),
      ),
    );
    // At progress 0: current at its place, target waiting off to the side.
    expect(translateX(tester, 0), closeTo(0, 0.001));
    expect(translateX(tester, 1), closeTo(width, 0.001));

    await tester.pumpWidget(
      const SizedBox(
        width: width,
        height: 600,
        child: MaterialApp(
          home: Scaffold(
            body: ServerSwitchTransition(
              currentSnapshot: null,
              targetSnapshot: null,
              progress: 1,
            ),
          ),
        ),
      ),
    );
    // At progress 1: current slid out, target in place.
    expect(translateX(tester, 0), closeTo(-width, 0.001));
    expect(translateX(tester, 1), closeTo(0, 0.001));

    await tester.pumpWidget(
      const SizedBox(
        width: width,
        height: 600,
        child: MaterialApp(
          home: Scaffold(
            body: ServerSwitchTransition(
              currentSnapshot: null,
              targetSnapshot: null,
              progress: 0.5,
              direction: -1, // previous: target comes from the left
            ),
          ),
        ),
      ),
    );
    // Mid-way: current halfway out to the right, target halfway in from
    // the left (direction -1).
    expect(translateX(tester, 0), closeTo(width * 0.5, 0.001));
    expect(translateX(tester, 1), closeTo(-width * 0.5, 0.001));
  });

  testWidgets('failed servers render the error face instead of a capture', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ServerSwitchTransition(
            currentSnapshot: null,
            targetSnapshot: null,
            currentFailed: true,
            targetFailed: true,
            progress: 0.5,
          ),
        ),
      ),
    );
    expect(find.text('Failed to load page'), findsNWidgets(2));
  });

  testWidgets('pending current face is transparent (live page shows through) '
      'while the pending target face gets a placeholder', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ServerSwitchTransition(
            currentSnapshot: null,
            targetSnapshot: null,
            progress: 0.2,
          ),
        ),
      ),
    );
    // Current: transparent 'live' face; target: opaque 'waiting' face.
    expect(find.byKey(const ValueKey('live')), findsOneWidget);
    expect(find.byKey(const ValueKey('waiting')), findsOneWidget);
  });

  testWidgets('currentSlideBase anchors the current face slide', (
    tester,
  ) async {
    Widget build(double progress) => SizedBox(
      width: 800,
      height: 600,
      child: MaterialApp(
        home: Scaffold(
          body: ServerSwitchTransition(
            currentSnapshot: null,
            targetSnapshot: null,
            progress: progress,
            currentSlideBase: 0.5,
          ),
        ),
      ),
    );

    double firstTranslateX() => tester
        .widgetList<Transform>(find.byType(Transform))
        .toList()[0]
        .transform
        .storage[12];

    // At the capture moment (progress == base) the current face is still
    // at its live position.
    await tester.pumpWidget(build(0.5));
    expect(firstTranslateX(), closeTo(0, 0.001));

    // Full progress slides the current face fully out.
    await tester.pumpWidget(build(1.0));
    expect(firstTranslateX(), closeTo(-800, 0.001));
  });
}
