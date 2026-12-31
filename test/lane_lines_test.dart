import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/chat_faces.dart';
import 'package:snippet/chat/lane_lines.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/desk/work_mark.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart' show ToolStep, liveStepText;

Widget _app(Widget child, {bool plain = true}) => MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
        body: ChatFaces(
            show: false,
            plain: plain,
            child: Padding(padding: const EdgeInsets.all(16), child: child))));

void main() {
  testWidgets('a lane note is one line that opens to the whole note',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    var opened = 0;
    await t.pumpWidget(_app(LaneNoteLine(
      icon: 'layers',
      name: 'Metadata reader',
      preview: 'Blocked on the omitted original brief.',
      body: const Text('Blocked on the omitted original brief. Full words.'),
      onOpenLane: () => opened++,
    )));
    expect(find.textContaining('Metadata reader', findRichText: true), findsOneWidget);
    expect(find.textContaining('Blocked on the omitted original brief.', findRichText: true), findsOneWidget);
    // No "1 note", no button until it opens.
    expect(find.textContaining('note'), findsNothing);
    expect(find.byKey(const ValueKey('lane-line-open')), findsNothing);
    expect(
        find.bySemanticsLabel(
            'Lane Metadata reader, Blocked on the omitted original brief.'),
        findsOneWidget);
    await t.tap(find.byKey(const ValueKey('lane-line-words')));
    await t.pump();
    expect(find.text('Blocked on the omitted original brief. Full words.'),
        findsOneWidget);
    await t.tap(find.byKey(const ValueKey('lane-line-open')));
    expect(opened, 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('asked and failed say so, and a count shows past one',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await t.pumpWidget(_app(const Column(children: [
      LaneNoteLine(
          icon: 'layers',
          name: 'Headers',
          preview: 'Pinned or not?',
          body: SizedBox(),
          asked: true,
          count: 3),
      LaneNoteLine(
          icon: 'layers',
          name: 'Icons',
          preview: 'No rsvg-convert.',
          body: SizedBox(),
          failed: true),
    ])));
    expect(find.textContaining('Asked', findRichText: true), findsOneWidget);
    expect(find.textContaining('Failed', findRichText: true), findsOneWidget);
    expect(find.textContaining('3 notes', findRichText: true), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('several lanes fold into one line that opens with the keyboard',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await t.pumpWidget(_app(LaneNotesFold(updates: 5, lanes: 4, lines: [
      for (final n in ['A', 'B'])
        LaneNoteLine(
            icon: 'layers', name: n, preview: '$n words', body: const SizedBox(),
            inFold: true),
    ])));
    expect(find.text('5 updates from 4 lanes'), findsOneWidget);
    expect(find.textContaining('A words', findRichText: true), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(find.textContaining('A words', findRichText: true), findsOneWidget);
    expect(find.textContaining('B words', findRichText: true), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a session lines its icons up with the words at the edge',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    late TranscriptGrid plain, flat, faces;
    await t.pumpWidget(_app(Builder(builder: (c) {
      plain = TranscriptGrid.of(c);
      return const SizedBox();
    })));
    await t.pumpWidget(_app(Builder(builder: (c) {
      flat = TranscriptGrid.of(c);
      return const SizedBox();
    }), plain: false));
    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      faces = TranscriptGrid.of(c);
      return const SizedBox();
    })));
    // Nothing starts left of the message box: an icon starts on its edge,
    // the words after it.
    expect(plain.text, 0);
    expect(plain.iconStart, 0);
    expect(flat.bubbleLeft, 0);
    expect(flat.iconStart, 0);
    expect(faces.bubbleLeft, kGridText - 12);
    for (final g in [plain, flat, faces]) {
      expect(g.iconStart, greaterThanOrEqualTo(g.bubbleLeft));
      expect(g.iconGap, kInlineIconGap);
      expect(g.afterIcon, g.iconStart + 16 + kInlineIconGap);
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('the working mark holds still when motion is reduced',
      (t) async {
    await t.pumpWidget(MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: _app(const WorkMark())));
    expect(find.byKey(const ValueKey('work-mark-working')), findsOneWidget);
    // Nothing moves: a frame later the mark paints the same.
    await t.pump(const Duration(milliseconds: 500));
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  test('the live words prefer the step\'s own description', () {
    ToolStep bash(Map<String, dynamic> args) =>
        ToolStep(tool: 'bash', args: args);
    expect(liveStepText(bash({'command': 'for f in a b; do flutter test \$f || break; done'})),
        'Running flutter test');
    expect(liveStepText(bash({'command': 'sleep 5; echo hi'})),
        'Running a command');
    expect(
        liveStepText(bash({
          'command': 'rg x',
          'description': 'Find where the header is drawn'
        })),
        'Find where the header is drawn');
  });
}
