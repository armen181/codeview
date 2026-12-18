import 'package:flutter_test/flutter_test.dart';

import 'package:codeview/goproxy/goproxy_pause_hours.dart';

void main() {
  const yerevan = Duration(hours: 4);

  test('local hours become UTC windows; days shift with the offset', () {
    // Mon/Tue 09:00–17:00 in UTC+4 = Mon/Tue 05:00–13:00 UTC.
    expect(
      localToUtcWindows(
        days: {1, 2},
        from: '09:00',
        to: '17:00',
        offset: yerevan,
      ),
      [
        {
          'days': ['mon', 'tue'],
          'from': '05:00',
          'to': '13:00',
        },
      ],
    );
    // Mon 02:00–06:00 in UTC+4 starts Sun 22:00 UTC and crosses midnight.
    expect(
      localToUtcWindows(days: {1}, from: '02:00', to: '06:00', offset: yerevan),
      [
        {
          'days': ['sun'],
          'from': '22:00',
          'to': '02:00',
        },
      ],
    );
  });

  test('UTC windows read back as local hours', () {
    final local = utcToLocalWindows([
      {
        'days': ['mon', 'tue'],
        'from': '05:00',
        'to': '13:00',
      },
    ], offset: yerevan);
    expect(local.single.days, {1, 2});
    expect(local.single.from, '09:00');
    expect(local.single.to, '17:00');
    expect(describeLocalWindows(local), 'Mon, Tue 09:00–17:00');
  });

  test('round trip for any offset', () {
    for (final h in [-8, 0, 5, 13]) {
      final offset = Duration(hours: h);
      final utc = localToUtcWindows(
        days: {3, 5},
        from: '23:30',
        to: '01:15',
        offset: offset,
      );
      final back = utcToLocalWindows(utc, offset: offset).single;
      expect(back.days, {3, 5}, reason: 'offset $h');
      expect(back.from, '23:30');
      expect(back.to, '01:15');
    }
  });
}
