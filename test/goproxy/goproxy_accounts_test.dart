import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/accounts_page.dart';
import 'package:codeview/goproxy/ui/goproxy_format.dart';

import 'fake_goproxy.dart';

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;

  setUp(() async {
    fake = FakeGoProxy();
    fake.answers.addAll({
      'GET /api/state': (_) => {
        'version': '1.1.0',
        'routing': {
          'order': ['a1', 'a2', 'a3'],
        },
        'accounts': [
          for (final (id, name) in [
            ('a1', 'Alpha'),
            ('a2', 'Beta'),
            ('a3', 'Gamma'),
          ])
            {'id': id, 'name': name, 'enabled': true, 'key': 'sk-test-$id'},
        ],
      },
      'GET /api/users': (_) => {
        'users': [
          {
            'id': 'u1',
            'name': 'phone',
            'enabled': true,
            'monthlyBudget': 20,
            'rpm': 5,
            'tpm': 1000,
          },
        ],
      },
      'PATCH /api/users/u1': (_) => {},
      'POST /api/users': (_) => {'token': 'tok_test'},
      'PUT /api/accounts': (_) => {},
      'POST /api/groups': (_) => {},
    });
    gp = await fakeController(fake);
  });

  test('amounts: a decimal comma is one, a thousands comma is no number', () {
    expect(readAmount('10.50'), 10.5);
    expect(readAmount(' 10,50 '), 10.5);
    expect(readAmount('10,5'), 10.5);
    expect(readAmount('25'), 25);
    expect(readAmount('0'), 0);
    for (final bad in [
      '',
      ' ',
      '1,000',
      '1,000.50',
      '60k',
      '-5',
      'NaN',
      'Infinity',
      '1e3',
    ]) {
      expect(readAmount(bad), isNull, reason: '"$bad"');
    }
    expect(readCount('60'), 60);
    for (final bad in ['', '60k', '1,000', '1.5', '-1', '0x10']) {
      expect(readCount(bad), isNull, reason: '"$bad"');
    }
  });

  group('users', () {
    Future<void> menu(WidgetTester tester, String item) async {
      await tester.tap(find.byKey(const Key('goproxy-user-menu-u1')));
      await settle(tester);
      await tester.tap(find.text(item));
      await settle(tester);
    }

    Future<void> answer(WidgetTester tester, String text) async {
      await tester.enterText(find.byKey(const Key('gp-prompt-field')), text);
      await tester.tap(find.byKey(const Key('gp-prompt-ok')));
      await settle(tester);
    }

    testWidgets('a budget that is no number is not "no limit"', (tester) async {
      await pumpOnPhone(tester, UsersPane(controller: gp));
      await menu(tester, 'Budget…');
      for (final bad in ['', '60k', '1,000']) {
        await answer(tester, bad);
        expect(fake.writes, isEmpty, reason: '"$bad"');
        expect(find.textContaining('Enter a number'), findsOneWidget);
      }
      final field = tester.widget<TextField>(
        find.byKey(const Key('gp-prompt-field')),
      );
      expect(
        field.keyboardType,
        const TextInputType.numberWithOptions(decimal: true),
      );
      await answer(tester, '10,50');
      expect(fake.writes, ['PATCH /api/users/u1 {"monthlyBudget":10.5}']);
    });

    testWidgets('limits that are no numbers are not "no limit"', (
      tester,
    ) async {
      await pumpOnPhone(tester, UsersPane(controller: gp));
      await menu(tester, 'Limits…');
      await answer(tester, '');
      expect(find.text('Requests per minute'), findsOneWidget);
      await answer(tester, '30');
      expect(find.text('Tokens per minute'), findsOneWidget);
      await answer(tester, '60k');
      expect(fake.writes, isEmpty);
      await answer(tester, '60000');
      expect(fake.writes, ['PATCH /api/users/u1 {"rpm":30,"tpm":60000}']);
    });

    testWidgets('a new user needs a readable budget', (tester) async {
      await pumpOnPhone(tester, UsersPane(controller: gp));
      await tester.tap(find.byKey(const Key('goproxy-add-user')));
      await settle(tester);
      await answer(tester, 'tablet');
      await answer(tester, 'ten');
      expect(fake.writes, isEmpty);
      await answer(tester, '10');
      expect(fake.writes, [
        'POST /api/users {"name":"tablet","monthlyBudget":10.0}',
      ]);
    });

    testWidgets('a token shown once stays until Done', (tester) async {
      await pumpOnPhone(tester, UsersPane(controller: gp));
      await tester.tap(find.byKey(const Key('goproxy-add-user')));
      await settle(tester);
      await answer(tester, 'tablet');
      await answer(tester, '0');
      expect(find.text('tok_test'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5)); // beside the dialog
      await settle(tester);
      expect(find.text('tok_test'), findsOneWidget);
      await tester.binding.handlePopRoute(); // Android's Back
      await settle(tester);
      expect(find.text('tok_test'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(find.text('tok_test'), findsNothing);
    });
  });

  testWidgets('a secret with a long note: the secret first, the rest scrolls', (
    tester,
  ) async {
    await pumpOnPhone(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showSecretOnce(
            context,
            title: 'Key',
            secret: 'gpm_test',
            note: 'Set it up\n' * 80,
          ),
          child: const Text('show'),
        ),
      ),
    );
    await tester.tap(find.text('show'));
    await settle(tester);
    expect(tester.takeException(), isNull); // no overflow
    expect(find.text('gpm_test').hitTestable(), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('gpm_test')).dy,
      lessThan(tester.getTopLeft(find.textContaining('Set it up')).dy),
    );
  });

  testWidgets('Show key reads the key each time', (tester) async {
    var key = 'sk-test-1';
    fake.answers['GET /api/state'] = (_) => {
      'accounts': [
        {'id': 'a1', 'name': 'Alpha', 'enabled': true, 'key': key},
      ],
    };
    fake.answers['POST /api/auth/verify-password'] = (_) => {};
    await pumpOnPhone(tester, ProvidersPane(controller: gp));
    Future<void> show() async {
      await tester.tap(find.byKey(const Key('goproxy-account-menu-a1')));
      await settle(tester);
      await tester.tap(find.text('Show key'));
      await settle(tester);
    }

    await show();
    await typeAdminPassword(tester);
    expect(find.text('sk-test-1'), findsOneWidget);
    await tester.tap(find.text('Done'));
    await settle(tester);
    key = 'sk-test-2'; // changed meanwhile
    await show();
    expect(find.text('sk-test-2'), findsOneWidget);
  });

  group('one tap on Save sends once, and says that it runs', () {
    testWidgets('a group', (tester) async {
      final saving = Completer<Object?>();
      fake.answers['POST /api/groups'] = (_) => saving.future;
      await pumpOnPhone(tester, ProvidersPane(controller: gp));
      await tester.tap(find.byKey(const Key('goproxy-new-group')));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('goproxy-group-name')), 'G');
      await tester.tap(find.textContaining('Alpha ['));
      await tester.pump();
      final save = find.byKey(const Key('goproxy-group-save'));
      await tester.tap(save);
      await tester.pump();
      expect(
        find.descendant(
          of: save,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      await tester.tap(save, warnIfMissed: false);
      await tester.pump();
      expect(fake.writes, hasLength(1));
      saving.complete({});
      await settle(tester);
      expect(save, findsNothing);
    });

    testWidgets('a VPN, also when its dialog was closed meanwhile', (
      tester,
    ) async {
      final saving = Completer<Object?>();
      fake.answers['PUT /api/accounts'] = (_) => saving.future;
      await pumpOnPhone(tester, ProvidersPane(controller: gp));
      await tester.tap(find.byKey(const Key('goproxy-account-menu-a1')));
      await settle(tester);
      await tester.tap(find.text('VPN…'));
      await settle(tester);
      final save = find.widgetWithText(FilledButton, 'Save');
      await tester.tap(save);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(fake.writes, hasLength(1));
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 300));
      saving.completeError(const GoProxyException(400, 'bad profile'));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('no snapshot: the pane says why and tries again', (tester) async {
    fake.answers['GET /api/state'] = (_) =>
        throw const GoProxyException(0, 'Cannot reach GoProxy');
    await pumpOnPhone(tester, ProvidersPane(controller: gp));
    expect(find.text('Cannot reach GoProxy'), findsOneWidget);
    fake.answers['GET /api/state'] = (_) => {
      'accounts': [
        {'id': 'a1', 'name': 'Alpha', 'enabled': true},
      ],
    };
    await tester.tap(find.text('Try again'));
    await settle(tester);
    expect(find.text('Alpha'), findsOneWidget);
  });

  test('a user list without limits still reads', () {
    expect(GpUser.fromJson(const {'id': 'u'}).rpm, 0);
  });
}
