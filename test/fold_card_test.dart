import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/chat/brief_disclosure.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/chat/open_cards.dart';
import 'package:snippet/motion.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

const _long = 'The release checks finished and the branch is ready to look at, '
    'with every capture taken again in both themes on desktop and phone.';

Widget _app(Widget child, {double width = 700, double scale = 1}) =>
    MaterialApp(
      theme: buildAppTheme(),
      builder: (context, page) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: page!),
      home: Scaffold(
          body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: width, child: child))),
    );

FoldCard _card(String text,
        {bool? more, String body = 'The whole story', bool pinned = false}) =>
    FoldCard(
        name: 'Growth',
        text: text,
        more: more ?? false,
        pinned: pinned,
        folds: true,
        body: (_) => Text(body));

final _arrow = find.byType(DisclosureChevron);

void _desktop(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void main() {
  _desktop('the arrow is there only when the line leaves something out',
      (t) async {
    await t.pumpWidget(_app(_card('Thanks, merging now.')));
    expect(_arrow, findsNothing);
    await t.tap(find.byType(FoldCard), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsNothing);

    await t.pumpWidget(_app(_card(_long), width: 420));
    expect(_arrow, findsOneWidget);
    await t.pumpWidget(_app(_card(_long), width: 780));
    expect(_arrow, findsOneWidget);
    await t.pumpWidget(_app(_card('Thanks, merging now.'), scale: 4));
    expect(t.takeException(), isNull);
    await t.pumpWidget(_app(_card('Short.', more: true)));
    expect(_arrow, findsOneWidget);
  });

  _desktop('a live control inside stays open', (t) async {
    await t.pumpWidget(_app(_card(_long, more: true, pinned: true)));
    expect(find.text('The whole story'), findsOneWidget);
    expect(_arrow, findsNothing);
    await t.tapAt(const Offset(60, 20));
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsOneWidget);
  });

  _desktop('a card stays open when scrolled away, and closes on leaving',
      (t) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    Widget chat({Object id = 'a', bool shown = true}) => _app(TabEnter(
        active: shown,
        child: OpenCards(
            chat: id,
            child: ListView(controller: scroll, children: [
              _card(_long, more: true),
              for (var i = 0; i < 40; i++) const SizedBox(height: 200),
            ]))));
    await t.pumpWidget(chat());
    await t.tap(find.byType(FoldCard));
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsOneWidget);

    scroll.jumpTo(6000);
    await t.pumpAndSettle();
    expect(find.byType(FoldCard), findsNothing);
    scroll.jumpTo(0);
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsOneWidget);

    await t.pumpWidget(chat(shown: false));
    await t.pumpAndSettle();
    await t.pumpWidget(chat());
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsNothing);

    await t.tap(find.byType(FoldCard));
    await t.pumpAndSettle();
    await t.pumpWidget(chat(id: 'b'));
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsNothing);
  });

  _desktop('a jump opens the card once, and it can be closed again',
      (t) async {
    Widget at(Object? jump) => _app(OpenCards(
        chat: 'a', child: CardJump(jump: jump, child: _card(_long, more: true))));
    await t.pumpWidget(at(null));
    expect(find.text('The whole story'), findsNothing);
    await t.pumpWidget(at(1));
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsOneWidget);
    await t.tapAt(const Offset(60, 20));
    await t.pumpAndSettle();
    await t.pumpWidget(at(1));
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsNothing);
    await t.pumpWidget(at(2));
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsOneWidget);
  });

  _desktop('Copy does not open the card', (t) async {
    var copied = 0;
    await t.pumpWidget(_app(FoldCard(
        name: 'Code',
        kind: '30 lines',
        folds: true,
        actions: [FoldAction('copy', 'Copy', () => copied++)],
        body: (_) => const Text('The whole story'))));
    await t.tap(find.text('Copy'));
    await t.pumpAndSettle();
    expect(copied, 1);
    expect(find.text('The whole story'), findsNothing);
  });

  _desktop('in a desktop chat everything a line came with is already shown',
      (t) async {
    await t.pumpWidget(_app(FoldCard(
        name: 'Growth',
        text: _long,
        more: true,
        body: (_) => const Text('The whole story'))));
    expect(find.text('The whole story'), findsOneWidget);
    expect(_arrow, findsNothing);
    await t.tapAt(const Offset(60, 12));
    await t.pumpAndSettle();
    expect(find.text('The whole story'), findsOneWidget);
  });

  testWidgets('code closes on phones, except when short or yours', (t) async {
    String code(int n) =>
        '```dart\n${[for (var i = 0; i < n; i++) 'line$i();'].join('\n')}\n```';
    Widget chat(String text, {bool mine = false}) {
      final body = CardMarkdownBody(body: text);
      return _app(OpenCards(
          chat: 'a',
          child: SingleChildScrollView(
              child: mine ? KeepOpen(child: body) : body)));
    }

    await t.pumpWidget(chat(code(30)));
    await t.pumpAndSettle();
    expect(_arrow, findsOneWidget);
    await t.pumpWidget(chat(code(5)));
    await t.pumpAndSettle();
    expect(_arrow, findsNothing);
    await t.pumpWidget(chat(code(30), mine: true));
    await t.pumpAndSettle();
    expect(_arrow, findsNothing);
  });
}
