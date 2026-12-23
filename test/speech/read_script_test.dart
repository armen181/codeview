import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/read_script.dart';

/// A stand-in for the page: a tree of text nodes, `<br>`s and blocks.
const _page = r'''
class Node_ {
  constructor(name, children = [], data = null) {
    this.nodeName = name;
    this.nodeType = data === null ? 1 : 3;
    this.data = data;
    this.childNodes = children;
  }
  get firstChild() { return this.childNodes[0] || null; }
  get children() { return this.childNodes.filter((c) => c.nodeType === 1); }
  get textContent() {
    return this.data !== null
        ? this.data : this.childNodes.map((c) => c.textContent).join('');
  }
  hasAttribute() { return false; }
}
const build = (n) => typeof n === 'string'
    ? new Node_('#text', [], n)
    : new Node_(n[0], n.slice(1).map(build));
const el = build(JSON.parse(process.argv[1]));
const document = { querySelector: () => el };
console.log(eval(process.argv[2]));
''';

final bool _hasNode = () {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();

/// What the script reads from a composer holding [content]: strings are text
/// nodes, lists are elements (name first).
String? _read(List<Object> content) {
  final result = Process.runSync('node', [
    '-e',
    _page,
    jsonEncode(['DIV', ...content]),
    buildReadScript(),
  ]);
  expect(result.stderr, isEmpty);
  return parseReadResult((result.stdout as String).trim()).text;
}

void main() {
  group(
    'the lines of the message box are kept',
    () {
      const br = ['BR'];

      test('line breaks are <br>s', () {
        expect(_read(['one', br, 'two']), 'one\ntwo');
        expect(_read(['one', br, '\u200B', br, 'three']), 'one\n\nthree');
        expect(_read(['one\ntwo']), 'one\ntwo');
        // The last one only closes the line before it.
        expect(_read(['one', br]), 'one');
        expect(_read(['one', br, br]), 'one\n');
        expect(_read(['one', br, '\u200B']), 'one\n');
      });

      test('or blocks', () {
        expect(
          _read([
            'one',
            ['DIV', 'two'],
            ['DIV', br],
            ['DIV', 'four'],
          ]),
          'one\ntwo\n\nfour',
        );
        // Text right behind a block begins its own line.
        expect(
          _read([
            ['P', 'one'],
            'two',
          ]),
          'one\ntwo',
        );
      });

      test('a mention is part of its line, and an empty box is empty', () {
        expect(
          _read([
            'look at ',
            ['SPAN', '@main.dart'],
            ' please',
          ]),
          'look at @main.dart please',
        );
        expect(_read([]), '');
        expect(_read([br]), '');
        expect(_read(['\u200B']), '');
      });
    },
    skip: _hasNode ? false : 'needs Node.js',
  );

  test('buildReadScript targets the OpenCode composer and reads text', () {
    final script = buildReadScript();
    expect(script, contains('data-component="composer-editor"'));
    expect(script, contains('data-component="prompt-input"'));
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
