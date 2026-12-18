import 'dart:typed_data';

/// Word-level diff for AI edit previews and the risk check.
///
/// Texts are split into word and whitespace tokens (whitespace is kept, so
/// line breaks survive in the preview); a longest-common-subsequence walk
/// marks each token equal / removed / added. Composer texts are short, but
/// the table is capped at [kMaxDiffCells]: past it the diff degrades to a
/// whole-text replacement (which the risk check treats as "attention").

enum DiffKind { equal, removed, added, ellipsis }

class DiffOp {
  const DiffOp(this.kind, this.text);

  final DiffKind kind;
  final String text;

  @override
  String toString() => '${kind.name}(${text.replaceAll('\n', r'\n')})';
}

/// Upper bound of the LCS table (tokens(a) × tokens(b)).
const int kMaxDiffCells = 1500000;

final RegExp _tokenPattern = RegExp(r'\s+|[^\s]+');
final RegExp _space = RegExp(r'^\s+$');

List<String> _tokens(String s) =>
    _tokenPattern.allMatches(s).map((m) => m[0]!).toList();

bool _isWord(String token) => !_space.hasMatch(token);

/// Diff of [a] (before) against [b] (after); adjacent ops of one kind are
/// merged.
List<DiffOp> diffWords(String a, String b) {
  final x = _tokens(a);
  final y = _tokens(b);
  if (x.length * y.length > kMaxDiffCells) {
    return [
      if (a.isNotEmpty) DiffOp(DiffKind.removed, a),
      if (b.isNotEmpty) DiffOp(DiffKind.added, b),
    ];
  }
  final n = x.length, m = y.length, w = m + 1;
  // dp[i*w + j] = LCS length of x[i..] and y[j..].
  final dp = Uint32List((n + 1) * w);
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      dp[i * w + j] = x[i] == y[j]
          ? dp[(i + 1) * w + j + 1] + 1
          : (dp[(i + 1) * w + j] >= dp[i * w + j + 1]
                ? dp[(i + 1) * w + j]
                : dp[i * w + j + 1]);
    }
  }
  final ops = <DiffOp>[];
  void push(DiffKind kind, String text) {
    if (ops.isNotEmpty && ops.last.kind == kind) {
      ops[ops.length - 1] = DiffOp(kind, ops.last.text + text);
    } else {
      ops.add(DiffOp(kind, text));
    }
  }

  var i = 0, j = 0;
  while (i < n && j < m) {
    if (x[i] == y[j]) {
      push(DiffKind.equal, x[i]);
      i++;
      j++;
    } else if (dp[(i + 1) * w + j] >= dp[i * w + j + 1]) {
      push(DiffKind.removed, x[i++]);
    } else {
      push(DiffKind.added, y[j++]);
    }
  }
  while (i < n) {
    push(DiffKind.removed, x[i++]);
  }
  while (j < m) {
    push(DiffKind.added, y[j++]);
  }
  return ops;
}

/// Word counts of a diff (whitespace never counts).
class DiffStats {
  const DiffStats({
    required this.originalWords,
    required this.removedWords,
    required this.addedWords,
    required this.changedWords,
  });

  final int originalWords;
  final int removedWords;
  final int addedWords;

  /// Every removed and added word, in order (for critical-token checks).
  final List<String> changedWords;
}

DiffStats diffStats(List<DiffOp> ops) {
  var original = 0, removed = 0, added = 0;
  final changed = <String>[];
  for (final op in ops) {
    final words = _tokens(op.text).where(_isWord).toList();
    switch (op.kind) {
      case DiffKind.equal:
        original += words.length;
      case DiffKind.removed:
        original += words.length;
        removed += words.length;
        changed.addAll(words);
      case DiffKind.added:
        added += words.length;
        changed.addAll(words);
      case DiffKind.ellipsis:
        break;
    }
  }
  return DiffStats(
    originalWords: original,
    removedWords: removed,
    addedWords: added,
    changedWords: changed,
  );
}

/// [ops] with long unchanged runs collapsed: only [context] words stay on
/// each side of a change, the rest becomes one [DiffKind.ellipsis] op.
List<DiffOp> compactDiff(List<DiffOp> ops, {int context = 4}) {
  final out = <DiffOp>[];
  for (var k = 0; k < ops.length; k++) {
    final op = ops[k];
    if (op.kind != DiffKind.equal) {
      out.add(op);
      continue;
    }
    final tokens = _tokens(op.text);
    final wordIdx = [
      for (var t = 0; t < tokens.length; t++)
        if (_isWord(tokens[t])) t,
    ];
    final first = k == 0, last = k == ops.length - 1;
    final keepHead = first ? 0 : context; // words kept after a change
    final keepTail = last ? 0 : context; // words kept before a change
    if (wordIdx.length <= keepHead + keepTail + 1) {
      out.add(op);
      continue;
    }
    // Head: tokens through the keepHead-th word (incl. leading space).
    if (keepHead > 0) {
      out.add(
        DiffOp(
          DiffKind.equal,
          tokens.sublist(0, wordIdx[keepHead - 1] + 1).join(),
        ),
      );
    }
    out.add(const DiffOp(DiffKind.ellipsis, '…'));
    if (keepTail > 0) {
      out.add(
        DiffOp(
          DiffKind.equal,
          tokens.sublist(wordIdx[wordIdx.length - keepTail]).join(),
        ),
      );
    }
  }
  return out;
}
