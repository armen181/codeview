import 'package:flutter/services.dart';

/// One snapshot of live device metrics (CPU + RAM).
class DeviceMetrics {
  const DeviceMetrics({
    required this.cpuPercent,
    required this.totalRamMb,
    required this.usedRamMb,
    required this.appRamMb,
  });

  /// CPU utilization over the last ~0.3s window (0-100).
  final double cpuPercent;

  /// System RAM in megabytes.
  final int totalRamMb;
  final int usedRamMb;

  /// This app's own memory footprint (PSS) in megabytes.
  final int appRamMb;
}

/// Reads live device metrics from the native side (MainActivity exposes a
/// `codeview/metrics` MethodChannel).
///
/// [read] returns null when the channel is unavailable or fails — the UI
/// then hides the overlay instead of showing stale numbers.
class MetricsService {
  MetricsService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('codeview/metrics');

  final MethodChannel _channel;

  Future<DeviceMetrics?> read() async {
    try {
      final data = await _channel.invokeMethod<Map<Object?, Object?>>(
        'getMetrics',
      );
      if (data == null) return null;
      return DeviceMetrics(
        // Defensively clamped: a native aggregate over all cores must not
        // render e.g. "CPU 245%" in the overlay.
        cpuPercent: ((data['cpuPercent'] as num?)?.toDouble() ?? 0).clamp(
          0.0,
          100.0,
        ),
        totalRamMb: (data['totalRamMb'] as num?)?.toInt() ?? 0,
        usedRamMb: (data['usedRamMb'] as num?)?.toInt() ?? 0,
        appRamMb: (data['appRamMb'] as num?)?.toInt() ?? 0,
      );
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
