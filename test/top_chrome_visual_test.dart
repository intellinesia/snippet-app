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
import 'package:snippet/snippet_icons.dart';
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

Future<void> _warmAgentArtwork(WidgetTester tester) async {
  await tester.runAsync(() async {
    final roster = await CharacterRoster.load();
    final context = tester.element(find.byType(MaterialApp));
    final spec = roster.character(characterForAgent('growth'))!;
    final eye = roster.eyeStyle(spec.eyeStyle);
    final assets = <String>{
      CharacterRoster.plateAsset(spec.id, spec.body),
      CharacterRoster.plateAsset(spec.id, spec.body256),
      CharacterRoster.plateAsset(spec.id, spec.shadow.file),
      CharacterRoster.plateAsset(spec.id, spec.shadow.file256),
      if (spec.over != null) CharacterRoster.plateAsset(spec.id, spec.over!),
      if (spec.over256 != null)
        CharacterRoster.plateAsset(spec.id, spec.over256!),
      if (eye != null)
        for (final file in eye.files.values) CharacterRoster.eyeAsset(file),
    };
    for (final asset in assets) {
      await precacheImage(AssetImage(asset), context);
    }
  });
  await tester.pump();
}

Widget _captureApp(Widget child) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: Scaffold(backgroundColor: AppColors.bg, body: child),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  test('home uses the current house glyph', () {
    expect(appIcons['home'], SnippetIcons.house);
    expect(appIcons['house'], SnippetIcons.house);
  });

  testWidgets('desktop top chrome uses roster agent icons',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(560, 112);
    addTearDown(tester.view.reset);
    final client = DaemonClient('https://daemon.invalid', 'test');
    final home = ShellTab.session(
      client: client,
      instanceUrl: 'https://daemon.invalid',
      sessionId: 'release-notes',
      title: 'Release notes',
    );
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
            backgroundColor: AppColors.bg,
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
      if (light) await _warmAgentArtwork(tester);
      expect(find.text('Release notes'), findsOneWidget);
      expect(find.byType(AgentMochi), findsWidgets);
      await _shot(tester, 'desktop-top-chrome-${light ? 'light' : 'dark'}');
    }
    debugDefaultTargetPlatformOverride = null;
  });
  testWidgets('mobile desk agent icons use roster artwork', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 240);
    addTearDown(tester.view.reset);
    final client = DaemonClient('https://daemon.invalid', 'test');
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
        child: _captureApp(SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                ClipOval(child: AgentMochi('growth', size: 34)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Growth desk',
                            style: sans(16,
                                weight: FontWeight.w600, color: AppColors.fg1)),
                        Text('Working now',
                            style: sans(12, color: AppColors.fg2)),
                      ]),
                ),
              ]),
              const SizedBox(height: 22),
              TopWorkspaceTabChip(
                tab: desk,
                isActive: false,
                status: 'working',
                canClose: false,
                onTap: () {},
                agentId: 'growth',
                width: 180,
              ),
            ]),
          ),
        )),
      ));
      await tester.pumpAndSettle();
      if (light) await _warmAgentArtwork(tester);
      expect(find.byType(AgentMochi), findsWidgets);
      await _shot(
          tester, 'mobile-desk-agent-icons-${light ? 'light' : 'dark'}');
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
