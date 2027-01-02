import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/sessions_list_phone.dart';
import 'package:snippet/screens/routing_screen.dart' show limitLabel;
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

SessionInfo _row(String id,
        {Map<String, dynamic>? why, bool settled = false}) =>
    SessionInfo.fromJson({
      'id': id,
      'title': 'Session $id',
      'folder': '/w/repo',
      'status': 'idle',
      'settled': settled,
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      if (why != null) 'why': why,
    });

Widget _screen(List<SessionInfo> sessions) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
          body: QuietSessionsScreen(
        sessions: sessions,
        agents: const [],
        onOpenSession: (_) {},
        onNew: () {},
      )),
    );

Finder get _timer =>
    find.byWidgetPredicate((w) => w is AppIcon && w.name == 'timer');

void main() {
  final android = TargetPlatformVariant.only(TargetPlatform.android);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void phone(WidgetTester tester) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 852);
    addTearDown(tester.view.reset);
  }

  testWidgets('a cold limit shows its reset until the session resumes',
      (tester) async {
    phone(tester);
    final at = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    final row = _row('limited', why: {'kind': 'limit', 'resets_at': at});
    await tester.pumpWidget(_screen([row]));
    expect(
        find.textContaining('Limit reached, resets ${limitLabel(at)}',
            findRichText: true),
        findsOneWidget);
    expect(_timer, findsOneWidget);
    expect(find.textContaining('finished today'), findsNothing);

    await tester.pumpWidget(_screen([row.withStatus('running')]));
    expect(find.text('Working  1', findRichText: true), findsOneWidget);
    expect(
        find.textContaining('Limit reached', findRichText: true), findsNothing);
    expect(_timer, findsNothing);
  }, variant: android);

  testWidgets('only expired limits and ordinary stops count as finished',
      (tester) async {
    phone(tester);
    final past = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
    await tester.pumpWidget(_screen([
      _row('unknown', why: {'kind': 'limit'}),
      _row('expired', why: {'kind': 'limit', 'resets_at': past}),
      _row('ordinary'),
    ]));
    expect(find.textContaining('Stopped at a usage limit', findRichText: true),
        findsOneWidget);
    expect(
        find.textContaining('Limit reached', findRichText: true), findsNothing);
    expect(_timer, findsOneWidget);
    expect(find.text('2 finished today'), findsOneWidget);
  }, variant: android);

  testWidgets('a settled session reads as done despite its limit',
      (tester) async {
    phone(tester);
    final at = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600;
    await tester.pumpWidget(_screen([
      _row('known', why: {'kind': 'limit', 'resets_at': at}, settled: true),
      _row('unknown', why: {'kind': 'limit'}, settled: true),
    ]));
    expect(_timer, findsNothing);
    expect(find.textContaining('limit', findRichText: true), findsNothing);
    expect(
        find.textContaining('Limit reached', findRichText: true), findsNothing);
    expect(
        find.byWidgetPredicate(
            (w) => w is MkStateMark && w.state == MkState.done),
        findsNWidgets(2));
    expect(find.text('2 finished today'), findsOneWidget);
  }, variant: android);
}
