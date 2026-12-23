import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/goproxy/ui/pc_pages.dart';
import 'package:codeview/goproxy/ui/routing_page.dart';

import 'fake_goproxy.dart';

/// Counts who follows GoProxy live.
class _Watched extends GoProxyController {
  _Watched(GoProxyController gp, FakeGoProxy fake)
    : super(
        store: gp.store,
        clientFor: (_) => fake,
        webClientFor: (_, _) => fake,
        login: (_, _, _) async =>
            const GoProxyLogin(token: 'sess', mustChangePassword: false),
      );
  int watchers = 0;

  @override
  void startLive() => watchers++;

  @override
  void stopLive() => watchers--;
}

/// Sends the app through the states Android sends it through.
Future<void> _app(WidgetTester tester, {required bool inFront}) async {
  for (final state
      in inFront
          ? const [
              AppLifecycleState.hidden,
              AppLifecycleState.inactive,
              AppLifecycleState.resumed,
            ]
          : const [
              AppLifecycleState.inactive,
              AppLifecycleState.hidden,
              AppLifecycleState.paused,
            ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }
}

void main() {
  late FakeGoProxy fake;
  late _Watched gp;

  const open = '/api/requests/active';

  Map<String, Object?> pc(String id) => {
    'id': id,
    'name': 'PC $id',
    'host': '192.0.2.10',
    'confirmed': true,
    'status': {'online': true, 'checked': '2026-12-18T11:00:00Z'},
  };

  setUp(() async {
    fake = FakeGoProxy();
    fake.answers.addAll({
      'GET $open': (_) => {'active': <Object?>[]},
      'GET /api/stats': (_) => {
        'stats': {'totalRequests': 1},
      },
      'GET /api/stats/series': (_) => <String, Object?>{},
      'GET /api/stats/providers': (_) => <String, Object?>{},
      'GET /api/sessions': (_) => {'sessions': <Object?>[]},
      'GET /api/machines': (_) => {
        'machines': [pc('m1'), pc('m2')],
      },
      'POST /api/machines/m1/check': (_) => <String, Object?>{},
      'POST /api/machines/m2/check': (_) => <String, Object?>{},
    });
    gp = _Watched(await fakeController(fake), fake);
    await gp.load();
  });

  Future<void> pumpScreen(WidgetTester tester) => pumpOnPhone(
    tester,
    GoProxyScreen(controller: gp, onOpenPc: (_) async {}),
  );

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await settle(tester);
  }

  testWidgets('in the background GoProxy is not asked; back in front once, '
      'then again and again', (tester) async {
    await pumpScreen(tester);
    expect(gp.watchers, 1);
    var asked = fake.readsOf(open);
    await tester.pump(const Duration(seconds: 2));
    expect(fake.readsOf(open), asked + 1);

    await _app(tester, inFront: false);
    expect(gp.watchers, 0);
    final reads = fake.reads.length;
    await tester.pump(const Duration(seconds: 40));
    expect(fake.reads, hasLength(reads));

    asked = fake.readsOf(open);
    final states = fake.readsOf('/api/state');
    await _app(tester, inFront: true);
    expect(gp.watchers, 1);
    expect(fake.readsOf(open), asked + 1);
    expect(fake.readsOf('/api/state'), states + 1);
    await tester.pump(const Duration(seconds: 2));
    expect(fake.readsOf(open), asked + 2);
    await tester.pumpWidget(const SizedBox());
    expect(gp.watchers, 0);
  });

  testWidgets('beside another app it goes on', (tester) async {
    await pumpScreen(tester);
    final asked = fake.readsOf(open);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 2));
    expect(fake.readsOf(open), asked + 1);
    expect(gp.watchers, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('under another page GoProxy is not asked, under a dialog it is', (
    tester,
  ) async {
    await pumpScreen(tester);
    final context = tester.element(find.byType(GoProxyScreen));
    final nav = Navigator.of(context);

    showDialog<void>(context: context, builder: (_) => const Text('ask'));
    await settle(tester);
    var asked = fake.readsOf(open);
    await tester.pump(const Duration(seconds: 2));
    expect(fake.readsOf(open), asked + 1);
    nav.pop();
    await settle(tester);

    nav.push(MaterialPageRoute<void>(builder: (_) => const Text('page')));
    await settle(tester);
    expect(gp.watchers, 0);
    final reads = fake.reads.length;
    await tester.pump(const Duration(seconds: 40));
    expect(fake.reads, hasLength(reads));

    asked = fake.readsOf(open);
    nav.pop();
    await settle(tester);
    expect(gp.watchers, 1);
    expect(fake.readsOf(open), greaterThan(asked));
  });

  testWidgets('a page that shows the state follows it by itself', (
    tester,
  ) async {
    await pumpScreen(tester);
    final nav = Navigator.of(tester.element(find.byType(GoProxyScreen)));
    nav.push(
      MaterialPageRoute<void>(builder: (_) => RoutingPage(controller: gp)),
    );
    await settle(tester);
    expect(gp.watchers, 1);
    nav.pop();
    await settle(tester);
    expect(gp.watchers, 1);
  });

  testWidgets('a tab reads when it is opened, and only while it is open', (
    tester,
  ) async {
    await pumpScreen(tester);
    expect(fake.readsOf('/api/sessions'), 0);
    expect(fake.readsOf('/api/machines'), 0);
    await tab(tester, 'Sessions');
    expect(fake.readsOf('/api/sessions'), 1);
    final asked = fake.readsOf(open);
    await tester.pump(const Duration(seconds: 15));
    expect(fake.readsOf('/api/sessions'), 2);
    expect(fake.readsOf(open), asked);
    await tab(tester, 'Overview');
    await tester.pump(const Duration(seconds: 30));
    expect(fake.readsOf('/api/sessions'), 2);
    expect(fake.readsOf(open), greaterThan(asked));
  });

  group('the PC list', () {
    int checks() => fake.writes.where((w) => w.contains('/check')).length;

    testWidgets('is read when its tab is opened and every 30 s, also '
        'without a web login', (tester) async {
      await pumpScreen(tester);
      await tab(tester, 'PCs');
      expect(fake.readsOf('/api/machines'), 1);
      fake.answers['GET /api/machines'] = (_) => {
        'machines': [
          {...pc('m1'), 'name': 'Renamed'},
        ],
      };
      await tester.pump(const Duration(seconds: 30));
      await settle(tester);
      expect(find.text('Renamed'), findsOneWidget);
      await tab(tester, 'Overview');
      await tab(tester, 'PCs');
      expect(fake.readsOf('/api/machines'), 3);
    });

    Future<void> signedIn(WidgetTester tester) => tester.runAsync(
      () => gp.withWeb(
        () async => const GoProxyPassword('adminpw'),
        (_, _) async => true,
      ),
    );

    testWidgets('checks the PCs as often as GoProxy says, as it says now', (
      tester,
    ) async {
      await signedIn(tester);
      // The state is not known yet when the list opens.
      fake.answers['GET /api/state'] = (_) => {
        'version': '1.1.0',
        'settings': {'machineCheckSec': 0},
      };
      await pumpOnPhone(
        tester,
        PcListTab(controller: gp, onOpenPc: (_) async {}),
      );
      await tester.runAsync(gp.refresh);
      expect(gp.state!.machineCheckSec, 0);
      await tester.pump(const Duration(minutes: 3));
      expect(checks(), 0);

      fake.answers['GET /api/state'] = (_) => {
        'version': '1.1.0',
        'settings': {'machineCheckSec': 30},
      };
      await tester.runAsync(gp.refresh);
      await tester.pump(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 31));
      expect(checks(), greaterThanOrEqualTo(2));
    });

    testWidgets('does not check the PCs in the background', (tester) async {
      await signedIn(tester);
      await pumpOnPhone(
        tester,
        PcListTab(controller: gp, onOpenPc: (_) async {}),
      );
      await _app(tester, inFront: false);
      await tester.pump(const Duration(minutes: 3));
      expect(checks(), 0);
      await _app(tester, inFront: true);
      await tester.pump(const Duration(seconds: 61));
      expect(checks(), 2);
    });
  });
}
