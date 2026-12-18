import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/goproxy_models.dart';

class _Counting extends GoProxyClient {
  _Counting(String url) : super(adminUrl: url, token: 'gpx_1');
  int stateCalls = 0;

  @override
  Future<GpState> state() async {
    stateCalls++;
    return GpState.fromJson({'version': 'polled'});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => HttpOverrides.global = null);

  test('live: the stream\'s state replaces the snapshot, other events '
      'refresh it, notices are surfaced, a close reconnects', () async {
    SharedPreferences.setMockInitialValues({});
    final auth = <String?>[];
    final sinks = <HttpResponse>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path != '/api/events') {
        request.response.statusCode = 404;
        await request.response.close();
        return;
      }
      auth.add(request.headers.value('authorization'));
      request.response.headers.contentType = ContentType(
        'text',
        'event-stream',
      );
      request.response.bufferOutput = false;
      sinks.add(request.response);
      request.response.write(
        'event: state\ndata: ${jsonEncode({
          'version': 'live-1',
          'routing': {'paused': true},
        })}\n\n',
      );
      await request.response.flush();
    });
    final url = 'http://127.0.0.1:${server.port}';
    final store = SettingsStore();
    await store.setGoProxy(
      GoProxyConnection(adminUrl: url, proxyUrl: url, deviceToken: 'gpx_1'),
    );
    final client = _Counting(url);
    final gp = GoProxyController(
      store: store,
      clientFor: (_) => client,
      liveRetry: const Duration(milliseconds: 100),
      liveRefreshGap: const Duration(milliseconds: 50),
    );
    await gp.load();
    final notices = <String>[];
    final sub = gp.notices.listen(notices.add);
    addTearDown(sub.cancel);

    gp.startLive();
    await _until(() => gp.state?.version == 'live-1');
    expect(gp.live, isTrue);
    expect(gp.state!.paused, isTrue);
    expect(auth.single, 'Bearer gpx_1');

    // Any other event: a (throttled) refresh of the snapshot.
    sinks.last
      ..write('event: request.done\ndata: {"request":{"status":200}}\n\n')
      ..write(': keepalive\n\n')
      ..write(
        'event: all.limited\ndata: {"message":"all accounts limited: a, b"}\n\n',
      )
      ..write(
        'event: account.state\ndata: {"accountId":"a1","state":"rate-limited"}\n\n',
      );
    await sinks.last.flush();
    await _until(() => client.stateCalls > 0 && notices.length >= 2);
    expect(notices.first, contains('all accounts limited'));
    expect(notices[1], contains('rate-limited'));

    // The server ends the stream: codeview reconnects.
    await sinks.last.close();
    await _until(() => auth.length >= 2);

    gp.stopLive();
    expect(gp.live, isFalse);
  });
}

Future<void> _until(bool Function() ok) async {
  final end = DateTime.now().add(const Duration(seconds: 5));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) fail('timed out');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
