import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/model/work_groups.dart';

// m = a message, r = a run, n = a message with another agent, a = an ask.
List<String> groups(String s) => [
      for (final g in groupWork(s.length,
          isWork: (i) => s[i] == 'r' || s[i] == 'n',
          canHost: (i) => s[i] == 'm'))
        '${g.items} by ${g.host}'
    ];

List<int> r(int a, int b) => [for (var i = a; i < b; i++) i];

void main() {
  test('everything between two messages is one group, by the one it led to',
      () {
    expect(groups('mrnrnrm'), ['${r(1, 6)} by 6']);
    expect(groups('urnrm'), ['${r(1, 4)} by 4']);
  });
  test('with the next message taken, it sits by the one before', () {
    expect(groups('mrmrm'), ['${r(1, 2)} by 2', '${r(3, 4)} by 4']);
    expect(groups('mrnu'), ['${r(1, 3)} by 0']);
  });
  test('a run before the first message sits by the message after it', () {
    expect(groups('rnm'), ['${r(0, 2)} by 2']);
  });
  test('an ask breaks a group and stays on its own', () {
    expect(groups('mrarm'), ['${r(1, 2)} by 0', '${r(3, 4)} by 4']);
  });
  test('work on both sides of a message joins the one line it holds', () {
    expect(groups('rmrurm'), ['${r(0, 1) + r(2, 3)} by 1', '${r(4, 5)} by 5']);
    expect(groups('mrmnu'), ['${r(1, 2) + r(3, 4)} by 2']);
  });
  test('work with no message beside it stands alone', () {
    expect(groups('rr'), ['${r(0, 2)} by null']);
    expect(groups('urau'), ['${r(1, 2)} by null']);
  });
}
