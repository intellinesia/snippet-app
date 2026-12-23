import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/ledger_line.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart';

void main() {
  // An unknown tool's live label is its full name, so it can be any length.
  final step = ToolStep(
    tool: 'mcp__snippet__summarise_every_open_review_thread_for_the_harness',
    args: const {'path': 'lib/some/deeply/nested/directory/file_name.dart'},
    startMs: DateTime.now().millisecondsSinceEpoch - 65000,
  );

  // macOS is the reported desktop density; Android covers the shared phone path.
  final platforms = TargetPlatformVariant(
      {TargetPlatform.macOS, TargetPlatform.android});
  for (final (width, scale) in [(420.0, 1.0), (560.0, 1.0), (560.0, 1.3)]) {
    testWidgets('live strip never overflows at $width px, text x$scale',
        variant: platforms, (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: LedgerLiveScope(
                  agentId: 'snippet',
                  onStop: () {},
                  child: LedgerStrip(rows: const [], steps: [step]),
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      final phone = debugDefaultTargetPlatformOverride == TargetPlatform.android;
      expect(find.text('Peek'), phone ? findsOneWidget : findsNothing);
      expect(find.text('Stop'), phone ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('on desktop the running row opens its steps, by key too',
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(body: LedgerStrip(rows: const [], steps: [step]))));
    await tester.tap(find.byKey(const ValueKey('ledger-strip')));
    await tester.pumpAndSettle();
    expect(find.byType(LedgerGantt), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(LedgerGantt), findsNothing);
  });

  // Opened sessions stay mounted behind the current page.
  testWidgets('Escape and Space never reach a run, shown or hidden',
      (tester) async {
    var stops = 0;
    Widget strip() => LedgerLiveScope(
        agentId: 'snippet',
        onStop: () => stops++,
        child: LedgerStrip(rows: const [], steps: [step]));
    await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: Column(children: [strip(), Offstage(child: strip())]))));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(stops, 0);
    expect(find.text('Steps so far'), findsNothing);
    expect(find.text('Esc'), findsNothing);
    expect(find.text('Space'), findsNothing);
    await tester.tap(find.text('Stop'));
    expect(stops, 1);
  });
}
