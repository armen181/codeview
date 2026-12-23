import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/server_switch_controller.dart';

/// The rules of switching between server pages: how far, how fast, and what
/// happens when the next touch comes early or the list changes meanwhile.
void main() {
  late List<String> ids;
  late String active;
  late List<String> commits;
  late List<String> captures;
  late Completer<Uint8List?> capture;

  const width = 400.0;

  ServerSwitchController make(WidgetTester tester) {
    ids = ['a', 'b', 'c'];
    active = 'a';
    commits = [];
    captures = [];
    capture = Completer();
    final c = ServerSwitchController(
      vsync: tester,
      ids: () => ids,
      activeId: () => active,
      onCommit: (id) {
        commits.add(id);
        active = id;
      },
      capture: (id) {
        captures.add(id);
        return capture.future;
      },
    )..commitFraction = 0.3;
    addTearDown(c.dispose);
    return c;
  }

  void drag(ServerSwitchController c, double dx) {
    c.dragStart(0);
    c.dragUpdate(dx, width);
  }

  /// The picture of the page that was left is due after the switch.
  void switchTest(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (tester) async {
        await body(tester);
        await tester.pump(const Duration(seconds: 3));
      });

  switchTest('a slow drag past the set distance goes to the next page', (
    tester,
  ) async {
    final c = make(tester);
    drag(c, -0.35 * width);
    expect(c.targetId, 'b');
    expect(c.progress.value, closeTo(0.35, 0.001));
    c.dragEnd(0);
    await tester.pumpAndSettle();
    expect(commits, ['b']);
    expect(c.visible, isFalse);
  });

  switchTest('a slow drag short of it goes back', (tester) async {
    final c = make(tester);
    drag(c, -0.25 * width);
    c.dragEnd(-300);
    await tester.pumpAndSettle();
    expect(commits, isEmpty);
    expect(c.visible, isFalse);
  });

  switchTest('a short fast flick switches, in both directions', (tester) async {
    final c = make(tester);
    drag(c, -0.1 * width);
    c.dragEnd(-900);
    await tester.pumpAndSettle();
    expect(commits, ['b']);

    drag(c, 0.1 * width);
    c.dragEnd(900);
    await tester.pumpAndSettle();
    expect(commits, ['b', 'a']);
  });

  switchTest('a flick back cancels, however far the page was', (tester) async {
    final c = make(tester);
    drag(c, -0.6 * width);
    c.dragEnd(900);
    await tester.pumpAndSettle();
    expect(commits, isEmpty);
  });

  switchTest('turning around during the drag shows the other neighbour', (
    tester,
  ) async {
    final c = make(tester);
    drag(c, -100);
    expect(c.targetId, 'b');
    expect(c.direction, 1);
    c.dragUpdate(200, width);
    expect(c.targetId, 'c');
    expect(c.direction, -1);
    c.dragCancel();
    await tester.pumpAndSettle();
    expect(commits, isEmpty);
  });

  switchTest('the finger of a second touch does not move a page that is '
      'settling', (tester) async {
    final c = make(tester);
    drag(c, -0.5 * width);
    c.dragEnd(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final at = c.progress.value;
    c.dragUpdate(300, width); // moves of a touch that did not start a drag
    expect(c.progress.value, at);
    await tester.pumpAndSettle();
    expect(commits, ['b']);
  });

  switchTest('swiping again at once goes on from the new page', (tester) async {
    final c = make(tester);
    drag(c, -0.5 * width);
    c.dragEnd(-900);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20)); // still moving

    drag(c, -0.5 * width);
    expect(commits, ['b']);
    expect(c.targetId, 'c');
    c.dragEnd(-900);
    await tester.pumpAndSettle();
    expect(commits, ['b', 'c']);
  });

  switchTest('the target was deleted meanwhile: nothing is switched', (
    tester,
  ) async {
    final c = make(tester);
    drag(c, -0.5 * width);
    ids = ['a', 'c'];
    c.dragEnd(0);
    await tester.pumpAndSettle();
    expect(commits, isEmpty);
    expect(c.visible, isFalse);
  });

  switchTest('one page only: nothing to switch to', (tester) async {
    final c = make(tester);
    ids = ['a'];
    drag(c, -300);
    expect(c.visible, isFalse);
    c.dragEnd(-900);
    await tester.pumpAndSettle();
    expect(commits, isEmpty);
  });

  switchTest('a tap in the list slides to that page', (tester) async {
    final c = make(tester);
    c.switchTo('c');
    expect(c.direction, 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(c.progress.value, inExclusiveRange(0, 1));
    expect(commits, isEmpty);
    await tester.pumpAndSettle();
    expect(commits, ['c']);

    c.switchTo('c'); // the active one
    c.switchTo('gone');
    await tester.pumpAndSettle();
    expect(commits, ['c']);
  });

  switchTest('without animations the page changes at once', (tester) async {
    final c = make(tester);
    c.switchTo('b', animate: false);
    expect(commits, ['b']);
    expect(c.visible, isFalse);
  });

  switchTest('pages are photographed when nothing moves, never during a '
      'drag', (tester) async {
    final c = make(tester);
    drag(c, -0.5 * width);
    c.dragEnd(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(captures, isEmpty);
    await tester.pumpAndSettle();
    expect(captures, isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(captures, ['a'], reason: 'the page that was left');

    // Its picture shows when it is swiped to the next time.
    capture.complete(Uint8List.fromList([1]));
    await tester.pump();
    drag(c, 0.1 * width);
    expect(c.targetId, 'a');
    expect(c.look, isNotNull);
    c.dragCancel();
    await tester.pumpAndSettle();
    c.forget('a');
    drag(c, 0.1 * width);
    expect(c.look, isNull);
    c.dragCancel();
    await tester.pumpAndSettle();
  });

  switchTest('a drag that starts before the picture was due waits it out', (
    tester,
  ) async {
    final c = make(tester);
    c.photographSoon('b');
    await tester.pump(const Duration(milliseconds: 300));
    drag(c, -50);
    await tester.pump(const Duration(seconds: 3));
    expect(captures, isEmpty);
    c.dragCancel();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(captures, ['b']);
  });

  switchTest('no picture while a finger is on the screen, and not right '
      'after', (tester) async {
    final c = make(tester);
    c.photographSoon('b');
    c.touchDown();
    await tester.pump(const Duration(seconds: 5));
    expect(captures, isEmpty);
    c.touchUp();
    await tester.pump(const Duration(milliseconds: 500));
    expect(captures, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    expect(captures, ['b']);
  });
}
