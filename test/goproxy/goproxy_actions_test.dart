import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/accounts_page.dart';
import 'package:codeview/goproxy/ui/goproxy_long_text.dart';
import 'package:codeview/goproxy/ui/goproxy_settings_tab.dart';
import 'package:codeview/goproxy/ui/models_page.dart';
import 'package:codeview/goproxy/ui/overview_tab.dart';
import 'package:codeview/goproxy/ui/requests_page.dart';
import 'package:codeview/goproxy/ui/routing_page.dart';
import 'package:codeview/goproxy/ui/sessions_tab.dart';
import 'package:codeview/goproxy/ui/settings_page.dart';

import 'fake_goproxy.dart';

const _down = GoProxyException(0, 'GoProxy is away');

Map<String, Object?> _catalog(List<Map<String, Object?>> models) => {
  'days': 30,
  'families': [
    {'name': 'All', 'requests': 1, 'models': models},
  ],
};

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;

  /// What the fake GoProxy has now; a PUT changes it.
  late List<String> order;
  late List<Object?> rules;
  late String preferred;
  late Map<String, Object?> settings;

  setUp(() async {
    order = ['a1', 'a2', 'a3'];
    rules = [
      {
        'model': 'kimi-k3',
        'chain': ['a1'],
        'useOthers': false,
      },
    ];
    preferred = '';
    settings = {'quotaWaitHours': 12, 'switchThreshold': 0.8};
    fake = FakeGoProxy();
    fake.answers.addAll({
      'GET /api/state': (_) => {
        'version': '1.1.0',
        'settings': settings,
        'routing': {'order': order, 'rules': rules, 'preferred': preferred},
        'accounts': [
          for (final (id, name) in const [
            ('a1', 'Alpha'),
            ('a2', 'Beta'),
            ('a3', 'Gamma'),
          ])
            {'id': id, 'name': name, 'enabled': true, 'state': 'ok'},
        ],
      },
      'PUT /api/accounts/order': (body) {
        order = (body['order']! as List).cast<String>();
        return null;
      },
      'PUT /api/routing': (body) {
        rules = body['rules']! as List<Object?>;
        preferred = body['preferred']! as String;
        return null;
      },
    });
    gp = await fakeController(fake);
    await gp.refresh();
  });

  group('two quick taps', () {
    /// Holds each change back until it is let go.
    Completer<void> slow() {
      final gate = Completer<void>();
      final change = fake.answers['PUT /api/accounts/order']!;
      fake.answers['PUT /api/accounts/order'] = (body) async {
        await gate.future;
        return change(body);
      };
      return gate;
    }

    testWidgets('on an arrow of "My order" save once', (tester) async {
      final gate = slow();
      await pumpOnPhone(tester, RoutingPage(controller: gp), wait: false);
      await pumpFrames(tester);
      final down = find.byKey(const Key('goproxy-order-down-a1'));
      await tester.ensureVisible(down);
      await pumpFrames(tester);
      await tester.tap(down);
      await tester.pump();
      expect(tester.widget<IconButton>(down).onPressed, isNull);
      await tester.tap(down);
      await tester.pump();
      expect(fake.writes, hasLength(1));
      gate.complete();
      await pumpFrames(tester);
      expect(order, ['a2', 'a1', 'a3']);
      expect(tester.widget<IconButton>(down).onPressed, isNotNull);
      await tester.tap(down);
      await pumpFrames(tester);
      expect(order, ['a2', 'a3', 'a1']);
    });

    testWidgets('in the accounts list both count', (tester) async {
      final gate = slow();
      await pumpOnPhone(tester, ProvidersPane(controller: gp));
      Future<void> move(String id, String how) async {
        await tester.tap(find.byKey(Key('goproxy-account-menu-$id')));
        await pumpFrames(tester);
        await tester.tap(find.text(how));
        await pumpFrames(tester, 5);
      }

      await move('a1', 'Move down');
      await move('a1', 'Move down');
      gate.complete();
      await settle(tester);
      expect(order, ['a2', 'a3', 'a1']);
    });
  });

  testWidgets('an exception is saved on top of what GoProxy has now', (
    tester,
  ) async {
    fake.answers['GET /api/models'] = (_) => _catalog([
      {'key': 'kimi-k3', 'id': 'kimi-k3', 'name': 'Kimi K3', 'requests': 5},
      {'key': 'glm-5.2', 'id': 'glm-5.2', 'name': 'GLM 5.2'},
    ]);
    await pumpOnPhone(tester, RoutingPage(controller: gp), wait: false);
    await pumpFrames(tester);
    final rule = find.byKey(const Key('goproxy-rule-kimi-k3'));
    await tester.scrollUntilVisible(
      rule,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(rule);
    await pumpFrames(tester);
    await tester.tap(rule);
    await pumpFrames(tester);
    // Meanwhile another one is added, and the preferred account changed.
    rules = [
      ...rules,
      {
        'model': 'glm-5.2',
        'chain': ['a3'],
        'useOthers': true,
      },
    ];
    preferred = 'a3';
    await tester.runAsync(gp.refresh);
    await pumpFrames(tester);
    await tester.tap(find.byKey(const Key('goproxy-rule-pick-a2')));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const Key('goproxy-rule-save')));
    await pumpFrames(tester);
    expect(
      [for (final r in rules) (r! as Map)['model']],
      ['glm-5.2', 'kimi-k3'],
    );
    expect(preferred, 'a3');
  });

  group('a choice that was not saved goes back', () {
    testWidgets('Use first on the overview', (tester) async {
      fake.answers['PUT /api/routing'] = (_) => throw _down;
      await pumpOnPhone(tester, Scaffold(body: OverviewTab(controller: gp)));
      final field = find.byKey(const Key('goproxy-preferred'));
      await tester.ensureVisible(field);
      await settle(tester);
      await tester.tap(field);
      await settle(tester);
      await tester.tap(find.textContaining('Gamma [').last);
      await settle(tester);
      expect(find.text(_down.message), findsOneWidget);
      expect(
        find
            .descendant(of: field, matching: find.text('My order'))
            .hitTestable(),
        findsOneWidget,
      );
      expect(
        find
            .descendant(of: field, matching: find.textContaining('Gamma ['))
            .hitTestable(),
        findsNothing,
      );
    });

    testWidgets('a choice in Settings; a saved one stays', (tester) async {
      var interval = 60;
      final save = Completer<void>();
      fake.answers['GET /api/settings'] = (_) => {'pollIntervalSec': interval};
      fake.answers['PUT /api/settings'] = (_) => throw _down;
      await pumpOnPhone(tester, GpSettingsPage(controller: gp));
      await tapInList(tester, find.text('Quota checks'));
      Future<void> pick(String from, String to) async {
        await tester.tap(find.text(from).hitTestable());
        await settle(tester);
        await tester.tap(find.text(to).last);
        await pumpFrames(tester);
      }

      await pick('1 min', '5 min');
      expect(find.text('5 min').hitTestable(), findsNothing);
      expect(find.text('1 min').hitTestable(), findsOneWidget);

      fake.answers['PUT /api/settings'] = (body) async {
        await save.future;
        interval = body['pollIntervalSec']! as int;
        return <String, Object?>{};
      };
      await pick('1 min', '2 min');
      expect(find.text('2 min').hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<DropdownButton<int>>(find.byType(DropdownButton<int>).first)
            .onChanged,
        isNull,
        reason: 'one at a time',
      );
      save.complete();
      await settle(tester);
      expect(find.text('2 min').hitTestable(), findsOneWidget);
    });

    testWidgets('the slider stays where it was put while it is saved', (
      tester,
    ) async {
      final save = Completer<void>();
      fake.answers['PUT /api/settings'] = (body) async {
        await save.future;
        throw _down;
      };
      await pumpOnPhone(tester, RoutingPage(controller: gp), wait: false);
      await pumpFrames(tester);
      final slider = find.byKey(const Key('goproxy-threshold'));
      await tester.scrollUntilVisible(
        slider,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(slider);
      await pumpFrames(tester);
      double value() => tester.widget<Slider>(slider).value;
      expect(value(), 0.8);
      await tester.drag(slider, const Offset(-400, 0));
      await pumpFrames(tester);
      expect(value(), 0.5);
      save.complete();
      await pumpFrames(tester);
      expect(value(), 0.8);
    });
  });

  testWidgets('Settings: two quick changes of one block both count', (
    tester,
  ) async {
    var vision = <String, Object?>{'provider': '', 'effort': 'low'};
    final slow = Completer<void>();
    fake.answers['GET /api/settings'] = (_) => {'visionBridge': vision};
    fake.answers['PUT /api/settings'] = (body) async {
      if (!slow.isCompleted) await slow.future;
      vision = (body['visionBridge']! as Map).cast<String, Object?>();
      return <String, Object?>{};
    };
    await pumpOnPhone(tester, GpSettingsPage(controller: gp));
    await tapInList(tester, find.text('Vision bridge'));
    Future<void> pick(String from, String to) async {
      await tester.tap(find.text(from).hitTestable());
      await settle(tester);
      await tester.tap(find.text(to).last);
      await pumpFrames(tester);
    }

    await bringUp(tester, find.text('Vision model'));
    await pick('Auto', 'Command Code');
    await pick('Low', 'High');
    slow.complete();
    await settle(tester);
    expect(vision, {'provider': 'commandcode', 'effort': 'high'});
  });

  testWidgets('a block of settings keeps the change before, also when the '
      'read after it failed', (tester) async {
    var vision = <String, Object?>{'provider': '', 'effort': 'low'};
    var reads = 0;
    fake.answers.addAll({
      'GET /api/settings': (_) {
        if (reads++ > 0) throw const GoProxyException(0, 'gone');
        return {'visionBridge': vision};
      },
      'PUT /api/settings': (body) {
        vision = (body['visionBridge']! as Map).cast();
        return {'visionBridge': vision, 'restartRequired': <String>[]};
      },
    });
    await pumpOnPhone(tester, GpSettingsPage(controller: gp));
    await tapInList(tester, find.text('Vision bridge'));
    Future<void> pick(String from, String to) async {
      await tester.tap(find.text(from).hitTestable());
      await settle(tester);
      await tester.tap(find.text(to).last);
      await settle(tester);
    }

    await bringUp(tester, find.text('Vision model'));
    await pick('Auto', 'Command Code');
    expect(find.text('Command Code').hitTestable(), findsOneWidget);
    await pick('Low', 'High');
    expect(vision, {'provider': 'commandcode', 'effort': 'high'});
  });

  group('the open requests on the overview', () {
    late List<String> open;
    setUp(() {
      open = ['r1'];
      fake.answers.addAll({
        'GET /api/requests/active': (_) => {
          'requests': [
            for (final id in open)
              {
                'id': id,
                'model': 'opencode-go/model-$id',
                'phase': 'streaming',
                'accountId': 'a1',
                'canCancel': true,
              },
          ],
        },
        'POST /api/requests/active/r1/cancel': (_) => null,
      });
    });

    testWidgets('one is stopped only after a yes', (tester) async {
      await pumpOnPhone(tester, Scaffold(body: OverviewTab(controller: gp)));
      final stop = find.byKey(const Key('goproxy-now-cancel-r1'));
      await tester.ensureVisible(stop);
      await settle(tester);
      await tester.tap(stop);
      await settle(tester);
      expect(fake.writes, isEmpty);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.textContaining('model-r1'),
        ),
        findsOneWidget,
      );
      // It ended by itself while the question was open: another one came.
      open = ['r2'];
      fake.answers['POST /api/requests/active/r1/cancel'] = (_) =>
          throw const GoProxyException(404, 'no such request');
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      await tester.tap(find.byKey(const Key('gp-confirm-ok')));
      await settle(tester);
      expect(fake.writes.single, contains('/r1'));
      expect(find.text('no such request'), findsNothing);
    });

    testWidgets('they come and go without moving the switches above', (
      tester,
    ) async {
      open = [];
      await pumpOnPhone(tester, Scaffold(body: OverviewTab(controller: gp)));
      final routing = find.byKey(const Key('goproxy-routing-switch'));
      final before = tester.getTopLeft(routing);
      open = ['r1', 'r2', 'r3'];
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(find.text('Now · 3 open'), findsOneWidget);
      expect(tester.getTopLeft(routing), before);
    });
  });

  group('Disconnect', () {
    Future<void> disconnect(WidgetTester tester) async {
      await pumpOnPhone(
        tester,
        Scaffold(body: GoProxySettingsTab(controller: gp)),
      );
      final button = find.byKey(const Key('goproxy-disconnect'));
      await tester.ensureVisible(button);
      await settle(tester);
      await tester.tap(button);
      await settle(tester);
    }

    testWidgets('asks first', (tester) async {
      await disconnect(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(gp.isConfigured, isTrue);
      expect(fake.writes, isEmpty);
    });

    testWidgets('says that the token is revoked when it is', (tester) async {
      fake.answers['DELETE /api/tokens/d1'] = (_) => null;
      await disconnect(tester);
      await tester.tap(find.byKey(const Key('gp-confirm-ok')));
      await settle(tester);
      expect(gp.isConfigured, isFalse);
      expect(find.textContaining('token is revoked'), findsOneWidget);
    });

    testWidgets('a token GoProxy does not know any more counts as revoked', (
      tester,
    ) async {
      await disconnect(tester);
      await tester.tap(find.byKey(const Key('gp-confirm-ok')));
      await settle(tester);
      expect(find.textContaining('token is revoked'), findsOneWidget);
    });

    testWidgets('says when it is not, and where to do it', (tester) async {
      fake.answers['DELETE /api/tokens/d1'] = (_) => throw _down;
      await disconnect(tester);
      await tester.tap(find.byKey(const Key('gp-confirm-ok')));
      await settle(tester);
      expect(gp.isConfigured, isFalse);
      expect(find.textContaining('is revoked'), findsNothing);
      expect(find.textContaining('API tokens'), findsOneWidget);
    });
  });

  group('the pause hours of a session', () {
    late Object? saved;
    setUp(() {
      saved = null;
      final offset = DateTime.now().timeZoneOffset;
      String utc(int hour) {
        final t = Duration(hours: hour) - offset;
        final m = (t.inMinutes % 1440 + 1440) % 1440;
        return '${'${m ~/ 60}'.padLeft(2, '0')}:${'${m % 60}'.padLeft(2, '0')}';
      }

      fake.answers.addAll({
        'GET /api/sessions': (_) => {
          'sessions': [
            {
              'id': 's1',
              'title': 'Fix login',
              'model': 'kimi-k3',
              'requests': 9,
              'pausePeak': true,
              'lastSeen': DateTime.now().toUtc().toIso8601String(),
              'pauseHours': {
                'custom': true,
                'windows': [
                  {
                    'days': ['tue', 'wed'],
                    'from': utc(10),
                    'to': utc(12),
                  },
                  {
                    'days': ['thu'],
                    'from': utc(14),
                    'to': utc(16),
                  },
                ],
              },
            },
          ],
        },
        'PUT /api/sessions/s1': (body) {
          saved = body['pauseWindows'];
          return null;
        },
      });
    });

    Future<void> openHours(WidgetTester tester) async {
      await pumpOnPhone(tester, Scaffold(body: SessionsTab(controller: gp)));
      await tester.tap(find.byKey(const Key('goproxy-session-hours-s1')));
      await settle(tester);
    }

    testWidgets('all of them are kept when one is changed', (tester) async {
      await openHours(tester);
      expect(find.text('From 10:00'), findsOneWidget);
      expect(find.text('From 14:00'), findsOneWidget);
      // Friday too, for the first hours.
      await tester.tap(find.text('Fri').first);
      await settle(tester);
      await tester.tap(find.byKey(const Key('goproxy-hours-save')));
      await settle(tester);
      final windows = saved! as List;
      expect(windows, hasLength(2));
      expect((windows.first as Map)['days'], hasLength(3));
      expect((windows.last as Map)['days'], hasLength(1));
    });

    testWidgets('more can be added, and one removed', (tester) async {
      await openHours(tester);
      await tester.tap(find.byKey(const Key('goproxy-hours-remove-0')));
      await settle(tester);
      expect(find.text('From 10:00'), findsNothing);
      await tapInList2(tester, find.byKey(const Key('goproxy-hours-add')));
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('goproxy-hours-save')))
            .onPressed,
        isNull,
        reason: 'hours without a day',
      );
      await tapInList2(tester, find.text('Mon').last);
      await tester.tap(find.byKey(const Key('goproxy-hours-save')));
      await settle(tester);
      expect(saved! as List, hasLength(2));
    });
  });

  group('what was typed stays when it leaves the screen', () {
    Future<void> awayAndBack(WidgetTester tester) async {
      final list = find.byType(Scrollable).first;
      await tester.drag(list, const Offset(0, -3000));
      await settle(tester);
      await tester.drag(list, const Offset(0, 9000));
      await settle(tester);
    }

    testWidgets('the filter of the request log', (tester) async {
      fake.answers['GET /api/requests'] = (_) => {
        'requests': [
          for (var i = 0; i < 80; i++)
            {'id': 'r$i', 'model': 'kimi-k3', 'status': 200, 'latencyMs': i},
          {'id': 'x', 'model': 'glm-5.2', 'status': 200, 'latencyMs': 1},
        ],
      };
      await pumpOnPhone(tester, RequestLogPage(controller: gp));
      await tester.enterText(find.byType(TextField), 'kimi');
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);
      await awayAndBack(tester);
      expect(find.text('kimi'), findsOneWidget);
    });

    testWidgets('the search of the models', (tester) async {
      fake.answers['GET /api/models'] = (_) => _catalog([
        for (var i = 0; i < 60; i++)
          {
            'key': 'kimi-$i',
            'id': 'kimi-$i',
            'name': 'Kimi $i',
            'popular': true,
          },
      ]);
      await pumpOnPhone(tester, ModelsPage(controller: gp));
      await tester.enterText(find.byType(TextField), 'kimi');
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);
      await awayAndBack(tester);
      expect(find.text('kimi'), findsOneWidget);
    });

    testWidgets('an open section of Settings, with its fields', (tester) async {
      fake.answers['GET /api/settings'] = (_) => <String, Object?>{};
      await pumpOnPhone(tester, GpSettingsPage(controller: gp));
      await tapInList(tester, find.text('Global VPN'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Service username'),
        'someone',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(tester);
      await awayAndBack(tester);
      expect(find.text('someone'), findsOneWidget);
    });
  });

  group('a long text for the screen', () {
    test('is cut into rows, never through a character', () {
      final line = '${'a' * 999}\u{1F600}${'b' * 1500}';
      final t = gpSplitText((head: 'HTTP 200', text: '$line\nend'));
      expect(t.all, 'HTTP 200\n\n$line\nend');
      expect(t.rows.first, 'HTTP 200');
      expect(t.rows.sublist(2, t.rows.length - 1).join(), line);
      expect(t.rows.last, 'end');
      for (final row in t.rows) {
        expect(row.length, lessThanOrEqualTo(1000));
        expect(String.fromCharCodes(row.runes), row);
        expect(row.runes.every((r) => r < 0xD800 || r > 0xDFFF), isTrue);
      }
      expect(t.cut, isFalse);
    });

    test('says when there is more than the rows', () {
      final t = gpSplitText((head: '', text: 'a\nb\nc'), maxRows: 2);
      expect(t.rows, ['a', 'b']);
      expect(t.cut, isTrue);
      expect(t.all, 'a\nb\nc');
      expect(gpSplitText((head: '', text: 'a\nb'), maxRows: 2).cut, isFalse);
    });
  });

  group('Inspect', () {
    setUp(() {
      fake.answers['GET /api/requests'] = (_) => {
        'requests': [
          {'id': 'r1', 'model': 'kimi-k3', 'status': 200, 'latencyMs': 10},
        ],
      };
      fake.answers['GET /api/requests/r1/response'] = (_) => {
        'status': 200,
        'contentType': 'application/json',
        'body': 'the answer',
      };
    });

    Future<void> inspect(WidgetTester tester) async {
      await pumpOnPhone(tester, RequestLogPage(controller: gp));
      await tester.tap(find.byKey(const Key('goproxy-request-menu-r1')));
      await settle(tester);
      await tester.tap(find.text('Inspect'));
      await pumpFrames(tester);
    }

    testWidgets('opens at once, and shows each part when it is there', (
      tester,
    ) async {
      final body = Completer<Object?>();
      fake.answers['GET /api/requests/r1/body'] = (_) => body.future;
      await inspect(tester);
      expect(find.text('Request'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      body.complete('{"model":"kimi-k3"}');
      await settle(tester);
      expect(find.textContaining('"model": "kimi-k3"'), findsOneWidget);
      await tester.tap(find.text('Response'));
      await settle(tester);
      expect(find.textContaining('the answer'), findsOneWidget);
      expect(find.textContaining('HTTP 200'), findsOneWidget);
    });

    testWidgets('a body that is gone says so, and can be tried again', (
      tester,
    ) async {
      fake.answers['GET /api/requests/r1/body'] = (_) =>
          throw const GoProxyException(404, 'no captured body');
      await inspect(tester);
      await settle(tester);
      expect(find.text('no captured body'), findsOneWidget);
      fake.answers['GET /api/requests/r1/body'] = (_) => 'there it is';
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('there it is'), findsOneWidget);
    });

    testWidgets('a huge body: only the lines on the screen are laid out, and '
        'Copy takes everything', (tester) async {
      final huge = jsonEncode({
        'messages': [
          for (var i = 0; i < 4000; i++)
            {'role': 'user', 'content': 'line $i ${'x' * 200}'},
        ],
      });
      fake.answers['GET /api/requests/r1/body'] = (_) => huge;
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
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await inspect(tester);
      // The long work runs beside the screen, in real time.
      for (var i = 0; i < 100; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
      }
      expect(find.textContaining('line 0 '), findsOneWidget);
      expect(find.textContaining('line 3999 '), findsNothing);
      expect(find.byType(Text).evaluate().length, lessThan(200));
      await tester.tap(find.byTooltip('Copy all'));
      await settle(tester);
      expect(copied, contains('line 3999 '));
    });
  });
}

/// [tapInList] for a list in a dialog.
Future<void> tapInList2(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await settle(tester);
  await tester.tap(target);
  await settle(tester);
}
