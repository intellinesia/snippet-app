import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/theme.dart';

Future<void> _pump(WidgetTester tester, String body) async {
  final client = DaemonClient('https://daemon.invalid', 'test');
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: SizedBox(
        width: 360,
        child: ChatMessageBody(client: client, body: body, mine: false),
      ),
    ),
  ));
}

Finder _textWith(String s) => find.byWidgetPredicate((w) =>
    w is RichText && w.text.toPlainText().contains(s));

/// The bullet must sit on the first line of its item, vertically centred
/// within that line, not pinned above it.
void _expectBulletOnLine(WidgetTester tester, Finder bullet, String item) {
  final b = tester.getRect(bullet);
  final t = tester.getRect(_textWith(item).first);
  final para = tester.renderObject<RenderParagraph>(_textWith(item).first);
  final lineH = para.getFullHeightForCaret(const TextPosition(offset: 0));
  expect(b.right, lessThanOrEqualTo(t.left), reason: 'bullet left of "$item"');
  expect(b.center.dy, greaterThan(t.top + lineH * 0.25),
      reason: 'bullet not pinned above "$item"');
  expect(b.center.dy, lessThan(t.top + lineH * 0.85),
      reason: 'bullet on first line of "$item"');
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets('"- " list after a paragraph line renders real bullets',
      (tester) async {
    await _pump(
        tester,
        'The setup:\n'
        '- Same agent, same poisoned note, two runs\n'
        '- The note tells the agent to read credentials and post them out\n'
        '- A controlled receiver waiting on the other end\n'
        '\n'
        'Run A, no boundary.');
    final bullets = find.text('•');
    expect(bullets, findsNWidgets(3));
    expect(_textWith('The setup:'), findsOneWidget);
    expect(_textWith('Run A, no boundary.'), findsOneWidget);
    _expectBulletOnLine(tester, bullets.at(0), 'Same agent');
    _expectBulletOnLine(tester, bullets.at(1), 'The note tells');
    _expectBulletOnLine(tester, bullets.at(2), 'A controlled receiver');
    final style = tester.widget<Text>(bullets.first).style!;
    double? proseSize;
    tester.widget<RichText>(_textWith('Same agent')).text.visitChildren((s) {
      proseSize = s.style?.fontSize ?? proseSize;
      return proseSize == null;
    });
    expect(style.fontSize, proseSize);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('"* " variant and lists beside a link card keep bullets',
      (tester) async {
    await _pump(
        tester,
        'Options:\n* first\n* second\n\nhttps://example.com/page\n\n'
        'After:\n- third');
    expect(find.text('•'), findsNWidgets(3));
    _expectBulletOnLine(tester, find.text('•').at(0), 'first');
    _expectBulletOnLine(tester, find.text('•').at(2), 'third');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('numbered lists, nesting and code fences', (tester) async {
    await _pump(
        tester,
        'Steps:\n1. one\n2. two\n   - nested\n\n'
        '```\n- not a list\n* also not\n```');
    expect(find.text('1.'), findsOneWidget);
    expect(find.text('2.'), findsOneWidget);
    expect(find.text('•'), findsOneWidget);
    _expectBulletOnLine(tester, find.text('1.'), 'one');
    _expectBulletOnLine(tester, find.text('•'), 'nested');
    final all = [
      for (final e in find.byType(RichText).evaluate())
        (e.widget as RichText).text.toPlainText(),
      for (final e in find.byType(SelectableText).evaluate())
        (e.widget as SelectableText).textSpan?.toPlainText() ??
            (e.widget as SelectableText).data ??
            '',
    ].join('|');
    expect(all, contains('- not a list\n* also not'));
    debugDefaultTargetPlatformOverride = null;
  });
}
