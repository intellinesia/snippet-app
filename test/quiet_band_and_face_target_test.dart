import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit/chrome.dart';
import 'package:snippet/mobile_kit/index.dart';
import 'package:snippet/mobile_kit/tokens.dart';
import 'package:snippet/platform.dart' show kTapTarget;
import 'package:snippet/theme.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('tab bar is a solid docked band above the inset ($platform)',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      t.view.physicalSize = const Size(393, 852);
      t.view.devicePixelRatio = 1;
      t.view.padding = const FakeViewPadding(bottom: 24);
      addTearDown(t.view.reset);
      final body = GlobalKey();
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SizedBox.expand(key: body),
          bottomNavigationBar: MkTabBar(
            tabs: const [
              MkTab('Agents', 'users'),
              MkTab('Sessions', 'layers'),
              MkTab('Artifacts', 'archive'),
              MkTab('Tasks', 'list'),
            ],
            selected: 1,
            onSelect: (_) {},
            onCompose: () {},
            fab: false,
          ),
        ),
      ));
      final band = find.byKey(const ValueKey('tab-band'));
      final rect = t.getRect(band);
      expect(rect.height, MK.tabBand + 24);
      expect(rect.bottom, 852);
      expect(t.widget<ColoredBox>(band).color, AppColors.bg);
      // Docked, not floating: the body stops where the band starts.
      expect(t.getRect(find.byKey(body)).bottom, rect.top);
      expect(find.byType(BackdropFilter), findsNothing);
      final plate = t.getRect(find.byKey(const ValueKey('tab-indicator')));
      expect(plate.height, 40);
      Finder tab(String label, int i) => find.byWidgetPredicate((w) =>
          w is Semantics && w.properties.label == '$label tab, $i of 4');
      for (var i = 1; i <= 4; i++) {
        final cell = t.getSize(tab(['Agents', 'Sessions', 'Artifacts', 'Tasks'][i - 1], i));
        expect(cell.height, greaterThanOrEqualTo(48));
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('row face is its own tap target; the body opens the row',
      (t) async {
    var face = 0, row = 0;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: MkIndexRow(
          title: 'Scout',
          meta: 'now',
          leading: const SizedBox.square(dimension: 36),
          onLeadingTap: () => face++,
          onTap: () => row++,
        ),
      ),
    ));
    final target = find.byKey(const ValueKey('mk-row-leading'));
    expect(t.getSize(target), Size(kTapTarget, kTapTarget));
    // Same text rail as a row without a tappable face.
    expect(t.getTopLeft(find.text('Scout')).dx, 70);
    await t.tap(target);
    expect((face, row), (1, 0));
    await t.tap(find.text('Scout'));
    expect((face, row), (1, 1));
  });
}
