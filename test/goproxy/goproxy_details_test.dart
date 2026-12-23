import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/overview_tab.dart';
import 'package:codeview/goproxy/ui/requests_page.dart';
import 'package:codeview/goproxy/ui/stats_tab.dart';

import 'fake_goproxy.dart';

const _long =
    'upstream answered 429: the weekly limit of this account is used up; it '
    'resets on Monday. Another account was tried and answered the same, and '
    'the request was held for 12 hours before GoProxy gave up on it.';

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;
  late String? copied;

  final request = {
    'id': 'r1',
    'time': '2026-12-18T10:00:00Z',
    'model': 'opencode-go/kimi-k3',
    'accountId': 'a1',
    'provider': 'opencode',
    'userName': 'codeview',
    'sessionId': 'ses_1',
    'status': 429,
    'latencyMs': 2500,
    'firstTokenMs': 840,
    'speedTps': 61.0,
    'tokens': {'input': 1200, 'output': 30, 'cached': 1000},
    'error': _long,
  };

  setUp(() async {
    copied = null;
    fake = FakeGoProxy();
    fake.answers.addAll({
      'GET /api/state': (_) => {
        'version': '1.1.0',
        'accounts': [
          {'id': 'a1', 'name': 'Alpha', 'enabled': true, 'state': 'ok'},
        ],
        'requests': [request],
      },
      'GET /api/requests': (_) => {
        'requests': [request],
      },
      'GET /api/requests/r1/body': (_) => 'the body',
      'GET /api/stats/failed': (_) => {
        'total': 1,
        'failed': [
          {
            'time': '2026-12-18T10:00:00Z',
            'model': 'kimi-k3',
            'account': 'Alpha',
            'provider': 'opencode',
            'status': 0,
            'error': _long,
            'sessionId': 'ses_1',
            'latencyMs': 2500,
          },
        ],
      },
    });
    gp = await fakeController(fake);
    await gp.refresh();
  });

  void watchClipboard(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  Finder inSheet(Finder what) =>
      find.descendant(of: find.byType(BottomSheet), matching: what);

  Future<void> expectDetails(WidgetTester tester) async {
    expect(inSheet(find.text(_long)), findsOneWidget);
    expect(inSheet(find.text('Alpha')), findsOneWidget);
    expect(inSheet(find.text('ses_1')), findsOneWidget);
    expect(inSheet(find.text('2.5 s')), findsOneWidget);
    await tester.tap(find.byKey(const Key('goproxy-copy-error')));
    await settle(tester);
    expect(copied, _long);
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Error copied'), findsOneWidget);
  }

  testWidgets('overview: a tap on a request shows all of it', (tester) async {
    watchClipboard(tester);
    await pumpOnPhone(tester, Scaffold(body: OverviewTab(controller: gp)));
    await tapInList(tester, find.textContaining('kimi-k3 → Alpha'));
    expect(inSheet(find.text('61 tok/s')), findsOneWidget);
    expect(inSheet(find.text('codeview')), findsOneWidget);
    expect(inSheet(find.textContaining('cached 1000')), findsOneWidget);
    await expectDetails(tester);
  });

  testWidgets('request log: the same, and on to Inspect', (tester) async {
    watchClipboard(tester);
    await pumpOnPhone(tester, RequestLogPage(controller: gp));
    await tester.tap(find.textContaining('kimi-k3 → Alpha'));
    await settle(tester);
    await expectDetails(tester);
    await tester.tap(find.textContaining('kimi-k3 → Alpha'));
    await settle(tester);
    await tester.tap(find.byKey(const Key('goproxy-details-inspect')));
    await settle(tester);
    expect(find.text('the body'), findsOneWidget);
    // Back is the log, not the details again.
    await tester.pageBack();
    await settle(tester);
    expect(find.text('Request log'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
  });

  testWidgets('failed requests: the same', (tester) async {
    watchClipboard(tester);
    await pumpOnPhone(tester, FailedPage(api: fake, hours: 24));
    await tester.tap(find.text('kimi-k3 · Alpha'));
    await settle(tester);
    expect(inSheet(find.text('no answer')), findsOneWidget);
    await expectDetails(tester);
  });

  testWidgets('a huge error and large letters: the sheet scrolls', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    request['error'] = _long * 20;
    addTearDown(() => request['error'] = _long);
    await pumpOnPhone(tester, RequestLogPage(controller: gp));
    await tester.tap(find.textContaining('kimi-k3 → Alpha'));
    await settle(tester);
    expect(tester.takeException(), isNull);
    final copy = find.byKey(const Key('goproxy-copy-error'));
    await tester.ensureVisible(copy);
    await settle(tester);
    expect(copy.hitTestable(), findsOneWidget);
  });
}
