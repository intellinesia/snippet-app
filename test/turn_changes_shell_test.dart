// The phone's files-changed page and a file's diff wear the Settings shell.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/screens/git.dart';
import 'package:snippet/screens/turn_changes_page.dart';
import 'package:snippet/theme.dart';

Map<String, dynamic> _event() => {
      'total_files': 14,
      'add': 8610,
      'del': 2388,
      'files': [
        for (var i = 0; i < 14; i++)
          {
            'path': i == 3
                ? 'lib/screens/a_file_with_a_very_long_name_that_runs_on_and_on.dart'
                : 'lib/${['chat', 'desk', 'screens'][i % 3]}/file_$i.dart',
            'add': 300 + i,
            'del': i,
          },
      ],
    };

final _phone = TargetPlatformVariant.only(TargetPlatform.android);

Future<void> _open(WidgetTester t) async {
  t.view.devicePixelRatio = 3;
  t.view.physicalSize = const Size(393, 852) * 3;
  t.view.padding = const FakeViewPadding(top: 59 * 3);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
              onPressed: () => openTurnChanges(context,
                  event: _event(), onOpenFile: (_) {}),
              child: const Text('open')),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('the files page has Settings\' header and sheet', (t) async {
    await _open(t);
    expect(find.byType(MkSheetPage), findsOneWidget);
    expect(find.byType(MkCompactHeader), findsOneWidget);
    expect(find.bySemanticsLabel('Back'), findsWidgets);
    final title = t.getRect(find.text('14 files changed'));
    final search = t.getRect(find.bySemanticsLabel('Search files').first);
    expect(search.center.dy, closeTo(title.center.dy, 1),
        reason: 'search sits in the title row');
    final totals = t.getRect(find.byKey(const ValueKey('turn-changes-totals')));
    expect(totals.center.dy, closeTo(title.center.dy, 1));
    expect(t.getSize(find.byType(MkCompactHeader)).height,
        MkCompactHeader.height(t.element(find.byType(MkCompactHeader))),
        reason: 'the totals leave the bar at Settings\' height');
    expect(t.takeException(), isNull);
  }, variant: _phone);

  testWidgets('folder names and file icons start on one edge', (t) async {
    await _open(t);
    final folder = t.getRect(find.text('lib/chat'));
    final icon = t.getRect(find
        .descendant(
            of: find.byKey(const ValueKey('turn-file-lib/chat/file_0.dart')),
            matching: find.byType(Row))
        .first);
    expect(icon.left, folder.left);
  }, variant: _phone);

  testWidgets('a long name shortens before the numbers', (t) async {
    await _open(t);
    final row = find.byKey(const ValueKey(
        'turn-file-lib/screens/a_file_with_a_very_long_name_that_runs_on_and_on.dart'));
    final name = t.getRect(find.descendant(
        of: row,
        matching: find.text(
            'a_file_with_a_very_long_name_that_runs_on_and_on.dart')));
    final numbers = t.getRect(
        find.descendant(of: row, matching: find.byType(TurnDelta)));
    expect(name.right, lessThanOrEqualTo(numbers.left));
    expect(t.takeException(), isNull);
  }, variant: _phone);

  testWidgets('search opens on the sheet; the cross and back close it',
      (t) async {
    await _open(t);
    expect(find.byType(TextField), findsNothing);
    await t.tap(find.bySemanticsLabel('Search files').first);
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byKey(const ValueKey('turn-changes-totals')), findsNothing,
        reason: 'the field has the bar to itself');
    await t.enterText(find.byType(TextField), 'file_1');
    await t.pump();
    expect(find.text('file_2.dart'), findsNothing);
    // Android back closes search first and brings the whole list back.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('file_2.dart'), findsOneWidget);
    expect(find.text('14 files changed'), findsOneWidget, reason: 'still here');
    // Open again; the cross closes it.
    await t.tap(find.bySemanticsLabel('Search files').first);
    await t.pumpAndSettle();
    await t.tap(find.bySemanticsLabel('Close search').first);
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    // Back now leaves the page.
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('14 files changed'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  }, variant: _phone);

  testWidgets('a file\'s diff wears the same shell', (t) async {
    t.view.devicePixelRatio = 3;
    t.view.physicalSize = const Size(393, 852) * 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: GitFileDiffView(
        client: DaemonClient('https://daemon.invalid', 't'),
        sessionId: 's',
        file: 'lib/chat/lane_lines.dart',
        staged: false,
        untracked: false,
        load: () async => '@@ -1,2 +1,3 @@ class LaneLines\n line\n-old\n+new\n+more\n',
      ),
    ));
    await t.pumpAndSettle();
    expect(find.byType(MkSheetPage), findsOneWidget);
    final title = t.getRect(find.text('lane_lines.dart'));
    final copy = t.getRect(find.bySemanticsLabel('Copy diff').first);
    expect(copy.center.dy, closeTo(title.center.dy, 1));
    expect(find.byKey(const ValueKey('diff-totals')), findsOneWidget);
    // Its folder on top, on the code's left edge.
    final folder = t.getRect(find.text('lib/chat'));
    final code = t.getRect(
        find.textContaining('class LaneLines', findRichText: true).first);
    expect(folder.left, closeTo(code.left, 0.5));
    // The copy icon at rest; a tick only just after copying.
    expect(find.bySemanticsLabel('Copied'), findsNothing);
    await t.tap(find.bySemanticsLabel('Copy diff').first);
    await t.pump();
    expect(find.bySemanticsLabel('Copied'), findsWidgets);
    await t.pump(const Duration(seconds: 2));
    expect(find.bySemanticsLabel('Copied'), findsNothing);
    expect(find.bySemanticsLabel('Copy diff'), findsWidgets);
    expect(t.takeException(), isNull);
  }, variant: _phone);
}
