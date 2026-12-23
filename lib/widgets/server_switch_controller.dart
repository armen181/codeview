import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/animation.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where a page switch is.
enum _Phase {
  idle,

  /// The finger moves the next page.
  dragging,

  /// Released: the page runs to its place (or back).
  settling,

  /// The live page has been swapped in underneath and the picture on top
  /// fades out.
  revealing,
}

/// Switching between the server pages: by a swipe that follows the finger,
/// or by a tap in the list. `ServerSwitchTransition` draws it.
///
/// The next page slides OVER the live one. It is a picture (a live webview
/// cannot be moved cheaply), and the picture is taken while nothing moves:
/// taking one draws the whole page on the thread that also handles touches
/// and frames, so doing it during the drag made the swipe stutter. A page
/// without a picture yet shows its name instead.
///
/// Pages are named by id, never by position: the list can change while a
/// page is moving.
class ServerSwitchController extends ChangeNotifier {
  ServerSwitchController({
    required TickerProvider vsync,
    required this.ids,
    required this.activeId,
    required this.onCommit,
    required this.capture,
  }) : _slide = AnimationController(vsync: vsync),
       _reveal = AnimationController(
         vsync: vsync,
         duration: const Duration(milliseconds: 140),
       ) {
    _slide.addListener(() => progress.value = _slide.value);
  }

  /// The pages in swipe order; the first follows the last.
  final List<String> Function() ids;
  final String? Function() activeId;

  /// Makes the page the active one.
  final ValueChanged<String> onCommit;

  /// Takes a page's picture (null: not possible now).
  final Future<Uint8List?> Function(String id) capture;

  /// How much of the width a slow drag must cover to switch (0..1).
  double commitFraction = 0.3;

  /// Faster than this (px/s) a short drag switches too.
  static const double _flick = 700;
  static const Duration _photoDelay = Duration(milliseconds: 600);

  final AnimationController _slide;
  final AnimationController _reveal;

  /// 0: the live page is fully visible; 1: the next one covers it.
  final ValueNotifier<double> progress = ValueNotifier(0);

  /// Changes with every frame of a movement (see [progress], [opacity]).
  late final Listenable frames = Listenable.merge([progress, _reveal]);

  /// Of the picture: 1 while it moves, then to 0 over the live page.
  double get opacity => _phase == _Phase.revealing ? _reveal.value : 1;

  _Phase _phase = _Phase.idle;
  double _dx = 0;
  bool _committing = false;
  bool _ticked = false;
  int _direction = 1;
  String? _targetId;
  final Map<String, Uint8List> _looks = {};
  final Set<String> _photoWanted = {};
  Timer? _photoTimer;
  int _touches = 0;
  bool _disposed = false;

  /// The next page is (partly) on the screen.
  bool get visible => _phase != _Phase.idle && _targetId != null;

  /// 1: it comes from the right, -1: from the left.
  int get direction => _direction;
  String? get targetId => _targetId;

  /// The next page's picture; null: none yet.
  Uint8List? get look => _looks[_targetId];

  // ---- by finger ---------------------------------------------------------

  /// A horizontal drag began and has moved [dx] so far.
  void dragStart(double dx) {
    _finishNow();
    if (ids().length < 2) return;
    _phase = _Phase.dragging;
    _dx = dx;
    _ticked = false;
    progress.value = 0;
  }

  void dragUpdate(double dx, double width) {
    if (_phase != _Phase.dragging || width <= 0) return;
    _dx += dx;
    if (_dx == 0) return;
    final direction = _dx < 0 ? 1 : -1;
    if (_targetId == null || direction != _direction) {
      _direction = direction;
      _targetId = _neighbour(direction);
      _ticked = false;
      notifyListeners();
    }
    progress.value = (_dx.abs() / width).clamp(0.0, 1.0);
    // A tick where letting go starts to mean "switch".
    if (!_ticked && progress.value >= commitFraction) {
      _ticked = true;
      HapticFeedback.selectionClick();
    }
  }

  /// Released with [velocity] (px/s, + = rightward).
  void dragEnd(double velocity) {
    if (_phase != _Phase.dragging) return;
    final forward = -_direction * velocity;
    final commit =
        _targetId != null &&
        forward > -_flick &&
        (progress.value >= commitFraction ||
            (forward >= _flick && progress.value >= 0.04));
    _settle(commit: commit, speed: velocity.abs());
  }

  void dragCancel() {
    if (_phase == _Phase.dragging) _settle(commit: false, speed: 0);
  }

  // ---- by a tap ----------------------------------------------------------

