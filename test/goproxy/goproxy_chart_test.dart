import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_models.dart';
import 'package:codeview/goproxy/ui/stats_chart.dart';

GpSeriesBucket _b({
  int fresh = 0,
  int cached = 0,
  int out = 0,
  int req = 0,
  int err = 0,
  double tps = 0,
}) => GpSeriesBucket(
  freshInput: fresh,
  cached: cached,
  output: out,
  requests: req,
  errors: err,
  tps: tps,
  time: DateTime.utc(2026, 12, 18, 10),
);

void main() {
  test('axis max: 1/2/2.5/5 × 10^k; integers even and at least 2', () {
    expect(niceAxisMax(0, integer: false), 1);
    expect(niceAxisMax(7, integer: false), 10);
    expect(niceAxisMax(1.3, integer: false), 2);
    expect(niceAxisMax(2.2, integer: false), 2.5);
    expect(niceAxisMax(3100, integer: false), 5000);
    expect(niceAxisMax(1, integer: true), 2);
    expect(niceAxisMax(3, integer: true), 4);
    expect(niceAxisMax(0, integer: true), 2);
  });

  test('layers per metric (bottom to top)', () {
    final b = _b(fresh: 10, cached: 30, out: 5, req: 4, err: 1, tps: 55);
    expect(chartLayers(ChartMetric.tokens, b), [30, 10, 5]);
    expect(chartLayers(ChartMetric.output, b), [5]);
    expect(chartLayers(ChartMetric.requests, b), [3, 1]);
    expect(chartLayers(ChartMetric.speed, b), [55]);
  });

  test('x labels by bucket size', () {
    final t = DateTime(2026, 12, 18, 9, 30); // a Friday
    expect(chartTimeLabel(t, 120), '09:30');
    expect(chartTimeLabel(t, 21600), 'Fri 09:30');
    expect(chartTimeLabel(t, 86400), 'Dec 18');
  });
}
