import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/insert_script.dart';

void main() {
  test('targets the opencode composer selector', () {
    final script = buildInsertScript(text: 'hello');
    // Current opencode: <form data-component=composer> … <div
    // data-component=composer-editor role=textbox contenteditable>.
    expect(script, contains('div[data-component="composer-editor"]'));
    // Older opencode servers still render the previous composer.
    expect(script, contains('div[data-component="prompt-input"]'));
    expect(script, contains('document.execCommand'));
  });

  test('appends by default, selects all for replace', () {
    final append = buildInsertScript(text: 'hi');
    expect(append, contains('range.collapse(false)'));
    // Append fallback appends.
    expect(append, contains('el.textContent += text;'));

    // Replace must NOT wipe the element (React would restore the old
    // content) — the selection is left covering everything so insertText
    // overwrites it (no collapse), and the fallback replaces outright.
    final replace = buildInsertScript(text: 'hi', replace: true);
    expect(replace, isNot(contains('range.collapse(false)')));
    expect(replace, isNot(contains('el.textContent = ""')));
    expect(replace, contains('el.textContent = text;'));
  });

  test('keeps focus by default, blurs when keepFocus is false', () {
    expect(buildInsertScript(text: 'x'), isNot(contains('el.blur()')));
    expect(
      buildInsertScript(text: 'x', keepFocus: false),
      contains('el.blur()'),
    );
  });

  test('autoSend dispatches an Enter keydown', () {
    final script = buildInsertScript(text: 'x', autoSend: true);
    expect(script, contains("key: 'Enter'"));
    expect(script, contains('keyCode: 13'));
    expect(buildInsertScript(text: 'x'), isNot(contains('keydown')));
  });

  test('embeds the recognized text JSON-encoded (safe quotes)', () {
    const text = "it's \"quoted\"";
    final script = buildInsertScript(text: text);
    // The text must appear as a JSON string literal inside the JS.
    expect(script, contains(jsonEncode(text)));
  });

  group('parseInsertResult', () {
    test('accepts a JSON object string', () {
      final r = parseInsertResult('{"ok":true,"reason":"ok"}');
      expect(r.ok, isTrue);
      expect(r.reason, 'ok');
    });

    test('reports failure reasons', () {
      final r = parseInsertResult('{"ok":false,"reason":"no-composer"}');
      expect(r.ok, isFalse);
      expect(r.reason, 'no-composer');
    });

    test('handles double-encoded JSON strings', () {
      final r = parseInsertResult('"{\\"ok\\":true,\\"reason\\":\\"ok\\"}"');
      expect(r.ok, isTrue);
    });

    test('fails on null, garbage and unexpected shapes', () {
      expect(parseInsertResult(null).ok, isFalse);
      expect(parseInsertResult('not json').ok, isFalse);
      expect(parseInsertResult('42').ok, isFalse);
    });
  });
}
