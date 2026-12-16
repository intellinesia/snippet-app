import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/quiet.dart';
import 'package:snippet/screens/new_menu.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

const _keys = ['session', 'agent', 'group', 'task'];

Widget _wrap(double scale, Widget child) => MaterialApp(
      theme: buildAppTheme(),
      builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: ch!,
      ),
      home: child,
    );

void main() {
  for (final w in [360.0, 393.0, 430.0]) {
    for (final scale in [1.0, 1.35, 2.0]) {
      testWidgets('tab bar w=$w scale=$scale', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(w, 852);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_wrap(
            scale,
            Scaffold(
              bottomNavigationBar: QuietTabBar(
                  selected: QuietPlace.agents, onSelect: (_) {}, onNew: () {}),
            )));
        expect(tester.takeException(), isNull);
        final bar = tester.getRect(find.byType(QuietTabBar));
        final capsule = tester.getRect(find
            .descendant(
                of: find.byType(QuietTabBar), matching: find.byType(Container))
            .first);
        // Icon-only tabs: find each tab by its semantics label.
        final tabs = [
          for (final (i, l) in [
            'Agents',
            'Sessions',
            'Artifacts',
            'Tasks'
          ].indexed)
            tester.getRect(find
                .descendant(
                    of: find.byWidgetPredicate((w) =>
                        w is Semantics &&
                        w.properties.label == '$l tab, ${i + 1} of 4'),
                    matching: find.byType(Container))
                .first)
        ];
        final plus = tester.getRect(find
            .ancestor(
                of: find.byType(AppIcon).last, matching: find.byType(Container))
            .first);
        // ignore: avoid_print
        print('w=$w s=$scale bar=$bar capsule=$capsule tab=${tabs.first.size} '
            'plus=${plus.size} plusRight=${capsule.right - plus.right}');
        expect(capsule.left, 12);
        expect(capsule.width, w - 24);
        expect(plus.size, const Size(48, 48));
        for (final t in tabs) {
          expect(t.height, 48);
          expect(
              t.width, greaterThanOrEqualTo((w - 24 - 16 - 48 - 8) / 4 - 0.1));
        }
        for (var i = 1; i < tabs.length; i++) {
          expect(tabs[i].left, greaterThanOrEqualTo(tabs[i - 1].right - 0.01));
        }
      });
      testWidgets('new sheet w=$w scale=$scale', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(w, 852);
        addTearDown(tester.view.reset);
        late BuildContext ctx;
        await tester
            .pumpWidget(_wrap(scale, Scaffold(body: Builder(builder: (c) {
          ctx = c;
          return const SizedBox();
        }))));
        var picked = '';
        showNewSheet(ctx,
            onNewSession: () => picked = 'session',
            onNewAgent: () {},
            onNewGroup: () {},
            onNewTask: () {});
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        // Phone has no shell entry; four equal tiles in a 2x2 grid.
        expect(find.text('New shell'), findsNothing);
        final labels = ['New session', 'New agent', 'New group', 'New task'];
        final rects = [
          for (final l in labels) tester.getRect(find.bySemanticsLabel(l))
        ];
        // ignore: avoid_print
        print('sheet w=$w s=$scale rows=${rects.map((r) => r.size).toList()}');
        for (final r in rects) {
          expect(r.height, greaterThanOrEqualTo(48));
          expect(r.width, rects.first.width);
          expect(r.left, greaterThanOrEqualTo(0));
          expect(r.right, lessThanOrEqualTo(w));
        }
        expect(rects[0].height, rects[1].height);
        expect(rects[2].height, rects[3].height);
        // Every name shows in full: no ellipsis, no word split across lines,
        // and the painted text sits inside its tile.
        for (final (i, l) in labels.indexed) {
          final p = tester.renderObject<RenderParagraph>(find.descendant(
              of: find.byKey(ValueKey('new-sheet-${_keys[i]}')),
              matching: find.text(l)));
          expect(p.didExceedMaxLines, isFalse, reason: '$l ellipsized');
          final words = l.split(' ');
          var at = 0;
          for (final word in words) {
            final boxes = p.getBoxesForSelection(
                TextSelection(baseOffset: at, extentOffset: at + word.length));
            expect(boxes.map((b) => b.top).toSet().length, 1,
                reason: '"$word" in $l split across lines');
            at += word.length + 1;
          }
          final tr = tester.getRect(find.descendant(
              of: find.byKey(ValueKey('new-sheet-${_keys[i]}')),
              matching: find.text(l)));
          expect(
              rects[i].contains(tr.topLeft) &&
                  rects[i].contains(tr.bottomRight - const Offset(0.01, 0.01)),
              isTrue,
              reason: '$l clipped: $tr outside ${rects[i]}');
        }
        expect(rects[0].top, rects[1].top);
        expect(rects[2].top, rects[3].top);
        expect(rects[2].top, greaterThan(rects[0].bottom));
        expect(rects[0].left, rects[2].left);
        expect(rects[1].left, rects[3].left);
        expect(rects[1].left, greaterThan(rects[0].right));
        final sheet = tester.getRect(find.byType(BottomSheet));
        // ignore: avoid_print
        print('sheet rect=$sheet');
        expect(sheet.width, w);
        expect(sheet.height, lessThanOrEqualTo(852 * 0.85 + 0.1));
        await tester.tap(find.bySemanticsLabel('New session'));
        await tester.pumpAndSettle();
        expect(picked, 'session');
      });
    }
  }
}
