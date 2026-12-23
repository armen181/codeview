import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';
import 'package:codeview/goproxy/ui/terminal_page.dart';

import 'fake_goproxy.dart';

/// The terminal's web page without a webview: the test plays xterm.js.
class _FakeWeb extends InAppWebViewPlatform {
  final pages = <_FakePage>[];

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _FakeWebView(params, this);
}

class _FakeWebView extends PlatformInAppWebViewWidget {
  _FakeWebView(super.params, this.web) : super.implementation();

  final _FakeWeb web;

  @override
  Widget build(BuildContext context) => _FakeWebBox(this);

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      InAppWebViewController.fromPlatform(platform: controller) as T;

  @override
  void dispose() {}
}

/// Its state is new for each new page, like a real webview's.
class _FakeWebBox extends StatefulWidget {
  const _FakeWebBox(this.view);

  final _FakeWebView view;

  @override
  State<_FakeWebBox> createState() => _FakeWebBoxState();
}

class _FakeWebBoxState extends State<_FakeWebBox> {
  @override
  void initState() {
    super.initState();
    final page = _FakePage();
    widget.view.web.pages.add(page);
    widget.view.params.onWebViewCreated!(
      widget.view.controllerFromPlatform<InAppWebViewController>(page),
    );
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _FakePage extends PlatformInAppWebViewController {
  _FakePage()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );

  final handlers = <String, JavaScriptHandlerCallback>{};
  final scripts = <String>[];

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) => handlers[handlerName] = callback;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    scripts.add(source);
    return source == 'cvSize()' ? [100, 30] : null;
  }

  void say(String handler, [List<Object?> args = const []]) =>
      handlers[handler]!(args);

  bool get connected => scripts.any((s) => s.startsWith('cvConnect('));
}

void main() {
  late FakeGoProxy fake;
  late GoProxyController gp;
  late _FakeWeb web;

  setUp(() async {
    web = _FakeWeb();
    InAppWebViewPlatform.instance = web;
    fake = FakeGoProxy();
    fake.answers['POST /api/machines/m1/terminal-ticket'] = (_) => {
      'ticket': 't',
    };
    gp = await fakeController(fake);
  });

  Future<void> open(WidgetTester tester) async {
    await pumpOnPhone(
      tester,
      TerminalPage(controller: gp, machineId: 'm1', label: 'me@192.0.2.10'),
    );
  }

  Future<void> reconnect(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('terminal-reconnect')));
    await pumpFrames(tester);
  }

  testWidgets('xterm.js did not load: Reconnect makes a new page', (
    tester,
  ) async {
    await open(tester);
    web.pages.single.say('cvStatus', ['failed', 0, 'xterm.js did not load']);
    await tester.pump();
    // The reason stays.
    await tester.pump(const Duration(seconds: 21));
    expect(find.textContaining('xterm.js did not load'), findsOneWidget);
    await reconnect(tester);
    expect(web.pages, hasLength(2));
    expect(find.text('Starting…'), findsOneWidget);

    web.pages.last.say('cvReady', [100, 30]);
    await pumpFrames(tester);
    await typeAdminPassword(tester);
    expect(web.pages.last.connected, isTrue);
  });

  testWidgets('a page that never gets ready does not say "Starting" forever', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Starting…'), findsOneWidget);
    await tester.pump(const Duration(seconds: 21));
    expect(find.text('Starting…'), findsNothing);
    expect(find.textContaining('Tap Reconnect'), findsOneWidget);
    await reconnect(tester);
    expect(web.pages, hasLength(2));
  });

  testWidgets('a page that runs is kept: Reconnect only connects', (
    tester,
  ) async {
    await open(tester);
    web.pages.single.say('cvReady', [100, 30]);
    await pumpFrames(tester);
    await typeAdminPassword(tester);
    web.pages.single
      ..say('cvStatus', ['open', 0, ''])
      ..scripts.clear();
    await tester.pump(const Duration(seconds: 21));
    expect(find.textContaining('Connected to'), findsOneWidget);
    web.pages.single.say('cvClosed', [1000]);
    await tester.pump();
    await reconnect(tester);
    expect(web.pages, hasLength(1));
    expect(web.pages.single.connected, isTrue);
  });

  testWidgets('its notification needs a yes: asked for once', (tester) async {
    var asked = 0;
    const app = MethodChannel('codeview/app');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(app, (call) async {
      if (call.method == 'askForNotifications') asked++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(app, null));
    await open(tester);
    expect(asked, 1);
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    expect(asked, 1);
  });

  testWidgets('the keys are big enough for a finger', (tester) async {
    await open(tester);
    for (final key in ['Esc', '←', '^C']) {
      final size = tester.getSize(
        find.ancestor(of: find.text(key), matching: find.byType(InkWell)),
      );
      expect(size.width, greaterThanOrEqualTo(48), reason: key);
      expect(size.height, greaterThanOrEqualTo(48), reason: key);
    }
  });
}
