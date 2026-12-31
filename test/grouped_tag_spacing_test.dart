import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/chat_faces.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/desk/reader/agent_notes.dart' show AgentNote;
import 'package:snippet/desk/reader/work_log.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show DisclosureChevron;

// The grouped line's spacing: a count close to its icons, one clear gap
// between the pairs, no ring round a lone circle, and nothing that moves
// when the mouse comes over it.

ToolStep _bash(String c, {bool fail = false}) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: fail
        ? {'status': 'error', 'error': 'exit 1', 'data': {'exit_code': 1}}
        : {'status': 'ok', 'data': {'exit_code': 0, 'stdout': 'ok'}},
    startMs: 1000,
    endMs: 2000);

ToolStep _read(String p) => ToolStep(
    tool: 'read_file',
    args: {'path': p},
    result: {'status': 'ok', 'data': {'content': 'a'}},
    startMs: 1000,
    endMs: 1100);

AgentNote _note(String id) =>
    (key: id, agentId: id, body: 'hi', outbound: false, urgent: false);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> show(WidgetTester t, Widget tag, {bool faces = true}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(900, 300);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ChatFaces(
          show: faces,
          child: Align(alignment: Alignment.centerRight, child: tag),
        ),
      ),
    ));
    await t.pump();
  }

  double gap(WidgetTester t, Finder a, Finder b) =>
      t.getRect(b).left - t.getRect(a).right;

  testWidgets('one circle: no ring, its count close beside it', (t) async {
    await show(
        t, RunTag(steps: [_bash('ls')], open: false, onTap: () {}),
        faces: false);
    final dot = find.byType(StepDot);
    expect(t.widget<StepDot>(dot).ringed, isFalse);
    expect(gap(t, find.byType(DisclosureChevron), dot),
        closeTo(kTagPair, 0.01));
    expect(gap(t, dot, find.text('1')), closeTo(kTagPair, 0.01));
  });

  testWidgets('overlapping circles keep their rings', (t) async {
    await show(
        t,
        RunTag(
            steps: [_bash('ls'), _read('/a'), _bash('x', fail: true)],
            open: false,
            onTap: () {}),
        faces: false);
    expect(t.widgetList<StepDot>(find.byType(StepDot)).every((d) => d.ringed),
        isTrue);
    expect(find.byKey(const ValueKey('run-failed-count')), findsOneWidget);
  });

  testWidgets('faces and circles: two pairs, one gap between', (t) async {
    await show(
        t,
        RunTag(
            steps: [_bash('ls')],
            notes: [(0, _note('acra'))],
            open: false,
            onTap: () {}));
    final counts = find.text('1');
    expect(counts, findsNWidgets(2));
    final faceCount = counts.first;
    final dot = find.byType(StepDot);
    expect(gap(t, faceCount, dot), closeTo(kTagBetween, 0.01));
    expect(gap(t, dot, counts.last), closeTo(kTagPair, 0.01));
  });

  testWidgets('without faces, messages are one circle in one count',
      (t) async {
    await show(
        t,
        RunTag(
            steps: [_bash('ls'), _read('/a')],
            notes: [(1, _note('acra')), (2, _note('docs'))],
            open: false,
            onTap: () {}),
        faces: false);
    final kinds =
        t.widgetList<StepDot>(find.byType(StepDot)).map((d) => d.icon);
    expect(kinds.where((k) => k == kNoteKind), hasLength(1));
    expect(find.text('4'), findsOneWidget);
  });

  testWidgets('the mouse moves nothing', (t) async {
    await show(
        t,
        RunTag(
            steps: [for (var i = 0; i < 120; i++) _read('/f$i')],
            open: false,
            onTap: () {}),
        faces: false);
    final count = find.text('120');
    final before = t.getRect(count);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.byType(StepDot).first));
    await t.pumpAndSettle();
    expect(t.getRect(count), before);
  });
}
