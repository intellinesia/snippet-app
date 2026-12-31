import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/sessions_list_phone.dart';
import 'package:snippet/theme.dart';

final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

SessionInfo _s(int i) => SessionInfo.fromJson({
      'id': 's$i',
      'title': 'Session $i',
      'status': 'idle',
      'folder': '/Users/x/snippet',
      'last_active': _now - 600 * (i + 1),
    });

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('phone Sessions asks for older rows near the end',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(393, 852);
    addTearDown(tester.view.reset);
    var asked = 0;
    Widget screen(bool loading) => MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: QuietSessionsScreen(
              sessions: [for (var i = 0; i < 60; i++) _s(i)],
              agents: const [],
              onOpenSession: (_) {},
              hasMore: true,
              loadingMore: loading,
              onLoadMore: () => asked++,
            ),
          ),
        );
    await tester.pumpWidget(screen(false));
    await tester.pump(const Duration(milliseconds: 400));
    expect(asked, 0);
    for (var i = 0; i < 30 && asked == 0; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await tester.pump();
    }
    expect(asked, greaterThan(0));
    await tester.pumpWidget(screen(true));
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 30; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
      await tester.pump();
    }
    expect(find.byKey(const ValueKey('sessions-loading-more')), findsOneWidget);
  });
}
