import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/plain_text.dart';

void main() {
  test('strips inline markdown for plain surfaces', () {
    expect(plainInline('**Scheduled run — Fresh X (<60m)**'),
        'Scheduled run — Fresh X (<60m)');
    expect(plainInline('Use `cargo test` and [docs](http://x.y)'),
        'Use cargo test and docs');
    expect(plainInline('**Composer:** the label *now* collapses'),
        'Composer: the label now collapses');
    expect(plainInline('snake_case_name stays'), 'snake_case_name stays');
    expect(plainInline('## Heading'), 'Heading');
  });

  group('normalizeLiteralNewlines', () {
    test('turns literal escapes into line breaks', () {
      expect(normalizeLiteralNewlines(r'Cut 1 ready\n\nNext: grade\n- a\n- b'),
          'Cut 1 ready\n\nNext: grade\n- a\n- b');
    });

    test('mixes with real newlines and leaves plain text untouched', () {
      expect(normalizeLiteralNewlines('Line one\n' r'Line two\nLine three'),
          'Line one\nLine two\nLine three');
      expect(normalizeLiteralNewlines(r'Line\r\nnext'), 'Line\nnext');
      expect(normalizeLiteralNewlines('no escapes\nhere'), 'no escapes\nhere');
    });

    test('keeps Windows paths intact, including spaces within quotes', () {
      for (final path in [
        r'C:\new\notes.md',
        r'\\host\new\notes',
        r'..\new\notes',
        r'"C:\Team Files\new folder\notes.md"'
      ]) {
        expect(normalizeLiteralNewlines('Open $path now.'), 'Open $path now.');
      }
    });

    test('prose labels are not drive letters and a path stays on its line', () {
      expect(normalizeLiteralNewlines('Before:\\n' r'"C:\new\notes"\nAfter'),
          'Before:\n' r'"C:\new\notes"' '\nAfter');
    });

    test('keeps escaped backslashes literal', () {
      expect(normalizeLiteralNewlines(r'print \\n then\nstop'),
          'print \\\\n then\nstop');
    });

    test('fenced code keeps backslash-n verbatim', () {
      const body =
          'Run this:\n```dart\n' r'print("a\nb");' '\n```\n' r'Done\nok';
      expect(normalizeLiteralNewlines(body),
          'Run this:\n```dart\n' r'print("a\nb");' '\n```\nDone\nok');
      const tilde = '~~~\n' r'x\ny' '\n~~~';
      expect(normalizeLiteralNewlines(tilde), tilde);
    });

    test('fence opened after a literal break still protects its content', () {
      expect(normalizeLiteralNewlines(r'Code:\n```' '\n' r'a\nb' '\n```'),
          'Code:\n```\n' r'a\nb' '\n```');
    });

    test('inline code spans keep backslash-n verbatim', () {
      expect(normalizeLiteralNewlines(r'Use `printf("a\n")`\nthen ``x\ny`` ok'),
          'Use `printf("a\\n")`\nthen ``x\\ny`` ok');
      expect(normalizeLiteralNewlines(r'```one\nline``` after\nbreak'),
          '```one\\nline``` after\nbreak');
      expect(normalizeLiteralNewlines(r'stray ` tick\nnext'),
          'stray ` tick\nnext');
    });

    test('plainInline repairs literal escapes too', () {
      expect(plainInline(r'**Done**\nrender queued'), 'Done\nrender queued');
    });
  });
}
