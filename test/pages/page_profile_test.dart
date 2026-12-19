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
}
