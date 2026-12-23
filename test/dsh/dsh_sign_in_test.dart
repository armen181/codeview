import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/dsh/dsh_sign_in.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/models/server.dart';

Server _dsh(String url, {String id = 'goproxy-dsh-pc1'}) =>
    Server(id: id, name: 'PC1 · DSH', url: url, type: ServerType.dsh);

class _Harness {
  _Harness({this.ready = true, this.reply});

  bool ready;
  Future<String?> Function(String id)? reply;
  final asked = <String>[];
  DateTime now = DateTime(2026, 12, 19, 12);

  late final signIn = DshSignIn(
    goProxyReady: () => ready,
    fetchLink: (_, id) {
      asked.add(id);
      return reply!(id);
    },
    now: () => now,
  );
}

/// A GoProxy whose PC answers DSH at [lanLink]; null = GoProxy is not asked.
class _Links extends GoProxyClient {
  _Links({this.lanLink}) : super(adminUrl: 'http://gp');

  final String? lanLink;
  final calls = <String>[];

  @override
  Future<String> dshLogin(String id, {String? password}) async {
    calls.add('login $id $password');
    return lanLink!;
  }

  @override
  Future<String> dshOpen(String id, {String? password}) async {
    calls.add('open $id $password');
    return 'http://gp:4883/pc/$id/dsh/?gp_ticket=t';
  }
}

