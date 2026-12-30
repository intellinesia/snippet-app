import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/work_log.dart';

void main() {
  test('a command reads as its programs and what they act on', () {
    expect(
        readableCommand('C=61da4a3c690e0b30923efeb5590d05d795b037bf; '
            'git checkout -q --detach \$C && git rev-parse HEAD'),
        'git checkout, git rev-parse');
    expect(
        readableCommand(
            'git fetch origin main 2>&1 | tail -3; git ls-remote origin refs/heads/main'),
        'git fetch, git ls-remote');
    expect(readableCommand('cat android/app/build.gradle'), 'cat build.gradle');
    expect(readableCommand('cd /home/snippet/code && flutter test test/a_test.dart'),
        'flutter test');
    expect(readableCommand('timeout 60 python3 - <<PY'), 'python3');
    expect(readableCommand('\$FOO'), '');
  });
}
