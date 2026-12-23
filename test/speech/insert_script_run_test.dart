import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/speech/insert_script.dart';

/// Runs the real insert script in Node on a tiny stand-in for the page: a
/// tree of text nodes, `<br>`s and blocks, and an `execCommand` that notes
/// the inserted text. Skipped where Node is not installed.
const _page = r'''
class Node_ {
  constructor(name, children = [], data = null) {
    this.nodeName = name;
    this.nodeType = data === null ? 1 : 3;
    this.data = data;
    this.childNodes = children;
    children.forEach((c, i) => {
      c.parentNode = this;
      c.previousSibling = children[i - 1] || null;
    });
  }
  get lastChild() { return this.childNodes[this.childNodes.length - 1] || null; }
  get textContent() {
    return this.data !== null
        ? this.data : this.childNodes.map((c) => c.textContent).join('');
  }
  focus() {}
  blur() {}
  dispatchEvent(e) {
    if (e.type === 'paste') inserted.push(e.clipboardData.text);
  }
}
const build = (n) => typeof n === 'string'
    ? new Node_('#text', [], n)
    : new Node_(n[0], n.slice(1).map(build));
const inserted = [];
const el = build(JSON.parse(process.argv[1]));
class Event { constructor(type, init) { this.type = type; Object.assign(this, init); } }
const InputEvent = Event, KeyboardEvent = Event, ClipboardEvent = Event;
class DataTransfer { setData(_, text) { this.text = text; } }
const window = {
  getSelection: () => ({ removeAllRanges() {}, addRange() {} }),
};
const document = {
  querySelector: () => el,
  createRange: () => ({ selectNodeContents() {}, collapse() {} }),
  execCommand: (_, __, text) => { inserted.push(text); return true; },
  dispatchEvent() {},
};
eval(process.argv[2]);
console.log(JSON.stringify(inserted));
''';

final bool _hasNode = () {
  try {
    return Process.runSync('node', ['--version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}();

/// What the script puts into a composer holding [content]: strings are text
/// nodes, lists are elements (name first).
String _inserted(
  List<Object> content,
  String text, {
  bool replace = false,
  bool editor = false,
}) {
  final result = Process.runSync('node', [
    '-e',
    _page,
    jsonEncode(['DIV', ...content]),
    buildInsertScript(text: text, replace: replace, editorHandlesInput: editor),
  ]);
  expect(result.stderr, isEmpty);
  return (jsonDecode(result.stdout as String) as List).single as String;
}

void main() {
  group(
    'a second dictation is not glued to the first',
    () {
      for (final editor in [false, true]) {
        final kind = editor ? 'rich-text editor' : 'plain composer';

        test('$kind: a space goes between them', () {
          String add(List<Object> content) =>
              _inserted(content, 'also update', editor: editor);

          expect(add(['fix the bug']), ' also update');
          expect(add([]), 'also update');
          // The empty composer's placeholders are not text.
          expect(
            add([
              ['BR'],
            ]),
            'also update',
          );
          expect(add(['\u200B']), 'also update');
          // A space or a new line is there already.
          expect(add(['fix the bug ']), 'also update');
          expect(add(['fix the bug\n']), 'also update');
          expect(
            add([
              'fix the bug',
              ['BR'],
              '\u200B',
            ]),
            'also update',
          );
          expect(
            add([
              'fix the bug',
              ['BR'],
              ['BR'],
            ]),
            'also update',
          );
          expect(
            add([
              ['P', 'fix the bug'],
              [
                'P',
                ['BR'],
              ],
            ]),
            'also update',
          );
          // One <br> after text only closes the line: the caret is behind the
          // text.
          expect(
            add([
              'fix the bug',
              ['BR'],
            ]),
            ' also update',
          );
          // Behind a mention.
          expect(
            add([
              'look at ',
              ['SPAN', '@main.dart'],
              '\u200B',
            ]),
            ' also update',
          );
        });

        test('$kind: text with lines, own spaces and replacing', () {
          expect(
            _inserted(['one'], 'two\nthree', editor: editor),
            ' two\nthree',
          );
          expect(_inserted(['one'], ' two', editor: editor), ' two');
          expect(
            _inserted(['one'], 'two', replace: true, editor: editor),
            'two',
          );
        });
      }
    },
    skip: _hasNode ? false : 'needs Node.js',
  );

  test('a page that hung inserts nothing when it wakes up: the text was '
      'offered to the user by then', () {
    for (final editor in [false, true]) {
      String run(DateTime now) =>
          Process.runSync('node', [
                '-e',
                _page.replaceFirst('eval(process.argv[2]);', r'''
const answer = eval(process.argv[2]);
console.error(answer);'''),
                jsonEncode(['DIV']),
                buildInsertScript(
                  text: 'hello',
                  editorHandlesInput: editor,
                  now: now,
                ),
              ]).stderr
              as String;
      expect(run(DateTime.now()), contains('"ok":true'));
      final late = run(DateTime.now().subtract(const Duration(seconds: 6)));
      expect(late, contains('too-late'));
    }
  }, skip: _hasNode ? false : 'Node is not installed');
}
