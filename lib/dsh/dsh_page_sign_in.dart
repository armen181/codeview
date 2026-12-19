import 'package:codeview/dsh/dsh_sign_in.dart';

/// What a DSH page shows over itself.
enum DshPagePhase { none, signingIn, notice }

/// The sign-in state of ONE DSH page (one `ServerWebView`), kept out of the
/// widget so every path is tested:
/// - DSH's "sign in" (a main-frame 401) asks the owner for a login link —
///   only while the page is the visible one (a page in the background
///   waits until it is shown: no prompts for pages nobody looks at), and
///   one request at a time;
/// - a 401 while a login link loads means DSH refused that link: a notice,
///   never another automatic try and never an endless spinner;
/// - any page that loads without the 401 clears the overlay;
/// - an owner that fails unexpectedly becomes a notice too.
class DshPageSignIn {
  DshPageSignIn({
    required this._ask,
    required this._onChanged,
    this._active = true,
  });

  /// Null = a login link is on its way ([linkLoading] follows).
  final Future<DshNotice?> Function({required bool force}) _ask;
  final void Function() _onChanged;

  DshPagePhase _phase = DshPagePhase.none;
  DshNotice? _notice;
  bool _active;
  bool _deferred = false;
  bool _asking = false;
  bool _linkInFlight = false;

  /// The page DSH answered "sign in" for: its own load stop must not clear
  /// the overlay (the platform's callback order is not guaranteed, so this
  /// is keyed by the URL).
  String? _unauthorizedUrl;

  DshPagePhase get phase => _phase;
  DshNotice? get notice => _notice;

  static const _refused = DshNotice(
    "DSH did not accept that login link. Try again, or paste DSH's login "
    'link.',
  );

  /// The page became (or stopped being) the visible one.
  void setActive(bool active) {
    _active = active;
    if (active && _deferred) {
      _deferred = false;
      _request(force: false);
    }
  }

  /// DSH answered the main frame [url] with 401.
  void unauthorized(String url) {
    _unauthorizedUrl = url;
    if (_linkInFlight) {
      _linkInFlight = false;
      _show(_refused);
      return;
    }
    if (!_active) {
      _deferred = true;
      return;
    }
    _request(force: false);
  }

  /// A login link is being loaded (from the owner or pasted).
  void linkLoading() {
    _linkInFlight = true;
    _deferred = false;
    _unauthorizedUrl = null;
    _set(DshPagePhase.signingIn, null);
  }

  /// A main-frame load finished at [url].
  void loadStopped(String? url) {
    if (url != null && url == _unauthorizedUrl) return;
    _linkInFlight = false;
    if (_phase != DshPagePhase.none) _set(DshPagePhase.none, null);
  }

  /// "Try again": ask past the owner's once-a-minute guard.
  void retry() => _request(force: true);

  /// Android stopped the renderer: the rebuilt view starts over (a 401
  /// there asks again).
  void rendererGone() {
    _linkInFlight = false;
    _deferred = false;
    _unauthorizedUrl = null;
    if (_phase != DshPagePhase.none) _set(DshPagePhase.none, null);
  }

  Future<void> _request({required bool force}) async {
    if (_asking) return;
    _asking = true;
    _set(DshPagePhase.signingIn, null);
    DshNotice? notice;
    try {
      notice = await _ask(force: force);
    } catch (_) {
      notice = const DshNotice('Could not sign in to DSH. Try again.');
    } finally {
      _asking = false;
    }
    if (notice != null) _show(notice);
  }

  void _show(DshNotice notice) => _set(DshPagePhase.notice, notice);

  void _set(DshPagePhase phase, DshNotice? notice) {
    _phase = phase;
    _notice = notice;
    _onChanged();
  }
}
