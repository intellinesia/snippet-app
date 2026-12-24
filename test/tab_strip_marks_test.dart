import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_regions.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_window_bar.dart';
import 'package:snippet/theme.dart';

void main() {
  test('a tab says only the most pressing thing about its session', () {
    expect(tabMark('waiting_for_input', unread: true), TabMark.needsYou);
    expect(tabMark('failed', unread: true), TabMark.failed);
    expect(tabMark('running', unread: true), TabMark.working);
    expect(tabMark('idle', unread: true), TabMark.unread);
    expect(tabMark('idle'), TabMark.none);
  });

  testWidgets('a full strip keeps the tab in front in view and names them all',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = DaemonClient('https://daemon.invalid', 't');
    final tabs = [
      for (var i = 0; i < 12; i++)
        ShellTab.session(
            client: client, instanceUrl: '', sessionId: 's$i', title: 'Work $i'),
    ];
    var front = tabs.first;
    late StateSetter set;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 500,
            height: 36,
            child: StatefulBuilder(builder: (context, setState) {
              set = setState;
              return MainTabsStrip(
                tabs: tabs,
                activeTab: front,
                statusForTab: (t) => t == tabs[9] ? 'waiting_for_input' : null,
                canCloseTab: (_) => true,
                onActivateTab: (t) => setState(() => front = t),
                onCloseTab: (_) {},
                onNewSession: () {},
                chipKeyFor: (_) => GlobalKey(),
              );
            }),
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final row = t.getRect(find.byType(SingleChildScrollView));
    void inView(ShellTab tab) {
      final at = t.getRect(find.ancestor(
          of: find.text(tab.title), matching: find.byType(TopWorkspaceTabChip)));
      expect(at.left, greaterThanOrEqualTo(row.left - 0.5), reason: tab.title);
      expect(at.right, lessThanOrEqualTo(row.right + 0.5), reason: tab.title);
    }

    inView(front);
    set(() => front = tabs[7]);
    await t.pumpAndSettle();
    inView(front);

    await t.tap(find.byTooltip('All tabs'));
    await t.pumpAndSettle();
    expect(find.text('Needs you'), findsOneWidget);
    await t.tap(find.text('Work 9').last);
    await t.pumpAndSettle();
    expect(front, tabs[9]);
    inView(front);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('F6 stops at each open part of the window and returns to where '
      'the keyboard was', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final nodes = {
      for (final n in ['list', 'read1', 'read2', 'attach', 'field', 'panel'])
        n: FocusNode(debugLabel: n)
    };
    Widget stop(String name) =>
        Focus(focusNode: nodes[name], child: const SizedBox(height: 10));
    await t.pumpWidget(MaterialApp(
      home: Material(
        child: Column(children: [
          DeskRegion(DeskPlace.list, child: stop('list')),
          DeskRegion(DeskPlace.reader,
              child: Column(children: [
                stop('read1'),
                stop('read2'),
                DeskRegion(DeskPlace.composer,
                    child: Column(children: [
                      stop('attach'),
                      TextField(focusNode: nodes['field']),
                    ])),
              ])),
          Offstage(
              child: DeskRegion(DeskPlace.panel, child: stop('panel'))),
        ]),
      ),
    ));
    Future<void> go(String to, {bool back = false}) async {
      expect(moveDeskRegion(back: back), isTrue);
      await t.pump();
      expect(nodes[to]!.hasFocus, isTrue, reason: to);
    }

    await go('list');
    await go('read1');
    nodes['read2']!.requestFocus();
    await t.pump();
    await go('field');
    await go('list');
    await go('field', back: true);
    await go('read2', back: true);
    for (final n in nodes.values) {
      n.dispose();
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
