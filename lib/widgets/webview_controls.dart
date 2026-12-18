import 'package:flutter/foundation.dart';

/// Imperative controls for the active webview, driven from the drawer:
/// reload the current page and adjust the text size in/out by a fixed step.
///
/// The percentage is owned here (not read back from the WebView) and is
/// applied as the WebView's `textZoom` — a font-scale setting, so text
/// grows/shrinks while the layout reflows (no page-zoom overflow).
///
/// Internally the zoom is an INTEGER percent: the old double steps of 0.05
/// are not binary-representable, so repeated in/out drifted (0.9500000…2),
/// breaking the `==` short-circuits and the canZoom bounds.
class WebViewControls extends ChangeNotifier {
  static const double minZoom = 0.5;
  static const double maxZoom = 2.0;
  static const double zoomStep = 0.05;

  static const int _minPercent = 50;
  static const int _maxPercent = 200;
  static const int _stepPercent = 5;

  int _percent = 100;
  int _reloadTick = 0;

  double get zoom => _percent / 100;

  /// Sets the zoom directly (used when the active server changes — each
  /// server remembers its own text size). Clamped to the allowed range.
  set zoom(double value) {
    final percent = (value * 100).round().clamp(_minPercent, _maxPercent);
    if (percent == _percent) return;
    _percent = percent;
    notifyListeners();
  }

  /// Increments on every reload request; consumers reload when the value
  /// changes (so two rapid reloads still register).
  int get reloadTick => _reloadTick;

  bool get canZoomIn => _percent < _maxPercent;
  bool get canZoomOut => _percent > _minPercent;

  void zoomIn() {
    if (!canZoomIn) return;
    _percent += _stepPercent;
    notifyListeners();
  }

  void zoomOut() {
    if (!canZoomOut) return;
    _percent -= _stepPercent;
    notifyListeners();
  }

  void reload() {
    _reloadTick++;
    notifyListeners();
  }
}
