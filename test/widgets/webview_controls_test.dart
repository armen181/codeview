import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/widgets/webview_controls.dart';

void main() {
  test('zoom steps 100 -> 105 -> 110, clamps at bounds', () {
    final controls = WebViewControls();
    expect(controls.zoom, 1.0);

    controls.zoomIn();
    expect(controls.zoom, 1.05);
    controls.zoomIn();
    expect(controls.zoom, 1.10);

    // Up to the max, then clamped.
    while (controls.canZoomIn) {
      controls.zoomIn();
    }
    expect(controls.zoom, WebViewControls.maxZoom);
    controls.zoomIn();
    expect(controls.zoom, WebViewControls.maxZoom);
    expect(controls.canZoomIn, isFalse);

    // And down to the min, then clamped.
    while (controls.canZoomOut) {
      controls.zoomOut();
    }
    expect(controls.zoom, WebViewControls.minZoom);
    controls.zoomOut();
    expect(controls.zoom, WebViewControls.minZoom);
    expect(controls.canZoomOut, isFalse);
  });

  test('repeated stepping never drifts away from exact percentages', () {
    // Regression: double steps of 0.05 are not binary-representable, so
    // repeated in/out drifted (e.g. 1.0000000000000004), breaking the
    // equality short-circuits. Integer percent arithmetic must round-trip.
    final controls = WebViewControls();
    for (var i = 0; i < 20; i++) {
      controls.zoomIn(); // 100 -> 200 (stops at the cap)
    }
    expect(controls.zoom, 2.0);
    for (var i = 0; i < 10; i++) {
      controls.zoomOut(); // 200 -> 150
    }
    for (var i = 0; i < 10; i++) {
      controls.zoomIn(); // 150 -> 200
    }
    for (var i = 0; i < 20; i++) {
      controls.zoomOut(); // 200 -> 100
    }
    expect(controls.zoom, 1.0);
    expect((controls.zoom * 100).round(), 100);
  });

  test('reload increments the tick on every call', () {
    final controls = WebViewControls();
    expect(controls.reloadTick, 0);
    controls.reload();
    expect(controls.reloadTick, 1);
    controls.reload();
    expect(controls.reloadTick, 2);
  });
}
