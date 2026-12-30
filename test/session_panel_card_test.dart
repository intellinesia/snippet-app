import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/motion.dart';
import 'package:snippet/screens/session_rail.dart';
import 'package:snippet/theme.dart';

// The side panel's card lives in the window's overlay. Leaving its tab, or
// any rebuild that hides it, must not hide the overlay mid-build.

void main() {
  testWidgets('leaving the tab with the panel open hides it without an error',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final seam = DeskSeam.instance;
    seam.stage.value = (
      reader: const Rect.fromLTWH(0, 0, 800, 600),
      listShown: false,
      toolOpen: false,
    );
    seam.panel.value = const Rect.fromLTWH(500, 0, 300, 600);
    Widget app(bool shown) => MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: TabShown(
              shown: shown,
              child: const SessionPanelCard(child: Text('Panel')),
            ),
          ),
        );
    await t.pumpWidget(app(true));
    await t.pump();
    await t.pump();
    expect(find.text('Panel'), findsOneWidget);
    await t.pumpWidget(app(false));
    expect(t.takeException(), isNull);
    await t.pump();
    expect(find.text('Panel'), findsOneWidget); // in the card, not the overlay
    expect(find.byKey(const ValueKey('session-panel-card')), findsNothing);
    await t.pumpWidget(app(true));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('session-panel-card')), findsOneWidget);
    expect(t.takeException(), isNull);
    seam.stage.value = null;
    seam.panel.value = null;
    debugDefaultTargetPlatformOverride = null;
  });
}
