import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';

CoordinationAgent _agent(String id, {int open = 0, int asked = 0}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': id,
      'handle': id,
      'status': 'active',
      'loose_ends': {'open': open, 'asked': asked},
    });

/// Follow-ups open from a list icon in the Agents header, with a count that
/// turns amber while one waits on you, instead of a row in the list.
void main() {
  Future<List<String>> pump(WidgetTester t, List<CoordinationAgent> agents) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(393, 852);
    addTearDown(t.view.reset);
    final opened = <String>[];
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: QuietHomeScreen(
          sessions: const [],
          agents: agents,
          onOpenSession: (_) {},
          onOpenSessions: () {},
          onSettings: () {},
          onSearch: () {},
          onOpenThreads: () => opened.add('followups'),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    return opened;
  }

  testWidgets('count in the header, amber while one needs you', (t) async {
    final opened =
        await pump(t, [_agent('ana', open: 1, asked: 1), _agent('bo', open: 1)]);
    final button = find.byKey(const ValueKey('home-followups'));
    expect(button, findsOneWidget);
    expect(find.bySemanticsLabel('Follow-ups, 1 needs you, 2 waiting'),
        findsOneWidget);
    final count = t.widget<AnimatedContainer>(
        find.byKey(const ValueKey('home-followups-count')));
    expect((count.decoration! as BoxDecoration).color, MK.amber);
    expect(find.descendant(of: button, matching: find.text('3')), findsOneWidget);
    // Not a row in the list any more.
    expect(find.byKey(const ValueKey('home-open-threads')), findsNothing);
    // It sits in the header, left of search.
    expect(t.getCenter(button).dx,
        lessThan(t.getCenter(find.bySemanticsLabel('Search')).dx));
    expect(t.getCenter(button).dy, lessThan(140));
    await t.tap(button);
    expect(opened, ['followups']);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('waiting only: the plain count', (t) async {
    await pump(t, [_agent('bo', open: 3)]);
    final count = t.widget<AnimatedContainer>(
        find.byKey(const ValueKey('home-followups-count')));
    expect((count.decoration! as BoxDecoration).color, AppColors.accent);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('none open: the bare icon, still there', (t) async {
    await pump(t, [_agent('bo')]);
    expect(find.byKey(const ValueKey('home-followups')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-followups-count')), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });
}
