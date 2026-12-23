import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat/open_cards.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/desk_tokens.dart';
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
      time: '09:00',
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
    (w.decoration as BoxDecoration).borderRadius == BorderRadius.circular(12));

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
    expect(box.height, 38);
    expect(find.text('You'), findsNothing);
    expect(t.getRect(find.text('09:00')).right, lessThan(box.left));

    await _pump(t, _message('word ' * 200, mine: true));
    expect(t.getRect(_box).width, lessThanOrEqualTo(480));

    await _pump(t, _message('On it', mine: false));
    box = t.getRect(_box);
    expect(box.left, 0);
    expect(find.text('Acra'), findsNothing);
    expect(find.byType(AgentMochi), findsNothing);
  });

  desk('paragraphs in a bubble sit 8 apart', (t) async {
    await _pump(t, _message('First.\n\nSecond.\n\n- Third', mine: false));
    double top(String s) =>
        t.getTopLeft(find.textContaining(s, findRichText: true).last).dy;
    expect(top('Second.') - top('First.'), 22 + 8);
    expect(top('Third') - top('Second.'), 22 + 8);
  });

  desk('a reaction hangs under the bubble and leaves its time level',
      (t) async {
    for (final mine in [true, false]) {
      await _pump(
          t,
          ReaderBubble(
            mine: mine,
            name: 'Acra',
            time: '09:00',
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
      final box = t.getRect(_box), time = t.getRect(find.text('09:00'));
      final pill = t.getRect(find.byType(ReactionPill));
      expect(box.bottom - time.bottom, 4);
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
    desk('$id bubble edge clears 3:1 and its text 4.5:1', (t) async {
      await t.runAsync(() => ThemeManager.instance.setName(id));
      addTearDown(() => ThemeManager.instance.setName('quiet'));
      expect(_ratio(Desk.switchOutline, AppColors.canvas),
          greaterThanOrEqualTo(3));
      expect(_ratio(Desk.messageBody, Desk.yourFill),
          greaterThanOrEqualTo(4.5));
      expect(
          _ratio(Desk.time, AppColors.canvas), greaterThanOrEqualTo(4.5));
    });
  }
}
