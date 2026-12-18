import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/server_webview.dart';

void main() {
  testWidgets('shows message and retry calls back', (tester) async {
    var retried = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: WebViewErrorView(onRetry: () => retried = true)),
      ),
    );

    expect(find.text('Failed to load page'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(retried, isTrue);
  });
}
