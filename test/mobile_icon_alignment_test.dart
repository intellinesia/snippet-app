import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/chat/run_head.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

List<String> _badSideBearings(String path) {
  final b = ByteData.sublistView(File(path).readAsBytesSync());
  final tables = <String, int>{};
  for (var i = 0; i < b.getUint16(4); i++) {
    final at = 12 + i * 16;
    tables[String.fromCharCodes(
        [for (var j = 0; j < 4; j++) b.getUint8(at + j)])] = b.getUint32(at + 8);
  }
  final glyf = tables['glyf']!, loca = tables['loca']!;
  final hmtx = tables['hmtx']!, head = tables['head']!;
  final longLoca = b.getInt16(head + 50) == 1;
  final glyphCount = b.getUint16(tables['maxp']! + 4);
  final metricCount = b.getUint16(tables['hhea']! + 34);
  int locaAt(int i) => longLoca
      ? b.getUint32(loca + i * 4)
      : b.getUint16(loca + i * 2) * 2;
  int lsbAt(int i) => i < metricCount
      ? b.getInt16(hmtx + i * 4 + 2)
      : b.getInt16(hmtx + metricCount * 4 + (i - metricCount) * 2);
  final bad = <String>[];
  for (var i = 0; i < glyphCount; i++) {
    final start = locaAt(i), end = locaAt(i + 1);
    if (start == end) continue;
    final xMin = b.getInt16(glyf + start + 2);
    if (lsbAt(i) != xMin) bad.add('$i:xMin=$xMin,lsb=${lsbAt(i)}');
  }
  return bad;
}

/// Glyph ink centres, in font units from the em's centre, for every glyph.
List<(int, int)> _inkCentres(String path) {
  final b = ByteData.sublistView(File(path).readAsBytesSync());
  final tables = <String, int>{};
  for (var i = 0; i < b.getUint16(4); i++) {
    final at = 12 + i * 16;
    tables[String.fromCharCodes(
        [for (var j = 0; j < 4; j++) b.getUint8(at + j)])] = b.getUint32(at + 8);
  }
  final glyf = tables['glyf']!, loca = tables['loca']!, head = tables['head']!;
  final upm = b.getUint16(head + 18);
  final ascent = b.getInt16(tables['hhea']! + 4);
  final descent = b.getInt16(tables['hhea']! + 6);
  final longLoca = b.getInt16(head + 50) == 1;
  final glyphCount = b.getUint16(tables['maxp']! + 4);
  int locaAt(int i) => longLoca
      ? b.getUint32(loca + i * 4)
      : b.getUint16(loca + i * 2) * 2;
  final out = <(int, int)>[];
  for (var i = 0; i < glyphCount; i++) {
    final start = locaAt(i), end = locaAt(i + 1);
    if (start == end) continue;
    final x0 = b.getInt16(glyf + start + 2), y0 = b.getInt16(glyf + start + 4);
    final x1 = b.getInt16(glyf + start + 6), y1 = b.getInt16(glyf + start + 8);
    out.add((((x0 + x1) / 2 - upm / 2).round(),
        ((y0 + y1) / 2 - (ascent + descent) / 2).round()));
  }
  return out;
}

