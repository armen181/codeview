import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/screens/server_form_sheet.dart';

void main() {
  testWidgets('create: save returns trimmed Server, cancel returns null', (
    tester,
  ) async {
    Server? result;
    final marker = UniqueKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                key: marker,
                onPressed: () async {
                  result = await showServerFormSheet(context);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();
    expect(find.text('Add server'), findsOneWidget);

    // invalid url -> validation error, nothing pops
    await tester.enterText(find.byKey(serverNameFieldKey), 'Kimi');
    await tester.enterText(find.byKey(serverUrlFieldKey), 'not a url');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, isNull);
    expect(
      find.text('Enter a URL starting with http:// or https://'),
      findsOneWidget,
    );

    // valid input -> pops with Server
    await tester.enterText(
      find.byKey(serverUrlFieldKey),
      '  http://host:58627  ',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.name, 'Kimi');
    expect(result!.url, 'http://host:58627');
    expect(result!.token, isNull);
    expect(result!.password, isNull);

    // cancel path
    result = null;
    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('edit: prefills fields and keeps the id', (tester) async {
    Server? result;
    final marker = UniqueKey();
    final existing = Server(
      id: '42',
      name: 'Old',
      url: 'http://old:1',
      pcMode: true,
      temporary: true,
      zoomPortrait: 125,
      zoomLandscape: 90,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                key: marker,
                onPressed: () async {
                  result = await showServerFormSheet(
                    context,
                    existing: existing,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();
    expect(find.text('Edit server'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'Old'), findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'http://old:1'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.id, '42');
    expect(result!.name, 'Old');
    expect(result!.url, 'http://old:1');
    expect(result!.token, isNull);
    expect(result!.password, isNull);

    // Runtime flags are preserved by an edit (regression: saving used to
    // silently reset pcMode/temporary because the fresh Server omitted
    // them and the home screen replaced the record wholesale).
    expect(result!.pcMode, isTrue);
    expect(result!.temporary, isTrue);
    expect(result!.zoomPortrait, 125);
    expect(result!.zoomLandscape, 90);
  });

  testWidgets('opencode: password field saves, prefills and clears', (
    tester,
  ) async {
    Server? result;
    final marker = UniqueKey();
    final existing = Server(
      id: '7',
      name: 'OpenCode',
      url: 'http://host:4096',
      type: ServerType.opencode,
      password: 'Test-pass-12',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                key: marker,
                onPressed: () async {
                  result = await showServerFormSheet(
                    context,
                    existing: existing,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();

    // OpenCode type selected; only the password field is shown.
    expect(find.byKey(serverPasswordFieldKey), findsOneWidget);
    expect(find.byKey(serverTokenFieldKey), findsNothing);
    expect(
      tester
          .widget<TextFormField>(find.byKey(serverPasswordFieldKey))
          .controller!
          .text,
      'Test-pass-12',
    );

    // Change the password and save -> kept with the same id and type.
    await tester.enterText(find.byKey(serverPasswordFieldKey), 'new-pass');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(result!.id, '7');
    expect(result!.type, ServerType.opencode);
    expect(result!.password, 'new-pass');
    expect(result!.token, isNull);

    // Clearing the password -> null (no auto-login).
    result = null;
    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(serverPasswordFieldKey), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.password, isNull);
  });

  testWidgets('vscode: password field saves with vscode type', (tester) async {
    Server? result;
    final marker = UniqueKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                key: marker,
                onPressed: () async {
                  result = await showServerFormSheet(context);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();

    // Switch to VS Code -> password field (no token field).
    await tester.tap(find.text('VS Code'));
    await tester.pumpAndSettle();
    expect(find.byKey(serverPasswordFieldKey), findsOneWidget);
    expect(find.byKey(serverTokenFieldKey), findsNothing);

    await tester.enterText(find.byKey(serverNameFieldKey), 'VS Code');
    await tester.enterText(
      find.byKey(serverUrlFieldKey),
      'https://192.168.5.100:8080',
    );
    await tester.enterText(find.byKey(serverPasswordFieldKey), 'Test-pass-12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(result!.type, ServerType.vscode);
    expect(result!.name, 'VS Code');
    expect(result!.password, 'Test-pass-12');
    expect(result!.token, isNull);
  });

  testWidgets('kimi: token field instead of password', (tester) async {
    Server? result;
    final marker = UniqueKey();
    final existing = Server(
      id: '9',
      name: 'Kimi',
      url: 'http://host:58627',
      type: ServerType.kimi,
      token: 'tok-123',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                key: marker,
                onPressed: () async {
                  result = await showServerFormSheet(
                    context,
                    existing: existing,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();

    // Kimi type selected: token field shown, no password field.
    expect(find.byKey(serverTokenFieldKey), findsOneWidget);
    expect(find.byKey(serverPasswordFieldKey), findsNothing);
    expect(
      tester
          .widget<TextFormField>(find.byKey(serverTokenFieldKey))
          .controller!
          .text,
      'tok-123',
    );

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.type, ServerType.kimi);
    expect(result!.token, 'tok-123');
    expect(result!.password, isNull);
  });

  testWidgets('type selector switches between token and password fields', (
    tester,
  ) async {
    Server? result;
    final marker = UniqueKey();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                key: marker,
                onPressed: () async {
                  result = await showServerFormSheet(context);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();

    // Default is opencode -> password field.
    expect(find.byKey(serverPasswordFieldKey), findsOneWidget);
    expect(find.byKey(serverTokenFieldKey), findsNothing);

    // Switch to Kimi -> token field.
    await tester.tap(find.text('Kimi'));
    await tester.pumpAndSettle();
    expect(find.byKey(serverTokenFieldKey), findsOneWidget);
    expect(find.byKey(serverPasswordFieldKey), findsNothing);

    await tester.enterText(find.byKey(serverNameFieldKey), 'Kimi');
    await tester.enterText(find.byKey(serverUrlFieldKey), 'http://h:58627');
    await tester.enterText(find.byKey(serverTokenFieldKey), 'tok-abc');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(result!.type, ServerType.kimi);
    expect(result!.token, 'tok-abc');
    expect(result!.password, isNull);
  });
}
