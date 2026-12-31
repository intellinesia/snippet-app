import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/density.dart' show kGapSmall, kGapMedium, kGapLarge;
import 'package:snippet/composer/composer_wait_line.dart';
import 'package:snippet/file_icons.dart' show FileGlyph;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/chat_style.dart' show chatText;
import 'package:snippet/chat/event_line.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/desk/approval_card.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/desk/reader/work_log.dart';
import 'package:snippet/mochi.dart' show AgentMochi;
import 'package:snippet/theme.dart';
import 'package:snippet/transcript.dart';
import 'package:snippet/turn_changes_card.dart';
import 'package:snippet/widgets.dart';

// Every kind of row in the desktop transcript starts its words on one text
// line and centres its icon or face on one icon line.

ToolStep _bash(String c, {int code = 0}) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: {
      'status': 'ok',
      'data': {'exit_code': code, 'stdout': code == 0 ? 'ok' : 'Expected: 1'}
    },
    startMs: 1000,
    endMs: 4000);

void main() {
  testWidgets('every row type sits on the transcript grid', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(900, 1400);
    final origin = GlobalKey();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            key: origin,
            width: 720,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const ReaderBubble(
                  name: 'Snippet',
                  mine: false,
                  faceId: 'snippet',
                  child: Text('Agent message')),
              ActivityFold(
                rows: [
                  DenseToolRow(_bash('make'), key: const ValueKey('a')),
                  DenseToolRow(_bash('make test', code: 1), key: const ValueKey('b')),
                ],
                running: false,
                open: true,
                onTap: () {},
              ),
              EventLine(
                  lead: AppIcon('info', size: 14),
                  words: const [TextSpan(text: 'Lead denied a push')]),
              const TurnChangesCard(event: {
                'status': 'done',
                'add': 3,
                'del': 1,
                'total_files': 1,
                'files': [
                  {'path': 'lib/a.dart', 'add': 3, 'del': 1}
                ]
              }),
              ApprovalCard(
                inStep: true,
                words: (
                  title: 'Run this command?',
                  reason: 'Push the branch',
                  command: 'git push',
                  secrets: const <String>[],
                  count: null,
                  at: 0,
                ),
                footer: ApprovalFooter(start: true, onDecide: (_) {}),
              ),
            ]),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));
    final left = t.getTopLeft(find.byKey(origin)).dx;
    double x(Finder f) => t.getTopLeft(f.first).dx - left;
    for (final text in ['Snippet', 'Agent message']) {
      final f = find.textContaining(text, findRichText: true);
      expect(f, findsWidgets, reason: text);
      expect(x(f), kGridText, reason: '$text starts off the text line');
    }
    // A quiet line's words follow its icon, which starts on the text line.
    for (final text in ['Lead denied a push', 'changed', 'Push the branch']) {
      final f = find.textContaining(text, findRichText: true);
      expect(f, findsWidgets, reason: text);
      expect(x(f), TranscriptGrid.faces.afterIcon,
          reason: '$text off the icon rows\u2019 line');
    }
    // The face and every row's icon centre on the icon line.
    double cx(Finder f) => t.getCenter(f.first).dx - left;
    expect(cx(find.byType(AgentMochi)), kGridIcon, reason: 'face');
    // A run is its circles and count at the right edge; no rows open under it.
    expect(t.getTopRight(find.byType(RunTag)).dx - left, 720, reason: 'run tag');
    for (final icon in ['info', 'file-diff']) {
      final f = find.byWidgetPredicate(
          (w) => w is AppIcon && w.name == icon);
      expect(f, findsWidgets, reason: icon);
      // A row's icon starts on the text line, never in the margin.
      expect(cx(f), TranscriptGrid.faces.icon,
          reason: '$icon icon off the icon line');
    }
    // "1 file changed" is the line alone, with no file under it.
    expect(find.textContaining('a.dart', findRichText: true), findsNothing);
    final command = find.text('git push');
    expect(x(command), greaterThanOrEqualTo(kGridText), reason: 'command box');
    debugDefaultTargetPlatformOverride = null;
  });

  test('bubbles take the three shared gaps', () {
    expect(kBubbleRunGap, kGapSmall, reason: 'one speaker, one run');
    expect(kBubbleWorkGap, kGapMedium,
        reason: 'work sits apart from the message, like a separate row');
    expect(kBubbleTurnGap, kGapLarge, reason: 'the speaker changes');
  });

  testWidgets('every message has the same size and weight', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Column(children: [
          ReaderBubble(
              name: 'Snippet',
              mine: false,
              faceId: 'snippet',
              child: Text('Agent', style: chatText(mine: false))),
          ReaderBubble(
              name: 'You',
              mine: true,
              child: Text('Yours', style: chatText(mine: true))),
        ]),
      ),
    ));
    final a = t.widget<Text>(find.text('Agent')).style!;
    final b = t.widget<Text>(find.text('Yours')).style!;
    expect(a.fontSize, b.fontSize);
    expect(a.fontWeight, b.fontWeight);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a wake-up line sits on the chat grid', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    SharedPreferences.setMockInitialValues({});
    final origin = GlobalKey();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            key: origin,
            width: 720,
            child: ComposerWaitLine(
                icon: 'clock',
                text: 'Wake-up due since Dec 30, 4:22 pm',
                onTap: () {}),
          ),
        ),
      ),
    ));
    final left = t.getTopLeft(find.byKey(origin)).dx;
    expect(t.getCenter(find.byType(AppIcon).first).dx - left,
        TranscriptGrid.faces.icon);
    expect(t.getTopLeft(find.textContaining('Wake-up', findRichText: true)).dx - left,
        TranscriptGrid.faces.afterIcon);
    debugDefaultTargetPlatformOverride = null;
  });
}
