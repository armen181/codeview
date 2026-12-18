import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/text_diff.dart';

/// Whether an AI edit can be applied silently ("light") or needs the
/// user's attention — the core of Smart apply.
///
/// The model's own label and confidence are NOT trusted alone (models
/// overrate themselves): a local word diff vetoes anything that removes
/// more than a little text, touches paths/numbers/URLs/code/@mentions, or
/// flips a negation — in a coding prompt those are exactly the edits that
/// must never land unseen.
class EditRisk {
  const EditRisk({
    required this.light,
    required this.reason,
    required this.stats,
  });

  /// True = apply silently (with Undo) in Smart mode.
  final bool light;

  /// Short, user-facing reason shown on the confirm card.
  final String reason;

  /// Word-level stats of the raw diff (before → result).
  final DiffStats stats;
}

/// Model change types that count as light fixes.
const Set<String> kLightChangeTypes = {
  'spelling',
  'grammar',
  'punctuation',
  'capitalization',
  'formatting',
  'append',
};

/// Reason when a "result" replaced the user's words with new text they
/// never said — the model answered the draft instead of editing it.
const String kLooksLikeAnswer = 'Looks like an answer, not an edit';

/// Genuine rewording labels: new vocabulary is expected there, so the
/// answer detector stays out of their way.
const Set<String> _rewordingTypes = {
  'rephrase',
  'shorten',
  'expand',
  'translate',
};

/// Minimum model confidence for a silent apply.
const double kLightMinConfidence = 0.8;

/// Share of the original words a light modify may remove (at least 2).
const double kLightMaxRemovedShare = 0.15;

/// Negations (apostrophes stripped: don't -> dont). English plus the
/// standalone Russian / Armenian ones (prefix negations such as Armenian
/// "չ-" are not detectable word-wise).
const Set<String> _negations = {
  'not',
  'no',
  'never',
  'nothing',
  'none',
  'nobody',
  'nowhere',
  'neither',
  'nor',
  'without',
  'cannot',
  'cant',
  'dont',
  'doesnt',
  'didnt',
  'isnt',
  'arent',
  'wasnt',
  'werent',
  'wont',
  'wouldnt',
  'shouldnt',
  'couldnt',
  'mustnt',
  'hasnt',
  'havent',
  'hadnt',
  'не',
  'нет',
  'ни',
  'никогда',
  'нельзя',
  'ничего',
  'без',
  'ոչ',
  'մի',
  'չէ',
  'չեմ',
  'չես',
  'չենք',
  'առանց',
};

/// Words whose swap flips meaning while looking like a tiny fix
/// (on -> off is one edit away).
const Set<String> _polarityWords = {
  'on',
  'off',
  'true',
  'false',
  'yes',
  'enable',
  'disable',
  'enabled',
  'disabled',
  'add',
  'remove',
  'before',
  'after',
  'up',
  'down',
  'min',
  'max',
  'start',
  'stop',
  'open',
  'close',
  'allow',
  'deny',
  'show',
  'hide',
  'increase',
  'decrease',
  'first',
  'last',
  'pass',
  'fail',
  'keep',
  'delete',
  'include',
  'exclude',
  'all',
  'any',
  'more',
  'less',
};

final RegExp _space = RegExp(r'\s+');
final RegExp _sentencePunct = RegExp('[.,!?;:"“”()]');
final RegExp _edgePunct = RegExp('^[.,;:!?"\'“”]+|[.,;:!?"\'“”]+\$');

/// Paths, numbers, URLs, code, @mentions, dotted names (main.dart),
/// camelCase and kebab-case identifiers.
final RegExp _critical = RegExp(
  r'[0-9/\\`_(){}=<>$#]|://|^@|\w\.\w|[a-z][A-Z]|\w-\w',
);
final RegExp _nonLetter = RegExp(r'[^\p{L}]', unicode: true);

/// Lowercased words without sentence punctuation — so punctuation and
/// capitalization fixes count as zero changed words.
String _normalize(String text) =>
    text.toLowerCase().replaceAll(_sentencePunct, ' ').trim();

List<String> _criticalTokens(String text) => [
  for (final raw in text.split(_space))
    if (raw.isNotEmpty && _critical.hasMatch(raw.replaceAll(_edgePunct, '')))
      raw.replaceAll(_edgePunct, ''),
];

String _bare(String word) => word.toLowerCase().replaceAll(_nonLetter, '');

int _negationCount(String text) =>
    text.split(_space).map(_bare).where(_negations.contains).length;

/// Optimal-string-alignment distance (a swapped letter pair costs 1, so
/// "teh" -> "the" is one edit).
int _editDistance(String a, String b) {
  final n = a.length, m = b.length;
  final d = List.generate(n + 1, (i) => List<int>.filled(m + 1, 0));
  for (var i = 0; i <= n; i++) {
    d[i][0] = i;
  }
  for (var j = 0; j <= m; j++) {
    d[0][j] = j;
  }
  for (var i = 1; i <= n; i++) {
    for (var j = 1; j <= m; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      var v = d[i - 1][j] + 1;
      if (d[i][j - 1] + 1 < v) v = d[i][j - 1] + 1;
      if (d[i - 1][j - 1] + cost < v) v = d[i - 1][j - 1] + cost;
      if (i > 1 &&
          j > 1 &&
          a[i - 1] == b[j - 2] &&
          a[i - 2] == b[j - 1] &&
          d[i - 2][j - 2] + 1 < v) {
        v = d[i - 2][j - 2] + 1;
      }
      d[i][j] = v;
    }
  }
  return d[n][m];
}

