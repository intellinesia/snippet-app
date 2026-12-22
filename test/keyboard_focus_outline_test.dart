import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_press.dart';
import 'package:snippet/desk/desk_search_field.dart';
import 'package:snippet/desk/desk_tip.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/tap_detector.dart';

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
            return SizedBox(width: 80, height: 40, child: Text(name));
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
    await t.tap(find.text('one'));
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
              BoxDecoration(border: final Border b) =>
                b.top.color == Desk.focusRing,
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
        (w.decoration as BoxDecoration).border?.top.color == Desk.focusRing);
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
}
