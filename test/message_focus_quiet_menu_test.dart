import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/chat/message_focus_overlay.dart';
import 'package:snippet/theme.dart';

const _menuKey = ValueKey('message-focus-menu');

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _phone(WidgetTester t) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  t.view.padding = const FakeViewPadding(top: 47 * 3, bottom: 34 * 3);
  addTearDown(t.view.reset);
}

Future<void> _open(
  WidgetTester t, {
  required Rect bubble,
  bool mine = false,
  List<String>? log,
}) async {
  final out = log ?? <String>[];
  await t.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => showMessageFocusOverlay(
              context,
              bubbleRect: bubble,
              bubbleBuilder: (_) => SizedBox(height: bubble.height),
              mine: mine,
              text: 'Held message',
              onReply: () => out.add('reply'),
              onReact: (e) => out.add('react:$e'),
              onInfo: () => out.add('info'),
              onTrack: () => out.add('track'),
              onUnsend: () => out.add('unsend'),
              quickReactions: const ['A', 'B', 'C', 'D', 'E'],
              moreReactions: const [('F', 'more')],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await t.tap(find.text('open'));
  await _settle(t);
}

// The platform override must be cleared inside the body, before invariants run.
void _phoneTest(String name, Future<void> Function(WidgetTester) body) =>
    testWidgets(name, (t) async {
      await _phone(t);
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  _phoneTest('one borderless surface2 menu, radius 16, 44 rows', (t) async {
    await _open(t, bubble: const Rect.fromLTWH(16, 200, 220, 60));

    expect(find.byType(QuietFocusMenu), findsOneWidget);
    final box = t.widget<Container>(find.byKey(_menuKey));
    final deco = box.decoration! as BoxDecoration;
    expect(deco.color, AppColors.surface2);
    expect(deco.border, isNull);
    expect(deco.boxShadow, isNull);
    expect(deco.borderRadius, BorderRadius.circular(16));

    for (final label in ['Reply', 'Copy', 'Message info', 'Track', 'Unsend']) {
      final row = find.ancestor(
          of: find.text(label), matching: find.byType(InkWell)).first;
      expect(t.getSize(row).height, 44, reason: label);
    }
    // Reactions sit as the first row of the same menu, 44 tall.
    final menu = t.getRect(find.byKey(_menuKey));
    final react = t.getRect(find.ancestor(
        of: find.text('A'), matching: find.byType(InkResponse)).first);
    expect(react.height, 44);
    expect(react.top, menu.top + 6);
    expect(find.bySemanticsLabel('More reactions'), findsOneWidget);

    // Dropped below the bubble, aligned to its leading edge.
    expect(menu.top, 200 + 60 + 8);
    expect(menu.left, 16);
  });

  _phoneTest('mine aligns the menu to the bubble trailing edge', (t) async {
    await _open(t, bubble: const Rect.fromLTWH(134, 200, 240, 60), mine: true);
    expect(t.getRect(find.byKey(_menuKey)).right, 374);
  });

  _phoneTest('clamps inside the safe area near the bottom and top',
      (t) async {
    await _open(t, bubble: const Rect.fromLTWH(16, 760, 220, 50));
    var menu = t.getRect(find.byKey(_menuKey));
    expect(menu.bottom, lessThanOrEqualTo(844 - 34 - 12));
    expect(menu.top, greaterThanOrEqualTo(47 + 12));
    await t.tapAt(const Offset(380, 50));
    await _settle(t);

    await _open(t, bubble: const Rect.fromLTWH(16, 10, 220, 50));
    menu = t.getRect(find.byKey(_menuKey));
    expect(menu.top, greaterThanOrEqualTo(47 + 12));
    expect(menu.bottom, lessThanOrEqualTo(844 - 34 - 12));
  });

  _phoneTest('actions and reactions still fire', (t) async {
    final log = <String>[];
    const bubble = Rect.fromLTWH(16, 200, 220, 60);
    for (final label in ['Reply', 'Message info', 'Track', 'Unsend']) {
      await _open(t, bubble: bubble, log: log);
      await t.tap(find.text(label));
      await _settle(t);
      expect(find.byType(QuietFocusMenu), findsNothing);
    }
    await _open(t, bubble: bubble, log: log);
    await t.tap(find.text('C'));
    await _settle(t);
    expect(log, ['reply', 'info', 'track', 'unsend', 'react:C']);
  });
}
