import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart' show MkFilterGroup, MkFilter;
import 'package:snippet/screens/wake_rows.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/wake_models.dart';

import 'support/wake_fakes.dart';

void main() {

  testWidgets('wake row gives the failure reason two lines', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    freezeWakeClock();
    final e = WakeEntry.every(
        WakeSchedule.fromJson({
          ...wakeJson(lastError: 'model provider returned 401 unauthorized'),
        }),
        now: nowSecs);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: WakePhoneRow(
            entry: e, ownerName: 'Mira', actions: const WakeRowActions(), now: wakeClock()),
      ),
    ));
    await tester.pump();
    final err = tester.widget<Text>(find.byKey(ValueKey('wake-status-${e.id}')));
    expect(err.maxLines, 2);
    expect(err.style?.color, AppColors.danger);
    final title = tester.widget<Text>(find.text('Default wake'));
    expect(title.maxLines, 2);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('filter group meets the 48dp Android target', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: MkFilterGroup<String>(
          options: const [MkFilter('a', 'All'), MkFilter('b', 'Working')],
          selected: 'a',
          onSelect: (_) {},
        ),
      ),
    ));
    await tester.pump();
    final seg = tester.getSize(find.byWidgetPredicate((w) =>
        w is Semantics &&
        w.properties.button == true &&
        (w.properties.label ?? '') == 'All'));
    expect(seg.height, greaterThanOrEqualTo(48));
    debugDefaultTargetPlatformOverride = null;
  });
}
