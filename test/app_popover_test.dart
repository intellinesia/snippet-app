import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/name_value_line.dart' show FitText;
import 'package:snippet/app_popover.dart';
import 'package:snippet/widgets.dart';

void main() {
  testWidgets('popover search filters rows and keyboard picks one',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    String? picked;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Center(
          child: TextButton(
            onPressed: () async => picked = await showAppMenu<String>(c,
                anchor: c,
                items: [
                  for (final n in 'a b c d e f g h'.split(' '))
                    appMenuItem<String>(value: n, label: 'Item $n'),
                ]),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await t.enterText(find.byType(TextField), 'item f');
    await t.pump();
    expect(find.text('Item a'), findsNothing);
    expect(find.text('Item f'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(picked, 'f');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('arrow keys move and wrap without search', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    String? picked;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => TextButton(
          onPressed: () async => picked = await showAppMenu<String>(c,
              anchor: c, items: [
            appMenuItem<String>(value: 'x', label: 'X'),
            appMenuItem<String>(value: 'y', label: 'Y'),
          ]),
          child: const Text('open'),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(picked, 'y');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a long menu opens at its choice, with every label in line',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    t.view.physicalSize = const Size(1000, 420);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    String? picked;
    await t.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topLeft,
        child: Builder(
          builder: (c) => TextButton(
            onPressed: () async => picked = await showAppMenu<String>(c,
                anchor: c,
                below: true,
                items: [
                  for (var i = 0; i < 30; i++)
                    appMenuItem<String>(
                        value: '$i', label: 'Item $i', selected: i == 24),
                ]),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    final menu = t.getRect(find.byType(AppPopoverSurface));
    final choice = t.getRect(find.text('Item 24'));
    expect(menu.contains(choice.center), isTrue);
    expect(menu.bottom, lessThanOrEqualTo(420));
    expect(t.getTopLeft(find.text('Item 23')).dx, choice.left);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(picked, '25');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('a desktop dropdown is compact, with one text edge and the tick last',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (c) => Center(
          child: TextButton(
            onPressed: () => showAppMenu<String>(c, anchor: c, items: [
              appMenuItem<String>(value: 'a', label: 'Plain', icon: 'trash'),
              appMenuItem<String>(
                  value: 'b',
                  label: 'Chosen',
                  detail: 'Working',
                  selected: true),
            ]),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    final menu = t.getRect(find.byType(AppPopoverSurface));
    // It fits its rows: no wider than they need, never under the floor.
    expect(menu.width, inInclusiveRange(kMenuMinWidth, 200));
    // One row has an icon, so both labels start after its column.
    expect(t.getTopLeft(find.text('Plain')).dx - menu.left, 41);
    expect(t.getTopLeft(find.text('Chosen')).dx - menu.left, 41);
    final tick = find.byWidgetPredicate((w) => w is AppIcon && w.name == 'check');
    expect(t.getRect(tick).left,
        greaterThan(t.getRect(find.byWidgetPredicate(
                (w) => w is FitText && w.text == 'Working'))
            .right));
    expect(menu.right - t.getRect(tick).right, 16);
    debugDefaultTargetPlatformOverride = null;
  });
}
