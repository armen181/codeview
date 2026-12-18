import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_models.dart';

void main() {
  test('stats: token mix, cache hit = cache read ÷ input, model/user/session '
      'details, oldest record', () {
    final s = GpStats.fromJson({
      'stats': {
        'totalRequests': 10,
        'totalTokens': 1000,
        'totalTokensIn': 800,
        'totalTokensOut': 200,
        'freshInputTokens': 200,
        'cacheReadTokens': 600,
        'cacheWriteTokens': 50,
        'speedSamples': 0,
        'speedTps': 40.0,
        'oldestRecord': '2026-11-01T00:00:00Z',
        'users': [
          {'userId': 'u1', 'userName': 'codeview'},
        ],
        'perModel': {
          'kimi-k3': {
            'model': 'kimi-k3',
            'provider': 'opencode',
            'requests': 3,
            'tokens': 900,
            'tokensIn': 800,
            'cacheReadTokens': 600,
            'errorRequests': 1,
            'tps': 55.0,
            'speedSamples': 3,
            'firstTokenMs': 700,
            'estimatedCost': 1.5,
          },
        },
        'perUser': {
          'u1': {
            'userId': 'u1',
            'userName': 'codeview',
            'requests': 3,
            'tokens': 900,
            'tokensIn': 800,
            'cacheReadTokens': 600,
            'tps': 50.0,
            'speedSamples': 2,
            'monthlyBudget': 20.0,
          },
        },
        'perSession': {
          's1': {
            'id': 's1',
            'name': 'Fix',
            'requests': 2,
            'tokens': 500,
            'tokensIn': 400,
            'cacheReadTokens': 300,
            'errorRequests': 1,
            'tps': 30.0,
            'speedSamples': 1,
            'firstTokenMs': 900,
            'firstSeen': '2026-12-18T10:00:00Z',
            'lastSeen': '2026-12-18T11:00:00Z',
          },
        },
      },
      'errorsClearedAt': '2026-12-18T09:00:00Z',
    });
    expect(s.freshInput, 200);
    expect(s.cacheRead, 600);
    expect(s.cacheWrite, 50);
    expect(s.cacheHitPercent, 75.0);
    expect(s.speedMeasured, isFalse); // speedSamples 0
    expect(s.oldestRecord, DateTime.utc(2026, 11, 1));
    expect(s.errorsClearedAt, DateTime.utc(2026, 12, 18, 9));
    expect(s.userList.single.name, 'codeview');
    final m = s.models.single;
    expect(m.provider, 'opencode');
    expect(m.errors, 1);
    expect(m.cacheHitPercent, 75.0);
    expect(m.tps, 55.0);
    expect(m.firstTokenMs, 700);
    expect(s.users.single.monthlyBudget, 20.0);
    expect(s.users.single.cacheHitPercent, 75.0);
    final ses = s.sessions.single;
    expect(ses.errors, 1);
    expect(ses.cacheHitPercent, 75.0);
    expect(ses.firstSeen, DateTime.utc(2026, 12, 18, 10));
    expect(ses.tps, 30.0);
  });

  test('provider window: period, tokens, GoProxy usage and the provider '
      'reading', () {
    final w = GpProviderLimits.fromJson({
      'userFiltered': true,
      'accounts': [
        {
          'id': 'a1',
          'name': 'OD',
          'provider': 'open-design',
          'tier': 'pro',
          'windows': [
            {
              'label': '7-day limit',
              'seconds': 604800,
              'start': '2026-12-15T00:00:00Z',
              'resetsAt': '2026-12-22T00:00:00Z',
              'sliding': false,
              'provider': {
                'percent': 30.0,
                'used': 3000.0,
                'limit': 10000.0,
                'unit': 'credits',
                'readAt': '2026-12-18T11:00:00Z',
              },
              'goproxy': {
                'requests': 9,
                'errors': 2,
                'freshInput': 100,
                'cached': 900,
                'cacheWrite': 10,
                'output': 50,
                'listUsd': 0.31,
                'charged': 0.30,
                'unpriced': 1,
              },
              'goproxyCredits': 3300.0,
            },
          ],
        },
      ],
    });
    expect(w.userFiltered, isTrue);
    expect(w.accounts.single.tier, 'pro');
    final win = w.accounts.single.windows.single;
    expect(win.sliding, isFalse);
    expect(win.start, DateTime.utc(2026, 12, 15));
    expect(win.seconds, 604800);
    expect(win.freshInput, 100);
    expect(win.cached, 900);
    expect(win.cacheWrite, 10);
    expect(win.output, 50);
    expect(win.listUsd, 0.31);
    expect(win.unpriced, 1);
    expect(win.goproxyCredits, 3300.0);
    expect(win.readAt, DateTime.utc(2026, 12, 18, 11));
    // (3300 − 3000) / 3000.
    expect(win.creditGapPercent, closeTo(10.0, 1e-9));
  });

  test('failed: cleared rows, session, the clear mark', () {
    final f = GpFailed.fromJson({
      'failed': [
        {
          'time': '2026-12-18T08:00:00Z',
          'model': 'm',
          'provider': 'opencode',
          'status': 500,
          'error': 'x',
          'cleared': true,
          'sessionId': 's1',
        },
      ],
      'total': 1,
      'clearedCount': 1,
      'errorsClearedAt': '2026-12-18T09:00:00Z',
    });
    expect(f.items.single.cleared, isTrue);
    expect(f.items.single.sessionId, 's1');
    expect(f.errorsClearedAt, DateTime.utc(2026, 12, 18, 9));
  });

  test('calls: series with session window, failed filters, clear + undo, '
      'window requests and CSV, providers for a user', () async {
    final log = <String>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      final raw = await utf8.decoder.bind(request).join();
      log.add('${request.method} ${request.uri}${raw.isEmpty ? '' : ' $raw'}');
      final path = request.uri.path;
      final csv = request.uri.queryParameters['format'] == 'csv';
      request.response.headers.contentType = csv
          ? ContentType.text
          : ContentType.json;
      request.response.write(switch (path) {
        '/api/actions/clear-errors' => jsonEncode({
          'ok': true,
          'errorsClearedAt': '2026-12-18T12:00:00Z',
          'previous': '2026-12-18T09:00:00Z',
        }),
        '/api/stats/providers/requests' when csv => 'time,model\nt,m\n',
        '/api/stats/providers/requests' => jsonEncode({
          'requests': [
            {
              'time': '2026-12-18T11:00:00Z',
              'model': 'm',
              'status': 200,
              'input': 10,
              'cached': 5,
              'freshInput': 5,
              'output': 3,
              'listUsd': 0.01,
              'charged': 0.01,
              'priced': true,
              'latencyMs': 900,
            },
          ],
        }),
        _ => '{}',
      });
      await request.response.close();
    });
    final api = GoProxyClient(
      adminUrl: 'http://127.0.0.1:${server.port}',
      token: 't',
    );
    await api.statsSeries(
      hours: 24,
      userId: 'u1',
      sessionId: 's1',
      from: DateTime.utc(2026, 12, 18, 10),
      to: DateTime.utc(2026, 12, 18, 11, 1),
    );
    await api.failed(hours: 0, userId: 'u1', model: 'kimi-k3', cleared: true);
    final mark = await api.clearErrors();
    expect(mark.previous, '2026-12-18T09:00:00Z');
    await api.undoClearErrors(mark.previous);
    await api.providerLimits(userId: 'u1');
    final from = DateTime.utc(2026, 12, 15);
    final to = DateTime.utc(2026, 12, 18, 12);
    final rows = await api.windowRequests('a1', from: from, to: to);
    expect(rows.single.charged, 0.01);
    expect(rows.single.status, 200);
    expect(
      await api.windowRequestsCsv('a1', from: from, to: to),
      startsWith('time,model'),
    );
    expect(log, [
      'GET /api/stats/series?hours=24&userId=u1&sessionId=s1'
          '&from=2026-12-18T10:00:00Z&to=2026-12-18T11:01:00Z',
      'GET /api/stats/failed?hours=0&limit=500&userId=u1&model=kimi-k3'
          '&cleared=1',
      'POST /api/actions/clear-errors {}',
      'POST /api/actions/clear-errors {"until":"2026-12-18T09:00:00Z"}',
      'GET /api/stats/providers?userId=u1',
      'GET /api/stats/providers/requests?account=a1'
          '&from=2026-12-15T00:00:00Z&to=2026-12-18T12:00:00Z',
      'GET /api/stats/providers/requests?account=a1'
          '&from=2026-12-15T00:00:00Z&to=2026-12-18T12:00:00Z&format=csv',
    ]);
  });
}
