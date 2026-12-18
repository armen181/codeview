import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/opencode/composer_script.dart';
import 'package:codeview/speech/insert_script.dart';
import 'package:codeview/widgets/server_webview.dart';

void main() {
  final script = buildComposerHelperScript();

  test('the composer is never focused by the page itself', () {
    // Programmatic focus of the composer is ignored …
    expect(script, contains('HTMLElement.prototype.focus'));
    // … and focus that arrives any other way is dropped again.
    expect(script, contains("'focusin'"));
    expect(script, contains('.blur()'));
    // A touch on the composer itself (the user) still focuses it.
    expect(script, contains("'pointerdown'"));
    expect(script, contains("'touchstart'"));
    // codeview's own insert (dictation, AI edit) may focus it.
    expect(script, contains(kComposerFocusAllowFlag));
    expect(script, contains(kOpencodeComposerSelector));
  });

  test('the touch bar shows only while the composer has text', () {
    expect(script, contains(kComposerHasTextClass));
    expect(
      script,
      contains(
        'html:not(.$kComposerHasTextClass) $kOpencodeTouchBarSelector'
        '{display:none !important}',
      ),
    );
    expect(script, contains('MutationObserver'));
    expect(script, contains('requestAnimationFrame'));
  });

  test('installed once per page; changes only its style and one class', () {
    expect(script, contains('__codeviewComposerHelper'));
    for (final write in ['innerHTML', 'textContent =', 'setAttribute(']) {
      expect(script, isNot(contains(write)), reason: write);
    }
  });

  test('only OpenCode servers get it', () {
    for (final type in [ServerType.kimi, ServerType.vscode, ServerType.web]) {
      expect(opencodeComposerScript(type), isNull);
    }
    expect(opencodeComposerScript(ServerType.opencode), script);
  });

  test('codeview\'s insert is allowed to focus the composer', () {
    final insert = buildInsertScript(text: 'hi');
    final allow = insert.indexOf('window.$kComposerFocusAllowFlag = true');
    final focus = insert.indexOf('el.focus(');
    final reset = insert.indexOf('window.$kComposerFocusAllowFlag = false');
    expect(allow, isNonNegative);
    expect(focus, greaterThan(allow));
    expect(reset, greaterThan(focus));
  });

  test('OpenCode pages get it at document start (before opencode can '
      'focus anything); other pages get nothing', () {
    final scripts = serverUserScripts(ServerType.opencode);
    expect(scripts, hasLength(1));
    expect(scripts.single.source, script);
    expect(
      scripts.single.injectionTime,
      UserScriptInjectionTime.AT_DOCUMENT_START,
    );
    for (final type in [ServerType.kimi, ServerType.vscode, ServerType.web]) {
      expect(serverUserScripts(type), isEmpty);
    }
  });

  test('works before <html> exists (document start)', () {
    expect(script, contains('DOMContentLoaded'));
  });
}
