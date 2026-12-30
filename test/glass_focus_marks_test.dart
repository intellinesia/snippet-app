import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/desk/reader/work_log.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/keyboard_moves.dart';
import 'package:snippet/theme.dart';

// A panel opened with the mouse draws no outline anywhere, and only one row
// is lit at a time: the one under the mouse, or the one the keys are on.

ToolStep _bash(String c) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: {'status': 'ok', 'data': {'exit_code': 0, 'stdout': 'ok'}},
    startMs: 1000,
    endMs: 2000);

ToolStep _read(String p) => ToolStep(
    tool: 'read_file',
    args: {'path': p},
    result: {'status': 'ok', 'data': {'content': 'a'}},
    startMs: 1000,
    endMs: 1100);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  Future<void> click(WidgetTester t, TestGesture mouse, Finder f) async {
    await mouse.moveTo(t.getCenter(f));
    await mouse.down(t.getCenter(f));
    await mouse.up();
    await t.pumpAndSettle();
  }

  Future<TestGesture> open(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1200, 900);
    addTearDown(t.view.reset);
    movingByKeyboard.value = false;
    final steps = [
      _read('/src/a.dart'),
      _bash('cd /home/snippet && gh pr view 12'),
      _read('/src/b.dart'),
      _bash('python3 - <<PY'),
    ];
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: RunTag(steps: steps, open: false, onTap: () {}),
          ),
        ),
      ),
    ));
    // A mouse click, as on a desktop: a touch would turn hover off.
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await click(t, mouse, find.text('4'));
    return mouse;
  }

  // A step's circle has a ring that parts it from the one beside it; that is
  // no focus mark.
  bool outlined(Decoration? d) =>
      d is BoxDecoration &&
      d.shape != BoxShape.circle &&
      d.border != null &&
      d.border!.top.width >= 1.5;

  int outlines(WidgetTester t) => [
        ...t.widgetList<Container>(find.byType(Container)).expand(
            (c) => [c.decoration, c.foregroundDecoration]),
        ...t.widgetList<DecoratedBox>(find.byType(DecoratedBox))
            .map((b) => b.decoration),
      ].where(outlined).length;

  Finder glass() => find.bySemanticsLabel('Steps');

  /// Rows in the panel that show a fill now.
  int litRows(WidgetTester t) => t
      .widgetList<Container>(find.descendant(
          of: glass(), matching: find.byType(Container)))
      .where((c) =>
          c.decoration is BoxDecoration &&
          (c.decoration as BoxDecoration).borderRadius != null &&
          ((c.decoration as BoxDecoration).color?.a ?? 0) > 0 &&
          c.margin == const EdgeInsets.symmetric(vertical: 1))
      .length;

  testWidgets('opened with the mouse: no outline, no row marked', variant: mac,
      (t) async {
    await open(t);
    expect(glass(), findsOneWidget);
    expect(outlines(t), 0);
    expect(litRows(t), 0);
    expect(
        t.widgetList<Container>(find.byType(Container)).where((c) =>
            c.foregroundDecoration is BoxDecoration &&
            (c.foregroundDecoration as BoxDecoration).color == Desk.focusFill),
        isEmpty);
  });

  testWidgets('one row lit at a time; mouse and keys take over from each other',
      variant: mac, (t) async {
    final mouse = await open(t);
    await mouse.moveTo(t.getCenter(find.textContaining('b.dart')));
    await t.pumpAndSettle();
    expect(litRows(t), 1, reason: 'hover');

    // The keys take over: the mouse's row goes plain, the focused one lights.
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    expect(movingByKeyboard.value, isTrue);
    expect(litRows(t), 1);
    expect(outlines(t), 0);

    // A real mouse move hands it back.
    await mouse.moveTo(t.getCenter(find.textContaining('gh pr view')));
    await t.pump();
    await mouse.moveTo(t.getCenter(find.textContaining('gh pr view')) +
        const Offset(20, 0));
    await t.pumpAndSettle();
    expect(movingByKeyboard.value, isFalse);
    expect(litRows(t), 1);
  });

  testWidgets('an opened row is not lit once the mouse leaves it',
      variant: mac, (t) async {
    final mouse = await open(t);
    await click(t, mouse, find.textContaining('gh pr view'));
    await mouse.moveTo(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(litRows(t), 0);
  });
}
