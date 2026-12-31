import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/theme.dart';

// A small face beside words sits in the middle of its box by what shows of
// it; larger faces keep their place.
void main() {
  Future<Offset?> lift(WidgetTester t, String character, double size) async {
    SharedPreferences.setMockInitialValues({});
    rememberAgentCharacters([('who', character)]);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Center(child: AgentMochi('who', size: size, tile: false))));
    for (var i = 0; i < 4; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
      await t.pump(const Duration(milliseconds: 100));
    }
    final moved = find.descendant(
        of: find.byType(AgentMochi), matching: find.byType(Transform));
    for (final e in moved.evaluate()) {
      final w = e.widget as Transform;
      final o = w.transform.getTranslation();
      if (o.x == 0 && o.y < 0) return Offset(0, o.y);
    }
    return null;
  }

  testWidgets('a dome rises more than a round face, and a large face stays',
      (t) async {
    final dome = await lift(t, '19', 14);
    final orb = await lift(t, '01', 14);
    final ghost = await lift(t, '14', 14);
    final big = await lift(t, '19', 40);
    expect(dome, isNotNull);
    expect(dome!.dy, closeTo(-14 * ((0.4863 + 1) / 2 - .5), 0.01));
    expect(orb!.dy, greaterThan(dome.dy), reason: 'the orb rises less');
    expect(ghost, isNull, reason: 'a full-height body is already centred');
    expect(big, isNull);
  });
}
