import 'package:flutter/material.dart';

import '../../clock.dart';
import '../../theme.dart';
import '../../wake_models.dart';
import '../reader/reader_header.dart' show waitLabel, sinceOf;
import 'wakes_model.dart';

TextStyle wakeTitleStyle() => sans(20,
    height: 26 / 20, weight: W.label, spacing: -0.25, color: AppColors.fg1);

/// "Today, 13:00", "Tomorrow, 09:00", "Tue, 09:00" or "4 Nov, 09:00".
String wakeWhenLabel(int at, DateTime now) {
  final text = wakeTime(at, now);
  final time = wallClock(DateTime.fromMillisecondsSinceEpoch(at * 1000));
  final day = text.substring(0, text.length - time.length - 1);
  return '${day[0].toUpperCase()}${day.substring(1)}, $time';
}

/// The same inside a sentence: "today, 13:00", but still "Tue, 09:00".
String _within(int at, DateTime now) {
  final label = wakeWhenLabel(at, now);
  return RegExp('^(Today|Tomorrow|Yesterday)').hasMatch(label)
      ? '${label[0].toLowerCase()}${label.substring(1)}'
      : label;
}

String _due(int at, DateTime now) {
  final label = wakeWhenLabel(at, now);
  return label.startsWith('Today, ')
      ? 'Due at ${label.substring(7)}'
      : 'Due ${_within(at, now)}';
}

/// A failed wake shows when it failed; any other, when it runs next.
String wakeRowTime(WakesModel m, WakeEntry e, DateTime now) {
  if (m.running(e) != null) return 'Running';
  if (e.status == WakeStatus.paused) return '';
  if (e.status == WakeStatus.cancelled) return 'Cancelled';
  final at = e.status == WakeStatus.failed ? e.lastAt ?? e.nextAt : e.nextAt;
  return at == null ? '' : wakeWhenLabel(at, now);
}

/// What the wake is doing, in words; null when its next time says it all.
String? wakeStatusLine(WakesModel m, WakeEntry e, DateTime now) {
  final run = m.running(e);
  if (run != null) {
    final since = sinceOf(run.firedAt);
    final age = since == null ? '' : waitLabel(now.difference(since));
    return age.isEmpty ? 'Running' : 'Running, $age';
  }
  final next = e.nextAt, last = e.lastAt;
  return switch (e.status) {
    WakeStatus.failed =>
      last == null ? 'Failed' : 'Failed ${_within(last, now)}',
    WakeStatus.paused => 'Paused',
    WakeStatus.queued when next != null && next * 1000 < now.millisecondsSinceEpoch =>
      '${_due(next, now)}, waiting for its agent',
    WakeStatus.queued => 'Waiting for its agent',
    WakeStatus.overdue => '${_due(next!, now)}, not run yet',
    WakeStatus.fired => next == null ? 'Ran' : 'Ran ${_within(next, now)}',
    WakeStatus.cancelled => 'Cancelled',
    WakeStatus.watching when next == null => 'Watching',
    WakeStatus.pending when next == null => 'Not scheduled',
    _ => null,
  };
}
