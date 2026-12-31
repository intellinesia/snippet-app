import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/desktop_rich_cards.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/desk/desk_press.dart';
import 'package:snippet/desk/desk_search_field.dart';
import 'package:snippet/desk/desk_tip.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/tasks/task_rows.dart';
import 'package:snippet/settings_form.dart';
import 'package:snippet/tap_detector.dart';
import 'package:snippet/widgets.dart';
import 'package:snippet/snippet_icons.dart';

void main() {
  late FocusNode first, second;
  final lit = <String, bool>{};

  Widget press(String name, FocusNode node) => DeskTip(
        title: 'About $name',
        child: DeskPress(
          focusNode: node,
          onTap: node.requestFocus,
          builder: (_, state) {
            lit[name] = state.focus;
            // Icon-only, so it keeps a tip: one with its words shown has none.
            return Semantics(
                label: name, child: const SizedBox(width: 80, height: 40));
          },
        ),
      );

  Future<void> show(WidgetTester t, [List<Widget> more = const []]) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    first = FocusNode();
    second = FocusNode();
    lit.clear();
    await t.pumpWidget(MaterialApp(
        home: Material(
            child: Column(children: [
      press('one', first),
      press('two', second),
      ...more,
    ]))));
  }

  Future<void> hide(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    first.dispose();
    second.dispose();
    debugDefaultTargetPlatformOverride = null;
  }

  final tip = find.byKey(const ValueKey('desk-tip'));

  testWidgets('a click takes focus with no outline and no tooltip', (t) async {
    await show(t);
    await t.tap(find.bySemanticsLabel('one'));
    await t.pump(const Duration(seconds: 1));
    expect(first.hasFocus, isTrue);
    expect(lit['one'], isFalse);
    expect(tip, findsNothing);
    await hide(t);
  });

  testWidgets('focus set by the app gets its outline with the first key',
      (t) async {
    await show(t);
    first.requestFocus();
    await t.pump(const Duration(seconds: 1));
    expect(lit['one'], isFalse);

    await t.sendKeyEvent(LogicalKeyboardKey.home);
    await t.pump(const Duration(seconds: 1));
    expect(lit['one'], isTrue);
    expect(tip, findsOneWidget);
    await hide(t);
  });

  testWidgets('Tab shows the outline and any mouse press hides it', (t) async {
    await show(t);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(lit['one'], isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect((lit['one'], lit['two']), (false, true));

    await t.tapAt(const Offset(700, 500));
    await t.pump();
    expect(second.hasFocus, isTrue);
    expect(lit['two'], isFalse);
    await hide(t);
  });

  testWidgets('a search field shows it after Tab, never after a click',
      (t) async {
    await show(t, [
      DeskSearchField(hint: 'Search', text: '', onChanged: (_) {}),
    ]);
    bool ringed() => t
        .widgetList<Container>(find.descendant(
            of: find.byType(DeskSearchField), matching: find.byType(Container)))
        .any((c) => switch (c.foregroundDecoration) {
              BoxDecoration(color: final Color c) => c == Desk.focusFill,
              _ => false,
            });
    await t.tap(find.byType(TextField));
    await t.enterText(find.byType(TextField), 'abc');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pump();
    expect(ringed(), isFalse);

    second.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(ringed(), isTrue);
    await hide(t);
  });

  testWidgets('an arrow that leaves a field shows it on the target',
      (t) async {
    await show(t, [
      CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
              second.requestFocus(),
        },
        child: const TextField(),
      ),
    ]);
    await t.tap(find.byType(TextField));
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(second.hasFocus, isTrue);
    expect(lit['two'], isTrue);
    await hide(t);
  });

  testWidgets('a shared tap target follows the same rule', (t) async {
    await show(t, [
      TapDetector(
          onTap: () {}, child: const SizedBox(width: 60, height: 30)),
    ]);
    final ring = find.byWidgetPredicate((w) =>
        w is DecoratedBox &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).color == Desk.focusFill);
    second.requestFocus();
    await t.pump();
    expect(ring, findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(ring, findsOneWidget);
    await t.tapAt(const Offset(700, 500));
    await t.pump();
    expect(ring, findsNothing);
    await hide(t);
  });

  int rings() => find
      .byWidgetPredicate((w) =>
          w is DecoratedBox &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == Desk.focusFill)
      .evaluate()
      .length;

  testWidgets('a button inside a row is outlined alone', (t) async {
    final task = TaskItem.fromJson(
        {'id': 't-1', 'title': 'Desktop task', 'status': 'todo'});
    await show(t, [
      DenseTaskRow(task: task, onTap: () {}, onStatus: (_) {}),
      HoverSurface(
          onTap: () {},
          child: IconBtn('x', size: 28, iconSize: 10, onTap: () {})),
    ]);
    second.requestFocus();
    await t.pump();
    final stops = <FocusNode?>{};
    for (var i = 0; i < 4; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(rings(), 1, reason: 'stop $i');
      stops.add(FocusManager.instance.primaryFocus);
    }
    expect(stops, hasLength(4));
    expect(stops, isNot(contains(first)));
    await hide(t);
  });

  testWidgets('Add reaction shows while Tab is on it', (t) async {
    await show(t, [
      ReactionTuck(
        mine: false,
        reactions: const [
          ReactionGroup(
              name: 'check', count: 1, mine: true, actors: ['human:me']),
        ],
        onReact: (_) {},
        child: const SizedBox(width: 360, height: 80),
      ),
    ]);
    double shown() => t
        .widget<AnimatedOpacity>(find.ancestor(
            of: find.byIcon(snippetGlyphs['smile-plus']!),
            matching: find.byType(AnimatedOpacity)))
        .opacity;
    expect(shown(), 0);
    second.requestFocus();
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect((shown(), rings()), (0, 1));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    expect((shown(), rings()), (1, 1));
    await hide(t);
  });

  testWidgets('a picture under a count is one stop, with its outline whole',
      (t) async {
    await show(t, [
      Padding(
        padding: const EdgeInsets.all(20),
        child: ImageGallery(
            client: DaemonClient('http://127.0.0.1:9', 'test'),
            paths: [for (var i = 0; i < 6; i++) '/p$i.png'],
            maxWidth: 420),
      ),
    ]);
    second.requestFocus();
    await t.pump();
    final at = <Rect>{};
    for (var i = 0; i < 4; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump(const Duration(milliseconds: 300));
      expect(rings(), 1, reason: 'stop $i');
      final node = FocusManager.instance.primaryFocus!;
      at.add(node.rect);
      expect(node.context!.findAncestorWidgetOfExactType<ClipRRect>(), isNull);
    }
    expect(at, hasLength(4));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(first.hasFocus, isTrue);
    await hide(t);
  });

  testWidgets('an icon button is one outlined stop that says its name once',
      (t) async {
    const names = ['Retry upload', 'Send now', 'Copy code', 'Refresh'];
    final semantics = t.ensureSemantics();
    await show(t, [
      TooltipVisibility(
        visible: false,
        child: Column(children: [
          IconBtn('refresh', size: 28, tooltip: names[0], onTap: () {}),
          DeskIconButton('arrow-up', tooltip: names[1], onTap: () {}),
          DesktopCardIconButton('copy', tooltip: names[2], onTap: () {}),
          GroupedCircleButton(
              icon: 'refresh', tooltip: names[3], onTap: () {}),
        ]),
      ),
    ]);
    second.requestFocus();
    await t.pump();
    for (final name in names) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pumpAndSettle();
      expect(rings(), 1, reason: name);
      final button = find.semantics.byLabel(name);
      expect(button, findsOne, reason: name);
      final data = button.evaluate().single.getSemanticsData();
      expect(data.hasAction(SemanticsAction.tap), isTrue, reason: name);
      expect(data.flagsCollection.isFocused, Tristate.isTrue, reason: name);
    }
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(first.hasFocus, isTrue);
    semantics.dispose();
    await hide(t);
  });
}
