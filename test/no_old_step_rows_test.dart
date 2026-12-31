import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/desk/reader/work_log.dart' show RunTag;
import 'package:snippet/transcript.dart';

// On desktop a run is one line, live, finished or brought back after a
// restart: no list of step rows ever shows under it, and a click opens the
// glass panel instead.

ToolStep _bash(String c, {bool running = false}) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: running
        ? null
        : {'status': 'ok', 'data': {'exit_code': 0, 'stdout': 'ok'}},
    startMs: 1000,
    endMs: running ? null : 2000);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  int oldRows(WidgetTester t) => find
      .byWidgetPredicate((w) => '${w.runtimeType}' == '_RowView')
      .evaluate()
      .length;

  Future<void> show(WidgetTester t, List<ToolStep> steps,
      {bool running = false, bool open = false}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1200, 800);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 700,
            child: ActivityFold(
              rows: [for (final s in steps) DenseToolRow(s)],
              running: running,
              open: open,
              onTap: () {},
            ),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
  }

  final done = [
    _bash('git fetch origin main 2>&1 | tail -3'),
    _bash('cat android/app/build.gradle'),
    _bash('cat /home/snippet/code/snippet-mobile/android/local.properties'),
  ];
  final live = [
    ...done,
    _bash('C=61da4a3c690e0b30923efeb5590d05d795b037bf; git checkout -q '
        '--detach \$C && git rev-parse HEAD', running: true),
  ];

  testWidgets('a live run is one line, in readable words', variant: mac,
      (t) async {
    await show(t, live, running: true);
    expect(oldRows(t), 0);
    expect(find.text('Running git checkout, git rev-parse'), findsOneWidget);
    expect(find.textContaining('61da4a3c'), findsNothing);
    // Even marked open, as a run left open before, it lists nothing.
    await show(t, live, running: true, open: true);
    expect(oldRows(t), 0);
  });

  testWidgets('a click on the live line opens the glass, not rows',
      variant: mac, (t) async {
    await show(t, live, running: true);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    final at = t.getCenter(find.text('Running git checkout, git rev-parse'));
    await mouse.moveTo(at);
    await mouse.down(at);
    await mouse.up();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.bySemanticsLabel('Steps'), findsOneWidget);
    expect(oldRows(t), 0);
  });

  testWidgets('a finished or restored run is its circles and count',
      variant: mac, (t) async {
    await show(t, done);
    expect(oldRows(t), 0);
    expect(find.byType(RunTag), findsOneWidget);
    await show(t, done, open: true);
    expect(oldRows(t), 0);
  });
}

