import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/desk/desk_button.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/reader/reader_header.dart';
import 'package:snippet/desk/settings/desk_settings.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/theme.dart';

// A row or button under the pointer keeps its text readable, on the Mac's
// glass (see-through washes) and on solid desktops, in dark and light.

double _ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

Future<void> _hover(WidgetTester t, Finder f) async {
  final g = await t.createGesture(kind: PointerDeviceKind.mouse);
  await g.addPointer(location: Offset.zero);
  addTearDown(g.removePointer);
  await g.moveTo(t.getCenter(f));
  await t.pumpAndSettle();
}

/// Fails when anything paints a large, nearly opaque white plate (dark) or
/// black plate (light): a see-through wash that lost its see-through.
void _noSolidWash(WidgetTester t) {
  final light = Desk.light;
  for (final e in find.byType(DecoratedBox).evaluate()) {
    final d = (e.widget as DecoratedBox).decoration;
    if (d is! BoxDecoration || d.color == null) continue;
    final c = d.color!;
    final washInk = light
        ? c.r < 0.1 && c.g < 0.1 && c.b < 0.1
        : c.r > 0.9 && c.g > 0.9 && c.b > 0.9;
    final box = e.renderObject;
    final big = box is RenderBox && box.hasSize && box.size.width > 120;
    expect(washInk && big && c.a > 0.5, isFalse,
        reason: 'a wash painted solid: $c');
  }
}

void main() {
  for (final platform in [TargetPlatform.macOS, TargetPlatform.linux]) {
    for (final id in ['quiet', 'quiet-light']) {
      testWidgets('$id on ${platform.name}: a hovered settings row stays readable',
          (t) async {
        debugDefaultTargetPlatformOverride = platform;
        SharedPreferences.setMockInitialValues({});
        await t.runAsync(() => ThemeManager.instance.setName(id));
        final model = DeskSettings(onClose: () {}, onWakes: () {});
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            backgroundColor: AppColors.windowChrome,
            body: SizedBox(width: 300, child: DeskSettingsList(model: model)),
          ),
        ));
        await t.pumpAndSettle();
        final rows = find.byWidgetPredicate((w) =>
            w.key is ValueKey &&
            '${(w.key as ValueKey).value}'.startsWith('settings-row-'));
        // A row that is not the open page.
        final row = rows.evaluate().map((e) => e.widget.key!).firstWhere(
            (k) => k != ValueKey('settings-row-${model.page.name}'));
        await _hover(t, find.byKey(row));
        final raised = t.widget<DeskRaised>(find.descendant(
            of: find.byKey(row), matching: find.byType(DeskRaised)));
        final painted = Color.alphaBlend(raised.fill, AppColors.windowChrome);
        if (platform == TargetPlatform.macOS) {
          expect(raised.fill.a, lessThan(1.0),
              reason: 'on the glass, hover is a wash, not a solid plate');
        }
        expect(_ratio(Desk.listText, painted), greaterThanOrEqualTo(4.5));
        _noSolidWash(t);
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('$id on ${platform.name}: a hovered button stays readable',
          (t) async {
        debugDefaultTargetPlatformOverride = platform;
        SharedPreferences.setMockInitialValues({});
        await t.runAsync(() => ThemeManager.instance.setName(id));
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            backgroundColor: AppColors.surface1,
            body: Center(child: DeskButton('Manage', onTap: () {})),
          ),
        ));
        final p = t.widget<ReaderPressable>(find.byType(ReaderPressable));
        final under = AppColors.surface1;
        final rest = Color.alphaBlend(p.fill!, under);
        final hover = Color.alphaBlend(p.hoverFill!, under);
        expect(_ratio(AppColors.fg1, rest), greaterThanOrEqualTo(4.5));
        expect(_ratio(AppColors.fg1, hover), greaterThanOrEqualTo(4.5));
        expect(p.hoverFill!.a, lessThanOrEqualTo(p.fill!.a));
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });

      testWidgets('$id on ${platform.name}: the update cards on a task stay readable',
          (t) async {
        debugDefaultTargetPlatformOverride = platform;
        SharedPreferences.setMockInitialValues({});
        await t.runAsync(() => ThemeManager.instance.setName(id));
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            backgroundColor: AppColors.surface1,
            body: SizedBox(
              width: 700,
              child: Column(children: [
                for (var i = 0; i < 3; i++)
                  FoldCard(
                    folds: true,
                    tonal: true,
                    text: 'Narration batch is complete and transcribed $i',
                    time: '5:01 pm',
                    more: true,
                    body: (_) => const Text('More'),
                  ),
              ]),
            ),
          ),
        ));
        await t.pumpAndSettle();
        _noSolidWash(t);
        await _hover(t, find.textContaining('transcribed 1'));
        _noSolidWash(t);
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
