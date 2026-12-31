import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/desk/desk_frame.dart';
import 'package:snippet/desk/desk_nav.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/file_tree_sidebar_panel.dart';
import 'package:snippet/screens/git_diff_sidebar_panel.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_shortcuts.dart';
import 'package:snippet/screens/sidebar.dart';

class _FakeDaemonClient extends DaemonClient {
  _FakeDaemonClient() : super('https://daemon.invalid', 'test-token');

  @override
  late final DeviceEventHub deviceEvents = DeviceEventHub.local();

  int fsCallCount = 0;
  List<String> fsCalls = [];
  Map<String, List<Map<String, dynamic>>> fileSystem = {
    '/workspace': [
      {
        'name': 'README.md',
        'path': '/workspace/README.md',
        'is_dir': false,
        'git': true
      },
      {'name': 'src', 'path': '/workspace/src', 'is_dir': true, 'git': true},
    ],
    '/workspace/src': [
      {
        'name': 'main.dart',
        'path': '/workspace/src/main.dart',
        'is_dir': false,
        'git': false
      },
    ],
  };

  @override
  Future<FsListing> fs(String? path) async {
    final p = path ?? '/workspace';
    fsCallCount++;
    fsCalls.add(p);
    final entries = fileSystem[p] ?? [];
    return FsListing.fromJson({
      'path': p,
      'parent': p == '/workspace' ? null : '/workspace',
      'entries': entries,
    });
  }

  int gitStatusCalls = 0;
  List<Map<String, dynamic>> gitFiles = [
    {
      'path': 'README.md',
      'staged': false,
      'untracked': false,
      'x': ' ',
      'y': 'M'
    },
  ];

  @override
  Future<GitStatus> gitStatus(String session) async {
    gitStatusCalls++;
    return GitStatus.fromJson({
      'branch': 'main',
      'files': gitFiles,
    });
  }

  @override
  Future<({String current, List<String> local, List<String> remotes})>
      gitBranches(String session) async => (
            current: 'main',
            local: ['main', 'feature/mobile'],
            remotes: ['origin/main'],
          );

  @override
  Future<Map<String, dynamic>> gitCheckout(String session, String target,
          {bool create = false}) async =>
      {'ok': true};
}

void _none() {}

final _desk = DeskNavHost(
  shape: const DeskShape(
      railWidth: 96, listWidth: 400, listShown: 1, docked: true),
  place: '',
  onSearch: _none,
  onNew: (_) {},
  onTasks: _none,
  onPullRequests: _none,
  onArtifacts: _none,
  onWakes: _none,
  onTerminal: (_) {},
  onSettings: _none,
  onInbox: _none,
  onPicked: _none,
  inNewTab: (open) => open(),
  inThisTab: (open) => open(),
  tabChoice: () => (open) => open(),
);

