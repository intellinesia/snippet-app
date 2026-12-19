import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/agent_cluster.dart';
import 'package:snippet/chat/stage_bar.dart';
import 'package:snippet/chat/stage_header.dart';
import 'package:snippet/mobile_kit/chrome.dart';
import 'package:snippet/mobile_kit/index.dart';
import 'package:snippet/theme.dart';

/// Settings and its pages sit on the same rounded sheet as the tab roots
/// (Agents, Tasks, Artifacts) on the phone.
void main() {
  for (final plat in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final sheet in [true, false]) {
      testWidgets('compact page ${sheet ? 'on' : 'off'} the sheet (${plat.name})',
          (t) async {
        debugDefaultTargetPlatformOverride = plat;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        SharedPreferences.setMockInitialValues({});
        late bool onSheet;
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: MkPage(
            title: 'Settings',
            compact: true,
            sheet: sheet,
            // A pushed page (with a back) is always on the sheet.
            onBack: sheet ? () {} : null,
            slivers: [
              SliverToBoxAdapter(child: Builder(builder: (c) {
                onSheet = MkIndexSheet.on(c);
                return const Text('Profiles');
              })),
            ],
          ),
        ));
        await t.pump();
        expect(find.byType(MkIndexSheet), sheet ? findsOneWidget : findsNothing);
        expect(onSheet, sheet);
        // The sheet starts right under the header, like the tab roots.
        if (sheet) {
          final header = t.getRect(find.byType(MkCompactHeader));
          final s = t.getRect(find.byType(MkIndexSheet));
          expect(s.top, header.bottom);
        }
        debugDefaultTargetPlatformOverride = null;
      });
    }

    // Boss, 17 Dec: nested screens share the index header pattern.
    testWidgets('a pushed page takes the compact header (${plat.name})',
        (t) async {
      debugDefaultTargetPlatformOverride = plat;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: MkPage(
          title: 'Work',
          onBack: () {},
          slivers: const [SliverToBoxAdapter(child: Text('Inbox'))],
        ),
      ));
      await t.pump();
      expect(find.byType(MkCompactHeader), findsOneWidget);
      expect(find.text('Work'), findsOneWidget);
      // Current main places pushed pages on the index sheet automatically.
      expect(find.byType(MkIndexSheet), findsOneWidget);
      // Back and title share one row.
      final back = t.getRect(find.bySemanticsLabel('Back'));
      expect((back.center.dy - t.getRect(find.text('Work')).center.dy).abs(),
          lessThan(1));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a group header face has no plate (${plat.name})', (t) async {
      debugDefaultTargetPlatformOverride = plat;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: StageBar(
            members: const [StageMember('acra'), StageMember('snippet')],
            title: 'Harness Improvements',
            onBack: () {},
            onTap: () {},
          ),
        ),
      ));
      await t.pump();
      expect(find.byType(AgentCluster), findsOneWidget);
      final plated = find.descendant(
          of: find.byType(StageBar),
          matching: find.byWidgetPredicate((w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration as BoxDecoration).color == AppColors.surface2));
      expect(plated, findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
