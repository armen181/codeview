import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/screens/server_form_sheet.dart';

/// What the server form accepts and what it makes of it.
void main() {
  ServerFormResult? result;

  Future<void> open(WidgetTester tester, {Server? existing}) async {
    result = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await showServerFormSheet(context, existing: existing),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
  }

  Future<void> address(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(serverUrlFieldKey), text);
    await tester.pumpAndSettle();
  }

  ServerType type(WidgetTester tester) => tester
      .widget<SegmentedButton<ServerType>>(
        find.byType(SegmentedButton<ServerType>),
      )
      .selected
      .single;

  testWidgets('an address without http:// is enough, and names the server', (
    tester,
  ) async {
    await open(tester);
    await address(tester, ' 192.168.1.10:4096 ');
    await save(tester);
    expect(result?.server.url, 'http://192.168.1.10:4096');
    expect(result?.server.name, '192.168.1.10');
  });

  testWidgets('a given name wins', (tester) async {
    await open(tester);
    await address(tester, 'https://pc.lan/code');
    await tester.enterText(find.byKey(serverNameFieldKey), ' Work ');
    await save(tester);
    expect(result?.server.name, 'Work');
    expect(result?.server.url, 'https://pc.lan/code');
  });

  testWidgets('says what is wrong with an address, and goes on once it is '
      'right', (tester) async {
    await open(tester);
    for (final (text, message) in [
      ('', 'Enter the address'),
      ('http://', 'not an address'),
      ('pc:99999', 'not an address'),
      ('mailto:a@b', 'not an address'),
      ('hello world', 'not an address'),
    ]) {
      await address(tester, text);
      await save(tester);
      expect(find.textContaining(message), findsOneWidget, reason: text);
      expect(result, isNull);
    }
    await address(tester, 'pc:80');
    expect(find.textContaining('not an address'), findsNothing);
  });

  testWidgets("DSH's login link makes it a DSH server; its token is never "
      'kept, whatever type is chosen', (tester) async {
    await open(tester);
    await address(tester, 'http://192.168.1.10:3080/?token=t-1');
    expect(type(tester), ServerType.dsh);
    await save(tester);
    expect(result?.server.type, ServerType.dsh);
    expect(result?.server.url, 'http://192.168.1.10:3080/');
    expect('${result?.signInLink}', contains('token=t-1'));

    await open(tester);
    await address(tester, 'http://192.168.1.10:3080/?token=t-1');
    await tester.tap(find.text('VS Code'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(result?.server.url, isNot(contains('t-1')));
    expect(result?.server.type, ServerType.dsh);
  });

  testWidgets('the keyboard leads through the form and saves', (tester) async {
    await open(tester);
    await address(tester, 'pc:1');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('My PC');
    await tester.testTextInput.receiveAction(TextInputAction.next);
    await tester.pumpAndSettle();
    tester.testTextInput.enterText('pw-test');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(result?.server.name, 'My PC');
    expect(result?.server.password, 'pw-test');
  });
}
