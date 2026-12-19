import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/desk_prefs.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<void> desktop(WidgetTester t, Future<void> Function() body) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      await body();
    } finally {
      await DeskPrefs.instance.setWidth(ChatWidth.medium);
      await DeskPrefs.instance.setReduceMotion(false);
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets(
      'text width caps the chat column and follows the setting',
      (t) => desktop(t, () async {
            t.view.physicalSize = const Size(1600, 900);
            t.view.devicePixelRatio = 1;
            addTearDown(t.view.reset);
            const key = ValueKey('col');
            await t.pumpWidget(const Directionality(
              textDirection: TextDirection.ltr,
              child: ChatMeasure(child: SizedBox(key: key, height: 10)),
            ));
            expect(t.getSize(find.byKey(key)).width, ChatWidth.medium.measure);
            await DeskPrefs.instance.setWidth(ChatWidth.wide);
            await t.pump();
            expect(t.getSize(find.byKey(key)).width, ChatWidth.wide.measure);
            await DeskPrefs.instance.setWidth(ChatWidth.narrow);
            await t.pump();
            expect(t.getSize(find.byKey(key)).width, ChatWidth.narrow.measure);
            final p = await SharedPreferences.getInstance();
            expect(p.getString('desk_chat_width'), 'narrow');
          }));

  testWidgets(
      'reduce motion reaches the MediaQuery',
      (t) => desktop(t, () async {
            bool? seen;
            await t.pumpWidget(MediaQuery(
              data: const MediaQueryData(),
              child: DeskPrefsScope(
                child: Builder(builder: (context) {
                  seen = MediaQuery.disableAnimationsOf(context);
                  return const SizedBox();
                }),
              ),
            ));
            expect(seen, isFalse);
            await DeskPrefs.instance.setReduceMotion(true);
            await t.pump();
            expect(seen, isTrue);
          }));
}
