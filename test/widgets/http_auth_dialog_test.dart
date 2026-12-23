import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/http_auth_dialog.dart';

void main() {
  testWidgets('shows host and returns credentials on Sign in', (tester) async {
    HttpAuthCredentials? result;
    final marker = UniqueKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: marker,
              onPressed: () async {
                result = await showHttpAuthDialog(
                  context,
                  host: '192.168.5.138:4096',
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();

    expect(find.text('Sign in to 192.168.5.138:4096'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).at(0), 'opencode');
    await tester.enterText(find.byType(TextFormField).at(1), 'Test-pass-12');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.username, 'opencode');
    expect(result!.password, 'Test-pass-12');
  });

  testWidgets('empty fields are rejected, cancel returns null', (tester) async {
    HttpAuthCredentials? result;
    final marker = UniqueKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: marker,
              onPressed: () async {
                result = await showHttpAuthDialog(context, host: 'host:1');
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();

    // Empty fields -> validation errors, dialog stays open.
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.text('Enter a username'), findsOneWidget);
    expect(find.text('Enter a password'), findsOneWidget);

    // Cancel -> null.
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(find.text('Sign in to host:1'), findsNothing);
  });

  testWidgets('defaultUsername pre-fills the username field', (tester) async {
    HttpAuthCredentials? result;
    final marker = UniqueKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: marker,
              onPressed: () async {
                result = await showHttpAuthDialog(
                  context,
                  host: '192.168.5.138:4096',
                  defaultUsername: 'opencode',
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();

    // Username is already filled with 'opencode'; only the password needs
    // typing.
    await tester.enterText(find.byType(TextFormField).at(1), 'Test-pass-12');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result!.username, 'opencode');
    expect(result!.password, 'Test-pass-12');
  });

  testWidgets('with the user name known, typing starts in the password; the '
      'dialog scrolls when the keyboard leaves little room', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 260); // landscape + keyboard
    addTearDown(tester.view.reset);
    HttpAuthCredentials? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showHttpAuthDialog(
              context,
              host: 'pc:1',
              defaultUsername: 'opencode',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.testTextInput.enterText('pw-test');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(result, (username: 'opencode', password: 'pw-test'));
  });
}
