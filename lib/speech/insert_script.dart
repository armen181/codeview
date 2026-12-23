import 'dart:convert';

import 'package:codeview/opencode/composer_script.dart';
import 'package:codeview/pages/page_profile.dart';

export 'package:codeview/pages/page_profile.dart'
    show kOpencodeComposerSelector;

/// Whether appended text needs a space in front: a second dictation must
/// not be glued to the first ("fix the bugalso update").
///
/// Zero-width characters are a composer's placeholders, not text. A `<br>`
/// at the end is a new line (nothing to separate) only when it stands alone
/// in its block, follows another `<br>` or is followed by a placeholder; a
/// single one behind text just closes that line.
const String _needsSpace = r'''
  const zeroWidth = /[\u200B\uFEFF]/g;
  const needsSpace = () => {
    const old = el.textContent.replace(zeroWidth, '');
    if (!old || /\s$/.test(old)) return false;
    let last = el;
    while (last.lastChild) last = last.lastChild;
    const before = last.previousSibling;
    if (last.nodeName === 'BR') return !!before && before.nodeName !== 'BR';
    const placeholder =
        last.nodeType === 3 && !last.data.replace(zeroWidth, '');
    return !(placeholder && before && before.nodeName === 'BR');
  };''';

/// Declares the script's `text`: what goes into the composer.
String _declareText(String text, {required bool replace}) {
  final encoded = jsonEncode(text);
  if (replace || text.isEmpty || text.startsWith(RegExp(r'\s'))) {
    return 'const text = $encoded;';
  }
  return '$_needsSpace\n  const text = (needsSpace() ? " " : "") + $encoded;';
}

/// A page that hangs runs the script when it wakes up. By then codeview has
/// given up (askPage: 5 s) and offered the text to the user, who may have
/// inserted it already: it would be there twice.
///
/// The time (as the page's `Date.now()`) after which a text sent [now] must
/// not be inserted any more.
int insertDeadline(DateTime now) => now.millisecondsSinceEpoch + 4000;

String _tooLate(DateTime now) =>
    'if (Date.now() > ${insertDeadline(now)}) '
    "return JSON.stringify({ok: false, reason: 'too-late'});";

/// Builds the JavaScript that inserts [text] into the chat composer
/// ([composerSelector]: the page profile's; opencode's by default), with a
/// space in front when it goes behind text that does not end in one.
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
///
/// The script is good for a few seconds from [now] on ([_tooLate]).
String buildInsertScript({
  required String text,
  bool replace = false,
  bool keepFocus = true,
  bool autoSend = false,
  String composerSelector = kOpencodeComposerSelector,
  bool editorHandlesInput = false,
  DateTime? now,
}) {
  final tooLate = _tooLate(now ?? DateTime.now());
  if (editorHandlesInput) {
    return _editorInsertScript(
      text: text,
      replace: replace,
      keepFocus: keepFocus,
      autoSend: autoSend,
      composerSelector: composerSelector,
      tooLate: tooLate,
    );
  }
  final declareText = _declareText(text, replace: replace);
  // Replace = select everything and let insertText overwrite the
  // selection; append = collapse to the end and insert there.
  final select = replace
      ? 'range.selectNodeContents(el);'
      : 'range.collapse(false);';
  final fallback = replace
      ? 'el.textContent = text;'
      : 'el.textContent += text;';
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
  $tooLate
  const el = document.querySelector('$composerSelector');
  if (!el) return JSON.stringify({ok: false, reason: 'no-composer'});
  $declareText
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
  const inserted = document.execCommand('insertText', false, text);
  if (!inserted) {
    $fallback
  }
  el.dispatchEvent(new InputEvent('input', {
    bubbles: true, inputType: 'insertText', data: text
  }));
  $send
  $blur
  return JSON.stringify({ok: true, reason: 'ok'});
})();
''';
}

/// The insert for a rich-text editor that applies edits itself (Lexical,
/// DSH — see [PageProfile.editorHandlesInput]): the editor learns the new
/// selection from a `selectionchange` event (it keeps its own until then),
/// `execCommand('insertText')` goes through its own input handling, and no
/// input event follows (the editor would apply it again: double text).
/// Text with line breaks goes in as a paste (insertText drops them). An
/// empty replace is a `beforeinput` delete (`execCommand('delete')` is
/// ignored). Enter is pressed a moment later, once the editor's state has
/// the text (right away it would send nothing).
String _editorInsertScript({
  required String text,
  required bool replace,
  required bool keepFocus,
  required bool autoSend,
  required String composerSelector,
  required String tooLate,
}) {
  final declareText = _declareText(text, replace: replace);
  final select = replace ? '' : 'range.collapse(false);';
  final String edit;
  if (text.contains('\n')) {
    // The editor drops a newline inside insertText; a paste keeps the
    // lines (checked on DSH: 60 lines stay text, no attachment).
    edit = '''const data = new DataTransfer();
  data.setData('text/plain', text);
  el.dispatchEvent(new ClipboardEvent('paste', {
    clipboardData: data, bubbles: true, cancelable: true
  }));''';
  } else if (text.isNotEmpty) {
    edit = "document.execCommand('insertText', false, text);";
  } else if (replace) {
    edit = '''el.dispatchEvent(new InputEvent('beforeinput', {
    inputType: 'deleteContentBackward', bubbles: true, cancelable: true
  }));''';
  } else {
    edit = '';
  }
  final blur = keepFocus ? '' : 'el.blur();';
  final finish = autoSend
      ? '''
  setTimeout(() => {
    el.dispatchEvent(new KeyboardEvent('keydown', {
      key: 'Enter', code: 'Enter', keyCode: 13, which: 13,
      bubbles: true, cancelable: true
    }));
    $blur
  }, 150);'''
      : blur;
  return '''
(() => {
  $tooLate
  const el = document.querySelector('$composerSelector');
  if (!el) return JSON.stringify({ok: false, reason: 'no-composer'});
  $declareText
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
  document.dispatchEvent(new Event('selectionchange'));
  $edit
  $finish
  return JSON.stringify({ok: true, reason: 'ok'});
})();
''';
}

/// Thrown by a page callback that knows WHY an insert failed (the script's
/// `reason`), so that the message can say it.
class InsertFailure implements Exception {
  const InsertFailure(this.reason);

  final String reason;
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
