import '../../models.dart';

/// What the daemon writes in front of an entry nobody wrote a report for.
const String kAutomaticEntry = 'Automatic, the session wrote no report: ';

bool boardEntryAutomatic(BoardEntry e) => e.summary.startsWith(kAutomaticEntry);

/// Board entries in order, with each run of automatic ones as a single list.
/// A lone automatic entry is a run too: it says little beside written ones.
List<List<BoardEntry>> boardRuns(List<BoardEntry> entries) {
  final out = <List<BoardEntry>>[];
  for (final e in entries) {
    if (boardEntryAutomatic(e) &&
        out.isNotEmpty &&
        boardEntryAutomatic(out.last.last)) {
      out.last.add(e);
    } else {
      out.add([e]);
    }
  }
  return out;
}

String automaticUpdates(int n) =>
    '$n automatic ${n == 1 ? 'update' : 'updates'}';
