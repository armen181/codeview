import 'package:codeview/models/server.dart';

/// JavaScript handler name the watcher reports through (ServerWebView
/// registers it for OpenCode servers).
const String kBottomSheetHandler = 'codeviewBottomSheet';

/// opencode's bottom sheets ("More…", the model picker, …) are one
/// shared drawer: `[data-slot="mobile-drawer-content"]`, marked
/// `data-closing` / `data-closed` while it animates away.
const String kOpenBottomSheetSelector =
    '[data-slot="mobile-drawer-content"]:not([data-closing]):not([data-closed])';

/// Builds the READ-ONLY watcher that tells the app whether an opencode
/// bottom sheet is open (so the PTT dock can slide out of its way). It
/// only reads the DOM — never changes it — installs itself once per page,
/// and batches checks per animation frame (opencode mutates the DOM
/// constantly while an agent streams).
String buildBottomSheetWatchScript() =>
    '''
(() => {
  if (window.__codeviewSheetWatch) return;
  window.__codeviewSheetWatch = true;
  let last = null;
  let queued = false;
  const check = () => {
    queued = false;
    const open = !!document.querySelector('$kOpenBottomSheetSelector');
    if (open === last) return;
    last = open;
    if (window.flutter_inappwebview) {
      window.flutter_inappwebview.callHandler('$kBottomSheetHandler', open);
    }
  };
  new MutationObserver(() => {
    if (queued) return;
    queued = true;
    requestAnimationFrame(check);
  }).observe(document.documentElement, {
    subtree: true,
    childList: true,
    attributes: true,
    attributeFilter: ['data-closing', 'data-closed'],
  });
  check();
})();
''';

/// The watcher for a server of [type], or null when it is not an
/// OpenCode UI (other pages are never touched).
String? opencodeBottomSheetScript(ServerType type) =>
    type == ServerType.opencode ? buildBottomSheetWatchScript() : null;
