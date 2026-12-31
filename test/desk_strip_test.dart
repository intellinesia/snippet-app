import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/widgets.dart' show AppIcon, IconBtn;
import 'package:snippet/composer/desktop_composer.dart' show DeskSendButton;
import 'package:snippet/desk/desk_faces.dart';
import 'package:snippet/desk/desk_layout.dart';
import 'package:snippet/desk/desk_frame.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/desk/desk_rail.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/desk_strip_name.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/theme.dart';

void main() {
  test('a strip name keeps the whole words that fit, then an ellipsis', () {
    String cut(String name, int room) =>
        deskStripName(name, (text) => text.length <= room);
    expect(cut('Shop Shop', 9), 'Shop Shop');
    expect(cut('Harness Improvements', 11), 'Harness…');
    expect(cut('Search the web now', 12), 'Search the…');
    expect(cut('Infrastructure', 6), 'Infra…');
    expect(cut('  Lead ', 4), 'Lead');
  });

  testWidgets('rail keeps six vertical tools in reach at the height boundary',
      (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    try {
      for (final height in [810, 809, 788, 600]) {
        final mac = height == 600;
        debugDefaultTargetPlatformOverride =
            mac ? TargetPlatform.macOS : TargetPlatform.linux;
        t.view.physicalSize = Size(1440, height.toDouble());
        await t.pumpWidget(MaterialApp(
            home: Material(
                child: DeskNavLayout(
          shape: const DeskShape(
              railWidth: 72, listWidth: 412, listShown: 1, docked: true),
          list: const SizedBox.expand(),
          rail: DeskRail(faces: [
            for (var i = 0; i < 10; i++)
              DeskRailFace(
                  id: '$i',
                  name: 'Test',
                  faces: const ['a'],
                  group: i == 0,
                  onTap: () {})
          ], tools: [
            for (var i = 0; i < 6; i++)
              DeskRailTool('$i', 'tasks', 'Tool $i', (_) {})
          ]),
        ))));
        await t.pumpAndSettle();
        Rect box(String key) => t.getRect(find.byKey(ValueKey(key)));
        // On a Mac the strip starts under the header row that holds the lights.
        expect(box('desk-face-0').top, greaterThanOrEqualTo(mac ? 8 : 0));
        expect(box('desk-face-0').size, const Size(64, 40));
        expect(box('desk-face-1').size, const Size(64, 40));
        for (var i = 0; i < 6; i++) {
          final r = box('desk-tool-$i');
          expect(r.size, Size(36, height < 810 ? 32 : 36));
          expect(r.center.dx, 36);
          expect(r.bottom, lessThanOrEqualTo(height));
        }
        final scroll = t.state<ScrollableState>(find.descendant(
            of: find.byKey(const ValueKey('desk-rail-faces')),
            matching: find.byType(Scrollable)));
        expect(scroll.position.maxScrollExtent,
            height < 788 ? greaterThan(0) : isZero);
      }
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('hover and keyboard focus show the full name and state',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final spoken = t.ensureSemantics();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      // As in the app, which turns Flutter's own tooltips off.
      builder: (_, child) => TooltipVisibility(visible: false, child: child!),
      home: Material(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: kDeskRailWidth,
            child: DeskRail(faces: [
              DeskRailFace(
                  id: 'agent:a',
                  name: 'Harness Improvements',
                  faces: const ['a'],
                  badge: DeskBadge.working,
                  onTap: () {}),
            ], tools: const []),
          ),
        ),
      ),
    ));
    final face = find.byKey(const ValueKey('desk-face-agent:a'));
    final tip = find.byKey(const ValueKey('desk-tip'));
    expect(find.text('Harness Improvements'), findsNothing);
    expect(
        find.bySemanticsLabel('Harness Improvements, working'), findsOneWidget);

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(face));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(tip, findsNothing);
    await t.pump(const Duration(milliseconds: 150));
    expect(find.descendant(of: tip, matching: find.text('Working')),
        findsOneWidget);
    expect(find.text('Harness Improvements'), findsOneWidget);
    expect(t.getRect(tip).left, greaterThanOrEqualTo(t.getRect(face).right));

    await mouse.moveTo(const Offset(700, 500));
    await t.pump();
    expect(tip, findsNothing);

    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump(const Duration(milliseconds: 450));
    expect(tip, findsOneWidget);

    await mouse.removePointer();
    spoken.dispose();
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a group cell keeps its height and faces as its unread count changes',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1440, 900);
    addTearDown(t.view.reset);
    for (final scale in [1.0, 2.0]) {
      final heights = <double>{};
      final spots = <String>{};
      for (final unread in [0, 4, 12, 140]) {
        await t.pumpWidget(MaterialApp(
            home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Material(
              child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 72,
              height: 900,
              child: DeskRail(faces: [
                DeskRailFace(
                    id: 'g',
                    name: 'Redesign',
                    faces: const ['a', 'b', 'c'],
                    group: true,
                    unread: unread,
                    onTap: () {})
              ], tools: const []),
            ),
          )),
        )));
        await t.pumpAndSettle();
        final cell = find.byKey(const ValueKey('desk-face-g'));
        heights.add(t.getSize(cell).height);
        final faces = [
          for (final e in find.byType(AgentMochi).evaluate())
            t.getRect(find.byElementPredicate((x) => x == e))
        ];
        spots.add('$faces');
      }
      expect(heights, hasLength(1), reason: 'at $scale: $heights');
      expect(spots, hasLength(1), reason: 'at $scale: $spots');
    }
  });

  testWidgets('every face mark sits at the top right, clear of a group',
      (t) async {
    for (final group in [false, true]) {
      for (final (badge, unread) in [
        (DeskBadge.needsYou, 0),
        (DeskBadge.error, 0),
        (DeskBadge.working, 0),
        (DeskBadge.none, 3),
      ]) {
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: kDeskRailWidth,
                height: 600,
                child: DeskRail(faces: [
                  DeskRailFace(
                      id: 'a',
                      name: 'a',
                      faces: group ? const ['a', 'b', 'c'] : const ['a'],
                      group: group,
                      badge: badge,
                      unread: unread,
                      onTap: () {})
                ], tools: const []),
              ),
            ),
          ),
        ));
        await t.pump(const Duration(milliseconds: 300));
        final faces = t.getRect(find.byType(DeskFaces));
        final mark = t.getRect(find.byType(DeskFaceBadge));
        final why = 'group $group, $badge, unread $unread';
        expect(mark.center.dy, lessThan(faces.center.dy), reason: why);
        expect(mark.center.dx, greaterThan(faces.center.dx), reason: why);
        if (group) {
          for (final e in find.byType(AgentMochi).evaluate()) {
            final face = t.getRect(find.byElementPredicate((x) => x == e));
            expect(mark.center.dx < face.right && face.contains(mark.center),
                isFalse,
                reason: why);
          }
        }
      }
    }
  });

  testWidgets('a group with one agent does not look like that agent alone',
      (t) async {
    Future<void> show({required bool group, bool clearCorner = false}) =>
        t.pumpWidget(MaterialApp(
            home: Center(
                child: DeskFaces(
                    ids: const ['a'],
                    group: group,
                    clearCorner: clearCorner,
                    size: 24,
                    groupFace: 14,
                    groupSize: const Size(24, 23)))));
    final mark =
        find.byWidgetPredicate((w) => w is AppIcon && w.name == 'users');

    await show(group: false);
    expect(mark, findsNothing);
    for (final clearCorner in [false, true]) {
      await show(group: true, clearCorner: clearCorner);
      final box = t.getRect(find.byType(DeskFaces));
      final face = t.getRect(find.byType(AgentMochi));
      final sign = t.getRect(mark);
      expect(sign.center.dx, greaterThan(face.center.dx));
      expect(box.expandToInclude(sign), box);
      expect(face.right - sign.left, lessThan(face.width / 3));
    }
  });

  testWidgets('a face shows one mark, the most pressing, and says the rest', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final spoken = t.ensureSemantics();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Material(
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: kDeskRailWidth,
            child: DeskRail(faces: [
              for (final (id, unread, badge) in [
                ('a', 3, DeskBadge.needsYou),
                ('b', 140, DeskBadge.none),
                ('c', 0, DeskBadge.none)
              ])
                DeskRailFace(
                    id: id,
                    name: id,
                    faces: [id],
                    badge: badge,
                    unread: unread,
                    onTap: () {}),
            ], tools: const []),
          ),
        ),
      ),
    ));
    expect(find.bySemanticsLabel('a, needs you, 3 unread'), findsOneWidget);
    expect(find.bySemanticsLabel('b, 140 unread'), findsOneWidget);
    expect([
      for (final b in t.widgetList<DeskFaceBadge>(find.byType(DeskFaceBadge)))
        b.badge
    ], [DeskBadge.needsYou, DeskBadge.unread, DeskBadge.none]);
    expect(find.text('3'), findsNothing);
    spoken.dispose();
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a list row has no tip; its icon buttons do, under them or over the last',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    const title = 'Fix the false group outage failover profile check today';
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      builder: (_, child) => TooltipVisibility(visible: false, child: child!),
      home: Material(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final id in ['top', 'end'])
              SizedBox(
                key: ValueKey(id),
                width: 286,
                height: 54,
                child: DeskListRow(
                    item: DeskItem(key: 'agent:$id', title: title),
                    onOpen: () {},
                    onOpenNew: () {},
                    buttons: [DeskRowButton('desk-reply', 'Reply', () {})]),
              ),
          ],
        ),
      ),
    ));
    final tip = find.byKey(const ValueKey('desk-tip'));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    for (final id in ['top', 'end']) {
      final row = t.getRect(find.byKey(ValueKey(id)));
      await mouse.moveTo(row.centerLeft + const Offset(60, 0));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(tip, findsNothing);

      final reply = find.descendant(
          of: find.byKey(ValueKey(id)),
          matching: find.byWidgetPredicate(
              (w) => w is DeskRowButton && w.label == 'Reply'));
      await mouse.moveTo(t.getCenter(reply));
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      expect(find.descendant(of: tip, matching: find.text('Reply')),
          findsOneWidget);
      final box = t.getRect(tip);
      expect(box.overlaps(t.getRect(reply)), isFalse);
      expect(box.bottom, lessThanOrEqualTo(600));
    }
    await mouse.removePointer();
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an icon button shows its name, with its shortcut under it',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await t.pumpWidget(MaterialApp(
      builder: (_, child) => TooltipVisibility(visible: false, child: child!),
      home: Material(
        child: Row(children: [
          DeskSendButton(stop: true, onTap: () {}),
          IconBtn('x', tooltip: 'Close', onTap: () {}),
        ]),
      ),
    ));
    final tip = find.byKey(const ValueKey('desk-tip'));
    for (final words in [
      ['Stop', 'Ctrl+.'],
      ['Close'],
    ]) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      await t.pump(const Duration(milliseconds: 450));
      expect(
          t
              .widgetList<Text>(
                  find.descendant(of: tip, matching: find.byType(Text)))
              .map((w) => w.data),
          words);
    }
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
