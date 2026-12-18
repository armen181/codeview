import 'dart:convert';

import 'package:codeview/opencode/composer_script.dart';

/// Selector of the OpenCode chat composer's editable element.
///
/// Current opencode renders `<form data-component=composer>` →
/// `<div data-component=composer-scroll>` → `<div
/// data-component=composer-editor role=textbox contenteditable>`; the
/// placeholder is a SIBLING of the editor, so the editor's textContent is
/// only the user's text. Older opencode versions (still running on some
/// servers) render `div[data-component="prompt-input"]` instead — both
/// match, and only one exists on a page.
const String kOpencodeComposerSelector =
    'div[data-component="composer-editor"], '
    'div[data-component="prompt-input"]';

/// Builds the JavaScript that inserts [text] into the OpenCode composer.
///
/// The composer is a contenteditable div, so insertion goes through the
/// DOM Selection API + `document.execCommand('insertText')` (Chromium
/// still supports it and it preserves the undo stack), followed by a
/// bubbling `input` event so React's onInput handler syncs its state.
///
/// - [replace] selects the whole composer and lets insertText replace the
///   selection (the same mechanism as append — NEVER wipes the element's
///   DOM first: `textContent = ""` on a React-controlled editor makes
///   React re-render and restore the old content, which looks like the
///   edit never happened).
/// - The composer is focused for insertion; [keepFocus] false blurs it
///   again afterwards (the native side suppresses the keyboard for the
///   whole session, so focusing never pops it up).
/// - [autoSend] dispatches an Enter keydown (opencode sends on Enter).
///
/// Returns a JSON string `{ok, reason}` so the Dart side can report
/// failures (e.g. the chat composer is not on the page).
String buildInsertScript({
  required String text,
  bool replace = false,
  bool keepFocus = true,
  bool autoSend = false,
}) {
  final encoded = jsonEncode(text);
  // Replace = select everything and let insertText overwrite the
  // selection; append = collapse to the end and insert there.
  final select = replace
      ? 'range.selectNodeContents(el);'
      : 'range.collapse(false);';
  final fallback = replace
      ? 'el.textContent = $encoded;'
      : 'el.textContent += $encoded;';
  final blur = keepFocus ? '' : 'el.blur();';
  final send = autoSend
      ? '''
  el.dispatchEvent(new KeyboardEvent('keydown', {
    key: 'Enter', code: 'Enter', keyCode: 13, which: 13,
    bubbles: true, cancelable: true
  }));'''
      : '';
  return '''
(() => {
  const el = document.querySelector('$kOpencodeComposerSelector');
  if (!el) return JSON.stringify({ok: false, reason: 'no-composer'});
  // codeview's own focus passes the composer focus guard
  // (composer_script.dart).
  window.$kComposerFocusAllowFlag = true;
  el.focus({preventScroll: true});
  window.$kComposerFocusAllowFlag = false;
  const sel = window.getSelection();
  const range = document.createRange();
  range.selectNodeContents(el);
  $select
  sel.removeAllRanges();
  sel.addRange(range);
  const inserted = document.execCommand('insertText', false, $encoded);
  if (!inserted) {
    $fallback
  }
  el.dispatchEvent(new InputEvent('input', {
    bubbles: true, inputType: 'insertText', data: $encoded
  }));
  $send
  $blur
  return JSON.stringify({ok: true, reason: 'ok'});
})();
''';
}

/// Outcome of running an insertion script in the webview.
class InsertResult {
  const InsertResult.ok() : ok = true, reason = 'ok';

  const InsertResult.failed(this.reason) : ok = false;

  final bool ok;
  final String reason;
}

/// Parses the value returned by the webview for an insertion script.
///
/// WebView's evaluateJavascript JSON-encodes the result, so an object
/// arrives as a JSON string; some platforms double-encode strings. Both
/// shapes are handled here.
InsertResult parseInsertResult(dynamic raw) {
  if (raw == null) return const InsertResult.failed('no-result');
  dynamic decoded = raw;
  try {
    decoded = jsonDecode(raw as String);
    // Double-encoded (JSON inside a JSON string) — decode again.
    if (decoded is String) decoded = jsonDecode(decoded);
  } catch (_) {
    return const InsertResult.failed('unparseable');
  }
  if (decoded is Map) {
    return decoded['ok'] == true
        ? const InsertResult.ok()
        : InsertResult.failed(decoded['reason'] as String? ?? 'unknown');
  }
  return const InsertResult.failed('unexpected');
}
