import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/recent_dictations.dart';
import 'package:codeview/widgets/dictation_offer.dart';

void main() {
  const offer = DictationOffer(
    text: 'a long thought',
    message: 'Could not insert the recognized text.',
  );
  late List<String> inserted;

  Future<void> pumpOffer(WidgetTester tester, {bool reader = false}) async {
    inserted = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(accessibleNavigation: reader),
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showDictationOffer(
                    context,
                    offer,
                    onInsert: inserted.add,
                  ),
                  child: const Text('fail'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('fail'));
    await tester.pumpAndSettle();
  }

  testWidgets('says why, shows the text and inserts it', (tester) async {
    await pumpOffer(tester);
    expect(find.text(offer.message), findsOneWidget);
    expect(find.text(offer.text), findsOneWidget);
    await tester.tap(find.byKey(const Key('dictation-offer-insert')));
    await tester.pumpAndSettle();
    expect(inserted, [offer.text]);
    expect(find.text(offer.message), findsNothing);
  });

  testWidgets('copies the text', (tester) async {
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
    await pumpOffer(tester);
    await tester.tap(find.byKey(const Key('dictation-offer-copy')));
    await tester.pumpAndSettle();
    expect(copied, offer.text);
    expect(inserted, isEmpty);
    expect(find.text(offer.message), findsNothing);
  });

  testWidgets('goes away by itself, later with a screen reader', (
    tester,
  ) async {
    await pumpOffer(tester);
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpAndSettle();
    expect(find.text(offer.message), findsNothing);

    await pumpOffer(tester, reader: true);
    await tester.pump(const Duration(seconds: 13));
    await tester.pumpAndSettle();
    expect(find.text(offer.message), findsOneWidget);
  });
}
