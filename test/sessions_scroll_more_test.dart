import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/sessions_list_phone.dart';
import 'package:snippet/screens/sessions_inbox.dart';
import 'package:snippet/theme.dart';

final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

SessionInfo _s(int i) => SessionInfo.fromJson({
      'id': 's$i',
      'title': 'Session $i',
      'status': 'idle',
      'folder': '/Users/x/snippet',
      'last_active': _now - 600 * (i + 1),
    });

class _Client extends DaemonClient {
  _Client(this.all) : super('http://127.0.0.1:1', 'tok');
  final List<SessionInfo> all;
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      limit == null ? all : all.take(limit).toList();
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => const [];
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('desktop Sessions shows more rows as you scroll to the end',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    final all = [for (var i = 0; i < 150; i++) _s(i)];
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SessionsInboxView(
            client: _Client(all), initial: all, onOpen: (_) {}),
      ),
    ));
    await tester.pump();
    expect(find.byKey(const ValueKey('sessions-loading-more')), findsNothing,
        reason: 'only built at the end of the list');
    // Scroll to the end in steps; each step near the end shows a page more.
    for (var i = 0; i < 40; i++) {
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pump();
    }
    expect(find.text('Session 149'), findsOneWidget);
    expect(find.byKey(const ValueKey('sessions-loading-more')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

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
