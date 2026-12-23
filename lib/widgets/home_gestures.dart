import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Opens the drawer when the user swipes right on the webview, closes it on
/// a swipe left — anywhere in its zone, not just at the edge.
///
/// Implemented with a [Listener], NOT a GestureDetector: a recognizer in
/// the gesture arena would hold every pointer over the webview until the
/// arena resolves, which breaks the webview's native scrolling. A Listener
/// only observes events, so vertical scrolls reach the page untouched. The
/// Android system-back gesture exclusion in MainActivity keeps
/// edge-starting swipes inside the app.
class DrawerSwipeDetector extends StatefulWidget {
  const DrawerSwipeDetector({
    super.key,
    required this.threshold,
    required this.onOpen,
    required this.onClose,
  });

  /// Horizontal drag distance (logical px) that counts as a swipe —
  /// configurable via Settings > Gestures.
  final double threshold;
  final VoidCallback onOpen;
  final VoidCallback onClose;

  @override
  State<DrawerSwipeDetector> createState() => _DrawerSwipeDetectorState();
}

class _DrawerSwipeDetectorState extends State<DrawerSwipeDetector> {
  int? _pointer;
  double _dx = 0;
  double _dy = 0;

  /// Direction lock: undecided until the pointer has moved enough to show
  /// intent; a VERTICAL-leaning move (page scroll) disarms this detector
  /// for the rest of the gesture, so scrolling never opens/closes the
  /// drawer. A HORIZONTAL-leaning move arms it.
  bool _decided = false;
  bool _horizontal = false;

  void _onPointerDown(PointerDownEvent event) {
    _pointer = event.pointer;
    _dx = 0;
    _dy = 0;
    _decided = false;
    _horizontal = false;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _dx += event.delta.dx;
    _dy += event.delta.dy;
    if (!_decided) {
      if (_dx.abs() < 10 && _dy.abs() < 10) return; // wait for intent
      _decided = true;
      _horizontal = _dx.abs() >= _dy.abs();
    }
    // Reacts while the finger is still down: waiting for the release made
    // the menu feel late. One reaction per touch.
    if (!_horizontal || _dx.abs() <= widget.threshold) return;
    _pointer = null;
    _dx > 0 ? widget.onOpen() : widget.onClose();
  }

  void _onPointerEnd(PointerEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerEnd,
    onPointerCancel: _onPointerEnd,
    child: const SizedBox.expand(),
  );
}

/// Horizontal-drag detector for the BOTTOM gesture zone: switching between
/// servers. Reports the finger's movement and, at the end, its speed. A
/// [Listener] for the same reason as [DrawerSwipeDetector].
class ServerSwipeDetector extends StatefulWidget {
  const ServerSwipeDetector({
    super.key,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
  });

  /// The drag turned out to be horizontal, after moving [dx].
  final void Function(double dx) onStart;
  final void Function(double dx, double width) onUpdate;

  /// Released, with the horizontal speed (px/s, + = rightward).
  final void Function(double velocity) onEnd;
  final VoidCallback onCancel;

  @override
  State<ServerSwipeDetector> createState() => _ServerSwipeDetectorState();
}

class _ServerSwipeDetectorState extends State<ServerSwipeDetector> {
  int? _pointer;
  double _dx = 0;
  double _dy = 0;
  VelocityTracker? _velocity;

  /// Direction lock: the switch only arms when the first decisive movement
  /// is HORIZONTAL — a vertical drag in the zone is a page scroll. The
  /// start is reported when the lock engages, with the distance already
  /// travelled, so the page never jumps.
  bool _decided = false;
  bool _horizontal = false;

  void _onPointerDown(PointerDownEvent event) {
    if (_pointer != null) return; // a second finger changes nothing
    _pointer = event.pointer;
    _dx = 0;
    _dy = 0;
    _decided = false;
    _horizontal = false;
    _velocity = VelocityTracker.withKind(event.kind)
      ..addPosition(event.timeStamp, event.position);
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    _velocity?.addPosition(event.timeStamp, event.position);
    _dx += event.delta.dx;
    _dy += event.delta.dy;
    if (!_decided) {
      if (_dx.abs() < 10 && _dy.abs() < 10) return; // wait for intent
      _decided = true;
      _horizontal = _dx.abs() >= _dy.abs();
      if (_horizontal) widget.onStart(_dx - event.delta.dx);
    }
    if (_horizontal) {
      widget.onUpdate(event.delta.dx, MediaQuery.sizeOf(context).width);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if (!_horizontal) return;
    widget.onEnd(_velocity?.getVelocity().pixelsPerSecond.dx ?? 0);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    if (_horizontal) widget.onCancel();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onPointerDown,
    onPointerMove: _onPointerMove,
    onPointerUp: _onPointerUp,
    onPointerCancel: _onPointerCancel,
    child: const SizedBox.expand(),
  );
}
