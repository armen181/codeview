import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Android's webviews without Android: a test plays what a page does.
/// `InAppWebViewPlatform.instance = FakeWebPages()` puts it in place.
class FakeWebPages extends InAppWebViewPlatform {
  /// Every page ever made, the newest last.
  final pages = <FakeWebPage>[];

  /// The pages that are there now for [url], the newest last.
  List<FakeWebPage> live(String url) => [
    for (final p in pages)
      if (!p.gone && p.url == url) p,
  ];

  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) => _FakeWidget(params, this);
}

class _FakeWidget extends PlatformInAppWebViewWidget {
  _FakeWidget(super.params, this.web) : super.implementation();

  final FakeWebPages web;

  @override
  Widget build(BuildContext context) => _FakeBox(this);

  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      InAppWebViewController.fromPlatform(platform: controller) as T;

  @override
  void dispose() {}
}

/// Its state is new for each new page, like a real webview's.
class _FakeBox extends StatefulWidget {
  const _FakeBox(this.view);

  final _FakeWidget view;

  @override
  State<_FakeBox> createState() => _FakeBoxState();
}

class _FakeBoxState extends State<_FakeBox> {
  late final FakeWebPage page;

  @override
  void initState() {
    super.initState();
    page = FakeWebPage(widget.view);
    widget.view.web.pages.add(page);
    widget.view.params.onWebViewCreated?.call(page.controller);
  }

  @override
  void didUpdateWidget(_FakeBox old) {
    super.didUpdateWidget(old);
    page._view = widget.view;
  }

  @override
  void dispose() {
    page.gone = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class FakeWebPage extends PlatformInAppWebViewController {
  // ignore: library_private_types_in_public_api
  FakeWebPage(this._view)
    : textZoom = _view.params.initialSettings!.textZoom!,
      super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 1),
      );

  _FakeWidget _view;
  bool gone = false;

  /// The text size now, and every one it was given after its creation.
  int textZoom;
  final textZooms = <int>[];
  final scripts = <String>[];

  late final controller = _view.controllerFromPlatform<InAppWebViewController>(
    this,
  );

  /// Its address; a page codeview wrote itself says where it belongs to.
  String get url =>
      '${_view.params.initialUrlRequest?.url ?? _view.params.initialData!.baseUrl}';

  /// The page codeview wrote itself ('' = one from a server).
  String get html => _view.params.initialData?.data ?? '';

  /// The page has come.
  void loads() {
    final at = WebUri(url);
    _view.params.onLoadStart?.call(controller, at);
    _view.params.onLoadStop?.call(controller, at);
  }

  /// How often codeview asked for it again.
  int reloads = 0;

  @override
  Future<void> reload() async => reloads++;

  /// The connection broke off before the page came (Android shows its own
  /// error page then: a start and a stop).
  void breaksOff() {
    final at = WebUri(url);
    _view.params.onLoadStart?.call(controller, at);
    _view.params.onReceivedError?.call(
      controller,
      WebResourceRequest(url: at, isForMainFrame: true),
      WebResourceError(
        type: WebResourceErrorType.CANNOT_CONNECT_TO_HOST,
        description: 'net::ERR_CONNECTION_ABORTED',
      ),
    );
    _view.params.onLoadStop?.call(controller, at);
  }

  /// Android stopped its renderer.
  void rendererGone() => _view.params.onRenderProcessGone?.call(
    controller,
    RenderProcessGoneDetail(didCrash: false),
  );

  /// The page (or something in it, from [host]) asks for a login.
  Future<HttpAuthResponse?> asksForLogin({required String host}) =>
      _view.params.onReceivedHttpAuthRequest!(
        controller,
        HttpAuthenticationChallenge(
          previousFailureCount: 0,
          protectionSpace: URLProtectionSpace(host: host),
        ),
      );

  @override
  Future<void> setSettings({required InAppWebViewSettings settings}) async {
    textZoom = settings.textZoom!;
    textZooms.add(textZoom);
  }

  /// What the page answers to a script.
  Object? Function(String script) answer = (_) => null;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    scripts.add(source);
    return answer(source);
  }

  final _handlers = <String, JavaScriptHandlerCallback>{};

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) => _handlers[handlerName] = callback;

  /// The page calls codeview.
  void say(String handler, [List<Object?> args = const []]) =>
      _handlers[handler]!(args);
}

/// A terminal's page: the test plays xterm.js in it.
extension FakeTerminal on FakeWebPage {
  bool get isTerminal => html.contains('/vendor/xterm/xterm.js');

  /// xterm.js runs.
  void ready() {
    answer = (script) => switch (script) {
      'cvSize()' => [100, 30],
      _ when script.startsWith('cvInsert(') => connected,
      _ => null,
    };
    say('cvReady', [100, 30]);
  }

  /// The addresses it was told to connect to, the newest last.
  List<String> get connects => [
    for (final s in scripts)
      if (s.startsWith('cvConnect(')) s,
  ];

  static final _open = Expando<bool>();
  bool get connected => _open[this] ?? false;

  /// The connection is there, to the shell [id] ('' = an older GoProxy).
  void opens({String id = 'sh1', bool replay = false}) {
    _open[this] = true;
    say('cvStatus', ['open', 0, '']);
    if (id.isNotEmpty) say('cvTerminal', [id, replay]);
  }

  void closes(int code) {
    _open[this] = false;
    say('cvClosed', [code]);
  }
}
