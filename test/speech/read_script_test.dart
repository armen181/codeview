import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/read_script.dart';

void main() {
  test('buildReadScript targets the OpenCode composer and reads text', () {
    final script = buildReadScript();
    expect(script, contains('data-component="composer-editor"'));
    expect(script, contains('data-component="prompt-input"'));
    expect(script, contains('textContent'));
    // Read-only: it must never write to the page.
    expect(script, isNot(contains('textContent =')));
  });

  group('parseReadResult', () {
    test('parses a plain object', () {
      final result = parseReadResult('{"ok":true,"text":"hello"}');
      expect(result.ok, isTrue);
      expect(result.text, 'hello');
    });

    test('parses double-encoded JSON', () {
      final result = parseReadResult('"{\\"ok\\":true,\\"text\\":\\"hi\\"}"');
      expect(result.ok, isTrue);
      expect(result.text, 'hi');
    });

    test('fails when the composer is missing', () {
      final result = parseReadResult('{"ok":false,"reason":"no-composer"}');
      expect(result.ok, isFalse);
      expect(result.text, isNull);
    });

    test('fails on null and garbage', () {
      expect(parseReadResult(null).ok, isFalse);
      expect(parseReadResult('garbage').ok, isFalse);
      expect(parseReadResult('{"ok":true}').ok, isFalse);
    });
  });
}
