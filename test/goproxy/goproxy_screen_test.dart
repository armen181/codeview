import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';

class _FakeGoProxy extends GoProxyClient {
  _FakeGoProxy() : super(adminUrl: 'http://gp');

  bool paused = false;
  final calls = <String>[];

  @override
  Future<GpState> state() async => GpState.fromJson({
    'version': '1.0.0',
    'routing': {'paused': paused},
    'warnings': ['proxy token not set'],
    'health5m': {
      'level': 'green',
      'requests': 12,
      'failed': 1,
      'speedTps': 61,
      'firstTokenMs': 840,
    },
    'accounts': [
      {
        'id': 'a1',
        'name': 'Main account',
        'enabled': true,
        'state': 'near-limit',
        'quota': {
          'rolling': {
            'status': 'ok',
            'percent': 82.0,
            'resetsAt': '2099-01-01T00:00:00Z',
          },
          'weekly': {'status': 'ok', 'percent': 30.0},
        },
      },
    ],
  });

  @override
  Future<bool> setRoutingPaused(bool value) async {
    calls.add('paused=$value');
    paused = value;
    return value;
  }

  @override
  Future<void> recheckQuotas() async => calls.add('recheck');

  @override
  Future<GpStats> stats({int? minutes, int hours = 24, String? userId}) async {
    calls.add('stats hours=$hours');
    return GpStats.fromJson({
      'stats': {
        'totalRequests': 120,
        'errorRequests': 4,
        'estimatedCost': 3.75,
        'totalTokens': 2500000,
        'speedTps': 55.0,
        'firstTokenMs': 900,
        'cacheHitRate': 0.8,
        'perModel': {
          'kimi-k3': {'model': 'kimi-k3', 'requests': 70, 'tokens': 1},
        },
      },
    });
  }

  @override
  Future<GpProviderLimits> providerLimits({String? userId}) async =>
      GpProviderLimits.fromJson({
        'accounts': [
          {
            'id': 'a1',
            'name': 'Main account',
            'provider': 'opencode',
            'windows': [
              {
                'label': 'Weekly limit',
                'provider': {
                  'percent': 40.0,
                  'used': 4.0,
                  'limit': 10.0,
                  'unit': 'usd',
                },
                'goproxy': {'requests': 300},
              },
            ],
          },
        ],
      });

  @override
  Future<GpFailed> failed({
    int hours = 24,
    int limit = 500,
    String? userId,
    String? model,
    bool cleared = false,
  }) async => GpFailed.fromJson({
    'failed': [
      {
        'model': 'kimi-k3',
        'account': 'Main account',
        'status': 429,
        'error': 'rate limited',
        'time': '2026-12-18T11:00:00Z',
      },
    ],
    'groups': [
      {'status': 429, 'error': 'rate limited', 'count': 4},
    ],
    'total': 4,
  });

  @override
  Future<({String clearedAt, String previous})> clearErrors() async {
    calls.add('clear');
    return (clearedAt: '2026-12-18T12:00:00Z', previous: '');
  }

  @override
  Future<void> undoClearErrors(String previous) async =>
      calls.add('undo $previous');

  @override
  Future<GpSeries> statsSeries({
    int hours = 24,
    String? userId,
    String? sessionId,
    DateTime? from,
    DateTime? to,
  }) async => GpSeries.fromJson({
    'series': {
      'bucketSeconds': 1800,
      'buckets': [
        {
          'time': '2026-12-18T10:00:00Z',
          'freshInput': 10,
          'cached': 20,
          'output': 5,
          'requests': 3,
          'errors': 1,
          'tps': 50,
        },
      ],
    },
  });

  @override
  Future<GpSessions> sessions() async => GpSessions.fromJson({
    'peak': {'active': true},
    'sessions': [
      {
        'id': 's1',
        'title': 'Fix login',
        'model': 'kimi-k3',
        'requests': 9,
        'pausePeak': true,
        'waiting': true,
        'lastSeen': '2026-12-18T11:00:00Z',
        'pauseHours': {'active': true},
      },
    ],
  });

  @override
  Future<void> setSessionPaused(String id, bool paused) async =>
      calls.add('session $id paused=$paused');

  @override
  Future<void> resumeSession(String id) async => calls.add('resume $id');

