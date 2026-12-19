import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  }
}
