import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/canvas_ask_card.dart';
import 'package:snippet/chat/chat_card.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/chat/stage_bar.dart';
import 'package:snippet/chat/stage_header.dart';
import 'package:snippet/chat/decided_card.dart';
import 'package:snippet/screens/session_coordination_cards.dart';
import 'package:snippet/screens/lead/lead_state.dart' show WorkerQuestion;
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show MarkdownBody;
import 'package:snippet/markdown_widgets.dart';

// Fixtures for states the scratch daemon cannot seed: every card is W wide at
// x16, nothing overflows, headers survive 2x with a two line subtitle.
void main() {
  Future<void> pump(
      WidgetTester t, double vw, double scale, Widget body) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(vw, 1600);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      builder: (c, w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: w!),
      home: Scaffold(body: SingleChildScrollView(child: body)),
    ));
    await t.pump(const Duration(milliseconds: 100));
  }

  for (final vw in [360.0, 393.0, 430.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('header no overflow, 1:1 and group, $vw x$scale', (t) async {
        await pump(
            t,
            vw,
            scale,
            Column(children: [
              StageBar(
                  framed: false,
                  members: const [StageMember('sashy')],
                  title: 'Sashy',
                  subtitle:
                      'Working, Visual QA: Quiet Build 1 and more words here',
                  onTap: () {},
                  onBack: () {}),
              StageBar(
                  framed: false,
                  members: const [StageMember('sashy'), StageMember('buddy')],
                  title: 'App Redesign review group',
                  subtitle:
                      'Sashy, Buddy, Ada and you are all in this group chat',
                  onTap: () {},
                  onBack: () {}),
            ]));
        expect(t.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }

    for (final scale in [1.0, 1.35, 2.0]) {
      testWidgets('chat, decision and question cards at $vw x$scale', (t) async {
        await pump(
            t,
            vw,
            scale,
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(children: [
                // v19 pending asks: tonal card, dot-led Needs you row, no amber plate.
                ChatCard(fill: AppColors.surface2, children: const [
                  NeedsYouRow(trailing: 'Sashy - 12:41'),
                  SizedBox(height: 12),
                ]),
                ChatCard(fill: AppColors.surface2, children: const [
                  NeedsYouRow(trailing: 'Sashy - 12:42'),
                  ChatCardHeader(title: 'Which density?', subtitle: 'r14'),
                ]),
                // CH-05 resolved and expired, CH-04 answered
                const DecidedCard(
                    kind: DecidedKind.approved,
                    title: 'rm -rf build/',
                    code: true),
                const DecidedCard(
                    kind: DecidedKind.expired, title: 'rm -rf build/'),
                const DecidedCard(
                    kind: DecidedKind.answered,
                    title: 'Which density?',
                    subtitle: 'Option A'),
                // CH-14 worker question
                WorkerQuestionCard(
                    question: const WorkerQuestion(
                        taskId: 't1',
                        question: 'Which density should the list use?',
                        task: 'Phone chat')),
              ]),
            ));
        for (final type in [ChatCard, DecidedCard, WorkerQuestionCard]) {
          final cards = find.byType(type);
          expect(cards, findsWidgets);
          for (final el in cards.evaluate()) {
            final r = t.getRect(find.byElementPredicate((e) => e == el));
            expect(r.left, 16, reason: '$type');
            expect(r.width, vw - 32, reason: '$type');
          }
        }
        expect(t.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }

  for (final vw in [360.0, 393.0, 430.0]) {
    testWidgets('reading mode bubble is W wide at x16, $vw', (t) async {
      await pump(
          t,
          vw,
          1.0,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ChatBubbleRow(
                mine: false,
                fill: true,
                child: ChatBubble(
                    mine: false,
                    reading: true,
                    child: Container(height: 40, color: Colors.red))),
          ));
      // Variant C: reading text sits inside the full-width agent bubble.
      final r = t.getRect(find.byType(ChatBubble));
      expect(r.left, 16);
      expect(r.width, vw - 32);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a narrow phone can choose and submit a Canvas option',
      (t) async {
    try {
      final answers = <String>[];
      await pump(
          t,
          360,
          1,
          CanvasAskCard(
            const {
              'id': 'ask-phone',
              'canvas_id': 'canvas-1',
              'kind': 'choose_one',
              'prompt': 'Which composer density should ship?',
              'asked_by': 'Rook',
              'rev': 7,
              'status': 'open',
              'options': [
                {'id': 'compact', 'label': 'Compact'},
                {'id': 'roomy', 'label': 'Roomy'},
              ],
            },
            onAnswer: (value, {decision}) async {
              answers.add(value);
              return true;
            },
          ));
      await t.tap(find.text('Compact'));
      await t.pump();
      expect(find.text('Selected'), findsOneWidget);
      final submit = find.text('Answer with Compact');
      await t.ensureVisible(submit);
      await t.tap(submit);
      await t.pumpAndSettle();
      expect(answers, ['compact']);
      expect(find.byKey(const ValueKey('canvas-ask-decided-ask-phone')), findsOneWidget);
      expect(t.takeException(), isNull);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  test('reading mode rule', () {
    expect(readingMode('short'), isFalse);
    expect(readingMode('x' * 601), isTrue);
    expect(readingMode('a\n\n| A | B |\n|---|---|\n| 1 | 2 |'), isTrue);
    expect(readingMode('```dart\nx\n```'), isTrue);
  });
}
