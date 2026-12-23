import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/ai_sparkles.dart';

void main() {
  Widget host(Widget child) => MaterialApp(home: Scaffold(body: child));

  testWidgets('at rest: the sparkles icon, no animation', (tester) async {
    await tester.pumpWidget(host(const AiSparkles()));
    expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('"Remove animations": a plain icon also while thinking', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AiSparkles(animate: true),
        ),
      ),
    );
    expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('thinking: the sparkles animate until told to stop', (
    tester,
  ) async {
    await tester.pumpWidget(host(const AiSparkles(animate: true)));
    expect(find.byIcon(Icons.auto_awesome), findsOneWidget);
    expect(tester.hasRunningAnimations, isTrue);

    await tester.pumpWidget(host(const AiSparkles()));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });
}
