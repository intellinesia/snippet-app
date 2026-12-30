import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/highlight.dart';

// The rule: no text anywhere is heavier than 500.

void main() {
  test('no source asks for a weight over 500', () {
    final heavy = RegExp(r'FontWeight\.(w600|w700|w800|w900|bold)\b');
    final found = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      // Windows checks the files out with CRLF line ends.
      final lines =
          f.readAsStringSync().replaceAll('\r\n', '\n').split('\n');
      for (var i = 0; i < lines.length; i++) {
        if (heavy.hasMatch(lines[i])) {
          found.add('${f.path.replaceAll(r'\', '/')}:${i + 1}');
        }
      }
    }
    expect(found, isEmpty);
  });

  test('code colours from the package keep to 500 too', () {
    for (final s in resolveHighlightTheme().values) {
      expect((s.fontWeight ?? FontWeight.w400).value,
          lessThanOrEqualTo(FontWeight.w500.value));
    }
  });
}
