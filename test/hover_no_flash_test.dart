import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/desk/desk_list.dart' show DeskFilterChip;
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/desk_status_row.dart' show DeskFoldHeading;
import 'package:snippet/desk/panels/panel_parts.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/fill_decoration.dart';
import 'package:snippet/mobile_kit/controls.dart' show MkSegments;
import 'package:snippet/theme.dart';

// Hover, press and selection fade a fill from one colour to another. On a
// Mac the hover is a see-through wash; mixed straight from a solid fill it
// passed through a pale half-opaque plate for a few frames: a white flash in
// dark, a grey one in light. Every frame must lie between the two ends.

const _shot = ValueKey('shot');

double _lum(Color c) => 0.299 * c.r + 0.587 * c.g + 0.114 * c.b;

Color _over(Color top, Color ground) => Color.alphaBlend(top, ground);

Future<ByteData> _grab(WidgetTester t) async {
  late ByteData d;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final img = await b.toImage(pixelRatio: 1);
    d = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  });
  return d;
}

int _px(ByteData d, int width, Offset p) {
  final i = (p.dy.round() * width + p.dx.round()) * 4;
  return (d.getUint8(i) * 299 +
          d.getUint8(i + 1) * 587 +
          d.getUint8(i + 2) * 114) ~/
      1000;
}

