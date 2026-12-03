import 'models.dart';
import 'screens/lead/lead_state.dart';

const int recentSessionsCap = 20;
const Duration recentSessionsWindow = Duration(hours: 12);

/// The desktop sidebar's resume-work strip: unsettled work sessions active in
/// the last 12 hours, newest first, capped at 20.
// Pins and attention are row state only; ordering is pure recency.
List<SessionInfo> recentSidebarSessions(
  Iterable<SessionInfo> sessions, {
  DateTime? now,
  int cap = recentSessionsCap,
  Duration window = recentSessionsWindow,
}) {
  final nowSecs = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
  final cutoff = nowSecs - window.inSeconds;
  final out = sessions
      .where((s) =>
          !isDedicatedLeadSession(s.id) &&
          !isInboxSessionRow(s) &&
          !s.settled &&
          s.lastActive >= cutoff)
      .toList()
    ..sort((a, b) => b.lastActive.compareTo(a.lastActive));
  return out.length > cap ? out.sublist(0, cap) : out;
}
