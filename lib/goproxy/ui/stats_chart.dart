import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:codeview/goproxy/goproxy_models.dart';

/// What the activity chart plots (GoProxy web UI charts.js).
enum ChartMetric { tokens, output, requests, speed }

String chartMetricLabel(ChartMetric m) => switch (m) {
  ChartMetric.tokens => 'Tokens',
  ChartMetric.output => 'Output',
  ChartMetric.requests => 'Requests',
  ChartMetric.speed => 'Speed',
};

/// Layer names, bottom to top.
List<String> chartLayerNames(ChartMetric m) => switch (m) {
  ChartMetric.tokens => const ['Cached', 'New', 'Output'],
  ChartMetric.output => const ['Output'],
  ChartMetric.requests => const ['OK', 'Failed'],
  ChartMetric.speed => const ['tok/s'],
};

/// The stacked values of [b] for [m], bottom to top.
List<double> chartLayers(ChartMetric m, GpSeriesBucket b) => switch (m) {
  ChartMetric.tokens => [
    b.cached.toDouble(),
    b.freshInput.toDouble(),
    b.output.toDouble(),
  ],
  ChartMetric.output => [b.output.toDouble()],
  ChartMetric.requests => [
    math.max(0, b.requests - b.errors).toDouble(),
    b.errors.toDouble(),
  ],
  ChartMetric.speed => [b.tps],
};

