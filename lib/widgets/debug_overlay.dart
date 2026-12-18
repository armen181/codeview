import 'dart:async';

import 'package:flutter/material.dart';

import 'package:codeview/metrics/metrics_service.dart';

/// Small live-metrics pill shown in the top-right corner while the debug
/// overlay setting is on.
///
/// Polls [MetricsService] once per second and renders a compact
/// `CPU · RAM · App` line. Hidden while no snapshot is available (e.g. the
/// native channel is unavailable). The parent wraps it in an
/// IgnorePointer, so it never intercepts gestures.
class DebugOverlay extends StatefulWidget {
  const DebugOverlay({super.key, this.service});

  /// Test seam: the metrics source. Defaults to the real channel service.
  final MetricsService? service;

  @override
  State<DebugOverlay> createState() => _DebugOverlayState();
}

class _DebugOverlayState extends State<DebugOverlay>
    with WidgetsBindingObserver {
  late final MetricsService _service = widget.service ?? MetricsService();
  Timer? _timer;
  DeviceMetrics? _metrics;

  /// Guards against overlapping reads when the channel hangs (a slow read
  /// must not pile up concurrent ticks with out-of-order results).
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Stop polling while the app is backgrounded (battery); resume when it
    // comes back to the foreground.
    final backgrounded =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    if (backgrounded) {
      _timer?.cancel();
      _timer = null;
    } else if (_timer == null && mounted) {
      _tick();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final metrics = await _service.read();
      if (!mounted) return;
      setState(() => _metrics = metrics);
    } finally {
      _busy = false;
    }
  }

  static String _gb(int mb) => (mb / 1024).toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final metrics = _metrics;
    if (metrics == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Text(
        'CPU ${metrics.cpuPercent.round()}% · '
        'RAM ${_gb(metrics.usedRamMb)}/${_gb(metrics.totalRamMb)}G · '
        'App ${metrics.appRamMb}M',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}
