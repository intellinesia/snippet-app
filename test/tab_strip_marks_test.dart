import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_faces.dart';
import 'package:snippet/desk/desk_regions.dart';
import 'package:snippet/models.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_window_bar.dart';
import 'package:snippet/shell_panel.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

void main() {
  test('a tab says only the most pressing thing about its session', () {
    expect(tabMark('waiting_for_input', unread: true), TabMark.needsYou);
    expect(tabMark('failed', unread: true), TabMark.failed);
    expect(tabMark('running', unread: true), TabMark.working);
    expect(tabMark('idle', unread: true), TabMark.unread);
    expect(tabMark('idle'), TabMark.none);
  });

  testWidgets('closing tabs one after another keeps the plus where it was '
      'until the pointer leaves the row', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final client = DaemonClient('https://daemon.invalid', 't');
    var tabs = [
      for (var i = 0; i < 5; i++)
        ShellTab.session(
            client: client, instanceUrl: '', sessionId: 's$i', title: 'Work $i'),
    ];
    late StateSetter set;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 1000,
            height: 36,
            child: StatefulBuilder(builder: (context, setState) {
              set = setState;
              return MainTabsStrip(
                tabs: tabs,
                activeTab: tabs.first,
                statusForTab: (_) => null,
                canCloseTab: (_) => true,
                onActivateTab: (_) {},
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
    double plusX() => t.getCenter(find.byWidgetPredicate(
        (w) => w is AppIcon && w.name == 'plus')).dx;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(find.text('Work 2')));
    await t.pump();
    final at = plusX();
    set(() => tabs = tabs.where((x) => x.title != 'Work 2').toList());
    await t.pumpAndSettle();
    set(() => tabs = tabs.where((x) => x.title != 'Work 3').toList());
    await t.pumpAndSettle();
    expect(plusX(), closeTo(at, 0.5));
    await mouse.moveTo(const Offset(500, 300));
    await t.pumpAndSettle();
    expect(plusX(), lessThan(at - 50));
    await mouse.removePointer();
    debugDefaultTargetPlatformOverride = null;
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

    // Every open tab shows, each wide enough to read, and the row scrolls
    // sideways for those past its edge. There is no list under an arrow.
    expect(find.byType(TopWorkspaceTabChip), findsNWidgets(tabs.length));
    // Each tab is as wide as its name, so the gaps between names are even:
    // names of one length, with nothing else to show, take one width.
    double w(String title) => t
        .getSize(find.ancestor(
            of: find.text(title), matching: find.byType(TopWorkspaceTabChip)))
        .width;
    expect({for (var i = 2; i < 7; i++) w('Work $i')}.length, 1);
    expect(w('Work 2'), lessThan(100));
    expect(find.byKey(const ValueKey('tab-strip-more')), findsNothing);
    // A tab that needs you says so on the tab itself.
    expect(
        find.descendant(
            of: find.ancestor(
                of: find.text('Work 9'),
                matching: find.byType(TopWorkspaceTabChip)),
            matching: find.byWidgetPredicate(
                (w) => w is AppIcon && w.name == 'hand')),
        findsOneWidget);
    set(() => front = tabs[11]);
    await t.pumpAndSettle();
    inView(front);
    // The last tab in front sits at the very end, with no fade over it.
    final strip = t.widget<SingleChildScrollView>(
        find.byKey(const ValueKey('tab-strip-scroll')));
    expect(strip.controller!.offset,
        closeTo(strip.controller!.position.maxScrollExtent, 0.5));
    // A mouse wheel moves the row sideways.
    final scroll = t.widget<SingleChildScrollView>(
        find.byKey(const ValueKey('tab-strip-scroll')));
    final before = scroll.controller!.offset;
    await t.sendEventToBinding(PointerScrollEvent(
        position: t.getCenter(find.byKey(const ValueKey('tab-strip-scroll'))),
        scrollDelta: const Offset(0, -120)));
    await t.pump();
    expect(scroll.controller!.offset, lessThan(before));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a group tab shows its members as the chat list does, and says so',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final spoken = t.ensureSemantics();
    final client = DaemonClient('https://daemon.invalid', 't');
    ShellTab groupTab(String title, List<String> agents) {
      final group = GroupSummary.fromJson({
        'thread_id': 'group:$title',
        'title': title,
        'members': [
          {'kind': 'human', 'id': 'local'},
          for (final a in agents) {'kind': 'agent', 'id': a},
        ],
      });
      return ShellTab.readoutTab(
          client: client,
          instanceUrl: '',
          tab: RightTab.request(ShellPanelRequest(
              purpose: ShellPanelPurpose.conversation,
              id: 'group:$title',
              client: client,
              title: title,
              iconAgentIds: group.agentIds,
              builder: (_, __) => const SizedBox())));
    }

    final solo = ShellTab.session(
        client: client, instanceUrl: '', sessionId: 'inbox-ana', title: 'Ana');
    final one = groupTab('Solo room', ['ana']);
    final three = groupTab('Trio', ['ana', 'ben', 'cy']);
    String? status;
    Future<void> show() => t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: SizedBox(
              height: 36,
              child: MainTabsStrip(
                tabs: [solo, one, three],
                activeTab: solo,
                statusForTab: (t) => t == one ? status : null,
                agentFor: (t) => t == solo ? 'ana' : null,
                canCloseTab: (_) => true,
                onActivateTab: (_) {},
                onCloseTab: (_) {},
                onNewSession: () {},
                chipKeyFor: (_) => GlobalKey(),
              ),
            ),
          ),
        ));
    await show();
    await t.pumpAndSettle();
    Finder tab(ShellTab x) => find.byWidgetPredicate(
        (w) => w is TopWorkspaceTabChip && w.tab == x);
    Finder within(ShellTab x, Finder f) =>
        find.descendant(of: tab(x), matching: f);
    final mark =
        find.byWidgetPredicate((w) => w is AppIcon && w.name == 'users');

    expect(within(solo, find.byType(AgentMochi)), findsOneWidget);
    expect(within(solo, mark), findsNothing);
    expect(within(one, find.byType(AgentMochi)), findsOneWidget);
    expect(within(one, mark), findsOneWidget);
    expect(within(three, find.byType(AgentMochi)), findsNWidgets(3));
    expect(within(three, mark), findsNothing);
    for (final x in [one, three]) {
      final faces = t.getRect(within(x, find.byType(DeskFaces)));
      final chip = t.getRect(tab(x));
      expect(chip.expandToInclude(faces), chip);
      expect(t.getRect(within(x, find.text(x.title))).left,
          greaterThan(faces.right));
    }
    expect(find.bySemanticsLabel(RegExp('^Solo room, Group, 2 members')),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Trio, Group, 4 members')),
        findsOneWidget);

    // Work in the group takes the faces' place without moving its name.
    final at = t.getRect(within(one, find.text('Solo room'))).left;
    status = 'running';
    await show();
    await t.pumpAndSettle();
    expect(within(one, find.byType(DeskFaces)), findsNothing);
    expect(t.getRect(within(one, find.text('Solo room'))).left, at);
    spoken.dispose();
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
