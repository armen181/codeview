/// GoProxy keeps pause hours as UTC windows `{days, from, to}` (go-proxy
/// peak/peak.go; `from > to` crosses midnight). The phone edits them in
/// local time, like the web UI (its reference week starts Mon 2026-01-05).
library;

const List<String> kWeekdayIds = [
  'mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun', //
];
const List<String> kWeekdayNames = [
  'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun', //
];

/// A window in local time: ISO weekdays (1 = Monday) and HH:MM.
class LocalWindow {
  const LocalWindow({required this.days, required this.from, required this.to});

  final Set<int> days;
  final String from;
  final String to;
}

int _minutes(String hhmm) {
  final parts = hhmm.split(':');
  return int.parse(parts[0]) * 60 + int.parse(parts[1]);
}

String _hhmm(int minutes) {
  final m = minutes % 1440;
  return '${(m ~/ 60).toString().padLeft(2, '0')}:'
      '${(m % 60).toString().padLeft(2, '0')}';
}

/// Shifts (weekday, from, to) by [shiftMinutes]: the window's day is the day
/// its start falls on.
(int, String, String) _shift(
  int day,
  String from,
  String to,
  int shiftMinutes,
) {
  final start = (day - 1) * 1440 + _minutes(from) + shiftMinutes;
  final week = ((start % 10080) + 10080) % 10080;
  return (
    week ~/ 1440 + 1,
    _hhmm(week % 1440),
    _hhmm(_minutes(to) + shiftMinutes),
  );
}

List<Map<String, Object?>> _group(List<(int, String, String)> parts) {
  final byTimes = <String, Set<int>>{};
  for (final (day, from, to) in parts) {
    byTimes.putIfAbsent('$from|$to', () => <int>{}).add(day);
  }
  return [
    for (final e in byTimes.entries)
      {
        'days': [
          for (var d = 1; d <= 7; d++)
            if (e.value.contains(d)) kWeekdayIds[d - 1],
        ],
        'from': e.key.split('|')[0],
        'to': e.key.split('|')[1],
      },
  ];
}

/// Local [days] [from]–[to] at UTC [offset] → GoProxy's UTC windows.
List<Map<String, Object?>> localToUtcWindows({
  required Set<int> days,
  required String from,
  required String to,
  required Duration offset,
}) => _group([
  for (final d in days.toList()..sort()) _shift(d, from, to, -offset.inMinutes),
]);

/// GoProxy's UTC windows → local windows at [offset].
List<LocalWindow> utcToLocalWindows(
  List<Object?> windows, {
  required Duration offset,
}) {
  final parts = <(int, String, String)>[];
  for (final w in windows) {
    if (w is! Map) continue;
    final from = w['from'], to = w['to'], days = w['days'];
    if (from is! String || to is! String || days is! List) continue;
    for (final d in days) {
      final day = kWeekdayIds.indexOf('$d') + 1;
      if (day > 0) parts.add(_shift(day, from, to, offset.inMinutes));
    }
  }
  return [
    for (final g in _group(parts))
      LocalWindow(
        days: {
          for (final d in g['days']! as List) kWeekdayIds.indexOf('$d') + 1,
        },
        from: g['from']! as String,
        to: g['to']! as String,
      ),
  ];
}

/// "Mon, Tue 09:00–17:00; Sat 10:00–12:00".
String describeLocalWindows(List<LocalWindow> windows) => windows
    .map(
      (w) =>
          '${(w.days.toList()..sort()).map((d) => kWeekdayNames[d - 1]).join(', ')} '
          '${w.from}–${w.to}',
    )
    .join('; ');
