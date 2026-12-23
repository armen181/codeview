import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/admin_pages.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/goproxy/ui/overview_tab.dart';
import 'package:codeview/goproxy/ui/pc_pages.dart';
import 'package:codeview/goproxy/ui/requests_page.dart';
import 'package:codeview/goproxy/ui/routing_page.dart';
import 'package:codeview/goproxy/ui/settings_page.dart';
import 'package:codeview/goproxy/ui/stats_tab.dart';

import 'fake_goproxy.dart';

const _down = GoProxyException(0, 'Cannot reach GoProxy');

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;
  late List<String> logins;

  Object? fails(_) => throw _down;

  setUp(() async {
    fake = FakeGoProxy();
    fake.answers.addAll({
      'GET /api/settings': (_) => {'proxyPort': 4880, 'pollIntervalSec': 60},
      'GET /api/opencode/signins': (_) => {
        'pending': [
          {'userCode': 'AB12-CD34', 'ip': '192.0.2.9', 'userAgent': 'opencode'},
        ],
        'users': <Object>[],
      },
      'GET /api/mcp': (_) => {
        'enabled': true,
        'url': 'http://gp:4880/mcp',
        'keys': <Object>[],
      },
      'GET /api/machines': (_) => {
        'machines': [
          {'id': 'm1', 'name': 'Office', 'host': '192.0.2.10'},
        ],
      },
      'GET /api/logs': (_) => {
        'lines': ['started'],
      },
    });
    logins = [];
    gp = await fakeController(fake, logins: logins);
  });

  group('no success is shown for what failed:', () {
    testWidgets('approving a sign-in', (tester) async {
      fake.answers['POST /api/opencode/signins/approve'] = fails;
      await pumpOnPhone(tester, SigninsPage(controller: gp), wait: false);
      await pumpFrames(tester);
      await typeAdminPassword(tester);
      await tester.tap(find.byKey(const Key('goproxy-approve-AB12-CD34')));
      await settle(tester);
      expect(find.textContaining('Approved'), findsNothing);
      expect(find.text(_down.message), findsOneWidget);

      fake.answers['POST /api/opencode/signins/approve'] = (_) => null;
      await tester.tap(find.byKey(const Key('goproxy-approve-AB12-CD34')));
      await settle(tester);
      expect(find.text('Approved AB12-CD34'), findsOneWidget);
    });

    testWidgets('the quota check in the title bar', (tester) async {
      fake.answers['POST /api/actions/recheck'] = fails;
      await pumpOnPhone(
        tester,
        GoProxyScreen(controller: gp, onOpenPc: (_) async {}),
      );
      await tester.tap(find.byTooltip('Re-check quotas'));
      await settle(tester);
      expect(find.text('Quotas re-checked'), findsNothing);
      expect(find.text(_down.message), findsOneWidget);

      fake.answers['POST /api/actions/recheck'] = (_) => null;
      await tester.tap(find.byTooltip('Re-check quotas'));
      await settle(tester);
      expect(find.text('Quotas re-checked'), findsOneWidget);
    });

    testWidgets('the quota check on Overview', (tester) async {
      fake.answers['POST /api/actions/recheck'] = fails;
      await gp.refresh();
      await pumpOnPhone(tester, Scaffold(body: OverviewTab(controller: gp)));
      final recheck = find.text('Re-check quotas now');
      await tester.scrollUntilVisible(recheck, 200);
      await tester.tap(recheck);
      await settle(tester);
      expect(find.text('Quotas re-checked'), findsNothing);
      expect(find.text(_down.message), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the quota check and the purge in Settings', (tester) async {
      fake.answers['POST /api/actions/recheck'] = fails;
      fake.answers['POST /api/actions/aging/purge'] = (_) =>
          fake.writes.last.contains('yes=1')
          ? throw _down
          : {'purged': 3, 'bytes': 10};
      await pumpOnPhone(tester, GpSettingsPage(controller: gp));
      await tester.tap(find.text('Quota checks'));
      await settle(tester);
      await tester.tap(find.text('Re-check quotas'));
      await settle(tester);
      expect(find.text('Quotas re-checked'), findsNothing);
      expect(find.text(_down.message), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await settle(tester);

      await tapInList(tester, find.text('Tool result aging'));
      await tapInList(tester, find.text('Purge originals…'));
      await tester.tap(find.byKey(const Key('gp-confirm-ok')));
      await settle(tester);
      expect(fake.writes.last, contains('yes=1'));
      expect(find.text('Purged'), findsNothing);
      expect(find.text(_down.message), findsOneWidget);
    });

    testWidgets('a web UI password that could not be read', (tester) async {
      fake.answers['GET /api/machines/m1'] = (_) => {
        'machine': {
          'id': 'm1',
          'name': 'Office',
          'host': '192.0.2.10',
          'confirmed': true,
        },
      };
      fake.answers['POST /api/machines/m1/webui/password'] = fails;
      await pumpOnPhone(
        tester,
        PcPage(controller: gp, machineId: 'm1', onOpenPc: (_) async {}),
      );
      await tapInList(tester, find.text('Web UI'));
      final show = find.byKey(const Key('goproxy-pc-webui-show'));
      await tapInList(tester, show);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(find.textContaining('No web UI password'), findsNothing);
      await tester.tap(show);
      await settle(tester);
      await typeAdminPassword(tester);
      await settle(tester);
      expect(find.textContaining('No web UI password'), findsNothing);
      expect(find.text(_down.message), findsOneWidget);
    });
  });

  group('a first load that failed can be tried again:', () {
    final web = <String, (String, Widget Function(GoProxyController), String)>{
      'sign-ins': (
        'GET /api/opencode/signins',
        (gp) => SigninsPage(controller: gp),
        'AB12-CD34',
      ),
      'MCP': ('GET /api/mcp', (gp) => McpPage(controller: gp), 'MCP server'),
      'daemon log': (
        'GET /api/logs',
        (gp) => LogsPage(controller: gp),
        'started',
      ),
    };
    for (final MapEntry(key: name, value: (route, page, shows))
        in web.entries) {
      testWidgets('$name, the password prompt cancelled', (tester) async {
        await pumpOnPhone(tester, page(gp), wait: false);
        await pumpFrames(tester);
        await tester.tap(find.text('Cancel'));
        await settle(tester); // no spinner
        expect(find.textContaining('admin password'), findsOneWidget);
        await tester.tap(find.text('Try again'));
        await pumpFrames(tester);
        await typeAdminPassword(tester);
        await settle(tester);
        expect(find.textContaining(shows), findsOneWidget);
        expect(logins, ['adminpw']);
      });

      testWidgets('$name, GoProxy away', (tester) async {
        final answer = fake.answers[route]!;
        fake.answers[route] = fails;
        await pumpOnPhone(tester, page(gp), wait: false);
        await pumpFrames(tester);
        await typeAdminPassword(tester);
        await settle(tester);
        expect(find.text(_down.message), findsOneWidget);
        fake.answers[route] = answer;
        await tester.tap(find.text('Try again'));
        await settle(tester);
        expect(find.textContaining(shows), findsOneWidget);
      });
    }

    final reads =
        <String, (String, Object?, Widget Function(GoProxyController), String)>{
          'device tokens': (
            'GET /api/tokens',
            [
              {'id': 't1', 'name': 'tablet', 'prefix': 'gpx_a'},
            ],
            (gp) => Scaffold(body: DeviceTokensSection(controller: gp)),
            'tablet',
          ),
          'request log': (
            'GET /api/requests',
            {
              'requests': [
                {'id': 'r1', 'model': 'kimi-k3', 'status': 200},
              ],
            },
            (gp) => RequestLogPage(controller: gp),
            'kimi-k3',
          ),
          'failed requests': (
            'GET /api/stats/failed',
            {
              'failed': [
                {
                  'id': 'r1',
                  'model': 'kimi-k3',
                  'status': 500,
                  'error': 'boom',
                },
              ],
              'total': 1,
            },
            (gp) => FailedPage(api: gp.api, hours: 24),
            'kimi-k3',
          ),
          'settings': (
            'GET /api/settings',
            {'proxyPort': 4880},
            (gp) => GpSettingsPage(controller: gp),
            'Quota checks',
          ),
          'a PC': (
            'GET /api/machines/m1',
            {
              'machine': {'id': 'm1', 'name': 'Office', 'host': '192.0.2.10'},
            },
            (gp) =>
                PcPage(controller: gp, machineId: 'm1', onOpenPc: (_) async {}),
            'Overview',
          ),
          'routing': (
            'GET /api/state',
            {'version': '1.1.0'},
            (gp) => RoutingPage(controller: gp),
            'Serve requests',
          ),
        };
    for (final MapEntry(key: name, value: (route, json, page, shows))
        in reads.entries) {
      testWidgets(name, (tester) async {
        fake.answers[route] = fails;
        await pumpOnPhone(tester, page(gp), wait: false);
        await pumpFrames(tester);
        await settle(tester); // no spinner
        expect(find.textContaining(_down.message), findsWidgets);
        fake.answers[route] = (_) => json;
        await tester.tap(find.text('Try again'));
        await settle(tester);
        expect(find.textContaining(shows), findsWidgets);
        expect(find.text('Try again'), findsNothing);
      });
    }

    testWidgets("a PC's models", (tester) async {
      fake.answers['GET /api/machines/m1'] = (_) => {
        'machine': {'id': 'm1', 'name': 'Office', 'host': '192.0.2.10'},
      };
      fake.answers['GET /api/machines/m1/models'] = fails;
      await pumpOnPhone(
        tester,
        PcPage(controller: gp, machineId: 'm1', onOpenPc: (_) async {}),
      );
      final section = find.text('Models');
      await bringUp(tester, section);
      await tester.tap(section);
      await pumpFrames(tester);
      await settle(tester);
      expect(find.text('Try again'), findsOneWidget);
      fake.answers['GET /api/machines/m1/models'] = (_) => {
        'models': [
          {'id': 'kimi-k3', 'name': 'Kimi K3', 'on': true},
        ],
      };
      await tester.ensureVisible(find.text('Try again'));
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.text('Kimi K3'), findsOneWidget);
    });
  });

  testWidgets('a new MCP key: Save works as soon as it has a name', (
    tester,
  ) async {
    fake.answers['POST /api/mcp/keys'] = (_) => {'key': 'gpm_test'};
    fake.answers['POST /api/auth/verify-password'] = (_) => {};
    await pumpOnPhone(tester, McpPage(controller: gp), wait: false);
    await pumpFrames(tester);
    await typeAdminPassword(tester);
    await settle(tester);
    await tester.tap(find.byKey(const Key('goproxy-mcp-new-key')));
    await settle(tester);
    final save = find.byKey(const Key('goproxy-mcp-key-save'));
    // The PC first, then the name: nothing rebuilds the dialog after it.
    await tester.tap(find.byKey(const Key('goproxy-mcp-pc-m1')));
    await tester.pump();
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(
      find.byKey(const Key('goproxy-mcp-key-name')),
      'laptop',
    );
    await tester.pump();
    await tester.tap(save);
    await settle(tester);
    expect(fake.writes.last, contains('"name":"laptop","machines":["m1"]'));
    expect(find.text('gpm_test'), findsOneWidget);
  });

  group('an MCP key for all PCs', () {
    setUp(() {
      fake.answers.addAll({
        'GET /api/mcp': (_) => {
          'enabled': true,
          'url': 'http://gp:4880/mcp',
          'keys': [
            {
              'id': 'k1',
              'name': 'laptop',
              'machines': <String>[],
              'allMachines': true,
            },
          ],
        },
        'PATCH /api/mcp/keys/k1': (_) => {},
        'POST /api/auth/verify-password': (_) => {},
      });
    });

    Future<void> openKey(WidgetTester tester) async {
      await pumpOnPhone(tester, McpPage(controller: gp), wait: false);
      await pumpFrames(tester);
      await typeAdminPassword(tester);
      await settle(tester);
      expect(find.textContaining('All PCs, also ones added later'), findsOne);
      await tester.tap(find.text('laptop'));
      await settle(tester);
    }

    final all = find.byKey(const Key('goproxy-mcp-pc-all'));
    final save = find.byKey(const Key('goproxy-mcp-key-save'));

    testWidgets('says so, and can be limited to some', (tester) async {
      await openKey(tester);
      expect(tester.widget<CheckboxListTile>(all).value, isTrue);
      await tester.tap(all);
      await tester.pump();
      expect(tester.widget<FilledButton>(save).onPressed, isNull);
      await tester.tap(find.byKey(const Key('goproxy-mcp-pc-m1')));
      await tester.pump();
      await tester.tap(save);
      await settle(tester);
      expect(fake.writes.last, contains('"machines":["m1"]'));
      expect(fake.writes.last, contains('"allMachines":false'));
    });

    testWidgets('a new name leaves its PCs alone', (tester) async {
      await openKey(tester);
      await tester.enterText(
        find.byKey(const Key('goproxy-mcp-key-name')),
        'desk',
      );
      await tester.pump();
      await tester.tap(save);
      await settle(tester);
      expect(fake.writes.last, contains('"name":"desk"'));
      expect(fake.writes.last, isNot(contains('achines"')));
    });
  });

  testWidgets('Undo clear stays when it did not work', (tester) async {
    fake.answers.addAll({
      'GET /api/stats/failed': (_) => {'items': <Object>[], 'clearedCount': 3},
      'POST /api/actions/clear-errors': (_) => {
        'errorsClearedAt': '2026-12-18T12:00:00Z',
        'previous': '2026-12-18T09:00:00Z',
      },
    });
    await pumpOnPhone(tester, FailedPage(api: fake, hours: 24));
    await tester.tap(find.text('Clear errors'));
    await settle(tester);
    final undo = find.text('Undo clear');
    expect(undo, findsOneWidget);
    final answer = fake.answers['POST /api/actions/clear-errors']!;
    fake.answers['POST /api/actions/clear-errors'] = fails;
    await tester.tap(undo);
    await settle(tester);
    expect(undo, findsOneWidget);
    fake.answers['POST /api/actions/clear-errors'] = answer;
    await tester.tap(undo);
    await settle(tester);
    expect(undo, findsNothing);
    expect(fake.writes.last, contains('"until":"2026-12-18T09:00:00Z"'));
  });
}
