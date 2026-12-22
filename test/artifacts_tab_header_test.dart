import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/agent_shell_harness.dart';

// The desktop Artifacts tab has a one-row header like Sessions: kind tabs
// with counts, and search opening as a field in the same row.

Map<String, dynamic> _a(String id, String kind, String title) => {
      'id': id,
      'kind': kind,
      'title': title,
      'updated_at': '2026-12-18T10:00:00Z',
      'rev': 1,
    };

Object? _extra(String path) => path == '/artifacts'
    ? {
        'artifacts': [
          _a('a1', 'document', 'Release notes'),
          _a('a2', 'canvas', 'Sidebar layout'),
          _a('a3', 'document', 'Release checklist'),
          _a('a4', 'file', 'build.log'),
        ],
      }
    : null;

void main() {
  testWidgets('kind tabs carry counts and search filters in the header row',
      (tester) async {
    final daemon =
        (await tester.runAsync(() => FakeDaemon.start(extra: _extra)))!;
    addTearDown(() => daemon.server.close(force: true));
    await mountShell(tester, daemon);
    await tester.tap(find.byKey(const ValueKey('desk-tool-artifacts')));
    await settle(tester);

    final docs = find.byKey(const ValueKey('artifacts-kind-document'));
    expect(find.descendant(of: docs, matching: find.text('Documents 2')), findsOneWidget);
    expect(find.text('4 artifacts'), findsNothing,
        reason: 'the count lives on the All tab, not under the title');

    await tester.tap(find.byTooltip('Search artifacts').first);
    await settle(tester, 2);
    final field = find.byKey(const ValueKey('artifacts-search-field'));
    expect(field, findsOneWidget);
    await tester.enterText(
        find.descendant(of: field, matching: find.byType(TextField)),
        'release');
    await settle(tester, 2);
    expect(find.text('Release checklist'), findsOneWidget);
    expect(find.text('build.log'), findsNothing);
    expect(find.byKey(const ValueKey('artifacts-kind-file')), findsNothing,
        reason: 'kinds with no matches step aside while searching');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester, 2);
    expect(field, findsNothing);
    expect(find.text('build.log'), findsOneWidget);

    await settle(tester);
    await closeShell(tester);
  });
}
