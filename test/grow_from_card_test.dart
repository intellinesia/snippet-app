import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/motion_routes.dart';
import 'package:snippet/theme.dart';

class _Page extends StatefulWidget {
  const _Page();
  static int mounts = 0;
  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> {
  @override
  void initState() {
    super.initState();
    _Page.mounts++;
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text('Task page')));
}

/// On a phone, a page opened from a row grows out of that row and shrinks
/// back into it; the page is built once, not again when the motion ends.
void main() {
  for (final plat in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('a page grows out of the tapped row (${plat.name})', (t) async {
      debugDefaultTargetPlatformOverride = plat;
      SharedPreferences.setMockInitialValues({});
      TapOrigin.ensure();
      _Page.mounts = 0;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(400, 800);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Builder(
            builder: (c) => Column(children: [
              const SizedBox(height: 300),
              GestureDetector(
                key: const ValueKey('row'),
                onTap: () => Navigator.of(c).push(
                    AppPageRoute<void>(grow: true, builder: (_) => const _Page())),
                child: Container(
                    width: double.infinity,
                    height: 64, color: Colors.grey, child: const Text('Row')),
              ),
            ]),
          ),
        ),
      ));
      await t.tap(find.byKey(const ValueKey('row')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 30));
      // Early on, the page sits inside a box near the row, not full screen.
      final clip = find.ancestor(
          of: find.text('Task page'), matching: find.byType(ClipRRect));
      final route = ModalRoute.of(t.element(find.text('Task page')))!
          as AppPageRoute;
      expect(route.origin, isNotNull);
      final early = t.getRect(clip.first);
      expect(early.height, lessThan(800));
      expect(early.top, greaterThan(100));
      await t.pumpAndSettle();
      expect(t.getRect(find.byType(Scaffold).last), const Offset(0, 0) & const Size(400, 800));
      expect(_Page.mounts, 1);
      // Back shrinks it into the row again.
      Navigator.of(t.element(find.text('Task page'))).pop();
      await t.pump();
      await t.pump(const Duration(milliseconds: 200));
      expect(t.getRect(clip.first).height, lessThan(800));
      await t.pumpAndSettle();
      expect(find.text('Task page'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('a push with no tapped row slides in as before', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final nav = GlobalKey<NavigatorState>();
    await t.pumpWidget(MaterialApp(
        navigatorKey: nav, home: const Scaffold(body: SizedBox())));
    nav.currentState!.push(AppPageRoute<void>(
        grow: true, builder: (_) => const Scaffold(body: Text('Page'))));
    await t.pumpAndSettle();
    expect(find.text('Page'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
