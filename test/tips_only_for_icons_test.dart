import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_tip.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

// A tip says what a control does when nothing on screen says it: an icon,
// or a name cut short. A control showing its words in full gets none.
void main() {
  Future<bool> tipShows(WidgetTester t, Widget child) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Material(
            child: Align(
                alignment: Alignment.topLeft,
                child: DeskTip(title: 'Add a task', state: 'C', child: child)))));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byType(DeskTip)));
    await t.pump(const Duration(milliseconds: 600));
    final shown = find.byKey(const ValueKey('desk-tip')).evaluate().isNotEmpty;
    await mouse.removePointer();
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
    return shown;
  }

  testWidgets('words in full: no tip', (t) async {
    expect(await tipShows(t, const Text('Add a task')), isFalse);
  });

  testWidgets('only an icon, or a count: the tip shows', (t) async {
    expect(await tipShows(t, const SizedBox(width: 30, height: 30, child: AppIcon('plus', size: 14))),
        isTrue);
    expect(await tipShows(t, const Text('12')), isTrue);
  });

  testWidgets('a name cut short: the tip shows it in full', (t) async {
    expect(
        await tipShows(
            t,
            const SizedBox(
                width: 40,
                child: Text('Add a task',
                    maxLines: 1, overflow: TextOverflow.ellipsis))),
        isTrue);
  });
}
