import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/mobile_kit/chrome.dart';
import 'package:snippet/mobile_kit/controls.dart';
import 'package:snippet/mobile_kit/index.dart';
import 'package:snippet/mobile_kit/lists.dart';
import 'package:snippet/mobile_kit/tokens.dart';
import 'package:snippet/theme.dart';

/// Pushed phone pages wear the Settings header: the title beside the back
/// arrow, the add action at the top right, content on the rounded sheet.
/// Grouped rows on that sheet keep their tiles.
void main() {
  for (final plat in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('pushed page title sits in the header (${plat.name})',
        (t) async {
      debugDefaultTargetPlatformOverride = plat;
      SharedPreferences.setMockInitialValues({});
      late Color tile;
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: MkPage(
          title: 'Pull requests',
          onBack: () {},
          actions: [MkAction('plus', 'New thing', () {})],
          slivers: [
            SliverToBoxAdapter(child: Builder(builder: (c) {
              tile = mkTileFill(c);
              return const MkGroup(children: [Text('Row')]);
            })),
          ],
        ),
      ));
      await t.pump();
      // One title, inside the compact header, no large title below it.
      final header = find.byType(MkCompactHeader);
      expect(header, findsOneWidget);
      expect(find.text('Pull requests'), findsOneWidget);
      expect(
          find.descendant(of: header, matching: find.text('Pull requests')),
          findsOneWidget);
      // The add action is in the header, at its right end.
      final add = find.bySemanticsLabel('New thing');
      expect(add, findsOneWidget);
      expect(t.getRect(add).right,
          greaterThan(t.getRect(header).right - 72));
      // On the sheet, tiles step up so they still show.
      expect(find.byType(MkIndexSheet), findsOneWidget);
      expect(tile, AppColors.surface2);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('tiles off the sheet stay surface1', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    late Color tile;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Builder(builder: (c) {
        tile = mkTileFill(c);
        return const SizedBox();
      }),
    ));
    expect(tile, AppColors.surface1);
    debugDefaultTargetPlatformOverride = null;
  });
}
