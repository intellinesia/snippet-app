import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/unread_divider.dart';
import 'package:snippet/theme.dart';

/// One quiet "New" divider in the feed; the way down floats above the
/// composer only while scrolled up.
void main() {
  for (final plat in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS
  ]) {
    testWidgets('new marker is one quiet divider (${plat.name})', (t) async {
      debugDefaultTargetPlatformOverride = plat;
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: const Scaffold(body: UnreadDivider(count: 3))));
      expect(find.text('New'), findsOneWidget);
      expect(find.textContaining('Jump'), findsNothing);
      expect(find.textContaining('new message'), findsNothing);
      expect(find.bySemanticsLabel('3 new messages'), findsOneWidget);
      expect(t.widget<Text>(find.text('New')).style!.color, AppColors.accent);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('jump button shows only when scrolled up (${plat.name})',
        (t) async {
      debugDefaultTargetPlatformOverride = plat;
      var taps = 0;
      Future<void> pump(bool visible) => t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: Center(
                  child: JumpToLatest(
                      visible: visible,
                      unread: true,
                      count: 3,
                      onTap: () => taps++)))));
      await pump(false);
      await t.pumpAndSettle();
      final button = find.byKey(const ValueKey('jump-to-latest'));
      if (plat == TargetPlatform.macOS) {
        expect(button, findsNothing);
      } else {
        expect(
            t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 0);
        await t.tap(button, warnIfMissed: false);
      }
      expect(taps, 0);
      await pump(true);
      await t.pumpAndSettle();
      if (plat == TargetPlatform.macOS) {
        expect(find.text('3 new'), findsOneWidget);
      } else {
        expect(
            t.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity, 1);
      }
      await t.tap(button);
      expect(taps, 1);
      if (plat != TargetPlatform.macOS) {
        expect(t.getSize(find.byKey(const ValueKey('jump-to-latest'))).height,
            greaterThanOrEqualTo(48));
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
