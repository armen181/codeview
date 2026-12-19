import 'package:codeview/models/server.dart';

/// Selector of the OpenCode chat composer's editable element.
///
/// Current opencode renders `<form data-component=composer>` →
/// `<div data-component=composer-scroll>` → `<div
/// data-component=composer-editor role=textbox contenteditable>`; the
/// placeholder is a SIBLING of the editor, so the editor's textContent is
/// only the user's text. Older opencode versions (still running on some
/// servers) render `div[data-component="prompt-input"]` instead — both
/// match, and only one exists on a page.
const String kOpencodeComposerSelector =
    'div[data-component="composer-editor"], '
    'div[data-component="prompt-input"]';

/// opencode's touch bar (`+ / @ !`, Send/Stop) on touch screens.
const String kOpencodeTouchBarSelector = '[data-slot="composer-touch-bar"]';

/// opencode's bottom sheets ("More…", the model picker, …) are one
/// shared drawer: `[data-slot="mobile-drawer-content"]`, marked
/// `data-closing` / `data-closed` while it animates away.
const String kOpenBottomSheetSelector =
    '[data-slot="mobile-drawer-content"]:not([data-closing]):not([data-closed])';

/// Where codeview's page features find things on one kind of chat page:
/// dictation and AI editing type into [composerSelector]; the composer
/// helper keeps the page from focusing it by itself and hides
/// [hideUntilTextSelector] until it holds text; the PTT dock steps aside
/// while [sheetSelector] matches an open menu or sheet. The selectors go
/// into single-quoted JavaScript strings: never put a `'` in one.
class PageProfile {
  const PageProfile({
    required this.composerSelector,
    this.hideUntilTextSelector,
    this.sheetSelector,
  });

  final String composerSelector;

  /// Buttons shown only while the composer holds text (null = none).
  final String? hideUntilTextSelector;

  /// An open menu or sheet the dock steps aside for (null = none).
  final String? sheetSelector;
}

const PageProfile kOpencodeProfile = PageProfile(
  composerSelector: kOpencodeComposerSelector,
  hideUntilTextSelector: kOpencodeTouchBarSelector,
  sheetSelector: kOpenBottomSheetSelector,
);

/// The page features of a server [type], or null: VS Code and plain pages
/// get no scripts at all.
PageProfile? pageProfileFor(ServerType type) => switch (type) {
  ServerType.opencode => kOpencodeProfile,
  ServerType.dsh || ServerType.vscode || ServerType.web => null,
};
