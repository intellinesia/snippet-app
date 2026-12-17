import 'package:flutter/foundation.dart';

import 'macos_system.dart';
import 'platform.dart';

/// The one wall-clock preference for user-visible times. Android, iOS and the
/// desktop platforms expose their 24-hour setting through PlatformDispatcher;
/// macOS is queried natively because its Flutter embedder does not reliably
/// forward the system setting.
class ClockFormat extends ValueNotifier<bool> {
  // Startup and tests begin at the app's historic majority format; main()
  // awaits sync() before the first frame, when the platform's real setting
  // (and on macOS the native user default) replaces it.
  ClockFormat._() : super(true);

  static final ClockFormat instance = ClockFormat._();

  Future<void> sync() async {
    final platform = PlatformDispatcher.instance.alwaysUse24HourFormat;
    final next =
        kMacOS ? await MacOSSystem.uses24HourClock() ?? platform : platform;
    if (value != next) value = next;
  }

  @visibleForTesting
  void setForTest(bool use24Hour) => value = use24Hour;
}

/// One wall-clock formatter for every transcript, wake, status and receipt:
/// `20:05` on a 24-hour clock, `8:05 pm` on a 12-hour clock. The optional
/// argument keeps tests and pure formatters independent of platform state.
String wallClock(DateTime t, {bool? use24Hour}) {
  final use24 = use24Hour ?? ClockFormat.instance.value;
  final minute = t.minute.toString().padLeft(2, '0');
  if (use24) return '${t.hour.toString().padLeft(2, '0')}:$minute';
  final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$hour:$minute ${t.hour < 12 ? 'am' : 'pm'}';
}
