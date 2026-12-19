import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';

void main() {
  Future<GoProxyPassword?> prompt(
    WidgetTester tester, {
    bool untick = false,
  }) async {
    GoProxyPassword? answer;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              answer = await askGoProxyAdminPassword(
                context,
                username: 'admin',
                action: 'Open terminal',
              );
            },
            child: const Text('go'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Remember on this phone'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('goproxy-admin-password')),
      'Admin-Pass-1',
    );
    if (untick) {
      await tester.tap(
        find.byKey(const Key('goproxy-admin-password-remember')),
      );
      await tester.pump();
    }
    await tester.tap(find.byKey(const Key('goproxy-admin-password-ok')));
    await tester.pumpAndSettle();
    return answer;
  }

  testWidgets('remembers by default (asked once, reused after)', (
    tester,
  ) async {
    final answer = await prompt(tester);
    expect(answer?.value, 'Admin-Pass-1');
    expect(answer?.remember, isTrue);
  });

  testWidgets('unticked: used for this step only', (tester) async {
    final answer = await prompt(tester, untick: true);
    expect(answer?.value, 'Admin-Pass-1');
    expect(answer?.remember, isFalse);
  });
}
