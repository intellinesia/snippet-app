import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

// What the engine hands the terminal's hidden input field on desktop.

TextEditingValue _v(String text, {TextRange composing = TextRange.empty}) =>
    TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
        composing: composing);

void _terminal(
    String name, Future<void> Function(WidgetTester, List<String>) body) {
  testWidgets(name, (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final sent = <String>[];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TerminalView(Terminal(onOutput: sent.add),
                autofocus: true))));
    await t.pump(const Duration(seconds: 1));
    try {
      await body(t, sent);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void main() {
  Future<void> type(WidgetTester t, String text,
      {TextRange composing = TextRange.empty}) async {
    t.testTextInput.updateEditingValue(_v(text, composing: composing));
    await t.pump();
  }

  _terminal('keys typed faster than the field updates are sent once',
      (t, sent) async {
    for (final text in ['l', 'ls', 'ls ', 'ls -', 'ls -l', 'ls -ll']) {
      t.testTextInput.updateEditingValue(_v(text));
    }
    await t.pump();
    expect(sent.join(), 'ls -ll');
  });

  _terminal('composed text is sent once, when it is committed', (t, sent) async {
    await type(t, 'a');
    await type(t, 'an', composing: const TextRange(start: 1, end: 2));
    await type(t, 'ani', composing: const TextRange(start: 1, end: 3));
    expect(sent.join(), 'a');
    await type(t, 'a你');
    expect(sent.join(), 'a你');
  });

  _terminal('a dead key accent arrives as one letter', (t, sent) async {
    await type(t, '´', composing: const TextRange(start: 0, end: 1));
    await type(t, 'é');
    await type(t, 'éé');
    expect(sent, ['é', 'é']);
  });

  _terminal('pasted text goes through whole, and a repeat of it too',
      (t, sent) async {
    await type(t, 'echo ');
    await type(t, 'echo echo ');
    expect(sent.join(), 'echo echo ');
  });

  _terminal('a long line clears the field without repeating anything',
      (t, sent) async {
    final long = 'x' * 1001;
    await type(t, long);
    // One key that was typed before the clear landed, then one after it.
    await type(t, '${long}y');
    await type(t, 'z');
    expect(sent.join(), '${long}yz');
  });
}
