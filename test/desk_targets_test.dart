import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/desk/resize_band.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_window_bar.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

import 'support/agent_shell_harness.dart';
import 'support/hit_targets.dart';
import 'package:snippet/snippet_icons.dart';

// A pointer target on the desktop is at least 28 each way, however small its
// drawing is.

Future<void> _pump(WidgetTester t, Widget child) => t.pumpWidget(MaterialApp(
    theme: buildAppTheme(), home: Scaffold(body: Center(child: child))));

Matcher get _big => isA<Size>()
    .having((s) => s.width, 'width', greaterThanOrEqualTo(28))
    .having((s) => s.height, 'height', greaterThanOrEqualTo(28));

void main() {
  void desktop(String name, Future<void> Function(WidgetTester t) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.linux;
        await body(t);
        debugDefaultTargetPlatformOverride = null;
      });

  desktop('an icon button of any drawn size', (t) async {
    for (final size in [16.0, 20.0, 24.0, 26.0, 28.0, 38.0]) {
      await _pump(t, IconBtn('x', size: size, iconSize: 10, onTap: () {}));
      expect(hitReach(t, tapBox(t, find.byType(IconBtn))), _big,
          reason: '$size');
      expect(t.getSize(find.byType(IconBtn)).width, greaterThanOrEqualTo(size));
    }
  });

  desktop('hovered reaction and Add have separate desktop targets', (t) async {
    const groups = [
      ReactionGroup(name: 'check', count: 1, mine: true, actors: ['human:me']),
      ReactionGroup(
          name: 'eyes', count: 2, mine: false, actors: ['agent:rook']),
    ];
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    for (final mine in [false, true]) {
      await _pump(
          t,
          ReactionTuck(
            mine: mine,
            reactions: mine ? groups : groups.take(1).toList(),
            onReact: (_) {},
            child: const SizedBox(width: 360, height: 80),
          ));
      final add = find.byIcon(snippetGlyphs['smile-plus']!);
      final pill = find.byType(ReactionPill);
      expect(hitReach(t, tapBox(t, add)), Size.zero);
      await mouse.moveTo(t.getCenter(pill));
      await t.pumpAndSettle();
      final a = tapBox(t, add);
      final p = tapBox(t, pill);
      expect(hitReach(t, a), _big);
      expect(hitReach(t, p), _big);
      // Add sits on the inner side, away from the bubble's own edge.
      final (left, right) = mine ? (a, p) : (p, a);
      expect(left.localToGlobal(left.size.topRight(Offset.zero)).dx,
          lessThan(right.localToGlobal(Offset.zero).dx));
      await mouse.moveTo(Offset.zero);
      await t.pumpAndSettle();
    }
    await mouse.removePointer();
  });

  desktop('a quote', (t) async {
    await _pump(t, ReaderQuote(text: 'Sure', onTap: () {}));
    expect(hitReach(t, tapBox(t, find.byType(ReaderQuote))), _big);
  });

  desktop('the recipient chip and its clear button', (t) async {
    await _pump(
        t,
        DeskRecipientChip(
            leading: const SizedBox.square(dimension: 16),
            label: 'Duke',
            onTap: () {},
            onClear: () {}));
    expect(smallTargets(t), isEmpty);
    expect(hitReach(t, tapBox(t, find.text('Duke'))), _big);
    expect(hitReach(t, tapBox(t, find.byType(AppIcon))), _big);
  });

  desktop('the queue card', (t) async {
    await _pump(
        t,
        DeskQueueCard(entries: [
          for (final label in ['One', 'Two'])
            DeskQueueEntry(
                label: label, onSendNow: () {}, onEdit: () {}, onRemove: () {}),
        ], onLeave: () {}));
    expect(smallTargets(t), isEmpty);
    expect(hitReach(t, tapBox(t, find.text('Send now').first)), _big);
    expect(
        hitReach(t, tapBox(t, find.byTooltip('Remove queued message').first)),
        _big);
  });

  desktop('tabs, their close buttons and the overflow menu', (t) async {
    final client = DaemonClient('http://127.0.0.1:9', 't');
    final tabs = [
      for (var i = 0; i < 12; i++)
        ShellTab.session(
            client: client,
            instanceUrl: 'http://x',
            sessionId: 's$i',
            title: 'Session $i'),
    ];
    await _pump(
        t,
        SizedBox(
          width: 500,
          height: 40,
          child: MainTabsStrip(
            controller: ScrollController(),
            tabs: tabs,
            activeTab: tabs.first,
            statusForTab: (_) => null,
            canCloseTab: (_) => true,
            onActivateTab: (_) {},
            onCloseTab: (_) {},
            onNewSession: () {},
            chipKeyFor: (_) => GlobalKey(),
          ),
        ));
    await t.pumpAndSettle();
    expect(smallTargets(t), isEmpty);
    // Tabs that don't fit go under the arrow, which counts them.
    final more = find.byKey(const ValueKey('tab-strip-more'));
    expect(hitReach(t, tapBox(t, more)), _big);

    await t.tap(more);
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.text('Session 9').last));
    await t.pumpAndSettle();
    expect(smallTargets(t), isEmpty);
    await mouse.removePointer();
  });

  desktop(
      'a column edge pulls from anywhere in its band, and lets taps through',
      (t) async {
    for (final edge in [
      Alignment.centerLeft,
      Alignment.center,
      Alignment.centerRight
    ]) {
      var moved = 0.0;
      var taps = 0;
      await _pump(
          t,
          SizedBox(
            width: 200,
            height: 200,
            child: Stack(children: [
              Positioned.fill(
                  child: GestureDetector(
                      behavior: HitTestBehavior.opaque, onTap: () => taps++)),
              Positioned(
                left: 80,
                top: 0,
                bottom: 0,
                child: ResizeBand(edge: edge, onDrag: (dx) => moved += dx),
              ),
            ]),
          ));
      final band = t.getRect(find.byType(ResizeBand));
      expect(band.width, 28);
      for (var x = band.left + 0.5; x < band.right; x += 3) {
        moved = 0;
        await t.dragFrom(Offset(x, band.center.dy), const Offset(60, 0));
        expect(moved, greaterThan(0), reason: '$edge at ${x - band.left}');
      }
      await t.tapAt(edge == Alignment.centerRight
          ? band.centerLeft + const Offset(2, 0)
          : band.centerRight - const Offset(2, 0));
      expect(taps, 1);
    }
  });

  testWidgets('the shell, an agent chat and Settings', (t) async {
    final daemon = (await t.runAsync(FakeDaemon.start))!;
    await openAgentTab(t, daemon, 'snippet');
    expect(smallTargets(t), isEmpty);
    for (final tool in ['tasks', 'prs', 'artifacts', 'wakes', 'settings']) {
      await t.tap(find.byKey(ValueKey('desk-tool-$tool')));
      await settle(t);
      expect(smallTargets(t), isEmpty, reason: tool);
    }
    await closeShell(t);
    await t.runAsync(() => daemon.server.close(force: true));
  });
}
