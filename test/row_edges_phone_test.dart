import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat/quiet_tile.dart';
import 'package:snippet/chat/chat_style.dart' show ChatBubble, ChatBubbleRow;
import 'package:snippet/chat/event_line.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/chat/lane_lines.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/chat/run_glass.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/desk/reader/work_log.dart' show StepDot;
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

// The phone's rows on one set of edges: every quiet line (a note, a lane, a
// task note) has its icon at the text edge, its words on one line after it
// and one height; a bubble's round icons sit at the lane's right edge, beside
// it when it leaves room, as one group of same-sized circles.

ToolStep _step(String tool, {bool fail = false}) => ToolStep(
    tool: tool,
    args: const {'command': 'make', 'path': 'lib/a.dart'},
    result: {
      'status': fail ? 'error' : 'ok',
      'data': {'exit_code': fail ? 1 : 0}
    },
    startMs: 1000,
    endMs: 2000);

const double _width = 361;

void main() {
  testWidgets('the phone\u2019s quiet rows share one icon edge, word edge and height',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(786, 1400);
    addTearDown(t.view.reset);
    final origin = GlobalKey();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 40, 16, 0),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: origin,
              width: _width,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  LaneNoteLine(
                      key: const ValueKey('lane'),
                      icon: 'layers',
                      name: 'Section headers',
                      preview: 'Rows are tighter now',
                      body: const Text('Rows are tighter now')),
                  FoldCard(
                    key: const ValueKey('task'),
                    icon: 'inbox',
                    kind: 'New task',
                    text: 'Install ARTEX and build the sandbox demo',
                    more: true,
                    body: (_) => const Text('The brief.'),
                  ),
                  EventLine(
                      key: const ValueKey('note'),
                      lead: AppIcon('info', size: 14),
                      words: const [TextSpan(text: 'Lead denied a push')]),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    final left = t.getTopLeft(find.byKey(origin)).dx;
    final icons = {
      'lane': 'layers',
      'task': 'inbox',
      'note': 'info',
    };
    final words = {
      'lane': 'Section headers',
      'task': 'Install ARTEX',
      'note': 'Lead denied',
    };
    double? iconCentre, wordsLeft;
    for (final row in icons.keys) {
      final scope = find.byKey(ValueKey(row));
      final icon = find.descendant(
          of: scope,
          matching: find.byWidgetPredicate(
              (w) => w is AppIcon && w.name == icons[row]));
      final word = find.descendant(
          of: scope,
          matching: find.textContaining(words[row]!, findRichText: true));
      final c = t.getCenter(icon.first).dx - left;
      final w = t.getTopLeft(word.first).dx - left;
      iconCentre ??= c;
      wordsLeft ??= w;
      expect(c, closeTo(iconCentre, 1.5), reason: '$row icon');
      expect(w, closeTo(wordsLeft, 1.5), reason: '$row words');
      expect(t.getSize(scope).height, closeTo(kQuietPhoneRow, 0.5),
          reason: '$row height');
    }
    // The icons sit at the text edge, inside the page's own margin.
    expect(iconCentre! - 10, closeTo(0, 2.5));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a bubble\u2019s round icons: one group at the right edge, beside it',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(786, 1400);
    addTearDown(t.view.reset);
    final origin = GlobalKey();
    const short = 'Checking the path now.';
    const long =
        'The path works for every repo but one, and that one needs a token '
        'that only the admin can grant.';
    final marks = [
      _step('bash', fail: true),
      _step('read'),
      _step('edit'),
    ];
    Widget row(String text, String key) => ChatBubbleRow(
          mine: false,
          trailingText: text,
          trailing: PhoneRunTag(key: ValueKey(key), steps: marks, notes: const [
            (
              key: 'n',
              agentId: 'duke',
              body: 'Rows are tighter',
              outbound: false,
              urgent: false,
            )
          ]),
          child: ChatBubble(mine: false, hug: text, child: Text(text)),
        );
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 40, 16, 0),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: origin,
              width: _width,
              child: Column(children: [
                row(short, 'short'),
                const SizedBox(height: 24),
                row(long, 'long'),
              ]),
            ),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    final left = t.getTopLeft(find.byKey(origin)).dx;
    for (final key in ['short', 'long']) {
      final tag = find.byKey(ValueKey(key));
      // At the lane's right edge.
      expect(t.getTopRight(tag).dx - left, closeTo(_width, 0.5), reason: key);
      // One count: the notes and steps together.
      expect(
          find.descendant(of: tag, matching: find.text('${marks.length + 1}')),
          findsOneWidget,
          reason: key);
      // Circles of one size.
      final sizes = {
        for (final e in find
            .descendant(of: tag, matching: find.byType(StepDot))
            .evaluate())
          t.getSize(find.byElementPredicate((x) => x == e))
      };
      expect(sizes, hasLength(1), reason: key);
    }
    // Beside a bubble that leaves room, level with its line.
    final shortBubble = t.getRect(find.text(short));
    final shortTag = t.getRect(find.byKey(const ValueKey('short')));
    expect(shortTag.top, lessThan(shortBubble.bottom));
    // Under one that fills its lane, at the right.
    final longBubble = t.getRect(find.text(long));
    final longTag = t.getRect(find.byKey(const ValueKey('long')));
    expect(longTag.top, greaterThanOrEqualTo(longBubble.bottom));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the round icons never cover an item\u2019s tile', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(786, 1400);
    addTearDown(t.view.reset);
    const meta = [
      {'id': 'n', 'kind': 'note', 'title': 'What I checked', 'attach': true}
    ];
    const body = 'Done.';
    final origin = GlobalKey();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 40, 16, 0),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              key: origin,
              width: _width,
              child: ChatBubbleRow(
                mine: false,
                trailingText: bubbleWidthText(body, meta: meta),
                trailing: PhoneRunTag(
                    key: const ValueKey('icons'),
                    steps: [
                      for (final tool in ['bash', 'read', 'edit', 'grep', 'web_fetch'])
                        _step(tool, fail: tool == 'bash')
                    ], notes: const [
                      (
                        key: 'n',
                        agentId: 'duke',
                        body: 'Rows are tighter',
                        outbound: false,
                        urgent: false,
                      )
                    ]),
                child: ChatMessageWithAttachments(
                  client: DaemonClient('http://edges', 't'),
                  body: body,
                  mine: false,
                  meta: meta,
                  eventId: 'e1',
                  wrapText: (child) =>
                      ChatBubble(mine: false, hug: body, child: child),
                ),
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    final tile = t.getRect(find.byType(QuietTile));
    final icons = t.getRect(find.byKey(const ValueKey('icons')));
    final dots = find.byType(StepDot);
    expect(dots, findsWidgets);
    for (var i = 0; i < dots.evaluate().length; i++) {
      expect(tile.overlaps(t.getRect(dots.at(i))), isFalse, reason: 'icon $i');
    }
    expect(tile.left, closeTo(t.getTopLeft(find.byKey(origin)).dx, 0.5));
    expect(icons.right, closeTo(t.getTopRight(find.byKey(origin)).dx, 0.5));
    debugDefaultTargetPlatformOverride = null;
  });
}
