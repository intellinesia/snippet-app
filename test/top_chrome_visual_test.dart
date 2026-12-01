import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/app_icons.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/screens/shell_models.dart';
import 'package:snippet/screens/shell_window_bar.dart';
import 'package:snippet/solar_icons.dart';
import 'package:snippet/theme.dart';

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('home uses the current house glyph', () {
    expect(appIcons['home'], SolarIcons.house);
    expect(appIcons['house'], SolarIcons.house);
  });

  testWidgets('desktop top chrome uses house and roster agent icons',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 112);
    addTearDown(tester.view.reset);
    final client = DaemonClient('https://daemon.invalid', 'test');
    final home =
        ShellTab.home(client: client, instanceUrl: 'https://daemon.invalid');
    final desk = ShellTab.session(
      client: client,
      instanceUrl: 'https://daemon.invalid',
      sessionId: 'inbox-growth',
      title: 'Growth desk',
    );

    for (final light in [true, false]) {
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      await tester.pumpWidget(RepaintBoundary(
        key: const ValueKey('shot'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          home: Scaffold(
            backgroundColor: AppColors.paneBg,
            body: Center(
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                TopWorkspaceTabChip(
                  tab: home,
                  isActive: true,
                  status: null,
                  canClose: false,
                  onTap: () {},
                  width: 108,
                ),
                const SizedBox(width: 8),
                TopWorkspaceTabChip(
                  tab: desk,
                  isActive: false,
                  status: 'working',
                  canClose: true,
                  onTap: () {},
                  agentId: 'growth',
                  width: 168,
                ),
              ]),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Home'), findsOneWidget);
      expect(find.byType(AgentMochi), findsWidgets);
      await _shot(tester, 'desktop-top-chrome-${light ? 'light' : 'dark'}');
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