/// Hovers [build]'s widget, samples a spot in its fill each frame on the
/// way in and out, and checks no frame is brighter or darker than both ends.
Future<void> _noFlash(WidgetTester t, Widget Function() build,
    {required bool light, required String name, double inset = 4}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
  SharedPreferences.setMockInitialValues({});
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(400, 200);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: RepaintBoundary(
      key: _shot,
      child: Material(
        color: AppColors.pageCanvas,
        child: Center(
            child: KeyedSubtree(key: const ValueKey('w'), child: build())),
      ),
    ),
  ));
  await t.pump(const Duration(seconds: 1));
  final r = t.getRect(find.byKey(const ValueKey('w')));
  final spot = Offset(r.left + inset, r.center.dy);
  final g = await t.createGesture(kind: PointerDeviceKind.mouse);
  await g.addPointer(location: const Offset(4, 4));
  addTearDown(g.removePointer);
  await t.pump();
  Future<List<int>> run(Offset to) async {
    await g.moveTo(to);
    return [
      for (var i = 0; i < 14; i++)
        await (() async {
          await t.pump(const Duration(milliseconds: 16));
          return _px(await _grab(t), 400, spot);
        })(),
    ];
  }

  final rest = _px(await _grab(t), 400, spot);
  final inward = await run(spot + const Offset(2, 0));
  final lit = inward.last;
  final outward = await run(const Offset(4, 4));
  expect(lit, isNot(rest), reason: '$name shows a hover');
  final lo = rest < lit ? rest : lit, hi = rest < lit ? lit : rest;
  for (final v in [...inward, ...outward]) {
    expect(v, inInclusiveRange(lo - 1, hi + 1),
        reason: '$name ${light ? 'light' : 'dark'} flashes: '
            'rest $rest, hover $lit, frames in $inward, out $outward');
  }
  await t.pumpWidget(const SizedBox());
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  test('a fill fades only through shades between its two ends', () {
    const grounds = [Color(0xFF111214), Color(0xFFF4F4F5)];
    const pairs = [
      // A solid panel to the Mac's white wash, and to its dark one.
      (Color(0xFF1B1C1E), Color(0x12FFFFFF)),
      (Color(0xFFFCFCFC), Color(0x0D000000)),
      // A clear fill of another colour to a solid one.
      (Color(0x00FFFFFF), Color(0xFF2A2B2E)),
      (Color(0x00000000), Color(0xFFE2E2E4)),
    ];
    for (final ground in grounds) {
      for (final (a, b) in pairs) {
        final ends = [_lum(_over(a, ground)), _lum(_over(b, ground))]..sort();
        for (var i = 0; i <= 20; i++) {
          final c = lerpFill(a, b, i / 20)!;
          final l = _lum(_over(c, ground));
          expect(l, inInclusiveRange(ends[0] - 0.004, ends[1] + 0.004),
              reason: 'from $a to $b over $ground at ${i / 20}');
        }
      }
    }
    expect(lerpFill(null, null, 0.5), isNull);
    expect(
        lerpFill(null, const Color(0x80FFFFFF), 0.5)!.a, closeTo(0.25, 0.01));
  });

  for (final light in [false, true]) {
    testWidgets(
        'side panel rows hover without a flash (${light ? 'light' : 'dark'})',
        (t) => _noFlash(
            t,
            () => SizedBox(
                width: 300,
                child: ColoredBox(
                  color: AppColors.surface1,
                  child: DeskPanelRow(
                      icon: 'terminal',
                      label: 'Terminal',
                      chevron: true,
                      onTap: () {}),
                )),
            light: light,
            name: 'panel row'));

    testWidgets(
        'pills hover without a flash (${light ? 'light' : 'dark'})',
        (t) => _noFlash(
            t,
            () => DeskFilterChip(
                label: 'Cancelled', selected: false, onTap: () {}),
            light: light,
            name: 'pill'));

    testWidgets(
        'group headings hover without a flash (${light ? 'light' : 'dark'})',
        (t) => _noFlash(
            t,
            () => DeskFoldHeading(
                label: 'Blocked', count: '3', open: true, onTap: () {}),
            light: light,
            inset: 6,
            name: 'heading'));

    testWidgets(
        'a row that becomes selected fades without a flash, and its fill is '
        'drawn once (${light ? 'light' : 'dark'})', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      SharedPreferences.setMockInitialValues({});
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(400, 200);
      addTearDown(t.view.reset);
      Widget at(Color fill, {Color? edge, bool plain = false}) => MaterialApp(
            theme: buildAppTheme(),
            home: RepaintBoundary(
              key: _shot,
              child: Material(
                color: AppColors.pageCanvas,
                child: Center(
                  child: SizedBox(
                      width: 200,
                      height: 40,
                      child: plain
                          ? ColoredBox(color: fill)
                          : DeskRaised(fill: fill, edge: edge)),
                ),
              ),
            ),
          );
      final spot = const Offset(200, 100);
      await t.pumpWidget(at(Desk.hoverFill.fade(0)));
      await t.pump(const Duration(seconds: 1));
      final rest = _px(await _grab(t), 400, spot);
      await t.pumpWidget(at(Desk.hoverFill));
      await t.pump(const Duration(seconds: 1));
      final hover = _px(await _grab(t), 400, spot);
      // The hover wash once over the page, not twice.
      await t.pumpWidget(at(Desk.hoverFill, plain: true));
      await t.pump();
      final once = _px(await _grab(t), 400, spot);
      expect(hover, closeTo(once, 1));
      await t.pumpWidget(at(Desk.hoverFill));
      await t.pump(const Duration(seconds: 1));
      // Selecting: from the wash to the solid selected fill and its edge.
      final frames = <int>[];
      await t.pumpWidget(at(Desk.rowSelected, edge: Desk.rowSelectedEdge));
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 16));
        frames.add(_px(await _grab(t), 400, spot));
      }
      final lo = [hover, frames.last, rest].reduce((a, b) => a < b ? a : b);
      final hi = [hover, frames.last, rest].reduce((a, b) => a > b ? a : b);
      for (final v in frames) {
        expect(v, inInclusiveRange(lo - 1, hi + 1),
            reason: 'rest $rest hover $hover frames $frames');
      }
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  for (final light in [false, true]) {
    testWidgets(
        'phone: a tapped segment fades in without a grey flash '
        '(${light ? 'light' : 'dark'})', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      SharedPreferences.setMockInitialValues({});
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(400, 200);
      addTearDown(t.view.reset);
      Widget at(String pick) => MaterialApp(
            theme: buildAppTheme(),
            home: RepaintBoundary(
              key: _shot,
              child: Material(
                color: AppColors.pageCanvas,
                child: Center(
                  child: MkSegments<String>(
                      items: const [('a', 'Open', null), ('b', 'Done', null)],
                      selected: pick,
                      onSelect: (_) {}),
                ),
              ),
            ),
          );
      await t.pumpWidget(at('a'));
      await t.pump(const Duration(seconds: 1));
      final r = t.getRect(find.text('Done'));
      final spot = Offset(r.left - 6, r.center.dy);
      final rest = _px(await _grab(t), 400, spot);
      await t.pumpWidget(at('b'));
      final frames = <int>[];
      for (var i = 0; i < 14; i++) {
        await t.pump(const Duration(milliseconds: 16));
        frames.add(_px(await _grab(t), 400, spot));
      }
      final on = frames.last;
      expect(on, isNot(rest));
      final lo = rest < on ? rest : on, hi = rest < on ? on : rest;
      for (final v in frames) {
        expect(v, inInclusiveRange(lo - 1, hi + 1),
            reason: 'rest $rest, on $on, frames $frames');
      }
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
