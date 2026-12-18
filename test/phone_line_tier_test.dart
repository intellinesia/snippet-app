import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/activity_dock.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart';
import 'package:snippet/transcript.dart';

ToolStep _ok() => ToolStep(
    tool: 'read_file', args: {'path': 'a.dart'}, result: {'status': 'ok'});
ToolStep _bad() => ToolStep(
    tool: 'bash',
    args: {'command': 'flutter test'},
    result: {
      'status': 'error',
      'data': {'exit_code': 1, 'stdout': '00:01 +1 -1: Some tests failed.'}
    });

Widget _host(Widget child) => MaterialApp(
    theme: buildAppTheme(), home: Scaffold(body: Center(child: child)));

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);

  testWidgets('phone work line is a flat 48pt line and keeps failures quiet',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await t.pumpWidget(_host(WorkLine(
        steps: [_ok(), _bad()],
        running: false,
        open: false,
        onTap: () {},
        took: const Duration(seconds: 42))));
    expect(find.textContaining('Worked for 42s'), findsOneWidget);
    expect(find.textContaining('failed', findRichText: true), findsNothing);
    expect(t.getSize(find.byType(WorkLine)).height, 48);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('collapsed activity pill names a failure only when the run ended on one',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    await t.pumpWidget(_host(ActivityPill(
        steps: [_ok(), _bad()],
        agentId: 'snippet',
        took: const Duration(seconds: 42),
        onOpen: (_) {})));
    expect(find.textContaining('failed'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('collapsed activity pill keeps a recovered failure quiet',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var opened = false;
    await t.pumpWidget(_host(ActivityPill(
        steps: [_bad(), _ok()],
        agentId: 'snippet',
        took: const Duration(seconds: 42),
        onOpen: (_) => opened = true)));
    expect(find.textContaining('failed'), findsNothing);
    // Two steps fold into one line; open it, then a step opens its detail.
    await t.tap(find.byType(PhoneFoldLine));
    await t.pumpAndSettle();
    await t.tap(find.byType(QuietStepLine).first);
    expect(opened, isTrue);
    debugDefaultTargetPlatformOverride = null;
  });
}
