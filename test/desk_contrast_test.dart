import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/chat_card.dart';
import 'package:snippet/chat/inline_refs.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/desk/desk_button.dart';
import 'package:snippet/theme.dart';

void main() {
  for (final name in ['quiet', 'quiet-light']) {
    testWidgets('desktop card and disabled labels meet AA in $name', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues({});
      await ThemeManager.instance.init();
      await ThemeManager.instance.setName(name);
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: Column(children: [
            const DeskCardButton('Approve', primary: true, onTap: null),
            const DeskCardButton('Deny', onTap: null),
            const DeskButton('Review', primary: true, onTap: null),
            const ChatCardResolved(
                title: 'Resolved', subtitle: 'Complete', approved: true),
            InlineRefChip(
                ref: const InlineRef(InlineRefKind.task, 't', 'task:t'),
                label: 'Missing',
                info: const RefInfo.missing(),
                textStyle: TextStyle(color: AppColors.fg1)),
          ]))));
      void check(String label, Color fill) {
        final f = find.text(label);
        final text = t.widget<Text>(f);
        final ink = text.style!.color!;
        for (final o in t.widgetList<Opacity>(
            find.ancestor(of: f, matching: find.byType(Opacity)))) {
          expect(o.opacity, 1, reason: label);
        }
        final a = ink.computeLuminance(), b = fill.computeLuminance();
        expect((max(a, b) + .05) / (min(a, b) + .05), greaterThanOrEqualTo(4.5),
            reason: label);
      }

      for (final label in ['Approve', 'Deny', 'Review']) {
        check(label, AppColors.surface3);
      }
      check('Complete', AppColors.surface2);
      for (final fill in [
        AppColors.surface1,
        AppColors.surface2,
        AppColors.bg
      ]) {
        check(' · unavailable',
            Color.alphaBlend(AppColors.fg1.withValues(alpha: .05), fill));
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
