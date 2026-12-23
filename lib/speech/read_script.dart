import 'dart:convert';

import 'package:codeview/pages/page_profile.dart';

/// Builds the JavaScript that reads the current text of the chat composer
/// ([composerSelector]: the page profile's; opencode's by default) —
/// read-only, the page is never modified by this script.
///
/// Returns a JSON string `{ok, text}` (or `{ok: false, reason}` when the
/// composer is not on the page), mirroring the insert script's shape.
String buildReadScript({
  String composerSelector = kOpencodeComposerSelector,
  bool editorHandlesInput = false,
}) {
  if (!editorHandlesInput) {
    // opencode's box holds text with <br>s (or blocks) between the lines and
    // zero-width placeholders. As in the insert script, a single <br> at the
    // end only closes the line before it.
    return '''
(() => {
  const el = document.querySelector('$composerSelector');
  if (!el) return JSON.stringify({ok: false, reason: 'no-composer'});
  const linesOf = (box) => {
    const lines = [''];
    let closed = false;
    const add = (more) => {
      if (closed) lines.push('');
      closed = false;
      lines[lines.length - 1] += more[0];
      lines.push(...more.slice(1));
    };
    box.childNodes.forEach((n) => {
      if (n.nodeType === 3) return add(n.data.split('\\n'));
      if (n.nodeName === 'BR') {
        if (closed) lines.push('');
        closed = true;
        return;
      }
      const block = n.nodeName === 'DIV' || n.nodeName === 'P';
      if (block && n !== box.childNodes[0]) closed = true;
      add(linesOf(n));
      closed = block;
    });
    return lines;
  };
  const text = linesOf(el).join('\\n').replace(/[\\u200B\\uFEFF]/g, '');
  return JSON.stringify({ok: true, text});
})();
''';
  }
  // A rich-text editor (DSH's Lexical) keeps each line in its own block
  // and soft line breaks as <br>; textContent would glue the lines
  // together (an AI edit, and its Undo, would lose them). An empty block
  // holds a lone <br>; Lexical's own trailing break is marked.
  return '''
(() => {
  const el = document.querySelector('$composerSelector');
  if (!el) return JSON.stringify({ok: false, reason: 'no-composer'});
  const textOf = (n) => {
    if (n.childNodes.length === 1 && n.firstChild.nodeName === 'BR') return '';
    let s = '';
    n.childNodes.forEach((c) => {
      if (c.nodeType === 3) s += c.data;
      else if (c.nodeName === 'BR') {
        if (!c.hasAttribute('data-lexical-managed-linebreak')) s += '\\n';
      } else s += textOf(c);
    });
    return s;
  };
  const text = el.children.length
      ? [...el.children].map(textOf).join('\\n')
      : el.textContent;
  return JSON.stringify({ok: true, text});
})();
''';
}

/// Outcome of running a read script in the webview.
class ReadResult {
  const ReadResult.ok(this.text) : ok = true;

  const ReadResult.failed() : ok = false, text = null;

  final bool ok;
  final String? text;
}

/// Parses the value returned by the webview for a read script.
///
/// WebView's evaluateJavascript JSON-encodes the result, so an object
/// arrives as a JSON string; some platforms double-encode strings. Both
/// shapes are handled here (same as [parseInsertResult]).
ReadResult parseReadResult(dynamic raw) {
  if (raw == null) return const ReadResult.failed();
  dynamic decoded = raw;
  try {
    decoded = jsonDecode(raw as String);
    // Double-encoded (JSON inside a JSON string) — decode again.
    if (decoded is String) decoded = jsonDecode(decoded);
  } catch (_) {
    return const ReadResult.failed();
  }
  if (decoded is Map && decoded['ok'] == true && decoded['text'] is String) {
    return ReadResult.ok(decoded['text'] as String);
  }
  return const ReadResult.failed();
}
