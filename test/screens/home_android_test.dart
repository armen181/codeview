import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:codeview/data/server_store.dart';
import 'package:codeview/models/server.dart';
import 'package:codeview/screens/home_screen.dart';

/// What the home screen does together with the phone: links other apps open,
/// and the servers in the launcher (a long press on codeview's icon).
void main() {
  const shortcuts = MethodChannel('codeview/shortcuts');
  const links = MethodChannel('codeview/links');
  late List<MethodCall> calls;
  late List<Object?> shown;
  late void Function(Uri link) tapForeignLink;

  /// The server a shortcut opened codeview with.
  String? openedWith;
  var handled = true;

  /// Android is busy while an app starts.
  var answersAfter = Duration.zero;

  setUp(() {
    calls = [];
    shown = [];
    openedWith = null;
    handled = true;
    answersAfter = Duration.zero;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(shortcuts, (call) async {
      if (call.method == 'opened') {
        await Future<void>.delayed(answersAfter);
        return openedWith;
      }
      if (call.method == 'show') shown.add(call.arguments);
      return null;
    });
    messenger.setMockMethodCallHandler(links, (call) async {
      calls.add(call);
      return handled;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(shortcuts, null);
      messenger.setMockMethodCallHandler(links, null);
    });
  });

  Server server(String id, {bool tab = false}) => Server(
    id: id,
    name: 'Server $id',
    url: 'http://$id:1',
    type: tab ? ServerType.web : ServerType.opencode,
    temporary: tab,
  );

  Future<void> home(WidgetTester tester, List<Server> servers) async {
    SharedPreferences.setMockInitialValues({});
    await const ServerStore().save(servers);
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(
          store: const ServerStore(),
          webViewBuilder: (s, _) => Container(key: ValueKey('webview-${s.id}')),
          serverProbe: (_) async => false,
          onForeignLinks: (open) => tapForeignLink = open,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder page(String id) => find.byKey(ValueKey('webview-$id'));

  /// A shortcut is tapped while codeview runs.
  Future<void> open(WidgetTester tester, String id) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      shortcuts.name,
      shortcuts.codec.encodeMethodCall(MethodCall('open', id)),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  group('links for other apps', () {
    testWidgets('an e-mail address opens the mail app when the user says so', (
      tester,
    ) async {
      await home(tester, [server('a')]);
      tapForeignLink(Uri.parse('mailto:help@example.test?subject=Hi'));
      await tester.pumpAndSettle();
      expect(find.text('Write to help@example.test?'), findsOneWidget);
      expect(calls, isEmpty); // a page alone opens nothing
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(calls.single.method, 'open');
      expect(calls.single.arguments, 'mailto:help@example.test?subject=Hi');
    });

    testWidgets('no app for it: it says so', (tester) async {
      await home(tester, [server('a')]);
      handled = false;
      tapForeignLink(Uri.parse('tel:+100200300'));
      await tester.pumpAndSettle();
      expect(find.text('Call +100200300?'), findsOneWidget);
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.text('No app on this phone opens this link.'),
        findsOneWidget,
      );
    });

    testWidgets("an app's own link is not offered", (tester) async {
      await home(tester, [server('a')]);
      tapForeignLink(Uri.parse('intent://x#Intent;end'));
      await tester.pumpAndSettle();
      expect(find.text('Open'), findsNothing);
      expect(
        find.text('codeview cannot open "intent:" links.'),
        findsOneWidget,
      );
    });
  });

  group('servers in the launcher', () {
    testWidgets('the first four servers, no tabs', (tester) async {
      await home(tester, [
        server('a'),
        server('t', tab: true),
        for (final id in ['b', 'c', 'd', 'e']) server(id),
      ]);
      expect(shown, [
        [
          for (final id in ['a', 'b', 'c', 'd'])
            {'id': id, 'name': 'Server $id'},
        ],
      ]);
    });

    testWidgets('codeview starts with the chosen one', (tester) async {
      openedWith = 'b';
      await home(tester, [server('a'), server('b')]);
      expect(page('b'), findsOneWidget);
      expect(page('a'), findsNothing);
    });

    testWidgets('also when the phone is slow to say which one', (tester) async {
      openedWith = 'b';
      answersAfter = const Duration(seconds: 2);
      await home(tester, [server('a'), server('b')]);
      expect(page('a'), findsOneWidget); // the start does not wait for it
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(page('b'), findsOneWidget);
      expect(page('a'), findsNothing);
    });

    testWidgets('it switches while codeview is open, also below a screen', (
      tester,
    ) async {
      await home(tester, [server('a'), server('b')]);
      final context = tester.element(find.byType(HomeScreen));
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const Text('on top')));
      await tester.pumpAndSettle();
      await open(tester, 'b');
      expect(find.text('on top'), findsNothing);
      expect(page('b'), findsOneWidget);
      expect(page('a'), findsNothing);
    });

    testWidgets('one that is gone says so', (tester) async {
      await home(tester, [server('a')]);
      await open(tester, 'gone');
      expect(page('a'), findsOneWidget);
      expect(
        find.text('That server is not in codeview any more.'),
        findsOneWidget,
      );
    });
  });
}
