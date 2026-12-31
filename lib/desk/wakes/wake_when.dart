import '../../clock.dart';

enum WakeRepeat { days, every, custom }

const _names = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
const wakeDayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const badTime = 'Use a time between 00:00 and 23:59.';

/// "09:00" from "9:00", or null when it is not a time of day.
String? clockTime(String raw) {
  final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  if (h > 23 || min > 59) return null;
  return '${m[1]!.padLeft(2, '0')}:${m[2]}';
}

/// A wake's timetable as the editor shows it. Anything the pickers cannot say
/// stays as the text the service wrote.
class WakeWhen {
  const WakeWhen(this.repeat, {this.days = const [], this.value = ''});

  final WakeRepeat repeat;

  /// Weekdays from 1 (Monday), for [WakeRepeat.days].
  final List<int> days;

  /// The time of day, the minutes between runs, or the whole custom text.
  final String value;

  static const everyDay = [1, 2, 3, 4, 5, 6, 7];
  static const weekdays = [1, 2, 3, 4, 5];

  static WakeWhen parse(String raw) {
    final text = raw.trim().toLowerCase();
    final every = RegExp(r'^every (\d+)\s*(m|h)$').firstMatch(text);
    if (every != null) {
      final n = int.parse(every[1]!);
      return WakeWhen(WakeRepeat.every,
          value: '${every[2] == 'h' ? n * 60 : n}');
    }
    final at = RegExp(r'^([a-z,]+) (\d{1,2}:\d{2})$').firstMatch(text);
    final time = at == null ? null : clockTime(at[2]!);
    if (time != null) {
      final days = switch (at![1]!) {
        'daily' => everyDay,
        'weekdays' => weekdays,
        final list => [for (final d in list.split(',')) _names.indexOf(d) + 1],
      };
      if (!days.contains(0)) {
        return WakeWhen(WakeRepeat.days,
            days: [...days]..sort(), value: time);
      }
    }
    return WakeWhen(WakeRepeat.custom, value: raw.trim());
  }

  WakeWhen withValue(String v) => WakeWhen(repeat, days: days, value: v);

  bool get _daily => days.length == 7;
  bool get _weekdays => days.join() == '12345';

  /// The choice shown in the picker.
  String get label => switch (repeat) {
        WakeRepeat.every => 'At an interval',
        WakeRepeat.custom => 'Custom',
        WakeRepeat.days when _daily => 'Every day',
        WakeRepeat.days when _weekdays => 'Weekdays',
        WakeRepeat.days when days.length == 1 =>
          '${wakeDayNames[days.single - 1]}s',
        WakeRepeat.days => [
            for (final d in days) wakeDayNames[d - 1].substring(0, 3)
          ].join(', '),
      };

  /// Why it cannot be saved, or null.
  String? problem({required int minMinutes}) => switch (repeat) {
        WakeRepeat.days => clockTime(value) == null ? badTime : null,
        WakeRepeat.every => (int.tryParse(value.trim()) ?? 0) < minMinutes
            ? 'Use at least $minMinutes minutes.'
            : null,
        WakeRepeat.custom =>
          value.trim().isEmpty ? 'Say when it should run.' : null,
      };

  /// The text the service takes.
  String get schedule {
    final time = clockTime(value);
    return switch (repeat) {
      WakeRepeat.custom => value.trim(),
      WakeRepeat.every => 'every ${int.parse(value.trim())}m',
      WakeRepeat.days when _daily => 'daily $time',
      WakeRepeat.days when _weekdays => 'weekdays $time',
      WakeRepeat.days => '${[
          for (final d in days) _names[d - 1]
        ].join(',')} $time',
    };
  }

  /// "Every weekday at 09:00. Next: tomorrow."
  String words(DateTime now) {
    switch (repeat) {
      case WakeRepeat.custom:
        return 'For example mon,thu 18:00 or every 45m.';
      case WakeRepeat.every:
        final n = int.tryParse(value.trim()) ?? 0;
        if (n % 60 != 0) return 'Every $n minutes.';
        return n == 60 ? 'Every hour.' : 'Every ${n ~/ 60} hours.';
      case WakeRepeat.days:
        final time = clockTime(value);
        if (time == null) return badTime;
        final hour = int.parse(time.substring(0, 2));
        final minute = int.parse(time.substring(3));
        final names = [for (final d in days) wakeDayNames[d - 1]];
        final on = _daily
            ? 'day'
            : _weekdays
                ? 'weekday'
                : names.length == 1
                    ? names.single
                    : '${names.take(names.length - 1).join(', ')} '
                        'and ${names.last}';
        var next = '';
        for (var i = 0; i <= 7; i++) {
          final t = DateTime(now.year, now.month, now.day + i, hour, minute);
          if (!days.contains(t.weekday) || !t.isAfter(now)) continue;
          next = switch (i) {
            0 => 'today',
            1 => 'tomorrow',
            _ => wakeDayNames[t.weekday - 1],
          };
          break;
        }
        final shown = wallClock(DateTime(2000, 1, 1, hour, minute));
        return 'Every $on at $shown. Next: $next.';
    }
  }
}
