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
    this.touchSelector,
    this.hideUntilTextSelector,
    this.sheetSelector,
    this.editorHandlesInput = false,
  });

  final String composerSelector;

  /// Where a touch counts as the user's own way into the composer (the
  /// page may then focus it); null = the composer itself.
  final String? touchSelector;

  /// Buttons shown only while the composer holds text (null = none).
  final String? hideUntilTextSelector;

  /// An open menu or sheet the dock steps aside for (null = none).
  final String? sheetSelector;

  /// The composer is a rich-text editor (Lexical) that applies
  /// `execCommand` edits itself and keeps its own selection: codeview tells
  /// it about the new selection (`selectionchange`), sends no extra input
  /// event (it would type the text twice), clears with a `beforeinput`
  /// delete, and presses Enter only once the edit has settled.
  final bool editorHandlesInput;
}

const PageProfile kOpencodeProfile = PageProfile(
  composerSelector: kOpencodeComposerSelector,
  hideUntilTextSelector: kOpencodeTouchBarSelector,
  sheetSelector: kOpenBottomSheetSelector,
);

/// DeepSeek Harness (0.3): a Lexical editor in a composer card whose
/// bottom row holds +, access mode, model and Send / "Stop generating";
/// menus (+, model) carry `data-menu-material` (checked on a real DSH,
/// 2026-12-19).
const PageProfile kDshProfile = PageProfile(
  composerSelector: 'div[data-composer-input]',
  touchSelector: '[data-composer-card]',
  // Kept while the agent runs, so Stop stays reachable.
  hideUntilTextSelector:
      '[data-composer-card] > div[data-model-compact]'
      ':not(:has(button[aria-label^="Stop"]))',
  sheetSelector: '[data-menu-material]',
  editorHandlesInput: true,
);

/// The page features of a server [type], or null: VS Code and plain pages
/// get no scripts at all, and a terminal is no web page.
PageProfile? pageProfileFor(ServerType type) => switch (type) {
  ServerType.opencode => kOpencodeProfile,
  ServerType.dsh => kDshProfile,
  ServerType.vscode || ServerType.web || ServerType.terminal => null,
};