  /// Slides to [id] (from the side it is on in the list).
  void switchTo(String id, {bool animate = true}) {
    _finishNow();
    final pages = ids();
    final from = pages.indexOf(activeId() ?? '');
    final to = pages.indexOf(id);
    if (to < 0 || to == from) return;
    if (!animate) {
      onCommit(id);
      return;
    }
    _direction = to > from ? 1 : -1;
    _targetId = id;
    progress.value = 0;
    _run(commit: true, duration: const Duration(milliseconds: 300));
  }

  // ---- pictures ----------------------------------------------------------

  /// Takes [id]'s picture once nothing has moved for a moment.
  void photographSoon(String id) {
    if (_disposed) return;
    _photoWanted.add(id);
    _photographLater();
  }

  /// A finger is on the screen (scrolling, typing): no pictures until it
  /// has been gone for a moment.
  void touchDown() => _touches++;

  void touchUp() {
    if (_touches > 0) _touches--;
    if (_touches == 0) _photographLater();
  }

  void _photographLater() {
    if (_disposed || _photoWanted.isEmpty) return;
    _photoTimer?.cancel();
    _photoTimer = Timer(_photoDelay, _photograph);
  }

  Future<void> _photograph() async {
    if (_disposed || _photoWanted.isEmpty) return;
    // Asked again when the movement or the touch is over.
    if (_phase != _Phase.idle || _touches > 0) return;
    final id = _photoWanted.first;
    _photoWanted.remove(id);
    final look = await capture(id);
    if (_disposed) return;
    if (look != null && ids().contains(id)) _looks[id] = look;
    _photographLater();
  }

  /// [id]'s picture is no longer what the page looks like (deleted, other
  /// address, failed); null: all of them (the screen was turned).
  void forget([String? id]) {
    if (id == null) {
      _looks.clear();
      _photoWanted.clear();
    } else {
      _looks.remove(id);
      _photoWanted.remove(id);
    }
  }

  // ---- movement ----------------------------------------------------------

  String? _neighbour(int direction) {
    final pages = ids();
    final at = pages.indexOf(activeId() ?? '');
    if (at < 0 || pages.length < 2) return null;
    return pages[(at + direction) % pages.length];
  }

  /// Runs on with the finger's speed: a fast flick lands fast, a slow drag
  /// eases out.
  void _settle({required bool commit, required double speed}) {
    if (commit && !_ticked) HapticFeedback.selectionClick();
    final distance = commit ? 1 - progress.value : progress.value;
    final perSecond = math.max(speed / 400, 2.8);
    final ms = (distance / perSecond * 1000).clamp(90, 280).round();
    _run(
      commit: commit,
      duration: Duration(milliseconds: ms),
    );
  }

  void _run({required bool commit, required Duration duration}) {
    _phase = _Phase.settling;
    _committing = commit;
    _slide.value = progress.value;
    notifyListeners();
    _slide
        .animateTo(
          commit ? 1 : 0,
          duration: duration,
          curve: Curves.easeOutCubic,
        )
        .whenComplete(_settled);
  }

  void _settled() {
    if (_disposed || _phase != _Phase.settling) return;
    if (!_committing || !_commit()) {
      _idle();
      return;
    }
    // The live page is being swapped in behind the picture: give it two
    // frames, then fade the picture out (the page may have changed since
    // it was taken).
    _phase = _Phase.revealing;
    progress.value = 1;
    _reveal.value = 1;
    notifyListeners();
    _reveal
        .animateTo(
          0,
          duration: _reveal.duration,
          curve: const Interval(0.25, 1, curve: Curves.easeOut),
        )
        .whenComplete(() {
          if (!_disposed && _phase == _Phase.revealing) _idle();
        });
  }

  /// Makes the target the active page; false when it is gone.
  bool _commit() {
    final target = _targetId;
    final left = activeId();
    if (target == null || target == left || !ids().contains(target)) {
      return false;
    }
    onCommit(target);
    if (left != null) photographSoon(left);
    return true;
  }

  /// Ends what is moving, at its destination: the next gesture starts from
  /// there instead of being ignored.
  void _finishNow() {
    if (_phase == _Phase.idle) return;
    final commit = _phase == _Phase.settling && _committing;
    _slide.stop();
    _reveal.stop();
    if (commit) _commit();
    _idle();
  }

  void _idle() {
    _phase = _Phase.idle;
    _targetId = null;
    _committing = false;
    _dx = 0;
    progress.value = 0;
    _photographLater();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _photoTimer?.cancel();
    _slide.dispose();
    _reveal.dispose();
    progress.dispose();
    super.dispose();
  }
}
