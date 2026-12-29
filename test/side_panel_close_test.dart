import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_lines.dart';
import 'package:snippet/desk/escape_closes.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/artifact_grid.dart';
import 'package:snippet/screens/artifact_viewer.dart';
import 'package:snippet/screens/changes_panel.dart';
import 'package:snippet/screens/session_rail.dart' show SessionRail;
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_split_view.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';
import 'package:xterm/xterm.dart';

import 'support/agent_shell_harness.dart';

class _Client extends DaemonClient {
  _Client() : super('http://127.0.0.1:1', 'test');
  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => [
        for (final id in ['a1', 'a2'])
          ArtifactInfo(
              id: id,
              title: 'Report $id',
              kind: 'markdown',
              caption: '',
              versions: const [
                ArtifactVersion(
                    n: 1, createdAt: 1766390000, entry: 'i.md', source: '', url: '/i.md')
              ])
      ];
  @override
  Future<String> artifactText(String path) async => 'The report body.';
}

ShellTab _tab(String id) => ShellTab.session(
    client: _Client(), instanceUrl: '', sessionId: id, title: id);

Widget _split(List<ShellTab> right, void Function(ShellTab) onDismiss,
        {Widget? body, Widget? chat, double pane = 340}) =>
    MaterialApp(
      theme: buildAppTheme(),
      home: Material(
        child: ShellSplitView(
          paneWidth: pane,
          leftCollapsed: false,
          rightCollapsed: false,
          leftTabs: [_tab('chat')],
          rightTabs: right,
          readouts: const [],
          activeKey: {if (right.isNotEmpty) ShellPane.right: right.first.key},
          focusedPane: ShellPane.right,
          statusForTab: (_) => null,
          canCloseTab: (_) => true,
          tabBodyBuilder: (t, _, __) =>
              t.title == 'chat' ? chat ?? const SizedBox() : body ?? const SizedBox(),
          readoutBodyBuilder: (_) => const SizedBox(),
          fallbackBuilder: (_) => const SizedBox(),
          onPaneResize: (_) {},
          onExpandPane: (_) {},
          onMoveTab: (_, __) {},
          onMoveReadout: (_, __) {},
          onActivateTab: (_, __) {},
          onActivateReadout: (_, __) {},
          onDismissTab: (_, t) => onDismiss(t),
          onCloseReadout: (_) {},
        ),
      ),
    );

