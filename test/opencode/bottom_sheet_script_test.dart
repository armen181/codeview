import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/models/server.dart';
import 'package:codeview/opencode/bottom_sheet_script.dart';

void main() {
  test('watches opencode bottom sheets and reports open/closed to the app', () {
    final script = buildBottomSheetWatchScript();
    // An open sheet: the drawer content, not on its way out.
    expect(script, contains('[data-slot="mobile-drawer-content"]'));
    expect(script, contains(':not([data-closing])'));
    expect(script, contains(':not([data-closed])'));
    expect(script, contains('MutationObserver'));
    expect(script, contains("callHandler('$kBottomSheetHandler'"));
    // Installed once per page, checks batched per frame.
    expect(script, contains('__codeviewSheetWatch'));
    expect(script, contains('requestAnimationFrame'));
  });

  test('read-only: the watcher never changes the page', () {
    final script = buildBottomSheetWatchScript();
    for (final write in [
      'appendChild',
      '.remove(',
      'innerHTML',
      'textContent =',
      'setAttribute',
      '.style',
    ]) {
      expect(script, isNot(contains(write)), reason: write);
    }
  });

  test('only OpenCode servers get the watcher', () {
    for (final type in [ServerType.kimi, ServerType.vscode, ServerType.web]) {
      expect(opencodeBottomSheetScript(type), isNull);
    }
    expect(
      opencodeBottomSheetScript(ServerType.opencode),
      buildBottomSheetWatchScript(),
    );
  });
}
