import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/chat_style.dart' show quoteWords;
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/keyboard_moves.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/theme.dart';

void _desk(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

Widget _app(Widget child) =>
    MaterialApp(theme: buildAppTheme(), home: Scaffold(body: child));

void main() {
  _desk('Up and Down go between messages, past long work, and Tab to links',
      (t) async {
    final opened = <String>[];
    final link = TapGestureRecognizer()..onTap = () => opened.add('link');
    addTearDown(link.dispose);
    Widget message(String text, {bool linked = false}) =>
        MessageBubbleInteractive(
          text: text,
          at: DateTime(2026, 12, 23, 14, 32),
          onReply: () {},
          builder: (_, __, key) => Text.rich(
              key: key,
              TextSpan(children: [
                TextSpan(text: text),
                if (linked) TextSpan(text: ' the test', recognizer: link),
              ])),
        );
    await t.pumpWidget(_app(Column(children: [
      Expanded(
        child: ListView(reverse: true, children: [
          message('Newest', linked: true),
          message('Middle'),
          const SizedBox(height: 4000),
          message('Oldest'),
        ]),
      ),
      const TextField(),
    ])));
    movingByKeyboard.value = true;

    String? at() {
      final inside = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<MessageBubbleInteractive>();
      return inside?.text;
    }

    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(at(), 'Newest');
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(at(), 'Newest');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(opened, ['link']);

    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pump();
    expect(at(), 'Middle');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    expect(at(), 'Oldest');
    expect(find.text('Oldest').hitTestable(), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(at(), 'Middle');

    await t.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await t.pumpAndSettle();
    expect(find.textContaining('Wednesday 23 December 2026'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('Reply'), findsNothing);
    expect(at(), 'Middle');
  });

  _desk('Reply to selection hands over only the selected words', (t) async {
    String? quoted;
    await t.pumpWidget(_app(Builder(
        builder: (context) => TextButton(
            onPressed: () => showMessageContextMenu(context,
                point: const Offset(20, 20),
                text: 'The store has 240 orders.',
                selection: '240 orders',
                onQuote: (w) => quoted = w),
            child: const Text('Open')))));
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Reply to selection'));
    await t.pumpAndSettle();
    expect(quoted, '240 orders');
    expect(quoteWords('one\ntwo'), '> one\n> two');
  });

  _desk('a message says it is sending only after a second', (t) async {
    await t.pumpWidget(_app(const ReaderBubble(
        mine: true, name: 'You', sending: true, child: Text('Hello'))));
    expect(find.text('Sending'), findsNothing);
    await t.pump(const Duration(milliseconds: 1100));
    expect(find.text('Sending'), findsOneWidget);
  });
}
