import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_controller.dart';

/// One thing a page reads: at once when it is shown, then [every] so often.
typedef GpRead = ({Duration every, void Function() read});

/// For a page or tab that reads GoProxy again and again: it does so only
/// while it is looked at. It is not while the app is in the background, while
/// another page covers it (a dialog does not), or while another tab is open
/// (the tabs' parent says so with a [TickerMode]). Shown again, it reads
/// everything once and goes on.
mixin GpWhileShown<T extends StatefulWidget> on State<T> {
  late final AppLifecycleListener _app;
  bool _appInFront = true;
  bool _uncovered = true;
  bool _shown = false;

  /// [reads] and [onShown] have begun.
  bool _running = false;
  final _timers = <Timer>[];

  bool get isShown => _shown;

  /// What this page reads while it is shown.
  List<GpRead> get reads;

  /// More to do when the page is shown (again) …
  void onShown() {}

  /// … and when it is not any more, also when it is closed.
  void onHidden() {}

  static bool _inFront(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      // Under a system dialog or beside another app: still to be seen.
      state == AppLifecycleState.inactive;

  @override
  void initState() {
    super.initState();
    _appInFront = _inFront(WidgetsBinding.instance.lifecycleState);
    _app = AppLifecycleListener(
      onStateChange: (state) {
        _appInFront = _inFront(state);
        _look();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The navigator turns the tickers of a covered page off.
    _uncovered = TickerMode.valuesOf(context).enabled;
    _look();
  }

  @override
  void dispose() {
    _app.dispose();
    _hide();
    super.dispose();
  }

  void _look() {
    final shown = _appInFront && _uncovered;
    if (shown == _shown) return;
    if (!shown) return _hide();
    _shown = true;
    // Not during a build: reading tells other widgets that it runs.
    scheduleMicrotask(() {
      if (!mounted || !_shown || _running) return;
      _running = true;
      onShown();
      for (final (:every, :read) in reads) {
        read();
        _timers.add(Timer.periodic(every, (_) => read()));
      }
    });
  }

  void _hide() {
    _shown = false;
    if (!_running) return;
    _running = false;
    for (final timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
    onHidden();
  }
}

/// A page that shows GoProxy's state: it follows it live while it is shown.
mixin GpLivePage<T extends StatefulWidget> on GpWhileShown<T> {
  GoProxyController get liveController;

  @override
  List<GpRead> get reads => const [];

  @override
  void onShown() {
    liveController
      ..startLive()
      ..refresh();
  }

  @override
  void onHidden() => liveController.stopLive();
}

/// Runs [action] when asked, but not more often than every [gap]: what was
/// asked for too early is done once at the end of the gap.
class GpAtMost {
  GpAtMost(this.gap, this.action);

  final Duration gap;
  final void Function() action;
  final _since = Stopwatch();
  Timer? _later;

  void call() {
    if (_later != null) return;
    final left = _since.isRunning ? gap - _since.elapsed : Duration.zero;
    if (left <= Duration.zero) return _run();
    _later = Timer(left, _run);
  }

  void _run() {
    done();
    action();
  }

  /// It was just done some other way.
  void done() {
    cancel();
    _since
      ..reset()
      ..start();
  }

  void cancel() {
    _later?.cancel();
    _later = null;
  }
}
