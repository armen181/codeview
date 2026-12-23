import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/goproxy_screen.dart';
import 'package:codeview/goproxy/ui/notifications_page.dart';

import 'fake_goproxy.dart';

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;

  setUp(() async {
    fake = FakeGoProxy();
    fake.answers['GET /api/state'] = (_) => {'version': '1.1.0'};
    gp = await fakeController(fake);
  });

  group('Notifications', () {
    late List<Map<String, Object?>> events;
    setUp(() {
      events = [
        {
          'type': 'all.limited',
          'title': 'All accounts limited',
          'message': 'The first one is back at 18:00',
          'severity': 'error',
          'time': DateTime.now().toUtc().toIso8601String(),
        },
      ];
      fake.answers['GET /api/events/history'] = (_) => {'events': events};
    });

    testWidgets('under More: what GoProxy reported, new ones as they come', (
      tester,
    ) async {
      await pumpOnPhone(
        tester,
        GoProxyScreen(controller: gp, onOpenPc: (_) async {}),
      );
      await tester.tap(find.text('More'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('goproxy-more-notifications')));
      await settle(tester);
      expect(find.text('All accounts limited'), findsOneWidget);
      expect(find.text('The first one is back at 18:00'), findsOneWidget);

      final states = fake.readsOf('/api/state');
      events = [
        {
          'title': 'Remote PC job done',
          'message': 'Office',
          'severity': 'info',
        },
        ...events,
      ];
      gp.onLiveEvent('notification', '{"type":"notification","title":"x"}');
      await settle(tester);
      expect(find.text('Remote PC job done'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(fake.readsOf('/api/state'), states, reason: 'no need for it');
    });

    testWidgets('none yet', (tester) async {
      events = [];
      await pumpOnPhone(tester, NotificationsPage(controller: gp));
      expect(find.textContaining('Nothing was reported'), findsOneWidget);
    });

    testWidgets('an older GoProxy has none', (tester) async {
      fake.answers.remove('GET /api/events/history');
      await pumpOnPhone(tester, NotificationsPage(controller: gp));
      expect(find.textContaining('Update GoProxy'), findsOneWidget);
    });
  });
}
