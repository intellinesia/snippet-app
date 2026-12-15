import '../../screens/lead/lead_state.dart';
import '../system_notice.dart' show parseSystemNotice;

/// Harness envelopes a `user_input`/`steer` text can carry, in match order.
enum EnvelopeKind {
  mission,
  autonomousRound,
  workerQuestion,
  board,
  direct,
  group,
  coordinationReply,
  watch,
  wakeNote,
  parent,
  ambientResume,
  routingNote,
  ambientAlert,
  ambientCheckIn,
  ambientTurn,
  assignment,
  systemNotice,
}

typedef Envelope = ({EnvelopeKind kind, Object parsed});

// Order is behaviour: several envelopes would match a later parser too.
final List<(EnvelopeKind, Object? Function(String))> envelopeTable = [
  (EnvelopeKind.mission, parseMissionEnvelope),
  (EnvelopeKind.autonomousRound, parseAutonomousRound),
  (EnvelopeKind.workerQuestion, parseWorkerQuestion),
  (EnvelopeKind.board, parseBoardMessage),
  (EnvelopeKind.direct, parseDirectMessage),
  (EnvelopeKind.group, parseGroupMessage),
  (EnvelopeKind.coordinationReply, parseCoordinationReply),
  (EnvelopeKind.watch, parseWatchEnvelope),
  (EnvelopeKind.wakeNote, parseWakeNote),
  (EnvelopeKind.parent, parseParentMessage),
  (EnvelopeKind.ambientResume, (t) => isAmbientResume(t) ? true : null),
  (EnvelopeKind.routingNote, parseRoutingNote),
  (
    EnvelopeKind.ambientAlert,
    (t) => t.trimLeft().startsWith('<ambient_context_alert') ? true : null
  ),
  (
    EnvelopeKind.ambientCheckIn,
    (t) => t.trimLeft().startsWith('<ambient_check_in') ? true : null
  ),
  (EnvelopeKind.ambientTurn, parseAmbientTurn),
  (EnvelopeKind.assignment, parseAssignmentEnvelope),
  (EnvelopeKind.systemNotice, parseSystemNotice),
];

/// The first envelope in [envelopeTable] that parses [text], if any.
Envelope? parseEnvelope(String text) {
  for (final (kind, parse) in envelopeTable) {
    final parsed = parse(text);
    if (parsed != null) return (kind: kind, parsed: parsed);
  }
  return null;
}
