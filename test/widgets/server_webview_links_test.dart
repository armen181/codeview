import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/server_webview.dart';

/// What a tap on a link does in a server's page.
void main() {
  LinkAction action(
    String target, {
    bool isRedirect = false,
    bool isMainFrame = true,
  }) => linkActionFor(
    reference: Uri.parse('http://pc:1/session'),
    target: Uri.parse(target),
    isRedirect: isRedirect,
    isMainFrame: isMainFrame,
  );

  test('the same site stays in the page, another one gets a tab', () {
    expect(action('http://pc:1/other'), LinkAction.allow);
    expect(action('https://docs.example/'), LinkAction.openTab);
    expect(action('http://pc:2/'), LinkAction.openTab);
  });

  test('a redirect stays in the page', () {
    expect(action('https://pc:1/', isRedirect: true), LinkAction.allow);
  });

  test('a mail, phone or app link does not replace the page', () {
    for (final url in ['mailto:a@b', 'tel:123', 'intent://x', 'vscode://f']) {
      expect(action(url), LinkAction.unsupported, reason: url);
      expect(action(url, isRedirect: true), LinkAction.unsupported);
    }
    expect(action('about:blank'), LinkAction.allow);
    expect(action('blob:http://pc:1/x'), LinkAction.allow);
  });

  test('what happens inside a frame is left to the page', () {
    expect(
      action('https://ads.example/', isMainFrame: false),
      LinkAction.allow,
    );
  });

  test('link handling stays on when the settings are updated', () {
    final settings = serverWebViewSettings(pcMode: false, textZoom: 120);
    expect(settings.useShouldOverrideUrlLoading, isTrue);
  });

  test('a link that wants its own window', () {
    LinkAction action(String url) => newWindowActionFor(Uri.parse(url));
    expect(action('https://example.test/x'), LinkAction.openTab);
    expect(action('mailto:a@example.test'), LinkAction.unsupported);
    expect(action('about:blank'), LinkAction.allow); // no "enter an address"
  });
}
