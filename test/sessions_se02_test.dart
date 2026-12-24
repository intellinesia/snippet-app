import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/sessions_list_phone.dart';
import 'package:snippet/theme.dart';

SessionInfo _s(String id, Map<String, dynamic> extra) =>
    SessionInfo.fromJson({
      'id': id,
      'folder': '/Users/x/snippet-mobile-all',
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 240,
      ...extra,
    });

final _sessions = [
  _s('a', {'title': 'Wire the wake', 'status': 'running', 'branch': 'feat/wake'}),
  _s('b', {'title': '', 'status': 'idle'}),
  _s('c', {'title': 'Ask me', 'status': 'waiting_for_input'}),
  _s('d', {'title': 'Broke', 'status': 'failed', 'branch': 'feat/wake'}),
];

Widget _wrap(double scale, Widget home) => MaterialApp(
      theme: buildAppTheme(),
      builder: (c, ch) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: ch!),
      home: Scaffold(body: home),
    );

Widget _screen(List<SessionInfo> l) => QuietSessionsScreen(
    sessions: l, agents: const [], onOpenSession: (_) {}, onNew: () {});

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _pick(WidgetTester tester, String filter) async {
  await tester.tap(find.bySemanticsLabel('Filter'));
  await _frames(tester);
  // The sheet's own Done button shares the Done filter's word.
  await tester.tap(find.widgetWithText(MkGroupRow, filter));
  await _frames(tester);
  await tester.tapAt(const Offset(5, 5));
  await _frames(tester);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final w in [360.0, 393.0, 430.0]) {
    for (final scale in [1.0, 1.35, 2.0]) {
      testWidgets('sessions list w=$w s=$scale', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(w, 852);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(_wrap(scale, _screen(_sessions)));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final t = tester.widget<Text>(find.text('Sessions').last);
        expect(t.style!.fontSize, mkCompactTitle().fontSize);
        expect(tester.getTopLeft(find.text('Sessions').last).dx,
            inInclusiveRange(16, 20));
        for (final l in ['Filter', 'Search']) {
          final r = tester.getRect(find.bySemanticsLabel(l));
          expect(r.width, greaterThanOrEqualTo(kAndroidLook ? 48 : 44));
          expect(r.height, greaterThanOrEqualTo(kAndroidLook ? 48 : 44));
        }
        // All carries no chips: needs-you, working, then day sections.
        expect(find.byType(MkFilterGroup<SessionsFilter>), findsNothing);
        // A failed turn waits on a restart, so it joins Needs you.
        expect(find.text('Needs you  2', findRichText: true), findsOneWidget);
        expect(find.text('Working  1', findRichText: true), findsOneWidget);
        // Rows: quiet index rows, title at the 20 gutter, one glyph.
        final rows = find.byType(SessionIndexRow);
        expect(rows, findsNWidgets(4));
        for (final e in rows.evaluate()) {
          final r = tester.getRect(find.byElementPredicate((x) => x == e));
          expect(r.height, greaterThanOrEqualTo(64));
          expect(r.width, w);
        }
        expect(tester.getTopLeft(find.text('Wire the wake')).dx, 20);
        // Title never "Untitled session"; fallback names the folder.
        expect(find.text('Untitled session'), findsNothing);
        expect(find.text('New session in snippet-mobile-all'), findsOneWidget);
        // Meta: owner, mono branch; failed rows say what to do.
        String meta(String title) => tester
            .widgetList<RichText>(find.descendant(
                of: find.ancestor(
                    of: find.text(title), matching: find.byType(MkIndexRow)),
                matching: find.byType(RichText)))
            .map((r) => r.text.toPlainText())
            .join('|');
        expect(meta('Wire the wake'), contains('snippet · feat/wake'));
        expect(meta('Broke'), contains('stopped, needs a restart'));
        expect(meta('Ask me'), contains('needs you'));
        // The composer replaces the New session pill.
        expect(find.bySemanticsLabel('Start a session'), findsOneWidget);
      });
    }
  }

  testWidgets('filter sheet narrows and shows the capsule', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(1, _screen(_sessions)));
    await tester.pump();
    await _pick(tester, 'Done');
    expect(find.byType(SessionIndexRow), findsNWidgets(1));
    // A narrowed list keeps its capsule visible, with counts.
    expect(find.bySemanticsLabel('Working, 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Needs you, 2'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^All, 4')));
    await tester.pump();
    expect(find.byType(SessionIndexRow), findsNWidgets(4));
    // The capsule eases out, then is gone.
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(MkFilterGroup<SessionsFilter>), findsNothing);
  });

  testWidgets('empty states', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_wrap(1, _screen(const [])));
    await tester.pump();
    expect(find.text('No sessions'), findsOneWidget);
    expect(find.text('Start one from a folder on your computer.'), findsOneWidget);
    expect(find.byType(MkIndexEmpty), findsOneWidget);
    expect(find.byType(MkExtendedFab), findsOneWidget);
    await tester.pumpWidget(_wrap(1, _screen([_sessions[1]])));
    await tester.pump();
    await _pick(tester, 'Working');
    expect(find.text('Nothing working'), findsOneWidget);
    expect(find.text('Sessions show here while an agent is on them.'),
        findsOneWidget);
  });
}