void _desktop(String name, Future<void> Function(WidgetTester t) body,
        {TargetPlatform platform = TargetPlatform.macOS}) =>
    testWidgets(name, (t) async {
      SharedPreferences.setMockInitialValues({});
      debugDefaultTargetPlatformOverride = platform;
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      try {
        await body(t);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 6));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

final _close = find.bySemanticsLabel('Close');

void main() {
  _desktop('a panel alone in the side pane can be closed at every width',
      (t) async {
    final closed = <String>[];
    for (final (window, pane) in [(1440.0, 340.0), (1440.0, 900.0), (820.0, 340.0)]) {
      t.view.physicalSize = Size(window, 900);
      await t.pumpWidget(_split([_tab('Changes')], (t) => closed.add(t.title),
          body: const DeskTabHeader(title: 'Changes', subtitle: '3 files'),
          pane: pane));
      await t.pumpAndSettle();
      expect(find.text('Changes'), findsOneWidget);
      expect(find.text('3 files'), findsOneWidget);
      await t.tap(_close);
      await t.pumpWidget(const SizedBox());
    }
    expect(closed, ['Changes', 'Changes', 'Changes']);
  });

  Future<void> escape(WidgetTester t) async {
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
  }

  _desktop('Escape closes a docked panel only when focus is inside it',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    var closed = 0;
    final inside = FocusNode();
    addTearDown(inside.dispose);
    await t.pumpWidget(_split([_tab('Changes')], (_) => closed++,
        body: Focus(focusNode: inside, child: const SizedBox.expand())));
    await t.pumpAndSettle();
    await escape(t);
    expect(closed, 0);
    inside.requestFocus();
    await t.pump();
    await escape(t);
    expect(closed, 1);
  });

  _desktop('Escape closes a floating panel from anywhere, inner things first',
      (t) async {
    t.view.physicalSize = const Size(780, 900);
    final closed = <String>[];
    final chat = FocusNode();
    addTearDown(chat.dispose);
    late BuildContext page;
    await t.pumpWidget(_split(
        [_tab('Changes'), _tab('Files')], (t) => closed.add(t.title),
        chat: Builder(builder: (c) {
          page = c;
          return Scaffold(body: TextField(focusNode: chat));
        })));
    await t.pumpAndSettle();
    chat.requestFocus();
    await t.pump();

    showDialog<void>(context: page, builder: (_) => const Text('Inner'));
    await t.pumpAndSettle();
    await escape(t);
    expect(find.text('Inner'), findsNothing);
    expect(closed, isEmpty);

    // The text field's own menu.
    final field = t.state<EditableTextState>(find.byType(EditableText));
    await t.enterText(find.byType(EditableText), 'text');
    field.userUpdateTextEditingValue(
        field.textEditingValue.copyWith(
            selection: const TextSelection(baseOffset: 0, extentOffset: 4)),
        SelectionChangedCause.longPress);
    await t.pump();
    expect(field.showToolbar(), isTrue);
    await t.pumpAndSettle();
    await escape(t);
    expect(field.selectionOverlay?.toolbarIsVisible ?? false, isFalse);
    expect(closed, isEmpty);

    // The shell used this press to close something else.
    EscapeCloses.taken = true;
    await escape(t);
    expect(closed, isEmpty);
    EscapeCloses.taken = false;

    await escape(t);
    expect(closed, ['Changes', 'Files']);
  }, platform: TargetPlatform.linux);

  // The real editor: a text field takes Escape before the panel hears of it.
  for (final (platform, kind) in [
    for (final p in [TargetPlatform.linux, TargetPlatform.macOS])
      for (final k in ['agent', 'session']) (p, k)
  ]) {
    testWidgets(
        'Escape in the composer closes a floating $kind panel, $platform',
        (t) async {
      final daemon = (await t.runAsync(() => FakeDaemon.start(
          extra: (path) => path == '/sessions'
              ? [
                  {
                    'id': 'w/s1',
                    'folder': '/w',
                    'conversation': 's1',
                    'title': 'Fix the export',
                    'status': 'idle',
                    'last_active':
                        DateTime.now().millisecondsSinceEpoch ~/ 1000
                  }
                ]
              : null)))!;
      addTearDown(() => daemon.server.close(force: true));
      await mountShell(t, daemon);
      debugDefaultTargetPlatformOverride = platform;

      final agent = kind == 'agent';
      agent
          ? await openFromAgents(t, 'agent:snippet')
          : await t.tap(find.text('Fix the export').first);
      await settle(t);
      t.view.physicalSize = Size(agent ? 780 : 710, 900);
      await settle(t);
      final panel = agent
          ? find.byKey(const ValueKey('shell-floating-panel'))
          : find.byType(SessionRail);
      bool shown() => panel.evaluate().isNotEmpty && t.getSize(panel).width > 0;
      // The toggle may first close a panel left open at the wider size.
      for (var i = 0; i < 2 && !shown(); i++) {
        await t.tap(find.byKey(const ValueKey('reader-side-panel')));
        await settle(t);
      }
      expect(shown(), isTrue);

      final editor =
          t.widget<EditableText>(find.byType(EditableText).last).focusNode;
      editor.requestFocus();
      await settle(t, 2);
      // A session's panel covers its chat, so nothing can be typed under it.
      expect(editor.hasPrimaryFocus, agent);
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      expect(shown(), isFalse);
      await closeShell(t);
    });
  }

  for (final width in [1440.0, 710.0]) {
    testWidgets('search opens Changes and Escape comes back to it, at $width',
        (t) async {
      final daemon = (await t.runAsync(() => FakeDaemon.start(
          extra: (path) => switch (path) {
                '/sessions' => [
                    {
                      'id': 'w/s1',
                      'folder': '/w',
                      'conversation': 's1',
                      'title': 'Fix the export',
                      'status': 'idle',
                      'last_active':
                          DateTime.now().millisecondsSinceEpoch ~/ 1000
                    }
                  ],
                '/git/status' => {
                    'ok': true,
                    'branch': 'main',
                    'files': [
                      {'path': 'lib/export.dart', 'y': 'M', 'unstaged': true}
                    ]
                  },
                _ => null
              })))!;
      addTearDown(() => daemon.server.close(force: true));
      await mountShell(t, daemon);
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      await t.tap(find.text('Fix the export').first);
      await settle(t);
      final search = find.byKey(const ValueKey('desk-search'));
      if (width < 1000) {
        t.view.physicalSize = Size(width, 900);
        await settle(t);
        await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await t.sendKeyEvent(LogicalKeyboardKey.keyK);
        await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      } else {
        await t.tap(search);
      }
      await settle(t);
      await t.enterText(find.byType(TextField).last, 'changes');
      await settle(t);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(t);
      expect(find.byType(ChangesPanel), findsOneWidget);
      expect(find.text('export.dart'), findsOneWidget);
      expect(
          t.widgetList<DeskLine>(find.byType(DeskLine)).single.active, isTrue);

      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      expect(find.byType(ChangesPanel), findsNothing);
      if (width >= 1000) {
        expect(
            Focus.of(t.element(find.descendant(
                    of: search, matching: find.text('Search or jump to'))))
                .hasPrimaryFocus,
            isTrue);
      }
      await closeShell(t);
    });
  }

  _desktop('a terminal in a floating panel keeps Escape', (t) async {
    t.view.physicalSize = const Size(780, 900);
    var closed = 0;
    final typed = <String>[];
    final terminal = Terminal(onOutput: typed.add);
    await t.pumpWidget(_split([_tab('Shell')], (_) => closed++,
        body: TerminalView(terminal, autofocus: true)));
    await t.pumpAndSettle();
    await escape(t);
    expect(typed, ['\x1b']);
    expect(closed, 0);
  });

  _desktop('a chosen artifact shows at every width', (t) async {
    Widget panel(double width) => MaterialApp(
        theme: buildAppTheme(),
        home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
                width: width,
                child: SessionDeliverables(
                    client: _Client(),
                    session: 's',
                    files: const [],
                    initialSelectedId: 'a1'))));
    t.view.physicalSize = const Size(1440, 900);
    Future<void> load() async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    String shown() => t.widget<ArtifactViewer>(find.byType(ArtifactViewer)).id;

    await t.pumpWidget(panel(340));
    await load();
    expect(shown(), 'a1');
    expect(find.byType(ArtifactGrid), findsNothing);
    // Asking for another one while the panel is open.
    SessionDeliverables.show('s', 'a2');
    await load();
    expect(shown(), 'a2');
    await t.tap(find.bySemanticsLabel('All artifacts'));
    await load();
    expect(find.byType(ArtifactViewer), findsNothing);
    await t.tap(find.text('Report a1'));
    await load();
    expect(shown(), 'a1');

    await t.pumpWidget(panel(900));
    await load();
    expect(shown(), 'a1');
    expect(find.byType(ArtifactGrid), findsOneWidget);
  });
}
