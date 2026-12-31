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

  test('loops and conditions name the program they run, not the keywords',
      () {
    expect(
        readableCommand(
            'for f in test/*_test.dart; do flutter test \$f || break; done'),
        'flutter test');
    expect(
        readableCommand('for i in 1 2 3; do\n  sleep 5\n  curl -s localhost\ndone'),
        'curl');
    expect(readableCommand('if grep -q foo a.txt; then make build; fi'),
        'make build');
    expect(readableCommand('while true; do sleep 1; done'), '');
  });

  test('a quoted pattern with a pipe is one word', () {
    expect(
        readableCommand("tail -50 log.txt | rg '^(error|exit)' tests.txt"),
        'tail log.txt');
    expect(readableCommand("rg -n 'a|b' lib && dart analyze lib"),
        'dart analyze');
    expect(readableCommand('grep -E "x|y" notes.md'), 'grep notes.md');
  });

  test('chains, pipes and plumbing', () {
    expect(
        readableCommand(
            'export PATH=/x:\$PATH && cd app && flutter analyze 2>&1 | tail -5'),
        'flutter analyze');
    expect(readableCommand('echo hi; sleep 2; cargo build --release'),
        'cargo build');
    expect(readableCommand('sudo -n systemctl restart snippet &'),
        'systemctl restart');
    expect(readableCommand('ls -la | wc -l'), 'ls');
  });

  test('a multi-line script with a heredoc reads as what runs it', () {
    expect(
        readableCommand(
            "cd /repo && python3 - <<'EOF'\nfor x in y:\n    print(x)\nEOF\ngit status --short"),
        'python3, git status');
    expect(
        readableCommand('cat > notes.md <<EOF\nfor do break\nEOF'),
        'cat notes.md');
  });
}