Future<void> _phone(WidgetTester tester, Widget child) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: child),
  ));
  await tester.pump();
  // The layout under test is already built; clear the global before the
  // binding's post-test invariant check even when an expectation fails.
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('icon font side bearings preserve centred glyph ink', () {
    for (final font in ['assets/fonts/SnippetIcons.ttf']) {
      expect(_badSideBearings(font), isEmpty, reason: font);
    }
  });

  test('every icon glyph has its ink centred on the em', () {
    final centres = _inkCentres('assets/fonts/SnippetIcons.ttf');
    expect(centres, isNotEmpty);
    // 10 units is 0.2 px at 20 pt. Only the two right-pointing triangles
    // (play, send) carry an optical shift, and only sideways.
    expect(centres.where((c) => c.$2.abs() > 10), isEmpty);
    expect(centres.where((c) => c.$1.abs() > 10).length, lessThanOrEqualTo(2));
    expect(centres.where((c) => c.$1.abs() > 30), isEmpty);
  });

  testWidgets('AppIcon stays centred when a wider leading slot constrains it',
      (tester) async {
    await _phone(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          key: const ValueKey('wide-slot'),
          width: 40,
          child: AppIcon('check', size: 20),
        ),
      ),
    );
    final slot = tester.getRect(find.byKey(const ValueKey('wide-slot')));
    // 'check' draws from the SnippetIcons font, still centred.
    final glyph = tester.getRect(find.byType(Icon));
    expect(glyph.center.dx, closeTo(slot.center.dx, 0.01));
  });

  testWidgets('state marks reserve one centred square slot in every state',
      (tester) async {
    const states = [
      ('working', MkState.working),
      ('done', MkState.done),
      ('failed', MkState.failed),
      ('open', MkState.open),
      ('needs-you', MkState.needsYou),
    ];
    await _phone(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (name, state) in states)
              MkStateMark(state, key: ValueKey('mark-$name'), size: 22),
          ],
        ),
      ),
    );
    final centres = <double>[];
    for (final (name, _) in states) {
      final rect = tester.getRect(find.byKey(ValueKey('mark-$name')));
      expect(rect.size, const Size(22, 22), reason: '$name slot');
      centres.add(rect.center.dx);
    }
    for (final centre in centres.skip(1)) {
      expect(centre, closeTo(centres.first, 0.01));
    }
  });

  testWidgets('bare and tinted group-row icons share one leading geometry',
      (tester) async {
    await _phone(
      tester,
      SizedBox(
        width: 360,
        child: Column(children: const [
          MkGroupRow(
              key: ValueKey('tiled-row'), label: 'Tiled row', icon: 'check'),
          MkGroupRow(
              key: ValueKey('bare-row'),
              label: 'Bare row',
              icon: 'check',
              bareIcon: true),
        ]),
      ),
    );
    Rect iconRect(String row) => tester.getRect(find.descendant(
        of: find.byKey(ValueKey(row)), matching: find.byType(Icon)));
    Rect labelRect(String row, String label) => tester.getRect(find.descendant(
        of: find.byKey(ValueKey(row)), matching: find.text(label)));

    expect(iconRect('bare-row').center.dx,
        closeTo(iconRect('tiled-row').center.dx, 0.01));
    expect(labelRect('bare-row', 'Bare row').left,
        closeTo(labelRect('tiled-row', 'Tiled row').left, 0.01));
  });

  testWidgets('phone menu icons start on the sheet edge like the title',
      (tester) async {
    final item = appMenuItem<String>(
      value: 'open',
      label: 'Open thread',
      icon: 'external-link',
    );
    await _phone(
      tester,
      Align(alignment: Alignment.topLeft, child: item.child!),
    );
    // Icons start on the sheet's one 24 edge, where the title and group
    // labels start, and the label sits at x64.
    expect(tester.getTopLeft(find.byType(AppIcon)).dx, closeTo(24, 0.01));
    expect(tester.getTopLeft(find.text('Open thread')).dx, closeTo(64, 0.01));
  });

  testWidgets('phone menu rows do not invent icons for plain actions',
      (tester) async {
    final item = appMenuItem<String>(value: 'copy', label: 'Copy text');
    await _phone(
      tester,
      Align(alignment: Alignment.topLeft, child: item.child!),
    );
    expect(find.byType(AppIcon), findsNothing);
    expect(tester.getTopLeft(find.text('Copy text')).dx, closeTo(24, 0.01));
  });

  testWidgets('receipt sending and tick states use one fixed trailing slot',
      (tester) async {
    await _phone(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            ReceiptTicks(key: ValueKey('sending'), delivered: false, sending: true),
            ReceiptTicks(key: ValueKey('sent'), delivered: false),
            ReceiptTicks(key: ValueKey('delivered'), delivered: true),
          ],
        ),
      ),
    );
    for (final key in ['sending', 'sent', 'delivered']) {
      expect(tester.getSize(find.byKey(ValueKey(key))), const Size(14, 14),
          reason: '$key slot');
    }
  });
}
