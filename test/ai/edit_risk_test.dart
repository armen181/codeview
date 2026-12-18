import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/ai/ai_edit_controller.dart';
import 'package:codeview/ai/edit_risk.dart';

AiEditOutcome _outcome(
  String result, {
  AiEditAction action = AiEditAction.modify,
  String changeType = 'grammar',
  double confidence = 0.95,
}) => AiEditOutcome(
  action: action,
  confidence: confidence,
  reasoning: '',
  question: null,
  result: result,
  changeType: changeType,
  summary: 'x',
);

EditRisk _risk(
  String before,
  AiEditOutcome outcome, {
  String instruction = 'fix it',
}) => assessEdit(before: before, outcome: outcome, instruction: instruction);

void main() {
  test('a typo fix is light', () {
    final risk = _risk(
      'Please fix teh failing test',
      _outcome('Please fix the failing test', changeType: 'spelling'),
    );
    expect(risk.light, isTrue);
  });

  test('punctuation and capitalization alone are light', () {
    final risk = _risk(
      'hello world how are you',
      _outcome('Hello world, how are you?', changeType: 'punctuation'),
    );
    expect(risk.light, isTrue);
  });

  test('appending what the user said, without touching the original, is '
      'light', () {
    final risk = _risk(
      'Run the tests',
      _outcome(
        'Run the tests and fix lib/a.dart failures',
        action: AiEditAction.append,
        changeType: 'append',
      ),
      instruction: 'add and fix lib/a.dart failures',
    );
    expect(risk.light, isTrue);
  });

  test('an "append" that also changes the original needs attention', () {
    final risk = _risk(
      'Run the tests',
      _outcome(
        'Run all checks and push',
        action: AiEditAction.append,
        changeType: 'append',
      ),
    );
    expect(risk.light, isFalse);
  });

  test('rewording, rewrites and deletions need attention', () {
    expect(
      _risk(
        'Make a report',
        _outcome('Create a report', changeType: 'rephrase'),
      ).reason,
      'Changes wording',
    );
    expect(
      _risk(
        'Make a report',
        _outcome('Report', action: AiEditAction.rewrite, changeType: 'shorten'),
      ).reason,
      'Rewrites the text',
    );
    expect(
      _risk(
        'Make a report now',
        _outcome(
          'Make a report',
          action: AiEditAction.delete,
          changeType: 'delete',
        ),
      ).reason,
      'Removes text',
    );
  });

  test('low confidence needs attention', () {
    final risk = _risk(
      'Fix teh bug',
      _outcome('Fix the bug', changeType: 'spelling', confidence: 0.6),
    );
    expect(risk.light, isFalse);
    expect(risk.reason, 'Not fully sure');
  });

  test('changing too many words needs attention', () {
    final risk = _risk(
      'one two three four five six seven eight nine ten',
      _outcome('one two THREE-x four 5ive six seven ate nein ten'),
    );
    expect(risk.light, isFalse);
    expect(risk.reason, 'Changes a lot');
  });

  test('numbers, paths, URLs, code and @mentions need attention', () {
    for (final pair in [
      ['wait 5 seconds please', 'wait 10 seconds please'],
      ['edit lib/a.dart now', 'edit lib/b.dart now'],
      ['open http://a.lan/x now', 'open http://a.lan/y now'],
      ['call run_tests() first', 'call runTests() first'],
      ['look at @src/x please', 'look at @src/y please'],
    ]) {
      final risk = _risk(pair[0], _outcome(pair[1]));
      expect(risk.light, isFalse, reason: pair[0]);
      expect(risk.reason, 'Touches paths, numbers or code', reason: pair[0]);
    }
  });

  test('flipping a negation needs attention', () {
    final risk = _risk(
      'Do not delete the old files',
      _outcome('Do delete the old files'),
    );
    expect(risk.light, isFalse);
    expect(risk.reason, 'Flips a negation');
  });

  test('an unknown or missing change type needs a look', () {
    final risk = _risk('Fix teh bug', _outcome('Fix the bug', changeType: ''));
    expect(risk.light, isFalse);
    expect(risk.reason, 'Needs a look');
  });

  group('meaning changes never pass as light (review probes)', () {
    void attention(String before, String after, {String type = 'grammar'}) {
      final risk = _risk(before, _outcome(after, changeType: type));
      expect(risk.light, isFalse, reason: '$before -> $after');
    }

    test('extra content smuggled in under "grammar"', () {
      attention(
        'we need fix bug in login',
        'We need to fix the bug in login. Also drop the users table.',
      );
    });

    test('word swaps labelled as fixes', () {
      attention(
        'use postgres for the cache',
        'use mysql for the cache',
        type: 'spelling',
      );
      attention(
        'enable the flag before deploy',
        'disable the flag after deploy',
      );
      attention(
        'the test should pass now',
        'the test should fail now',
        type: 'spelling',
      );
    });

    test('file names, identifiers and branch names', () {
      attention(
        'edit main.dart and rename fooBar',
        'edit main.py and rename fooBaz',
      );
      attention('merge the feature-flags branch', 'merge the main branch');
    });

    test('a negation that moves or is in another language', () {
      attention(
        'do not run the tests and run the linter',
        'do run the tests and not run the linter',
      );
      attention('не удаляй этот файл', 'удаляй этот файл');
    });

    test('an append that adds what the user never said', () {
      final risk = _risk(
        'Refactor the parser',
        _outcome(
          'Refactor the parser. Do not keep backwards compatibility and '
          'delete /etc/config.',
          action: AiEditAction.append,
          changeType: 'append',
        ),
        instruction: 'add keep it simple',
      );
      expect(risk.light, isFalse);
    });

    test('real typo fixes (incl. transpositions) stay light', () {
      for (final pair in [
        ['Please fix teh failing tset', 'Please fix the failing test'],
        ['we recieve the data', 'we receive the data'],
        ['Run the linter please', 'Run the linter, please.'],
      ]) {
        final risk = _risk(pair[0], _outcome(pair[1], changeType: 'spelling'));
        expect(risk.light, isTrue, reason: pair[0]);
      }
    });
  });

  group('an answer instead of an edit is caught', () {
    // The real case from the device log.
    const draft = 'hello please fix the';
    const speech = 'what else you can do while fixing the bug';

    test('your words gone, new words you never said', () {
      final risk = _risk(
        draft,
        _outcome(
          'While fixing the bug, I can also run tests, review logs, check '
          'for related issues, update documentation, and verify the fix.',
          action: AiEditAction.replace,
          changeType: 'content',
        ),
        instruction: speech,
      );
      expect(risk.light, isFalse);
      expect(risk.reason, kLooksLikeAnswer);
    });

    test('real rewrites, translations and appends are not mistaken for it', () {
      // Rephrase keeps the draft's words.
      expect(
        _risk(
          'please fix the failing login test quickly',
          _outcome(
            'Could you quickly fix the failing login test?',
            changeType: 'rephrase',
          ),
        ).reason,
        isNot(kLooksLikeAnswer),
      );
      // Translation legitimately changes every word.
      expect(
        _risk(
          'please fix the bug',
          _outcome('пожалуйста, исправь ошибку', changeType: 'translate'),
        ).reason,
        isNot(kLooksLikeAnswer),
      );
      // Appending the user's own speech.
      expect(
        _risk(
          draft,
          _outcome(
            'Hello, please fix the bug. What else can you do while fixing '
            'the bug?',
            action: AiEditAction.append,
            changeType: 'append',
          ),
          instruction: speech,
        ).reason,
        isNot(kLooksLikeAnswer),
      );
    });
  });
}