void main() {
  group('fetchDshLink', () {
    test("a DSH on the local network: the PC's own link", () async {
      final gp = _Links(lanLink: 'http://192.0.2.5:3080/?token=t');
      final link = await fetchDshLink(gp, _dsh('http://192.0.2.5:3080/'), 'a');
      expect(link, 'http://192.0.2.5:3080/?token=t');
      expect(gp.calls, ['login a null']);
    });

    test('a server through GoProxy: a one-time link', () async {
      final gp = _Links();
      final server = _dsh('http://gp:4883/pc/a/dsh/');
      final link = await fetchDshLink(gp, server, 'a', password: 'pw');
      expect(link, 'http://gp:4883/pc/a/dsh/?gp_ticket=t');
      expect(gp.calls, ['open a pw']);
    });

    test('DSH now answers only on the PC itself: through GoProxy', () async {
      for (final host in ['127.0.0.1', 'localhost', '[::1]']) {
        final gp = _Links(lanLink: 'http://$host:3080/?token=t');
        final server = _dsh('http://192.0.2.5:3080/');
        final link = await fetchDshLink(gp, server, 'a');
        expect(link, contains('gp_ticket'), reason: host);
      }
    });
  });

  test('a link through GoProxy moves the server there', () async {
    final h = _Harness(
      reply: (_) async => 'http://gp:4883/pc/pc1/dsh/?gp_ticket=t',
    );
    final r = await h.signIn.run(_dsh('http://192.0.2.5:3080/'));
    expect((r as DshSignInLoad).serverUrl, 'http://gp:4883/pc/pc1/dsh/');
  });

  test('importedDshServerId and dshMachineIdOf are inverse', () {
    expect(importedDshServerId('pc1'), 'goproxy-dsh-pc1');
    expect(dshMachineIdOf(_dsh('http://h:3080/')), 'pc1');
    expect(dshMachineIdOf(_dsh('http://h:3080/', id: '123')), isNull);
    expect(
      dshMachineIdOf(
        const Server(id: 'goproxy-dsh-pc1', name: 'x', url: 'http://h:1'),
      ),
      isNull,
    );
  });

  test('manual server is asked to paste', () async {
    final h = _Harness();
    final r = await h.signIn.run(_dsh('http://h:3080/', id: '123'));
    expect(r, isA<DshNotice>());
    expect((r as DshNotice).message, contains('paste the login link'));
    expect(h.asked, isEmpty);
  });

  test('GoProxy not connected offers GoProxy', () async {
    final h = _Harness(ready: false);
    final r = await h.signIn.run(_dsh('http://h:3080/')) as DshNotice;
    expect(r.offerGoProxy, isTrue);
    expect(r.message, contains('Connect GoProxy'));
    expect(h.asked, isEmpty);
  });

  test('link loads, address kept', () async {
    final h = _Harness(reply: (_) async => 'http://192.0.2.5:3080/?token=t');
    final r = await h.signIn.run(_dsh('http://192.0.2.5:3080/'));
    expect(r, isA<DshSignInLoad>());
    r as DshSignInLoad;
    expect(r.link.queryParameters['token'], 't');
    expect(r.serverUrl, 'http://192.0.2.5:3080/');
    expect(h.asked, ['pc1']);
  });

  test('link on another host moves the server', () async {
    final h = _Harness(reply: (_) async => 'http://192.0.2.5:3080/?token=t');
    final r = await h.signIn.run(_dsh('http://pc.lan:3080/')) as DshSignInLoad;
    expect(r.serverUrl, 'http://192.0.2.5:3080/');
  });

  test('second attempt within 60 s is a notice, force bypasses it', () async {
    final h = _Harness(reply: (_) async => 'http://192.0.2.5:3080/?token=t');
    final server = _dsh('http://192.0.2.5:3080/');
    expect(await h.signIn.run(server), isA<DshSignInLoad>());
    h.now = h.now.add(const Duration(seconds: 30));
    final again = await h.signIn.run(server);
    expect(again, isA<DshNotice>());
    expect((again as DshNotice).message, contains('did not accept'));
    expect(h.asked, ['pc1']);
    expect(await h.signIn.run(server, force: true), isA<DshSignInLoad>());
    h.now = h.now.add(const Duration(seconds: 61));
    expect(await h.signIn.run(server), isA<DshSignInLoad>());
    expect(h.asked, hasLength(3));
  });

  test('cancelled prompt is a notice', () async {
    final h = _Harness(reply: (_) async => null);
    final r = await h.signIn.run(_dsh('http://h:3080/')) as DshNotice;
    expect(r.message, 'Sign-in cancelled.');
  });

  test("409 shows GoProxy's reason", () async {
    final h = _Harness(
      reply: (_) async => throw const GoProxyException(
        409,
        'DSH has not printed its login link yet; try again in a few seconds',
      ),
    );
    final r = await h.signIn.run(_dsh('http://h:3080/')) as DshNotice;
    expect(r.message, contains('try again in a few seconds'));
    expect(r.offerGoProxy, isTrue);
  });

  test('sign-ins run one at a time', () async {
    final first = Completer<String?>();
    var calls = 0;
    final signIn = DshSignIn(
      goProxyReady: () => true,
      fetchLink: (_, id) {
        calls++;
        return id == 'pc1'
            ? first.future
            : Future.value('http://192.0.2.6:3080/?token=t');
      },
    );
    final a = signIn.run(_dsh('http://192.0.2.5:3080/'));
    final b = signIn.run(_dsh('http://192.0.2.6:3080/', id: 'goproxy-dsh-pc2'));
    await pumpEventQueue();
    expect(calls, 1, reason: 'the second waits for the first');
    first.complete('http://192.0.2.5:3080/?token=t');
    expect(await a, isA<DshSignInLoad>());
    expect(await b, isA<DshSignInLoad>());
    expect(calls, 2);
  });

  test('unknown PC is a notice', () async {
    final h = _Harness(
      reply: (_) async => throw const GoProxyException(404, 'not found'),
    );
    final r = await h.signIn.run(_dsh('http://h:3080/')) as DshNotice;
    expect(r.message, contains('no longer has this PC'));
  });

  test('GoProxy error is a notice', () async {
    final h = _Harness(
      reply: (_) async => throw const GoProxyException(500, 'boom'),
    );
    final r = await h.signIn.run(_dsh('http://h:3080/')) as DshNotice;
    expect(r.message, 'boom');
  });

  test('an unusable link is a notice', () async {
    final h = _Harness(reply: (_) async => 'http://192.0.2.5:3080/');
    final r = await h.signIn.run(_dsh('http://h:3080/')) as DshNotice;
    expect(r.message, contains("can't use"));
  });
}
