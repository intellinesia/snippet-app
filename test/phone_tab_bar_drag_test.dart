import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit/chrome.dart';
import 'package:snippet/theme.dart';

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('dragging across the tab bar selects on release ($platform)',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      t.view.physicalSize = const Size(393, 852);
      t.view.devicePixelRatio = 1;
      final picked = <int>[];
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          bottomNavigationBar: MkTabBar(
            tabs: const [
              MkTab('Agents', 'users'),
              MkTab('Sessions', 'layers'),
              MkTab('Artifacts', 'archive'),
              MkTab('Tasks', 'list'),
            ],
            selected: 0,
            onSelect: picked.add,
            onCompose: () {},
          ),
        ),
      ));
      // Icon-only tabs: locate cells by their semantics labels.
      Finder tab(String label, int i) => find.byWidgetPredicate((w) =>
          w is Semantics && w.properties.label == '$label tab, $i of 4');
      final from = t.getCenter(tab('Agents', 1));
      final to = t.getCenter(tab('Artifacts', 3));
      final g = await t.startGesture(from);
      await g.moveBy(const Offset(20, 0));
      await t.pump();
      await g.moveTo(to);
      await t.pump();
      expect(picked, isEmpty, reason: 'selection waits for release');
      await g.up();
      await t.pumpAndSettle();
      expect(picked, [2]);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
