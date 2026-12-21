import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/dialog_widgets.dart' show trackPointer;
import 'package:snippet/menu_widgets.dart';
import 'package:snippet/theme.dart';

/// A menu whose anchor is somewhere else (a panel row reusing the composer's
/// model menu) opens beside the press that opened it, not at that anchor.
void main() {
  testWidgets('menu opens at the press when its anchor is elsewhere',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      trackPointer();
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final far = GlobalKey();
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Stack(children: [
            Positioned(
                left: 40,
                bottom: 40,
                child: SizedBox(key: far, width: 80, height: 30)),
            Positioned(
              right: 40,
              top: 300,
              child: Builder(
                builder: (c) => TextButton(
                  onPressed: () => showAppMenu<String>(
                    c,
                    anchor: far.currentContext!,
                    items: [
                      appMenuItem(value: 'a', icon: 'check', label: 'Pick me'),
                    ],
                  ),
                  child: const Text('Model'),
                ),
              ),
            ),
          ]),
        ),
      ));
      await t.tap(find.text('Model'));
      await t.pumpAndSettle();
      final item = t.getRect(find.text('Pick me'));
      final row = t.getRect(find.text('Model'));
      // Beside the row on the right, not down at the far anchor on the left.
      expect((item.center.dy - row.center.dy).abs(), lessThan(120));
      expect(item.left, greaterThan(700));
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('a menu opened from another menu item opens at its own anchor',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      trackPointer();
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 200, top: 100),
              child: Builder(
                builder: (c) => TextButton(
                  onPressed: () async {
                    final pick = await showAppMenu<String>(c,
                        anchor: c,
                        below: true,
                        items: [
                          appMenuItem(value: 'a', icon: 'search', label: 'Search'),
                          appMenuItem(value: 'b', icon: 'check', label: 'Second'),
                          appMenuItem(value: 'f', icon: 'list', label: 'Filter'),
                        ]);
                    if (pick == 'f' && c.mounted) {
                      await showAppMenu<String>(c,
                          anchor: c,
                          below: true,
                          items: [appMenuItem(value: 'x', label: 'All')]);
                    }
                  },
                  child: const Text('More'),
                ),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('More'));
      await t.pumpAndSettle();
      await t.tap(find.text('Filter'));
      await t.pumpAndSettle();
      final head = t.getRect(find.text('More'));
      final item = t.getRect(find.text('All'));
      // Right under the control, not down where the Filter item was.
      expect(item.top - head.bottom, lessThan(40));
      await t.tapAt(const Offset(5, 5));
      await t.pumpAndSettle();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
