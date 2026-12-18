import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/text_diff.dart';

String render(List<DiffOp> ops) => ops
    .map(
      (o) => switch (o.kind) {
        DiffKind.equal => o.text,
        DiffKind.removed => '[-${o.text}-]',
        DiffKind.added => '{+${o.text}+}',
        DiffKind.ellipsis => '…',
      },
    )
    .join();

void main() {
  test('identical texts are one equal run', () {
    final ops = diffWords('Fix the bug', 'Fix the bug');
    expect(render(ops), 'Fix the bug');
    final stats = diffStats(ops);
    expect(stats.removedWords, 0);
    expect(stats.addedWords, 0);
    expect(stats.originalWords, 3);
  });

  test('a typo fix is one removed and one added word', () {
    final ops = diffWords('Fix teh bug now', 'Fix the bug now');
    expect(render(ops), 'Fix [-teh-]{+the+} bug now');
    final stats = diffStats(ops);
    expect(stats.removedWords, 1);
    expect(stats.addedWords, 1);
    expect(stats.changedWords, ['teh', 'the']);
  });

  test('an append only adds', () {
    final ops = diffWords('Run the tests', 'Run the tests and fix failures');
    expect(render(ops), 'Run the tests{+ and fix failures+}');
    expect(diffStats(ops).removedWords, 0);
    expect(diffStats(ops).addedWords, 3);
  });

  test('line breaks survive as whitespace tokens', () {
    final ops = diffWords('one\ntwo', 'one\nthree');
    expect(render(ops), 'one\n[-two-]{+three+}');
  });

  test('compactDiff collapses long unchanged runs around the change', () {
    final before = List.generate(20, (i) => 'w$i').join(' ');
    final after = before.replaceFirst('w10', 'X');
    final compact = compactDiff(diffWords(before, after), context: 2);
    expect(render(compact), '…w8 w9 [-w10-]{+X+} w11 w12…');
  });

  test('oversized inputs fall back to a whole-text replacement', () {
    final big = List.generate(1300, (i) => 'w$i').join(' ');
    final ops = diffWords(big, '$big extra');
    expect(ops.map((o) => o.kind), [DiffKind.removed, DiffKind.added]);
    expect(diffStats(ops).removedWords, 1300);
  });
}
