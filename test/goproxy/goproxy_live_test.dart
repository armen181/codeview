import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';

/// GoProxy's snapshot, as each test sets it.
class _Snapshots extends GoProxyClient {
  _Snapshots(String url) : super(adminUrl: url, token: 'gpx_1');
  int stateCalls = 0;
  Object answer = {'version': 'polled'};

  /// Holds the next answers back until it completes.
  Completer<void>? hold;

  @override
  Future<GpState> state() async {
    stateCalls++;
    final now = answer;
    await hold?.future;
    if (now is GoProxyException) throw now;
    return GpState.fromJson({
      ...now as Map<String, Object?>,
      // GoProxy's clock: new in every answer.
      'time': '2026-12-18T10:00:00.${stateCalls}Z',
    });
  }
}

/// GoProxy's event stream on a random port.
class _Events {
  _Events(this.server, this.answer) {
    server.listen((request) async {
      asked.add(DateTime.now());
      tokens.add(request.headers.value('authorization'));
      await answer(request);
    });
  }

  final HttpServer server;
  Future<void> Function(HttpRequest request) answer;
  final asked = <DateTime>[];
  final tokens = <String?>[];
  final sinks = <HttpResponse>[];

  String get url => 'http://127.0.0.1:${server.port}';

  static Future<_Events> start([
    Future<void> Function(HttpRequest request)? answer,
  ]) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    late final _Events events;
    return events = _Events(server, answer ?? (r) => events.open(r));
  }

  /// The stream opens with the snapshot, like GoProxy's.
  Future<void> open(HttpRequest request) async {
    request.response.headers.contentType = ContentType('text', 'event-stream');
    request.response.bufferOutput = false;
    sinks.add(request.response);
    await send('state', {'version': 'live-${sinks.length}'});
  }

  Future<void> send(String event, Map<String, Object?> data) async {
    sinks.last.write('event: $event\ndata: ${jsonEncode(data)}\n\n');
    await sinks.last.flush();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    HttpOverrides.global = null;
    SharedPreferences.setMockInitialValues({});
  });

  late _Snapshots client;

  Future<GoProxyController> controller(
    String url, {
    Duration retry = const Duration(milliseconds: 100),
    Duration silence = const Duration(seconds: 40),
    Duration poll = const Duration(minutes: 1),
    Duration busyGap = const Duration(milliseconds: 50),
  }) async {
    final store = SettingsStore();
    await store.setGoProxy(
      GoProxyConnection(adminUrl: url, proxyUrl: url, deviceToken: 'gpx_1'),
    );
    client = _Snapshots(url);
    final gp = GoProxyController(
      store: store,
      clientFor: (_) => client,
      liveRetry: retry,
      liveSilence: silence,
      livePoll: poll,
      liveRefreshGap: const Duration(milliseconds: 50),
      liveBusyGap: busyGap,
    );
    addTearDown(gp.dispose);
    await gp.load();
    return gp;
  }

  test('live: the stream\'s state replaces the snapshot, other events '
      'refresh it, notices are surfaced, a close reconnects', () async {
    final events = await _Events.start();
    final gp = await controller(events.url);
    final notices = <String>[];
    final sub = gp.notices.listen(notices.add);
    addTearDown(sub.cancel);

    gp.startLive();
    await _until(() => gp.state?.version == 'live-1');
    expect(gp.live, isTrue);
    expect(events.tokens.single, 'Bearer gpx_1');

    // Any other event: a (throttled) refresh of the snapshot.
    await events.send('request.done', {
      'request': {'status': 200},
    });
    events.sinks.last.write(': keepalive\n\n');
    await events.send('all.limited', {'message': 'all accounts limited: a, b'});
    await events.send('account.state', {
      'accountId': 'a1',
      'state': 'rate-limited',
    });
    await _until(() => client.stateCalls > 0 && notices.length >= 2);
    expect(notices.first, contains('all accounts limited'));
    expect(notices[1], contains('rate-limited'));

    // The server ends the stream: codeview reconnects.
    await events.sinks.last.close();
    await _until(() => events.asked.length >= 2 && gp.live);

    gp.stopLive();
    await Future<void>.value();
    expect(gp.live, isFalse);
  });

  // A page ends it while Flutter builds or takes the page away: telling the
  // other pages at that moment is an error ("setState() called during build").
  test(
    'the end of live is told when the page is done, not in between',
    () async {
      final events = await _Events.start();
      final gp = await controller(events.url);
      gp.startLive();
      await _until(() => gp.live);
      var told = 0;
      gp.addListener(() => told++);

      gp.stopLive();
      expect(told, 0);
      await Future<void>.value();
      expect(told, 1);
      expect(gp.live, isFalse);

      // Another page took over meanwhile: the stream goes on.
      gp.startLive();
      await _until(() => gp.live);
      final asked = events.asked.length;
      gp
        ..stopLive()
        ..startLive();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(gp.live, isTrue);
      expect(events.asked, hasLength(asked));

      // Closed at once after the last page.
      gp.stopLive();
    },
  );

  group('a stream GoProxy says nothing on', () {
    test('is dead: no longer live, and opened again', () async {
      final events = await _Events.start();
      final gp = await controller(
        events.url,
        silence: const Duration(milliseconds: 600),
      );
      final live = <bool>[];
      gp.addListener(() {
        if (live.isEmpty || live.last != gp.live) live.add(gp.live);
      });
      gp.startLive();
      await _until(() => events.asked.length >= 2);
      expect(live.take(2), [true, false]);
    });

    test('stays while its keepalive lines come', () async {
      final events = await _Events.start();
      final gp = await controller(
        events.url,
        silence: const Duration(milliseconds: 900),
      );
      gp.startLive();
      await _until(() => gp.live);
      for (var i = 0; i < 15; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        events.sinks.last.write(': keepalive\n\n');
        await events.sinks.last.flush();
      }
      expect(gp.live, isTrue);
      expect(events.asked, hasLength(1));
    });

    test('is dead also when not even the first answer comes', () async {
      final events = await _Events.start((_) => Completer<void>().future);
      final gp = await controller(
        events.url,
        silence: const Duration(milliseconds: 400),
      );
      gp.startLive();
      await _until(() => events.asked.length >= 2);
      expect(gp.live, isFalse);
    });
  });

  test('a GoProxy that is away is tried less and less often', () async {
    final events = await _Events.start((r) async {
      r.response.statusCode = 503;
      await r.response.close();
    });
    final gp = await controller(
      events.url,
      retry: const Duration(milliseconds: 60),
    );
    gp.startLive();
    // 60, 120, 240, 480 … ms: without the growing wait about 25 tries.
    await _until(() => events.asked.length >= 3);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    expect(events.asked.length, inInclusiveRange(3, 7));

    // Back again: the next loss starts with the short wait.
    events.answer = events.open;
    await _until(() => gp.live);
    final before = events.asked.length;
    await events.sinks.last.close();
    await _until(() => events.asked.length > before);
    expect(
      events.asked.last.difference(events.asked[before - 1]),
      lessThan(const Duration(milliseconds: 1500)),
    );
  });

  test('GoProxy is there again: the stream does not wait any longer', () async {
    final events = await _Events.start((r) async {
      r.response.statusCode = 503;
      await r.response.close();
    });
    final gp = await controller(events.url, retry: const Duration(seconds: 30));
    client.answer = const GoProxyException(0, 'Cannot reach');
    gp.startLive();
    await gp.refresh();
    await _until(() => events.asked.length == 1);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    events.answer = events.open;
    client.answer = {'version': 'back'};
    await gp.refresh();
    await _until(() => gp.live);
  });

  test('a token GoProxy refuses is not sent again; a new connection '
      'is followed', () async {
    final refusing = await _Events.start((r) async {
      r.response.statusCode = 401;
      await r.response.close();
    });
    final gp = await controller(
      refusing.url,
      retry: const Duration(milliseconds: 40),
      poll: const Duration(milliseconds: 40),
    );
    client.answer = const GoProxyException(401, 'invalid token');
    gp.startLive();
    await _until(() => gp.refused);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(refusing.asked, hasLength(1));
    expect(client.stateCalls, 1);

    final events = await _Events.start();
    await gp.setConnection(
      GoProxyConnection(
        adminUrl: events.url,
        proxyUrl: events.url,
        deviceToken: 'gpx_2',
      ),
    );
    await _until(() => gp.live);
    expect(events.tokens.single, 'Bearer gpx_2');
    expect(gp.refused, isFalse);
  });

  test('two open pages: the stream ends with the last one; without the '
      'stream the snapshot is read now and then', () async {
    final events = await _Events.start();
    final gp = await controller(
      events.url,
      poll: const Duration(milliseconds: 100),
    );
    gp
      ..startLive()
      ..startLive();
    await _until(() => gp.live);
    gp.stopLive();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(gp.live, isTrue);
    expect(events.asked, hasLength(1));
    expect(client.stateCalls, 0, reason: 'live: no reads by the clock');

    events.answer = (r) async {
      r.response.statusCode = 404;
      await r.response.close();
    };
    await events.sinks.last.close();
    await _until(() => client.stateCalls >= 3);

    gp.stopLive();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final reads = client.stateCalls;
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(client.stateCalls, reads);
  });

  group('refresh', () {
    late GoProxyController gp;
    setUp(() async => gp = await controller('http://127.0.0.1:9'));

    test('asked during a read (which may be older than the change): once '
        'more after it', () async {
      final hold = client.hold = Completer<void>();
      final first = gp.refresh();
      client.answer = {'version': 'after the change'};
      final second = gp.refresh();
      final third = gp.refresh();
      hold.complete();
      await first;
      expect(gp.state!.version, 'polled');
      await second;
      expect(gp.state!.version, 'after the change');
      await third;
      expect(client.stateCalls, 2);
    });

    test('an answer from before a new connection does not count', () async {
      final hold = client.hold = Completer<void>();
      final read = gp.refresh();
      await gp.setConnection(const GoProxyConnection.none());
      hold.complete();
      await read;
      expect(gp.state, isNull);
    });

    test('the pages hear of it only when something changed', () async {
      var heard = 0;
      gp.addListener(() => heard++);
      await gp.refresh();
      expect(heard, 1);
      await gp.refresh();
      await gp.refresh();
      expect(heard, 1);
      client.answer = {'version': 'new'};
      await gp.refresh();
      expect(heard, 2);
      client.answer = const GoProxyException(0, 'Cannot reach');
      await gp.refresh();
      expect(heard, 3);
      client.answer = {'version': 'new'};
      await gp.refresh();
      expect(heard, 4);
      expect(gp.error, isNull);
    });

    test('says that it runs, to those who want to know', () async {
      final seen = <bool>[];
      gp.refreshing.addListener(() => seen.add(gp.refreshing.value));
      await gp.refresh();
      expect(seen, [true, false]);
    });
  });

  test('events of work that goes on ask for the snapshot seldom, others '
      'soon', () async {
    final events = await _Events.start();
    final gp = await controller(
      events.url,
      busyGap: const Duration(milliseconds: 1500),
    );
    gp.startLive();
    await _until(() => gp.live);
    for (var i = 0; i < 8; i++) {
      await events.send('request.active', {'active': {}});
      await events.send('machine.job', {'jobId': 'j1'});
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    expect(client.stateCalls, 0);
    // The end of a request is news: read soon, not after the long gap.
    final at = DateTime.now();
    await events.send('request.done', {'request': {}});
    await _until(() => client.stateCalls == 1);
    expect(
      DateTime.now().difference(at),
      lessThan(const Duration(milliseconds: 700)),
    );
    await events.send('request.active', {'active': {}});
    await _until(() => client.stateCalls == 2);
  });
}

Future<void> _until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 10));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
