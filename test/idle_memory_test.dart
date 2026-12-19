import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/memory_budget.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_split_view.dart';
import 'package:snippet/theme.dart';

ShellTab _tab(String id) => ShellTab.session(
      client: DaemonClient('https://daemon.invalid', 'test'),
      instanceUrl: 'https://daemon.invalid',
      sessionId: id,
      title: id,
    );

Widget _split(List<ShellTab> tabs, String active, List<String> built) =>
    MaterialApp(
      theme: buildAppTheme(),
      home: Row(children: [ShellSplitView(
        sidebar: const SizedBox(),
        sidebarHidden: true,
        paneWidth: 400,
        leftCollapsed: false,
        rightCollapsed: true,
        leftTabs: tabs,
        rightTabs: const [],
        readouts: const [],
        activeKey: {ShellPane.left: active},
        focusedPane: ShellPane.left,
        statusForTab: (_) => null,
        canCloseTab: (_) => true,
        tabBodyBuilder: (t, primary, visible) {
          built.add(t.sessionId!);
          return Text('body ${t.sessionId}');
        },
        readoutBodyBuilder: (_) => const SizedBox(),
        fallbackBuilder: (_) => const SizedBox(),
        hideRight: true,
        onPaneResize: (_) {},
        onExpandPane: (_) {},
        onMoveTab: (_, __) {},
        onMoveReadout: (_, __) {},
        onActivateTab: (_, __) {},
        onActivateReadout: (_, __) {},
        onDismissTab: (_, __) {},
        onCloseReadout: (_) {},
      )]),
    );

void main() {
  group('image cache budget', () {
    test('desktop caps the cache', () {
      final cache = ImageCache();
      applyMemoryBudget(mobile: false, cache: cache);
      expect(cache.maximumSizeBytes, kDesktopImageCacheBytes);
      expect(cache.maximumSize, kDesktopImageCacheCount);
    });

    test('phones keep the defaults', () {
      final cache = ImageCache();
      final bytes = cache.maximumSizeBytes;
      applyMemoryBudget(mobile: true, cache: cache);
      expect(cache.maximumSizeBytes, bytes);
    });

    test('hiding the desktop window empties the cache', () {
      final cache = _CountingCache();
      trimMemoryForLifecycle(AppLifecycleState.resumed,
          mobile: false, cache: cache);
      expect(cache.clears, 0);
      trimMemoryForLifecycle(AppLifecycleState.hidden,
          mobile: false, cache: cache);
      expect(cache.clears, 1);
      trimMemoryForLifecycle(AppLifecycleState.hidden,
          mobile: true, cache: cache);
      expect(cache.clears, 1);
    });
  });

  testWidgets('restored tabs build only once they are shown', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final tabs = [_tab('a'), _tab('b'), _tab('c')];
    final built = <String>[];

    await tester.pumpWidget(_split(tabs, tabs[0].key, built));
    await tester.pump(const Duration(milliseconds: 400));
    expect(built.toSet(), {'a'});

    await tester.pumpWidget(_split(tabs, tabs[1].key, built));
    await tester.pump(const Duration(milliseconds: 400));
    expect(built.toSet(), {'a', 'b'});
    // Tab a stays mounted after it is left.
    expect(find.text('body a', skipOffstage: false), findsOneWidget);
    expect(find.text('body c', skipOffstage: false), findsNothing);
  });

  testWidgets('a tab left unseen for ten minutes lets go of its body',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 900);
    addTearDown(tester.view.reset);
    final lead = _tab('lead')..title = 'Lead';
    final tabs = [_tab('a'), _tab('b'), lead];
    final built = <String>[];

    for (final t in [tabs[0], lead, tabs[1]]) {
      await tester.pumpWidget(_split(tabs, t.key, built));
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('body a', skipOffstage: false), findsOneWidget);

    await tester.pump(const Duration(minutes: 9));
    expect(find.text('body a', skipOffstage: false), findsOneWidget);

    await tester.pump(const Duration(minutes: 2));
    await tester.pump();
    expect(find.text('body a', skipOffstage: false), findsNothing);
    // The Lead keeps its body, and the tab on screen stays.
    expect(find.text('body lead', skipOffstage: false), findsOneWidget);
    expect(find.text('body b'), findsOneWidget);

    // Shown again, it builds afresh.
    built.clear();
    await tester.pumpWidget(_split(tabs, tabs[0].key, built));
    await tester.pump(const Duration(milliseconds: 400));
    expect(built, contains('a'));
    expect(find.text('body a'), findsOneWidget);
  });
}

class _CountingCache extends ImageCache {
  int clears = 0;

  @override
  void clear() {
    clears++;
    super.clear();
  }
}
