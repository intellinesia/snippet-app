import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/panels/board_groups.dart';
import 'package:snippet/models.dart';

BoardEntry _entry(int id, {bool automatic = false}) => BoardEntry.fromJson({
      'id': id,
      'kind': 'progress',
      'summary': automatic ? '${kAutomaticEntry}step $id' : 'Report $id',
    });

void main() {
  test('only neighbouring automatic entries share a run, in order', () {
    final runs = boardRuns([
      _entry(6),
      _entry(5, automatic: true),
      _entry(4, automatic: true),
      _entry(3),
      _entry(2),
      _entry(1, automatic: true),
    ]);
    expect([
      for (final r in runs) [for (final e in r) e.id]
    ], [
      [6],
      [5, 4],
      [3],
      [2],
      [1],
    ]);
    expect(automaticUpdates(runs[1].length), '2 automatic updates');
    expect(automaticUpdates(runs.last.length), '1 automatic update');
  });
}
