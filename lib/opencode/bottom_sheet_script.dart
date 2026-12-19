import 'package:codeview/models/server.dart';
import 'package:codeview/pages/page_profile.dart';

export 'package:codeview/pages/page_profile.dart' show kOpenBottomSheetSelector;

/// JavaScript handler name the watcher reports through (ServerWebView
/// registers it for pages whose profile has a sheet selector).
const String kBottomSheetHandler = 'codeviewBottomSheet';

/// Builds the READ-ONLY watcher that tells the app whether a menu or
/// sheet matching [selector] (opencode's by default) is open (so the PTT dock can slide out of its way). It
/// only reads the DOM — never changes it — installs itself once per page,
/// and batches checks per animation frame (opencode mutates the DOM
/// constantly while an agent streams).
String buildBottomSheetWatchScript([
  String selector = kOpenBottomSheetSelector,
]) =>
    '''
(() => {
  if (window.__codeviewSheetWatch) return;
  window.__codeviewSheetWatch = true;
  let last = null;
  let queued = false;
  const check = () => {
    queued = false;
    const open = !!document.querySelector('$selector');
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

/// The watcher for a server of [type], or null when its page profile has
/// no sheet selector (other pages are never touched).
String? bottomSheetScriptFor(ServerType type) {
  final selector = pageProfileFor(type)?.sheetSelector;
  return selector == null ? null : buildBottomSheetWatchScript(selector);
}
