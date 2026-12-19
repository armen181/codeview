import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/vpn/stuck_pages.dart';

void main() {
  group('StuckPagesCheck', () {
    late DateTime now;
    late List<Uri> probed;
    late bool serverAnswers;

    StuckPagesCheck check() => StuckPagesCheck(
      now: () => now,
      probe: (url) async {
        probed.add(url);
        return serverAnswers;
      },
    );

    final hp = Uri.parse('http://192.168.5.144:49374/');
    final i5 = Uri.parse('http://192.168.5.137:49374/');

    setUp(() {
      now = DateTime(2026, 12, 19, 8);
      probed = [];
      serverAnswers = true;
    });

    test('a page waiting on a PC that answers: restart', () async {
      final c = check()..pagesRanWithoutTunnel();
      now = now.add(const Duration(seconds: 15));
      expect(
        await c.shouldRestart([
          PageLoadStatus(url: i5, waiting: false),
          PageLoadStatus(url: hp, waiting: true),
        ]),
        isTrue,
      );
      expect(probed, [hp]);
    });

    test('no restart when the pages never ran without the tunnel', () async {
      // E.g. the app started with the VPN on: pages were held until it was
      // up, so nothing can be stuck.
      final c = check();
      expect(
        await c.shouldRestart([PageLoadStatus(url: hp, waiting: true)]),
        isFalse,
      );
      expect(probed, isEmpty);
    });

    test('no restart once stuck attempts must have ended (~130 s)', () async {
      final c = check()..pagesRanWithoutTunnel();
      now = now.add(const Duration(minutes: 4));
      expect(
        await c.shouldRestart([PageLoadStatus(url: hp, waiting: true)]),
        isFalse,
      );
    });

    test('a PC that does not answer is not a stuck page (no restart)', () {
      return () async {
        serverAnswers = false;
        final c = check()..pagesRanWithoutTunnel();
        expect(
          await c.shouldRestart([PageLoadStatus(url: hp, waiting: true)]),
          isFalse,
        );
      }();
    });

    test('pages that loaded (or failed, or wait for a login) are fine', () {
      return () async {
        final c = check()..pagesRanWithoutTunnel();
        expect(
          await c.shouldRestart([
            PageLoadStatus(url: hp, waiting: false),
            PageLoadStatus(url: i5, waiting: false),
          ]),
          isFalse,
        );
        expect(probed, isEmpty);
      }();
    });

    test('at most one restart per 10 minutes (no restart loop)', () async {
      final c = check()..pagesRanWithoutTunnel();
      final pages = [PageLoadStatus(url: hp, waiting: true)];
      expect(
        await c.shouldRestart(
          pages,
          lastRestart: now.subtract(const Duration(minutes: 3)),
        ),
        isFalse,
      );
      expect(
        await c.shouldRestart(
          pages,
          lastRestart: now.subtract(const Duration(minutes: 11)),
        ),
        isTrue,
      );
    });
  });

  group('probeServer (outside the webview)', () {
    test('true when the port accepts, false when nothing listens', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((s) => s.destroy());
      final url = Uri.parse('http://127.0.0.1:${server.port}/');
      expect(await probeServer(url), isTrue);
      await server.close();
      expect(await probeServer(url), isFalse);
    });
  });
}