void main() {
  group('ShellShortcutsHandler', () {
    for (final mac in [true, false]) {
      testWidgets('history keys respect editing focus, mac: $mac', (t) async {
        debugDefaultTargetPlatformOverride =
            mac ? TargetPlatform.macOS : TargetPlatform.linux;
        final visits = <String>[];
        final handler = ShellShortcutsHandler(
          onCloseActiveTab: () {},
          onNewSession: () {},
          onActivateRelativeTab: (_) {},
          onActivateTab: (_) {},
          onOpenActiveFiles: () {},
          onOpenMacGit: () {},
          onToggleSidebar: () {},
          onToggleRightPanel: () {},
          onOpenCommandPalette: () {},
          onFocusComposer: () {},
          onStopRunningTask: () {},
          onShowShortcuts: () {},
          onBack: () => visits.add('back'),
          onForward: () => visits.add('forward'),
        );

        final keys = HardwareKeyboard.instance;
        keys.addHandler(handler.handleKeyEvent);
        Future<void> navigate(bool cmd) async {
          final mod =
              cmd ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.altLeft;
          await t.sendKeyDownEvent(mod);
          await t.sendKeyEvent(cmd
              ? LogicalKeyboardKey.bracketLeft
              : LogicalKeyboardKey.arrowLeft);
          await t.sendKeyEvent(cmd
              ? LogicalKeyboardKey.bracketRight
              : LogicalKeyboardKey.arrowRight);
          await t.sendKeyUpEvent(mod);
        }

        await navigate(mac);
        await navigate(!mac);
        await t.pumpWidget(const MaterialApp(
            home: Scaffold(body: TextField(autofocus: true))));
        await t.pump();
        await navigate(mac);
        keys.removeHandler(handler.handleKeyEvent);
        debugDefaultTargetPlatformOverride = null;
        expect(visits, ['back', 'forward']);
      });
    }

    test('handles tab navigation, lifecycle, and toggles', () {
      bool showedShortcuts = false;

      final handler = ShellShortcutsHandler(
        onCloseActiveTab: () {},
        onNewSession: () {},
        onActivateRelativeTab: (_) {},
        onActivateTab: (_) {},
        onOpenActiveFiles: () {},
        onOpenMacGit: () {},
        onToggleSidebar: () {},
        onToggleRightPanel: () {},
        onOpenCommandPalette: () {},
        onFocusComposer: () {},
        onStopRunningTask: () {},
        onShowShortcuts: () => showedShortcuts = true,
      );

      // Verify that handler ignores key up
      expect(
          handler.handleKeyEvent(const KeyUpEvent(
            physicalKey: PhysicalKeyboardKey.keyW,
            logicalKey: LogicalKeyboardKey.keyW,
            timeStamp: Duration.zero,
          )),
          isFalse);

      // F1 without modifiers opens shortcuts dialog
      expect(
          handler.handleKeyEvent(const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.f1,
            logicalKey: LogicalKeyboardKey.f1,
            timeStamp: Duration.zero,
          )),
          isTrue);
      expect(showedShortcuts, isTrue);
    });

    testWidgets('Cmd/Ctrl+, opens settings', (tester) async {
      var opened = 0;
      final handler = ShellShortcutsHandler(
        onCloseActiveTab: () {},
        onNewSession: () {},
        onActivateRelativeTab: (_) {},
        onActivateTab: (_) {},
        onOpenActiveFiles: () {},
        onOpenMacGit: () {},
        onOpenSettings: () => opened++,
        onStopRunningTask: () {},
        onShowShortcuts: () {},
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      expect(
          handler.handleKeyEvent(const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.comma,
            logicalKey: LogicalKeyboardKey.comma,
            timeStamp: Duration.zero,
          )),
          isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      expect(opened, 1);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      expect(
          handler.handleKeyEvent(const KeyDownEvent(
            physicalKey: PhysicalKeyboardKey.comma,
            logicalKey: LogicalKeyboardKey.comma,
            timeStamp: Duration.zero,
          )),
          isTrue);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      expect(opened, 2);
    });
  });

  group('FileTreeSidebarPanel revalidation', () {
    testWidgets(
        'background refresh preserves expanded folders and re-fetches subdirectories',
        (tester) async {
      final fake = _FakeDaemonClient();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: FileTreeSidebarPanel(
            client: fake,
            workspacePath: '/workspace',
            onOpenFile: (_, __) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('README.md'), findsOneWidget);
      expect(find.text('src'), findsOneWidget);

      // Expand the 'src' directory
      await tester.tap(find.text('src'));
      await tester.pumpAndSettle();

      expect(find.text('main.dart'), findsOneWidget);

      // Now add a new file inside /workspace/src on disk
      fake.fileSystem['/workspace/src']!.add({
        'name': 'utils.dart',
        'path': '/workspace/src/utils.dart',
        'is_dir': false,
        'git': false,
      });

      fake.deviceEvents.add({
        'kind': DeviceEventHub.attachedToolResult,
        'workspace': '/workspace'
      });
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 50));

      // The new file should now be visible, and the folder is STILL expanded!
      expect(find.text('main.dart'), findsOneWidget);
      expect(find.text('utils.dart'), findsOneWidget);

      // A hard scroll up past the top refreshes.
      final at = tester.getCenter(find.text('main.dart'));
      for (var i = 0; i < 3; i++) {
        tester.binding.handlePointerEvent(PointerScrollEvent(
            position: at, scrollDelta: const Offset(0, -120)));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('utils.dart'), findsOneWidget);

      // Dispose cleanly to cancel timer
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('GitDiffSidebarPanel revalidation', () {
    for (final (width, clean) in const [
      (300.0, false),
      (336.0, false),
      (336.0, true),
    ]) {
      testWidgets('fits $width at 200%, clean: $clean', (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        try {
          final fake = _FakeDaemonClient();
          if (clean) fake.gitFiles.clear();
          await t.pumpWidget(MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(2)),
              child: Scaffold(
                body: SizedBox(
                  width: width,
                  child: GitDiffSidebarPanel(
                    client: fake,
                    workspacePath: '/workspace',
                    sessionId: 'sess-1',
                    showHeader: false,
                  ),
                ),
              ),
            ),
          ));
          await t.pump(const Duration(milliseconds: 500));
          await t.pump(const Duration(milliseconds: 500));
          expect(t.takeException(), isNull);
          if (!clean) expect(find.textContaining('Commit 1'), findsOneWidget);
          await t.pumpWidget(const SizedBox());
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      });
    }

    testWidgets('background refresh updates git status silently',
        (tester) async {
      final fake = _FakeDaemonClient();

      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: GitDiffSidebarPanel(
            client: fake,
            workspacePath: '/workspace',
            sessionId: 'sess-1',
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(find.text('README.md'), findsOneWidget);
      expect(find.text('1 changed'), findsOneWidget);

      // Mutate git status to clean
      fake.gitFiles.clear();

      fake.deviceEvents.add({
        'kind': DeviceEventHub.attachedToolResult,
        'session': 'sess-1',
        'workspace': '/workspace'
      });
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('No local changes'), findsOneWidget);
      expect(find.textContaining('working tree is clean'), findsOneWidget);

      // Dispose cleanly to cancel timer
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('Sidebar session list recency ordering', () {
    testWidgets('sessions are one list, newest first', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final client = _FakeDaemonClient();
        // Create 4 sessions across 3 different folders with different lastActive timestamps:
        // Session A: repo-alpha, lastActive 1000 (oldest)
        // Session B: repo-beta, lastActive 2000
        // Session C: repo-alpha, lastActive 3000
        // Session D: repo-gamma, lastActive 4000 (newest)
        final sessions = [
          SessionInfo.fromJson({
            'id': 'sess-a',
            'title': 'Alpha Session Old',
            'folder': '/workspace/repo-alpha',
            'last_active': 1000,
          }),
          SessionInfo.fromJson({
            'id': 'sess-b',
            'title': 'Beta Session Middle',
            'folder': '/workspace/repo-beta',
            'last_active': 2000,
          }),
          SessionInfo.fromJson({
            'id': 'sess-c',
            'title': 'Alpha Session New',
            'folder': '/workspace/repo-alpha',
            'last_active': 3000,
          }),
          SessionInfo.fromJson({
            'id': 'sess-d',
            'title': 'Gamma Session Newest',
            'folder': '/workspace/repo-gamma',
            'last_active': 4000,
          }),
        ];

        await tester.pumpWidget(MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 496,
              height: 900,
              child: Sidebar(
                client: client,
                desk: _desk,
                active: null,
                instances: const [],
                health: const {},
                sessions: sessions,
                sessionsLoading: false,
                onRefreshSessions: () async {},
                selectedSessionId: null,
                onOpenSession: (_, __, ___) {},
                onNewSession: () {},
                onSelectInstance: (_) {},
                onAddInstance: () {},
                onRenameInstance: (_, __) {},
                onRemoveInstance: (_) {},
                onSessionDeleted: (_) {},
                onRefreshHealth: () {},
                onOpenLead: () {},
                mobileHome: MobileHome.chats,
                onMobileHome: (_) {},
                agent: null,
                onAgent: (_) {},
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        SidebarState.showAllSessions();
        await tester.pumpAndSettle();

        // One flat list, newest first: gamma (4000), alpha (3000), beta
        // (2000), alpha (1000).
        final posD = tester.getTopLeft(find.text('Gamma Session Newest')).dy;
        final posC = tester.getTopLeft(find.text('Alpha Session New')).dy;
        final posB = tester.getTopLeft(find.text('Beta Session Middle')).dy;
        final posA = tester.getTopLeft(find.text('Alpha Session Old')).dy;
        expect(posD, lessThan(posC));
        expect(posC, lessThan(posB));
        expect(posB, lessThan(posA));
        // No project group headers.
        expect(find.text('repo-alpha'), findsNothing);
        expect(find.text('/workspace/repo-alpha'), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  testWidgets('right-clicking a session on desktop opens its actions',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      final client = _FakeDaemonClient();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 496,
            height: 900,
            child: Sidebar(
              client: client,
              desk: _desk,
              active: null,
              instances: const [],
              health: const {},
              sessions: [
                SessionInfo.fromJson({
                  'id': 'sess-x',
                  'title': 'Fix the TUI hang',
                  'folder': '/workspace/repo',
                  'last_active': 1000,
                }),
              ],
              sessionsLoading: false,
              onRefreshSessions: () async {},
              selectedSessionId: null,
              onOpenSession: (_, __, ___) {},
              onNewSession: () {},
              onSelectInstance: (_) {},
              onAddInstance: () {},
              onRenameInstance: (_, __) {},
              onRemoveInstance: (_) {},
              onSessionDeleted: (_) {},
              onRefreshHealth: () {},
              onOpenLead: () {},
              mobileHome: MobileHome.chats,
              onMobileHome: (_) {},
              agent: null,
              onAgent: (_) {},
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      SidebarState.showAllSessions();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Fix the TUI hang'),
          buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);

      // Rename edits the row in place.
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(
          find.byWidgetPredicate((w) =>
              w is EditableText && w.controller.text == 'Fix the TUI hang'),
          findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      // Select turns the rows into checkboxes with the selection bar.
      await tester.tap(find.text('Fix the TUI hang'),
          buttons: kSecondaryMouseButton, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
