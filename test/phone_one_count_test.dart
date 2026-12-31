import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/model/step.dart';
import 'package:snippet/chat/run_glass.dart';
import 'package:snippet/desk/reader/work_log.dart' show StepDot;
import 'package:snippet/theme.dart';

// A message never shows two counts: its notes with other agents and its
// tools are one cluster, with icons of one size and one total.

ToolStep _edit() => ToolStep(
    tool: 'edit',
    args: {'path': 'lib/a.dart'},
    result: {'status': 'ok', 'data': <String, Object?>{}},
    startMs: 1000,
    endMs: 2000);

void main() {
  testWidgets('a note and a tool are one cluster with one count', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: PhoneRunTag(steps: [
          _edit()
        ], notes: const [
          (
            key: 'n1',
            agentId: 'duke',
            body: 'Install and build the demo',
            outbound: false,
            urgent: false,
          )
        ]),
      ),
    ));
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsNothing);
    final sizes = {
      for (final e in find.byType(StepDot).evaluate()) t.getSize(find.byElementPredicate((x) => x == e))
    };
    expect(sizes, hasLength(1), reason: 'every icon the same size');
    debugDefaultTargetPlatformOverride = null;
  });
}
