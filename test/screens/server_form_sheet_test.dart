import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/screens/server_form_sheet.dart';

void main() {
  testWidgets('create: save returns trimmed Server, cancel returns null', (
    tester,
  ) async {
    ServerFormResult? result;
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
    await tester.enterText(find.byKey(serverNameFieldKey), 'OpenCode');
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
      '  http://host:4096  ',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.server.name, 'OpenCode');
    expect(result!.server.url, 'http://host:4096');
    expect(result!.server.password, isNull);

    // cancel path
    result = null;
    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });

  testWidgets('edit: prefills fields and keeps the id', (tester) async {
    ServerFormResult? result;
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
    expect(result!.server.id, '42');
    expect(result!.server.name, 'Old');
    expect(result!.server.url, 'http://old:1');
    expect(result!.server.password, isNull);

    // Runtime flags are preserved by an edit (regression: saving used to
    // silently reset pcMode/temporary because the fresh Server omitted
    // them and the home screen replaced the record wholesale).
    expect(result!.server.pcMode, isTrue);
    expect(result!.server.temporary, isTrue);
    expect(result!.server.zoomPortrait, 125);
    expect(result!.server.zoomLandscape, 90);
  });

  testWidgets('opencode: password field saves, prefills and clears', (
    tester,
  ) async {
    ServerFormResult? result;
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

    expect(result!.server.id, '7');
    expect(result!.server.type, ServerType.opencode);
    expect(result!.server.password, 'new-pass');

    // Clearing the password -> null (no auto-login).
    result = null;
    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(serverPasswordFieldKey), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.server.password, isNull);
  });

  testWidgets('vscode: password field saves with vscode type', (tester) async {
    ServerFormResult? result;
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

    // Switch to VS Code -> password field.
    await tester.tap(find.text('VS Code'));
    await tester.pumpAndSettle();
    expect(find.byKey(serverPasswordFieldKey), findsOneWidget);

    await tester.enterText(find.byKey(serverNameFieldKey), 'VS Code');
    await tester.enterText(
      find.byKey(serverUrlFieldKey),
      'https://192.168.5.100:8080',
    );
    await tester.enterText(find.byKey(serverPasswordFieldKey), 'Test-pass-12');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(result!.server.type, ServerType.vscode);
    expect(result!.server.name, 'VS Code');
    expect(result!.server.password, 'Test-pass-12');
  });

  Future<void> openForm(
    WidgetTester tester,
    void Function(ServerFormResult?) onResult, {
    Server? existing,
  }) async {
    final marker = UniqueKey();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                key: marker,
                onPressed: () async => onResult(
                  await showServerFormSheet(context, existing: existing),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(marker));
    await tester.pumpAndSettle();
  }

  testWidgets('no Kimi choice', (tester) async {
    await openForm(tester, (_) {});
    expect(find.text('Kimi'), findsNothing);
    expect(find.text('DSH'), findsOneWidget);
  });

  testWidgets(
    'DSH with a pasted login link saves the clean address and returns the link',
    (tester) async {
      ServerFormResult? result;
      await openForm(tester, (r) => result = r);
      await tester.tap(find.text('DSH'));
      await tester.pumpAndSettle();
      // DSH has no password.
      expect(find.byKey(serverPasswordFieldKey), findsNothing);
      await tester.enterText(find.byKey(serverNameFieldKey), 'DSH');
      await tester.enterText(
        find.byKey(serverUrlFieldKey),
        'http://192.0.2.5:3080/?token=abc',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(result!.server.type, ServerType.dsh);
      expect(result!.server.url, 'http://192.0.2.5:3080/');
      expect(result!.server.password, isNull);
      expect(result!.signInLink.toString(), contains('token=abc'));
    },
  );

  testWidgets('DSH with a plain address has no sign-in link', (tester) async {
    ServerFormResult? result;
    await openForm(tester, (r) => result = r);
    await tester.tap(find.text('DSH'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(serverNameFieldKey), 'DSH');
    await tester.enterText(
      find.byKey(serverUrlFieldKey),
      'http://192.0.2.5:3080/',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(result!.server.url, 'http://192.0.2.5:3080/');
    expect(result!.signInLink, isNull);
  });
}