/// Rounds [v] up to 1/2/2.5/5 × 10^k; integer metrics get an even integer
/// of at least 2.
double niceAxisMax(double v, {required bool integer}) {
  if (integer) {
    final n = v.ceil();
    final even = n.isEven ? n : n + 1;
    return math.max(2, even).toDouble();
  }
  if (v <= 0) return 1;
  final exp = math.pow(10, (math.log(v) / math.ln10).floor()).toDouble();
  for (final step in const [1.0, 2.0, 2.5, 5.0, 10.0]) {
    if (step * exp >= v - 1e-9) return step * exp;
  }
  return 10 * exp;
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

String _hm(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// Bucket ≥ 1 day → "Dec 18"; ≥ 6 h → "Fri 09:30"; else "09:30" (local).
String chartTimeLabel(DateTime local, int bucketSeconds) {
  if (bucketSeconds >= 86400) return '${_months[local.month - 1]} ${local.day}';
  if (bucketSeconds >= 21600) {
    return '${_weekdays[local.weekday - 1]} ${_hm(local)}';
  }
  return _hm(local);
}

List<Color> _layerColors(ChartMetric m, ColorScheme scheme) => switch (m) {
  ChartMetric.tokens => [
    scheme.primary.withValues(alpha: 0.35),
    scheme.primary,
    Colors.green.shade500,
  ],
  ChartMetric.output => [Colors.green.shade500],
  ChartMetric.requests => [scheme.primary, scheme.error],
  ChartMetric.speed => [Colors.amber.shade600],
};

/// Stacked-bar activity chart with a metric switch and tap-to-inspect.
class ActivityChart extends StatefulWidget {
  const ActivityChart({super.key, required this.series, this.height = 200});

  final GpSeries series;
  final double height;

  @override
  State<ActivityChart> createState() => _ActivityChartState();
}

class _ActivityChartState extends State<ActivityChart> {
  ChartMetric _metric = ChartMetric.tokens;

  /// The start of the picked bar: new figures move the bars.
  DateTime? _picked;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final buckets = widget.series.buckets;
    final colors = _layerColors(_metric, scheme);
    final names = chartLayerNames(_metric);
    final totals = List<double>.filled(names.length, 0);
    var peak = 0.0;
    for (final b in buckets) {
      final layers = chartLayers(_metric, b);
      var sum = 0.0;
      for (var i = 0; i < layers.length; i++) {
        totals[i] += layers[i];
        sum += layers[i];
      }
      peak = math.max(peak, sum);
    }
    final integer = _metric == ChartMetric.requests;
    final axisMax = niceAxisMax(peak, integer: integer);
    final empty = peak == 0;
    final at = _picked == null
        ? -1
        : buckets.indexWhere((b) => b.time == _picked);
    final selected = at < 0 ? null : at;
    final sel = selected == null ? null : buckets[selected];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SegmentedButton<ChartMetric>(
            key: const Key('goproxy-chart-metric'),
            segments: [
              for (final m in ChartMetric.values)
                ButtonSegment(value: m, label: Text(chartMetricLabel(m))),
            ],
            selected: {_metric},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() {
              _metric = v.first;
              _picked = null;
            }),
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: widget.height,
          child: empty
              ? Center(
                  child: Text(
                    _metric == ChartMetric.speed
                        ? 'No measured replies in this period yet'
                        : 'No requests in this period',
                    style: theme.textTheme.bodySmall,
                  ),
                )
              : LayoutBuilder(
                  builder: (context, box) => GestureDetector(
                    key: const Key('goproxy-chart-bars'),
                    onTapDown: (d) {
                      if (buckets.isEmpty) return;
                      final i =
                          (d.localPosition.dx / box.maxWidth * buckets.length)
                              .floor()
                              .clamp(0, buckets.length - 1);
                      setState(() => _picked = buckets[i].time);
                    },
                    child: Semantics(
                      image: true,
                      label:
                          '${chartMetricLabel(_metric)} over time. Tap a bar '
                          'for its figures.',
                      child: CustomPaint(
                        size: Size(box.maxWidth, widget.height),
                        painter: _BarsPainter(
                          buckets: buckets,
                          metric: _metric,
                          colors: colors,
                          axisMax: axisMax,
                          selected: selected,
                          grid: scheme.outlineVariant,
                          label: scheme.onSurfaceVariant,
                          integer: integer,
                          bucketSeconds: widget.series.bucketSeconds,
                        ),
                      ),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 6),
        if (_metric != ChartMetric.speed)
          Wrap(
            spacing: 12,
            children: [
              for (var i = 0; i < names.length; i++)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 10, height: 10, color: colors[i]),
                    const SizedBox(width: 4),
                    Text(
                      '${names[i]} ${fmtCount(totals[i])}',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
            ],
          ),
        if (sel != null && sel.time != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              key: const Key('goproxy-chart-tooltip'),
              () {
                final start = sel.time!.toLocal();
                final end = start.add(
                  Duration(seconds: widget.series.bucketSeconds),
                );
                final layers = chartLayers(_metric, sel);
                final parts = [
                  for (var i = 0; i < names.length; i++)
                    '${names[i]} ${_metric == ChartMetric.speed ? layers[i].toStringAsFixed(1) : fmtCount(layers[i])}',
                ];
                return '${_hm(start)} – ${_hm(end)} · ${parts.join(' · ')}'
                    '${names.length > 1 ? ' · Total ${fmtCount(layers.fold<double>(0, (a, b) => a + b))}' : ''}';
              }(),
              style: theme.textTheme.labelMedium,
            ),
          ),
      ],
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.buckets,
    required this.metric,
    required this.colors,
    required this.axisMax,
    required this.selected,
    required this.grid,
    required this.label,
    required this.integer,
    required this.bucketSeconds,
  });

  final List<GpSeriesBucket> buckets;
  final ChartMetric metric;
  final List<Color> colors;
  final double axisMax;
  final int? selected;
  final Color grid;
  final Color label;
  final bool integer;
  final int bucketSeconds;

  @override
  void paint(Canvas canvas, Size size) {
    const bottom = 18.0, left = 0.0;
    final h = size.height - bottom;
    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 0.5;
    for (final f in const [0.0, 0.5, 1.0]) {
      final y = h - h * f;
      canvas.drawLine(Offset(left, y), Offset(size.width, y), gridPaint);
      _text(
        canvas,
        integer ? '${(axisMax * f).round()}' : fmtCount(axisMax * f),
        Offset(2, y - 12),
      );
    }
    if (buckets.isEmpty) return;
    final slot = size.width / buckets.length;
    final barW = math.max(1.0, slot * 0.72);
    for (var i = 0; i < buckets.length; i++) {
      var y = h;
      final layers = chartLayers(metric, buckets[i]);
      for (var l = 0; l < layers.length; l++) {
        final bh = layers[l] / axisMax * h;
        if (bh <= 0) continue;
        final paint = Paint()
          ..color = selected == null || selected == i
              ? colors[l]
              : colors[l].withValues(alpha: 0.45);
        canvas.drawRect(
          Rect.fromLTWH(i * slot + (slot - barW) / 2, y - bh, barW, bh),
          paint,
        );
        y -= bh;
      }
    }
    final every = math.max(1, (buckets.length / 5).ceil());
    for (var i = 0; i < buckets.length; i += every) {
      final t = buckets[i].time;
      if (t == null) continue;
      _text(
        canvas,
        chartTimeLabel(t.toLocal(), bucketSeconds),
        Offset(i * slot, h + 3),
      );
    }
  }

  void _text(Canvas canvas, String text, Offset at) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(fontSize: 9.5, color: label),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) =>
      old.buckets != buckets ||
      old.metric != metric ||
      old.selected != selected ||
      old.axisMax != axisMax;
}
