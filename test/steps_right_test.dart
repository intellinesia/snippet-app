import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/desk/reader/work_log.dart';
import 'package:snippet/theme.dart';

// A finished run sits at the right of the message it led to, opens full
// width under it, and never sits on the message's words.

ToolStep _bash(String c, {int code = 0}) => ToolStep(
    tool: 'bash',
    args: {'command': c},
    result: {
      'status': 'ok',
      'data': {'exit_code': code, 'stdout': code == 0 ? 'ok' : 'Expected: 1'}
    },
    startMs: 1000,
    endMs: 4000);

Widget _app(Widget child, {double width = 800}) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: width, child: child),
        ),
      ),
    );

class _Chat extends StatefulWidget {
  const _Chat(this.text);
  final String text;
  @override
  State<_Chat> createState() => _ChatState();
}

class _ChatState extends State<_Chat> {
  bool open = false;
  @override
  Widget build(BuildContext context) => ReaderBubble(
        name: 'Snippet',
        mine: false,
        faceId: 'snippet',
        bare: true,
        trailing: RunTag(
          steps: [_bash('make'), _bash('make test', code: 1)],
          open: open,
          onTap: () => setState(() => open = !open),
        ),
        below: open ? const SizedBox(key: ValueKey('steps'), height: 60) : null,
        child: Text(widget.text),
      );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('the tag sits at the right, level with a short message',
      variant: mac, (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 800);
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const _Chat('Done.')));
    expect(find.text('2'), findsOneWidget);
    expect(find.byType(StepDot), findsOneWidget);
    // A failure turns the count red, so the group stays short.
    expect(find.byKey(const ValueKey('run-failed-count')), findsOneWidget);
    // Its hover text, and what a screen reader says, give how many failed.
    expect(find.byTooltip('2 steps, 1 failed'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('1 failed')), findsWidgets);
    final words = t.getRect(find.text('Done.'));
    final tag = t.getRect(find.byKey(const ValueKey('run-failed-count')));
    // At the right edge of the transcript, on the message's line.
    expect(tag.right, closeTo(800, 1));
    expect((tag.center.dy - words.center.dy).abs(), lessThan(3));
    // No face and no name for the session's own agent.
    expect(find.text('Snippet'), findsNothing);
  });

  testWidgets('a long bubble gives way, so the tag stays beside it',
      variant: mac, (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 800);
    addTearDown(t.view.reset);
    final long = List.filled(40, 'word').join(' ');
    await t.pumpWidget(_app(ReaderBubble(
        name: 'Snippet',
        mine: false,
        faceId: 'snippet',
        bare: true,
        child: Text(long))));
    final alone = t.getSize(find.text(long));
    await t.pumpWidget(_app(const _Chat('')));
    await t.pumpWidget(_app(_ChatLong(long)));
    final words = t.getRect(find.text(long));
    final tag = t.getRect(find.text('2'));
    // One place for the tag: beside the message, never a row under it.
    expect(t.getSize(find.text(long)).width, lessThanOrEqualTo(alone.width));
    expect(tag.top, lessThan(words.bottom));
  });

  testWidgets('a click grows the steps into glass; Esc shrinks it back',
      variant: mac, (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 800);
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const _Chat('Done.')));
    final before = t.getRect(find.text('Done.'));
    await t.tap(find.text('2'));
    await t.pumpAndSettle();
    // One line per step, over the chat: nothing in the chat moved.
    expect(find.textContaining('make test'), findsOneWidget);
    expect(t.getRect(find.text('Done.')), before);
    // A step opens in place to its output.
    await t.tap(find.text('exit 1'));
    await t.pumpAndSettle();
    expect(find.textContaining('Expected: 1'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.textContaining('make test'), findsNothing);
  });

  testWidgets('the glass goes when its chat goes, so it never covers another',
      variant: mac, (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 800);
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const _Chat('Done.')));
    await t.tap(find.text('2'));
    await t.pumpAndSettle();
    expect(find.textContaining('make test'), findsOneWidget);
    // Another chat takes its place under the same window.
    await t.pumpWidget(_app(const Text('Another chat')));
    await t.pumpAndSettle();
    expect(find.text('Another chat'), findsOneWidget);
    expect(find.textContaining('make test'), findsNothing);
  });

  testWidgets('a failed kind keeps its own circle past the first ones',
      variant: mac, (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 800);
    addTearDown(t.view.reset);
    ToolStep tool(String name, {bool fail = false}) => ToolStep(
        tool: name,
        args: const {'path': 'a.dart', 'query': 'x', 'command': 'make'},
        result: fail
            ? {'status': 'error', 'error': 'boom'}
            : {'status': 'ok', 'data': {}},
        startMs: 0,
        endMs: 10);
    await t.pumpWidget(_app(RunTag(steps: [
      tool('read_file'),
      tool('search_files'),
      tool('change_files'),
      tool('web_search'),
      tool('code_review'),
      tool('bash', fail: true),
    ], open: false, onTap: () {})));
    expect(find.byWidgetPredicate((w) => w is StepDot && w.failed),
        findsOneWidget);
  });

  testWidgets('the tag opens from the keyboard and says what it holds',
      variant: mac, (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1000, 800);
    addTearDown(t.view.reset);
    final handle = t.ensureSemantics();
    await t.pumpWidget(_app(const _Chat('Done.')));
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    final node = t.getSemantics(find.byType(RunTag));
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.textContaining('make test'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(node.label, startsWith('2 steps, 1 failed'));
    expect(node.flagsCollection.isButton, isTrue);
    handle.dispose();
  });
}

class _ChatLong extends _Chat {
  const _ChatLong(super.text);
}
