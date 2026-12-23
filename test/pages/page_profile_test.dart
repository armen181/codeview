import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/opencode/bottom_sheet_script.dart';
import 'package:codeview/opencode/composer_script.dart';
import 'package:codeview/pages/page_profile.dart';
import 'package:codeview/speech/insert_script.dart';
import 'package:codeview/speech/read_script.dart';

void main() {
  test("opencode profile holds today's selectors", () {
    expect(kOpencodeProfile.composerSelector, kOpencodeComposerSelector);
    expect(kOpencodeProfile.hideUntilTextSelector, kOpencodeTouchBarSelector);
    expect(kOpencodeProfile.sheetSelector, kOpenBottomSheetSelector);
    expect(pageProfileFor(ServerType.opencode), kOpencodeProfile);
  });

  test('vscode and web have no profile, so no scripts', () {
    for (final type in [ServerType.vscode, ServerType.web]) {
      expect(pageProfileFor(type), isNull);
      expect(composerHelperScriptFor(type), isNull);
      expect(bottomSheetScriptFor(type), isNull);
    }
  });

  test('helper without a hide selector adds no style rule', () {
    final script = buildComposerHelperScript(
      const PageProfile(composerSelector: 'div.box'),
    );
    expect(script, contains("const SEL = 'div.box'"));
    expect(script, isNot(contains('display:none')));
    // The focus guard is still there.
    expect(script, contains('HTMLElement.prototype.focus'));
  });

  test('helper with a hide selector hides it until the box has text', () {
    final script = buildComposerHelperScript(
      const PageProfile(
        composerSelector: 'div.box',
        hideUntilTextSelector: '.bar',
      ),
    );
    expect(
      script,
      contains(
        'html:not(.$kComposerHasTextClass) .bar{display:none !important}',
      ),
    );
  });

  test('insert and read scripts target the given box', () {
    expect(
      buildInsertScript(text: 'a', composerSelector: 'div.box'),
      contains("document.querySelector('div.box')"),
    );
    expect(
      buildReadScript(composerSelector: 'div.box'),
      contains("document.querySelector('div.box')"),
    );
  });

  test('the sheet watcher watches the given selector', () {
    expect(
      buildBottomSheetWatchScript('[role="dialog"]'),
      contains('''document.querySelector('[role="dialog"]')'''),
    );
  });

  group('DSH', () {
    test('dsh profile targets data-composer-input', () {
      expect(pageProfileFor(ServerType.dsh), kDshProfile);
      expect(kDshProfile.composerSelector, 'div[data-composer-input]');
      expect(kDshProfile.touchSelector, '[data-composer-card]');
      expect(kDshProfile.sheetSelector, '[data-menu-material]');
      expect(
        kDshProfile.hideUntilTextSelector,
        allOf(
          contains('[data-composer-card] > div[data-model-compact]'),
          contains(':not(:has(button[aria-label^="Stop"]))'),
        ),
      );
      expect(kDshProfile.editorHandlesInput, isTrue);
      expect(kOpencodeProfile.editorHandlesInput, isFalse);
      expect(kOpencodeProfile.touchSelector, isNull);
    });

    test('dsh pages get the composer helper and the sheet watcher', () {
      final helper = composerHelperScriptFor(ServerType.dsh)!;
      expect(helper, contains("const SEL = 'div[data-composer-input]'"));
      // A touch anywhere on DSH's composer card is the user's.
      expect(helper, contains("const TOUCH = '[data-composer-card]'"));
      expect(
        bottomSheetScriptFor(ServerType.dsh),
        contains('[data-menu-material]'),
      );
    });

    test('opencode counts touches on the composer itself', () {
      expect(
        buildComposerHelperScript(),
        contains("const TOUCH = '$kOpencodeComposerSelector'"),
      );
    });

    test('insert script for dsh selects data-composer-input', () {
      final script = buildInsertScript(
        text: 'hi',
        composerSelector: kDshProfile.composerSelector,
        editorHandlesInput: true,
      );
      expect(
        script,
        contains("document.querySelector('div[data-composer-input]')"),
      );
    });

    test(
      'editor-handled insert: selectionchange, no synthetic input event',
      () {
        final script = buildInsertScript(text: 'hi', editorHandlesInput: true);
        expect(
          script,
          contains("document.dispatchEvent(new Event('selectionchange'))"),
        );
        expect(script, contains('+ "hi";'));
        expect(
          script,
          contains("document.execCommand('insertText', false, text)"),
        );
        expect(script, isNot(contains("new InputEvent('input'")));
        // opencode keeps its input event and never fakes a selectionchange.
        final opencode = buildInsertScript(text: 'hi');
        expect(opencode, contains("new InputEvent('input'"));
        expect(opencode, isNot(contains('selectionchange')));
      },
    );

    test('editor-handled multi-line text goes in as a paste (keeps lines)', () {
      final script = buildInsertScript(
        text: 'line one\nline two',
        replace: true,
        editorHandlesInput: true,
      );
      expect(script, contains("new ClipboardEvent('paste'"));
      expect(script, contains('const text = "line one\\nline two";'));
      expect(script, contains("setData('text/plain', text)"));
      expect(script, isNot(contains("execCommand('insertText'")));
      // One line keeps execCommand.
      expect(
        buildInsertScript(text: 'one line', editorHandlesInput: true),
        isNot(contains('ClipboardEvent')),
      );
    });

    test('editor-handled empty replace deletes with beforeinput', () {
      final script = buildInsertScript(
        text: '',
        replace: true,
        editorHandlesInput: true,
      );
      expect(script, contains("inputType: 'deleteContentBackward'"));
      expect(script, isNot(contains('execCommand')));
    });

    test('editor-handled auto-send presses Enter after the editor settled', () {
      final script = buildInsertScript(
        text: 'hi',
        keepFocus: false,
        autoSend: true,
        editorHandlesInput: true,
      );
      final timeout = script.indexOf('setTimeout(');
      expect(timeout, isNonNegative);
      // Enter and the blur both come inside the delayed step.
      expect(script.indexOf("key: 'Enter'"), greaterThan(timeout));
      expect(script.indexOf('el.blur()'), greaterThan(timeout));
    });
  });

  test("a tap on the card's buttons does not count as touching the box", () {
    final helper = composerHelperScriptFor(ServerType.dsh)!;
    expect(helper, contains("button,[role=\"button\"]"));
  });

  group('reading a multi-line draft', () {
    test('editor read joins blocks with line breaks', () {
      final script = buildReadScript(
        composerSelector: kDshProfile.composerSelector,
        editorHandlesInput: true,
      );
      expect(script, contains("join('\\n')"));
      expect(script, contains("'BR'"));
      expect(script, isNot(contains('text: el.textContent')));
    });

    test('opencode keeps reading textContent', () {
      expect(buildReadScript(), contains('text: el.textContent'));
    });
  });
}
