import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/highlight.dart';
import 'package:snippet/theme.dart';

double _ratio(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final id in ['quiet', 'quiet-light']) {
    test('$id code colours clear 4.5:1 on the code surfaces', () async {
      SharedPreferences.setMockInitialValues({});
      await ThemeManager.instance.setName(id);
      addTearDown(() => ThemeManager.instance.setName('quiet'));
      for (final e in resolveHighlightTheme().entries) {
        final c = e.value.color;
        if (c == null) continue;
        for (final bg in [AppColors.surface1, AppColors.surface2]) {
          expect(_ratio(c, bg), greaterThanOrEqualTo(4.5), reason: e.key);
        }
      }
    });
  }
}