/// The result keeps at most half of the draft's words AND fewer than half
/// of its words come from the draft or the speech: the user's text was
/// replaced by content they never wrote or said (an answer).
bool _looksLikeAnswer(String before, String instruction, String result) {
  Set<String> bag(String text) =>
      _wordsOf(_normalize(text)).map(_bare).where((w) => w.isNotEmpty).toSet();
  final draft = bag(before);
  final said = bag(instruction);
  final out = _wordsOf(
    _normalize(result),
  ).map(_bare).where((w) => w.isNotEmpty).toList();
  if (draft.isEmpty || out.isEmpty) return false;
  final outSet = out.toSet();
  final kept = draft.where(outSet.contains).length / draft.length;
  final known =
      out.where((w) => draft.contains(w) || said.contains(w)).length /
      out.length;
  return kept <= 0.5 && known < 0.5;
}

List<String> _wordsOf(String text) =>
    text.split(_space).where((w) => w.isNotEmpty).toList();

/// True when every word REPLACED in [ops] (a removed run directly
/// followed by an added run) is a near-miss of its counterpart — a typo
/// fix, not a different word.
bool _replacementsAreSmall(List<DiffOp> ops) {
  for (var k = 0; k + 1 < ops.length; k++) {
    final a = ops[k], b = ops[k + 1];
    if (a.kind != DiffKind.removed || b.kind != DiffKind.added) continue;
    final removed = _wordsOf(a.text), added = _wordsOf(b.text);
    final pairs = removed.length < added.length ? removed.length : added.length;
    for (var i = 0; i < pairs; i++) {
      if (_editDistance(removed[i], added[i]) > 2) return false;
    }
  }
  return true;
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Classifies [outcome] (a non-clarify proposal) against [before].
/// [instruction] is what the user dictated: appended text must mostly come
/// from it (the model must not slip in content the user never said).
EditRisk assessEdit({
  required String before,
  required AiEditOutcome outcome,
  String instruction = '',
}) {
  final stats = diffStats(diffWords(before, outcome.result));
  EditRisk attention(String reason) =>
      EditRisk(light: false, reason: reason, stats: stats);

  if (outcome.action != AiEditAction.clarify &&
      !_rewordingTypes.contains(outcome.changeType) &&
      _looksLikeAnswer(before, instruction, outcome.result)) {
    return attention(kLooksLikeAnswer);
  }
  final appending =
      outcome.action == AiEditAction.append ||
      outcome.action == AiEditAction.insert;
  switch (outcome.action) {
    case AiEditAction.rewrite:
    case AiEditAction.replace:
      return attention('Rewrites the text');
    case AiEditAction.delete:
      return attention('Removes text');
    case AiEditAction.clarify:
      return attention('Needs your answer');
    case AiEditAction.append:
    case AiEditAction.insert:
    case AiEditAction.modify:
      break;
  }
  if (!kLightChangeTypes.contains(outcome.changeType)) {
    return attention(switch (outcome.changeType) {
      'rephrase' || 'shorten' || 'expand' => 'Changes wording',
      'content' => 'Changes the content',
      'restructure' => 'Reorders the text',
      'translate' => 'Translates the text',
      'delete' => 'Removes text',
      _ => 'Needs a look',
    });
  }
  if (outcome.confidence < kLightMinConfidence) {
    return attention('Not fully sure');
  }
  // Substantive change = the diff of normalized words (punctuation and
  // capitalization excluded).
  final normalizedOps = diffWords(
    _normalize(before),
    _normalize(outcome.result),
  );
  final substantive = diffStats(normalizedOps);
  if (appending) {
    if (substantive.removedWords > 0) {
      return attention('Changes the existing text');
    }
    // The new text must be the user's own dictation: most of its words
    // come from the instruction (then its paths/numbers are theirs too).
    final said = _wordsOf(_normalize(instruction)).map(_bare).toSet();
    final added = [
      for (final op in normalizedOps)
        if (op.kind == DiffKind.added) ..._wordsOf(op.text).map(_bare),
    ].where((w) => w.isNotEmpty).toList();
    if (said.isNotEmpty && added.isNotEmpty) {
      final fromUser = added.where(said.contains).length;
      if (fromUser < added.length * 0.6) {
        return attention("Adds text you didn't say");
      }
    }
    return EditRisk(light: true, reason: 'Light fix', stats: stats);
  }
  final budget = (substantive.originalWords * kLightMaxRemovedShare).floor();
  final allowed = budget < 2 ? 2 : budget;
  if (substantive.removedWords > allowed) {
    return attention('Changes a lot');
  }
  // Grammar may insert a word or two ("need to fix"), never new content.
  if (substantive.addedWords > substantive.removedWords + allowed) {
    return attention('Adds content');
  }
  final changed = substantive.changedWords.map(_bare).toList();
  if (changed.any(_negations.contains)) {
    return attention('Flips a negation');
  }
  if (changed.any(_polarityWords.contains)) {
    return attention('Changes the meaning');
  }
  if (!_replacementsAreSmall(normalizedOps)) {
    return attention('Changes wording');
  }
  if (!_sameList(_criticalTokens(before), _criticalTokens(outcome.result))) {
    return attention('Touches paths, numbers or code');
  }
  if (_negationCount(before) != _negationCount(outcome.result)) {
    return attention('Flips a negation');
  }
  return EditRisk(light: true, reason: 'Light fix', stats: stats);
}