  @override
  Future<List<GpMachine>> machines() async => GpMachine.listFromJson({
    'machines': [
      {
        'id': 'm1',
        'name': 'Office PC',
        'host': '192.168.1.30',
        'confirmed': true,
        'status': {
          'online': true,
          'checked': '2026-12-18T11:00:00Z',
          'opencodeVersion': '2.5.3',
          'connected': true,
          'webUIHost': '0.0.0.0',
          'webUIOn': true,
        },
      },
      {
        'id': 'm2',
        'name': 'Laptop',
        'host': '192.168.1.31',
        'confirmed': true,
        'status': {'online': false, 'checked': '2026-12-18T11:00:00Z'},
      },
    ],
  });
}

void main() {
  late _FakeGoProxy fake;
  late GoProxyController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    await store.setGoProxy(
      const GoProxyConnection(
        adminUrl: 'http://gp:4881',
        proxyUrl: 'http://gp:4880',
        deviceToken: 'gpx_1',
      ),
    );
    fake = _FakeGoProxy();
    controller = GoProxyController(store: store, clientFor: (_) => fake);
    await controller.load();
  });

  Future<void> pump(
    WidgetTester tester, {
    Future<void> Function(GpMachine)? onOpenPc,
  }) async {
    tester.view.physicalSize = const Size(1080, 2600);
    tester.view.devicePixelRatio = 2.6;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: GoProxyScreen(
          controller: controller,
          onOpenPc: onOpenPc ?? (_) async {},
          pollEvery: const Duration(hours: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  testWidgets('overview: health, warnings, accounts with quota bars', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('Healthy'), findsOneWidget);
    expect(find.textContaining('61 tok/s'), findsOneWidget);
    expect(find.text('proxy token not set'), findsOneWidget);
    expect(find.text('Main account'), findsOneWidget);
    expect(find.textContaining('82%'), findsOneWidget);
    expect(find.textContaining('resets in'), findsOneWidget);
  });

  testWidgets('overview: the routing switch pauses and resumes', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.byKey(const Key('goproxy-routing-switch')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('paused=true'));
    expect(find.textContaining('Routing paused —'), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('goproxy-core-status'))).data,
      'Routing paused',
    );
  });

  testWidgets('stats: totals, limits, 7 d window; Failed opens with Clear '
      'and Undo', (tester) async {
    await pump(tester);
    await openTab(tester, 'Stats');
    expect(find.text('120'), findsOneWidget);
    expect(find.text('\$3.75'), findsOneWidget);
    expect(find.textContaining('4.00 / 10.00 USD'), findsOneWidget);

    await tester.tap(find.text('7 d'));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('stats hours=168'));

    await tester.tap(find.byKey(const Key('goproxy-kpi-failed')));
    await tester.pumpAndSettle();
    expect(find.textContaining('rate limited'), findsWidgets);
    await tester.tap(find.byKey(const Key('goproxy-clear-errors')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('clear'));
    await tester.tap(find.byKey(const Key('goproxy-undo-clear')));
    await tester.pumpAndSettle();
    expect(fake.calls, contains('undo '));
  });

  testWidgets('sessions: unpause and resume now', (tester) async {
    await pump(tester);
    await openTab(tester, 'Sessions');
    expect(find.text('Fix login'), findsOneWidget);
    expect(find.text('waiting'), findsOneWidget);
    await tester.tap(find.byKey(const Key('goproxy-session-resume-s1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('goproxy-session-pause-s1')));
    await tester.pumpAndSettle();
    expect(fake.calls, containsAll(['resume s1', 'session s1 paused=false']));
  });

  testWidgets('PCs: status and Open for a PC whose opencode is reachable', (
    tester,
  ) async {
    GpMachine? opened;
    await pump(tester, onOpenPc: (m) async => opened = m);
    await openTab(tester, 'PCs');
    expect(find.text('Office PC'), findsOneWidget);
    expect(find.text('Laptop'), findsOneWidget);
    expect(find.textContaining('offline'), findsOneWidget);
    expect(find.byKey(const Key('goproxy-open-pc-m2')), findsNothing);
    await tester.tap(find.byKey(const Key('goproxy-open-pc-m1')));
    await tester.pumpAndSettle();
    expect(opened?.id, 'm1');
  });
}
