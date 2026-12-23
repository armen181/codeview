import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/server_switch_controller.dart';
import 'package:codeview/widgets/server_switch_transition.dart';

/// A 1x1 picture.
final Uint8List _pixel = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

void main() {
  const width = 800.0; // the default test surface

  late String active;
  late int taps;

  Future<ServerSwitchController> show(WidgetTester tester) async {
    active = 'a';
    taps = 0;
    final c = ServerSwitchController(
      vsync: tester,
      ids: () => ['a', 'b', 'c'],
      activeId: () => active,
      onCommit: (id) => active = id,
      capture: (_) async => _pixel,
    );
    addTearDown(c.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(onTap: () => taps++),
            ServerSwitchTransition(
              controller: c,
              nameOf: (id) => 'Page $id',
              iconOf: (_) => const Icon(Icons.public),
            ),
          ],
        ),
      ),
    );
    return c;
  }

  double leftOf(WidgetTester tester, Finder f) => tester.getTopLeft(f).dx;

  final nextPage = find.byKey(const Key('switch-page'));

  testWidgets('the next page follows the finger from its side', (tester) async {
    final c = await show(tester);
    expect(find.byKey(const Key('switch-shade')), findsNothing);

    c.dragStart(0);
    c.dragUpdate(-200, width);
    await tester.pump();
    expect(find.text('Page b'), findsOneWidget);
    expect(leftOf(tester, nextPage), closeTo(600, 0.5));

    c.dragUpdate(400, width); // now 200 to the right
    await tester.pump();
    expect(find.text('Page c'), findsOneWidget);
    expect(leftOf(tester, nextPage), closeTo(-600, 0.5));
    c.dragCancel();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('switch-shade')), findsNothing);
  });

  testWidgets('touches reach the page below', (tester) async {
    final c = await show(tester);
    c.dragStart(0);
    c.dragUpdate(-400, width);
    await tester.pump();
    await tester.tapAt(const Offset(700, 300));
    expect(taps, 1);
    c.dragCancel();
    await tester.pumpAndSettle();
  });

  testWidgets('a page seen before slides in as its picture, then fades into '
      'the live page', (tester) async {
    final c = await show(tester);
    c.photographSoon('b');
    await tester.pump(const Duration(seconds: 1));
    c.dragStart(0);
    c.dragUpdate(-400, width);
    await tester.pump();
    expect(find.byKey(const Key('switch-picture')), findsOneWidget);
    expect(find.text('Page b'), findsNothing);

    c.dragEnd(0);
    // Until the page is in place the picture is opaque …
    double opacity() => tester.widget<Opacity>(find.byType(Opacity)).opacity;
    await tester.pump();
    while (active == 'a') {
      expect(opacity(), 1);
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(leftOf(tester, nextPage), closeTo(0, 0.5));
    // … then it gives way.
    await tester.pump(const Duration(milliseconds: 90));
    expect(opacity(), inExclusiveRange(0, 1));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('switch-picture')), findsNothing);
    await tester.pump(const Duration(seconds: 1));
  });
}
