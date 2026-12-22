import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desktop_layout.dart';
import 'package:snippet/settings_form.dart';

void main() {
  testWidgets('a desktop switch shows its state by where the knob sits',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    Future<(double, double)> gaps(bool on) async {
      await t.pumpWidget(MaterialApp(
        home: Center(
          child: SettingsChromeScope(
              child: SettingsSwitch(value: on, onChanged: (_) {})),
        ),
      ));
      await t.pumpAndSettle();
      final track = t.getRect(find.byType(AnimatedContainer).last);
      final knob = t.getRect(find.byWidgetPredicate(
          (w) => w is SizedBox && w.width == 14 && w.height == 14));
      expect(knob.size, const Size.square(14));
      expect(knob.center.dy, track.center.dy);
      return (knob.left - track.left, track.right - knob.right);
    }

    final (offLeft, offRight) = await gaps(false);
    final (onLeft, onRight) = await gaps(true);
    expect(offLeft, lessThan(offRight));
    expect(onRight, offLeft);
    expect(onLeft, offRight);
    debugDefaultTargetPlatformOverride = null;
  });
}
