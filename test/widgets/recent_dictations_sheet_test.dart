import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/recent_dictations.dart';
import 'package:codeview/widgets/recent_dictations_sheet.dart';

void main() {
  late RecentDictations recent;
  late List<String> inserted;

  setUp(() {
    recent = RecentDictations(now: () => DateTime(2026, 1, 2, 15, 4));
    inserted = [];
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showRecentDictations(
                context,
                recent: recent,
                onInsert: inserted.add,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('nothing yet', (tester) async {
    await open(tester);
    expect(find.text('Nothing dictated yet.'), findsOneWidget);
    expect(find.byKey(const Key('recent-dictations-clear')), findsNothing);
  });

  testWidgets('newest first; Insert closes the sheet and hands it over', (
    tester,
  ) async {
    recent
      ..add('first')
      ..add('second');
    await open(tester);
    expect(
      tester.getTopLeft(find.text('second')).dy,
      lessThan(tester.getTopLeft(find.text('first')).dy),
    );
    expect(find.text('3:04 PM'), findsNWidgets(2));
    await tester.tap(find.byTooltip('Insert').last);
    await tester.pumpAndSettle();
    expect(inserted, ['first']);
    expect(find.text('Recent dictations'), findsNothing);
  });

  testWidgets('Copy keeps the sheet open and says so; Clear empties it', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    recent.add('first');
    await open(tester);
    await tester.tap(find.byTooltip('Copy'));
    await tester.pumpAndSettle();
    expect(copied, 'first');
    expect(find.byTooltip('Copied'), findsOneWidget);
    // A dictation that arrives while the sheet is open.
    recent.add('second');
    await tester.pump();
    expect(find.text('second'), findsOneWidget);

    await tester.tap(find.byKey(const Key('recent-dictations-clear')));
    await tester.pumpAndSettle();
    expect(find.text('Nothing dictated yet.'), findsOneWidget);
    expect(recent.entries, isEmpty);
    expect(inserted, isEmpty);
  });

  testWidgets('ten long texts scroll on a low screen', (tester) async {
    tester.view
      ..physicalSize = const Size(700, 320)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (var i = 0; i < 10; i++) {
      recent.add(List.filled(40, 'word$i').join(' '));
    }
    await open(tester);
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(find.textContaining('word0'), findsOneWidget);
  });
}
