import 'package:codeview/models/server.dart';
import 'package:codeview/pages/page_profile.dart';

export 'package:codeview/pages/page_profile.dart'
    show kOpencodeTouchBarSelector;

/// Class set on `<html>` while the composer holds text: the touch bar is
/// shown only then.
const String kComposerHasTextClass = 'codeview-composer-has-text';

/// Window flag codeview's own scripts set while THEY focus the composer
/// (dictation insert, AI edit) — the focus guard lets that through.
const String kComposerFocusAllowFlag = '__codeviewAllowComposerFocus';

/// Id of the helper's single style element.
const String kComposerStyleId = 'codeview-composer-style';

/// Builds the composer helper of [profile] (opencode's by default),
/// installed once per page (document
/// start, and again after each load — it is idempotent):
///
/// - **No auto-focus.** opencode focuses the composer by itself when a
///   session opens or a subagent view closes, which pops up the phone
///   keyboard. Programmatic `focus()` of the composer is ignored and focus
///   arriving any other way is dropped — unless the user touched the
///   composer itself in the last second, or codeview's own insert set
///   [kComposerFocusAllowFlag].
/// - **Touch bar only with text.** One style rule hides the touch bar
///   unless `<html>` has [kComposerHasTextClass], which follows whether
///   the composer holds text (checked once per animation frame after a
///   change).
///
/// The page's content is never changed: only its own style element and
/// the one class on `<html>`.
String buildComposerHelperScript([PageProfile profile = kOpencodeProfile]) {
  final hide = profile.hideUntilTextSelector;
  final hideRule = hide == null
      ? ''
      : '''
  const style = document.createElement('style');
  style.id = '$kComposerStyleId';
  style.appendChild(document.createTextNode(
    'html:not(.$kComposerHasTextClass) $hide{display:none !important}'));
  (document.head || document.documentElement).appendChild(style);''';
  return '''
(() => {
  if (window.__codeviewComposerHelper) return 'ok';
  window.__codeviewComposerHelper = true;
  const SEL = '${profile.composerSelector}';
  const TOUCH = '${profile.touchSelector ?? profile.composerSelector}';
  const inComposer = (el) => !!(el && el.closest && el.closest(SEL));
  const inTouch = (el) => !!(el && el.closest && el.closest(TOUCH));

  // ---- no auto-focus ----
  let touchedAt = 0;
  // A tap on a button (DSH's +, model, Send in the composer card) is not a
  // way into the box.
  const BUTTON = 'button,[role="button"],a,input,select';
  const touched = (e) => {
    const t = e.target;
    if (inTouch(t) && !(t.closest && t.closest(BUTTON))) touchedAt = Date.now();
  };
  for (const type of ['pointerdown', 'touchstart', 'mousedown']) {
    window.addEventListener(type, touched, true);
  }
  const allowed = () =>
    window.$kComposerFocusAllowFlag === true || Date.now() - touchedAt < 1000;
  const focus = HTMLElement.prototype.focus;
  HTMLElement.prototype.focus = function (options) {
    if (inComposer(this) && !allowed()) return;
    return focus.call(this, options);
  };
  document.addEventListener('focusin', (e) => {
    if (inComposer(e.target) && !allowed()) e.target.blur();
  }, true);

  // ---- touch bar only while the composer has text ----
  // At document start <html> may not exist yet.
  const start = () => {$hideRule
  let queued = false;
  const check = () => {
    queued = false;
    const el = document.querySelector(SEL);
    const hasText = !!el && el.textContent.trim().length > 0;
    document.documentElement.classList.toggle('$kComposerHasTextClass', hasText);
  };
  const later = () => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(check);
  };
  document.addEventListener('input', later, true);
  new MutationObserver(later).observe(document.documentElement, {
    subtree: true,
    childList: true,
    characterData: true,
  });
  later();
  };
  if (document.documentElement) start();
  else document.addEventListener('DOMContentLoaded', start, {once: true});
  return 'ok';
})();
''';
}

/// The helper for a server of [type], or null when the type has no page
/// profile (VS Code and plain pages are never touched).
String? composerHelperScriptFor(ServerType type) {
  final profile = pageProfileFor(type);
  return profile == null ? null : buildComposerHelperScript(profile);
}
