import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/model/work_groups.dart';

// m = a message, r = a run, n = a message with another agent, a = an ask.
List<(int, int, int?)> groups(String s) => [
      for (final g in groupWork(s.length,
          isWork: (i) => s[i] == 'r' || s[i] == 'n',
          canHost: (i) => s[i] == 'm'))
        (g.first, g.end, g.host)
    ];

void main() {
  test('everything between two messages is one group, by the one it led to',
      () {
    expect(groups('mrnrnrm'), [(1, 6, 6)]);
    expect(groups('urnrm'), [(1, 4, 4)]);
  });
  test('with the next message taken, it sits by the one before', () {
    expect(groups('mrmrm'), [(1, 2, 2), (3, 4, 4)]);
    expect(groups('mrnu'), [(1, 3, 0)]);
  });
  test('a run before the first message sits by the message after it', () {
    expect(groups('rnm'), [(0, 2, 2)]);
  });
  test('an ask breaks a group and stays on its own', () {
    expect(groups('mrarm'), [(1, 2, 0), (3, 4, 4)]);
  });
  test('a message holds one group; with none free it stands alone', () {
    expect(groups('rmrurm'), [(0, 1, 1), (2, 3, null), (4, 5, 5)]);
    expect(groups('rr'), [(0, 2, null)]);
  });
}
