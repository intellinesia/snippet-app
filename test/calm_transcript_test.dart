import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/decided_card.dart';
import 'package:snippet/chat/reply_focus.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/theme.dart';

// The calm desktop transcript: settled asks, the seen line and reactions.

void main() {
  void desk(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        SharedPreferences.setMockInitialValues({});
        await body(t);
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });

  Future<void> pump(WidgetTester t, Widget child) => t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
          body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: 700, child: child)))));

  desk('an approved ask leaves nothing in the chat', (t) async {
    const card =
        DecidedCard(kind: DecidedKind.approved, title: 'Run flutter test');
    expect(card.settledAway, isTrue);
    await pump(t, card);
    expect(find.text('Approved'), findsNothing);
    expect(find.textContaining('flutter test'), findsNothing);
  });

  desk('a denied ask still says so', (t) async {
    const card = DecidedCard(kind: DecidedKind.denied, title: 'Run rm -rf');
    expect(card.settledAway, isFalse);
    await pump(t, card);
    expect(find.textContaining('Denied', findRichText: true), findsWidgets);
  });

  desk('an answered question reads as the question, then your answer',
      (t) async {
    await pump(
        t,
        const DecidedCard(
            kind: DecidedKind.answered,
            title: 'Which deployment target?',
            subtitle: '→ Staging'));
    final q = t.getRect(find.text('Which deployment target?'));
    final a = t.getRect(find.text('Staging'));
    expect(find.text('Answered'), findsNothing);
    expect(a.top, greaterThan(q.bottom));
    expect(a.right, greaterThan(q.right));
  });

  desk('the seen line says who saw it', (t) async {
    await pump(t,
        const SeenFaces(agentIds: ['acra'], names: ['Acra'], size: 14));
    expect(find.text('Seen by Acra'), findsOneWidget);
    await pump(
        t,
        const SeenFaces(
            agentIds: ['acra', 'docs'], names: ['Acra', 'Docs'], size: 14));
    expect(find.text('Seen by 2'), findsOneWidget);
  });

  desk('your own reaction takes the colour of your bubbles', (t) async {
    Color fill() => (t
            .widget<Container>(find
                .descendant(
                    of: find.byType(ReactionPill),
                    matching: find.byType(Container))
                .first)
            .decoration as BoxDecoration)
        .color!;
    await pump(
        t,
        ReactionPill(reactions: const [
          ReactionGroup(name: 'thumbsup', count: 1, actors: ['a'], mine: true)
        ], onTap: () {}));
    expect(fill(), Desk.yourBubble);
    expect(t.getSize(find.byType(ReactionPill)).height, greaterThanOrEqualTo(22));
    await pump(
        t,
        ReactionPill(reactions: const [
          ReactionGroup(name: 'thumbsup', count: 1, actors: ['a'], mine: false)
        ], onTap: () {}));
    expect(fill(), Desk.choiceFill);
  });
}
