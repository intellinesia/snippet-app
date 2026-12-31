import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/reply_focus.dart' show ReplyContextLine;
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat/open_cards.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/theme.dart';

import 'support/wake_fakes.dart';

double _ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

Widget _message(String body, {required bool mine, String? speaker}) =>
    ReaderBubble(
      mine: mine,
      name: mine ? 'You' : 'Acra',
      speakerId: speaker,
      note: mine ? 'Sending' : null,
      child: ChatMessageBody(client: FakeWakeClient(), body: body, mine: mine),
    );

Future<void> _pump(WidgetTester t, Widget child) => t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
        body: OpenCards(
            chat: 'c',
            child: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(width: 600, child: child))))));

/// The bubble's own box: the one with an edge all round.
Finder get _box => find.byWidgetPredicate((w) =>
    w is DecoratedBox &&
    w.decoration is BoxDecoration &&
    (w.decoration as BoxDecoration).borderRadius == BorderRadius.circular(18));

void main() {
  void desk(String name, Future<void> Function(WidgetTester) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        SharedPreferences.setMockInitialValues({});
        await body(t);
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });

  desk('your message fits its text on the right, an agent\'s sits left',
      (t) async {
    await _pump(t, _message('Go', mine: true));
    var box = t.getRect(_box);
    expect(box.right, 600);
    expect(box.width, lessThan(80));
    // One line in the bubble's padding.
    expect(box.height, kTightChat ? 32 : 38);
    expect(find.text('You'), findsNothing);
    expect(t.getRect(find.text('Sending')).right, lessThan(box.left));

    await _pump(t, _message('word ' * 200, mine: true));
    expect(t.getRect(_box).width, lessThanOrEqualTo(480));

    await _pump(t, _message('On it', mine: false));
    box = t.getRect(_box);
    expect(box.left, 0);
    expect(find.text('Acra'), findsNothing);
    expect(find.byType(AgentMochi), findsNothing);
  });

  desk('an agent\'s bubble stops at 640 on a wide page', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 600);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: OpenCards(
                chat: 'c', child: _message('word ' * 200, mine: false)))));
    expect(t.getRect(_box).width, kAgentBubbleWidth);
  });

  desk('a quote is one line above the bubble; the file and text share its edge',
      (t) async {
    await _pump(
        t,
        ReaderBubble(
          mine: false,
          name: 'Acra',
          quote: const ReaderQuote(
              author: 'You', text: 'Please send the original export.'),
          child: ChatMessageWithAttachments(
            client: FakeWakeClient(),
            mine: false,
            body: 'Here is the original file.',
            attachments: const [
              {'path': '/tmp/none/orders.csv', 'name': 'orders.csv', 'size': 18432}
            ],
          ),
        ));
    // An agent's reply has its grey fill, so its parts share the inset edge.
    final edge = t.getRect(_box).left + (kTightChat ? 12 : 14);
    expect(t.getRect(find.byType(FileChip)).left, edge);
    expect(
        t
            .getRect(find.text('Here is the original file.',
                findRichText: true))
            .left,
        edge);
    // The quote sits above the bubble, with only its words.
    expect(find.byType(ReplyContextLine), findsOneWidget);
    expect(t.getRect(find.byType(ReplyContextLine)).bottom,
        lessThanOrEqualTo(t.getRect(_box).top + 1));
    expect(find.text('You'), findsNothing);
    expect(find.text('Please send the original export.'), findsOneWidget);
    expect(find.byTooltip('Download orders.csv'), findsOneWidget);
  });

  desk('paragraphs in a bubble sit 8 apart', (t) async {
    await _pump(t, _message('First.\n\nSecond.\n\n- Third', mine: false));
    double top(String s) =>
        t.getTopLeft(find.textContaining(s, findRichText: true).last).dy;
    expect(top('Second.') - top('First.'), 20 + 8);
    expect(top('Third') - top('Second.'), 20 + 8);
  });

  desk('a reaction hangs under the bubble and leaves its note level',
      (t) async {
    for (final mine in [true, false]) {
      await _pump(
          t,
          ReaderBubble(
            mine: mine,
            name: 'Acra',
            note: 'Sending',
            decorate: (line) => ReactionTuck(
              mine: mine,
              reactions: const [
                ReactionGroup(
                    name: 'thumbsup', count: 1, actors: ['a'], mine: false)
              ],
              onReact: (_) {},
              child: line,
            ),
            child: const Text('On it'),
          ));
      final box = t.getRect(_box), note = t.getRect(find.text('Sending'));
      final pill = t.getRect(find.byType(ReactionPill));
      expect(box.bottom - note.bottom, 4);
      expect(pill.top, greaterThan(box.bottom));
      expect(mine ? box.right - pill.right : pill.left - box.left,
          inInclusiveRange(0, 1));
    }
  });

  desk('a group names the speaker above the bubble', (t) async {
    await _pump(t, _message('On it', mine: false, speaker: 'acra'));
    expect(t.getSize(find.byType(AgentMochi)), const Size(20, 20));
    expect(t.getRect(find.text('Acra')).bottom,
        lessThan(t.getRect(_box).top));
    expect(t.getRect(_box).left, 0);
  });

  desk('code in a bubble has no card of its own', (t) async {
    await _pump(t, _message('```dart\nfinal a = 1;\n```', mine: true));
    await t.pump(const Duration(milliseconds: 300));
    final card = t.widget<AnimatedContainer>(find
        .descendant(
            of: find.byType(FoldCard), matching: find.byType(AnimatedContainer))
        .first);
    expect((card.foregroundDecoration as BoxDecoration).border, isNull);
    expect((card.decoration as BoxDecoration).color?.a, 0);
  });

  for (final id in ['quiet', 'quiet-light']) {
    desk('$id your bubble differs from an agent\'s and both read clearly',
        (t) async {
      await t.runAsync(() => ThemeManager.instance.setName(id));
      addTearDown(() => ThemeManager.instance.setName('quiet'));
      // The page itself is see-through on desktop.
      final page = Color.alphaBlend(AppColors.canvas, AppColors.bg);
      final fills = <Color>[];
      for (final mine in [true, false]) {
        await _pump(t, _message('On it', mine: mine));
        // Both sit on a fill of their own: soft blue for you, grey for an agent.
        final tint =
            (t.widget<DecoratedBox>(_box).decoration as BoxDecoration).color ??
                const Color(0x00000000);
        fills.add(Color.alphaBlend(tint, page));
        for (final ink in [Desk.messageBody, AppColors.fg1, Desk.time]) {
          expect(_ratio(ink, fills.last), greaterThanOrEqualTo(4.5));
        }
      }
      // Each stands off the page, and the two differ from each other.
      expect(fills[1], isNot(page));
      expect(fills[0], isNot(fills[1]));
      expect(_ratio(fills[0], page), greaterThan(1.1));
      expect(
          _ratio(Desk.time, AppColors.canvas), greaterThanOrEqualTo(4.5));
    });
  }
}
