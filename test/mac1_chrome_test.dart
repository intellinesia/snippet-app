import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/app_popover.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mac_menu_bar.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_shortcuts.dart';
import 'package:snippet/screens/shell_window_bar.dart';
import 'package:snippet/session_status_updates.dart';
import 'package:snippet/text_size.dart';
import 'package:snippet/theme.dart';

class _FakeMenus extends PlatformMenuDelegate {
  List<PlatformMenuItem> menus = const [];
  @override
  void setMenus(List<PlatformMenuItem> topLevelMenus) => menus = topLevelMenus;
  @override
  void clearMenus() => menus = const [];
  @override
  bool debugLockDelegate(BuildContext context) => true;
  @override
  bool debugUnlockDelegate(BuildContext context) => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void desktop(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await body(tester);
      } finally {
        TextSize.instance.reset();
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('m3: an upward menu never covers the 40 pt title strip', () {
    const screen = Size(1440, 900);
    const menu = Size(280, 90);
    // The sidebar more button sits 110 pt down: room above, but only over chrome.
    const control = Rect.fromLTWH(230, 110, 20, 20);
    const anchor = AppPopoverAnchor(control: control, vertical: control);
    expect(popoverPosition(anchor, screen, menu).dy, lessThan(control.top));
    final p = popoverPosition(anchor, screen, menu, topReserve: 40);
    expect(p.dy, control.bottom + 6);
  });

  test('m2: a transcript that stopped at a model error reads failed', () {
    HarnessState st(List<Map<String, dynamic>> events) =>
        HarnessState.fromJson({'status': 'idle', 'events': events});
    final err = {'kind': 'model_error', 'message': 'No API key'};
    expect(sessionTabStatus(st([err]), false), 'failed');
    expect(sessionTabStatus(st([err]), true), 'running');
    expect(
        sessionTabStatus(
            st([
              err,
              {'kind': 'user_input', 'text': 'retry'}
            ]),
            false),
        'idle');
    expect(sessionTabStatus(st(const []), false), 'idle');
  });

  desktop('m2: a failed tab says so beside its title in fg2', (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    final tab = ShellTab.session(
        client: client,
        instanceUrl: 'https://daemon.invalid',
        sessionId: 's1',
        title: 'Morning brief');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: TopWorkspaceTabChip(
            tab: tab,
            isActive: true,
            status: 'failed',
            canClose: true,
            onTap: () {},
            onClose: () {}),
      ),
    ));
    final label = tester.widget<Text>(
        find.byKey(const ValueKey('tab-status-failed')));
    expect(label.data, 'Failed');
    expect(label.style?.color, AppColors.fg2);
    expect(
        tester.getTopLeft(find.byKey(const ValueKey('tab-status-failed'))).dx,
        greaterThan(tester.getTopRight(find.text('Morning brief')).dx));
  });

  desktop('M5: the menu bar carries the app commands', (tester) async {
    final fake = _FakeMenus();
    final binding = WidgetsBinding.instance;
    final saved = binding.platformMenuDelegate;
    binding.platformMenuDelegate = fake;
    addTearDown(() => binding.platformMenuDelegate = saved);
    final calls = <String>[];
    await tester.pumpWidget(MacMenuBar(
      enabled: true,
      onSettings: () => calls.add('settings'),
      onNewChat: () => calls.add('chat'),
      onNewTab: () => calls.add('tab'),
      onCloseTab: () => calls.add('close'),
      onToggleSidebar: () => calls.add('sidebar'),
      sidebarHidden: false,
      onShortcuts: () => calls.add('help'),
      child: const SizedBox(),
    ));
    final tops = fake.menus.cast<PlatformMenu>();
    expect(tops.map((m) => m.label),
        ['Snippet', 'File', 'Edit', 'View', 'Window', 'Help']);

    List<PlatformMenuItem> leaves(PlatformMenuItem m) => switch (m) {
          PlatformMenu(:final menus) => [for (final c in menus) ...leaves(c)],
          PlatformMenuItemGroup(:final members) => [
              for (final c in members) ...leaves(c)
            ],
          _ => [m],
        };
    // Read the delegate each time: the bar re-sends menus as state changes.
    PlatformMenuItem find(String menu, String label) => leaves(fake.menus
            .cast<PlatformMenu>()
            .firstWhere((m) => m.label == menu))
            .firstWhere((i) => i.label == label);

    final settings = find('Snippet', 'Settings\u2026');
    final key = settings.shortcut! as SingleActivator;
    expect(key.trigger, LogicalKeyboardKey.comma);
    expect(key.meta, isTrue);
    settings.onSelected!();
    find('File', 'New Chat').onSelected!();
    find('File', 'New Tab').onSelected!();
    find('File', 'Close Tab').onSelected!();
    find('View', 'Hide Sidebar').onSelected!();
    expect(calls, ['settings', 'chat', 'tab', 'close', 'sidebar']);

    expect(
        leaves(tops.firstWhere((m) => m.label == 'Window'))
            .whereType<PlatformProvidedMenuItem>()
            .map((i) => i.type),
        containsAll([
          PlatformProvidedMenuItemType.minimizeWindow,
          PlatformProvidedMenuItemType.zoomWindow,
        ]));

    // Text size: Actual Size is off at 1x, on once bigger.
    expect(find('View', 'Actual Size').onSelected, isNull);
    find('View', 'Bigger').onSelected!();
    await tester.pump();
    expect(TextSize.instance.value, 1.15);
    expect(find('View', 'Actual Size').onSelected, isNotNull);
  });

  desktop('text size: Cmd+= / Cmd+- / Cmd+0 scale the app text',
      (tester) async {
    final handler = ShellShortcutsHandler(
      onCloseActiveTab: () {},
      onNewSession: () {},
      onActivateRelativeTab: (_) {},
      onActivateTab: (_) {},
      onOpenActiveFiles: () {},
      onOpenMacGit: () {},
      onStopRunningTask: () {},
      onShowShortcuts: () {},
    );
    late double seen;
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(),
      child: TextSizeScope(
        child: Builder(builder: (context) {
          seen = MediaQuery.textScalerOf(context).scale(10) / 10;
          return const SizedBox();
        }),
      ),
    ));
    expect(seen, 1.0);

    Future<bool> press(LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      final ok = handler.handleKeyEvent(KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyA,
          logicalKey: key,
          timeStamp: Duration.zero));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      return ok;
    }

    expect(await press(LogicalKeyboardKey.equal), isTrue);
    expect(await press(LogicalKeyboardKey.equal), isTrue);
    expect(TextSize.instance.value, 1.3);
    expect(seen, closeTo(1.3, 1e-9));
    expect(await press(LogicalKeyboardKey.minus), isTrue);
    expect(TextSize.instance.value, 1.15);
    expect(await press(LogicalKeyboardKey.digit0), isTrue);
    expect(TextSize.instance.value, 1.0);
    for (var i = 0; i < 12; i++) {
      TextSize.instance.bigger();
    }
    expect(TextSize.instance.value, TextSize.steps.last);
  });
}
