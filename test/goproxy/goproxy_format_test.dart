import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/ui/goproxy_format.dart';

void main() {
  final now = DateTime.utc(2026, 12, 18, 12);

  test('relative times', () {
    expect(fmtUntil(DateTime.utc(2026, 12, 18, 14, 10), now), 'in 2h 10m');
    expect(fmtUntil(DateTime.utc(2026, 12, 21, 12), now), 'in 3d');
    expect(fmtUntil(DateTime.utc(2026, 12, 18, 12, 0, 30), now), 'in 1m');
    expect(fmtUntil(DateTime.utc(2026, 12, 18, 11), now), 'now');
    expect(fmtAgo(DateTime.utc(2026, 12, 18, 11, 55), now), '5 min ago');
    expect(fmtAgo(DateTime.utc(2026, 12, 18, 9), now), '3 h ago');
    expect(fmtAgo(DateTime.utc(2026, 12, 15, 12), now), '3 d ago');
    expect(fmtAgo(DateTime.utc(2026, 12, 18, 11, 59, 50), now), 'just now');
  });

  test('since: the time today, else the day', () {
    final noon = DateTime(2026, 12, 18, 12);
    expect(fmtSince(DateTime(2026, 12, 18, 9, 5), noon), '09:05');
    expect(fmtSince(DateTime(2026, 12, 17, 23, 5), noon), 'Dec 17');
    expect(fmtSince(DateTime(2025, 12, 18, 9, 5), noon), 'Dec 18');
  });

  test('counts and money', () {
    expect(fmtCount(950), '950');
    expect(fmtCount(12500), '12.5k');
    expect(fmtCount(2500000), '2.5M');
    expect(fmtUsd(3.754), '\$3.75');
    expect(fmtUsd(0), '\$0.00');
  });
}
