import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/message_focus_overlay.dart';
import 'package:snippet/emoji_text.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/theme.dart';

bool _fontLoaded = false;

Future<void> _loadHostColorEmoji() async {
  if (_fontLoaded) return;
  final file = File('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf');
  if (file.existsSync()) {
    final bytes = file.readAsBytesSync();
    final loader = FontLoader(kNotoColorEmojiFont)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
  _fontLoaded = true;
}

Future<void> _shot(WidgetTester t, String dir, String name) async {
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Widget _shell(Widget child) => RepaintBoundary(
      key: const ValueKey('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: Scaffold(backgroundColor: AppColors.bg, body: child),
      ),
    );

const _chipGroups = [
  ReactionGroup(name: 'thumbs_up', count: 2, mine: false, actors: ['human:me']),
  ReactionGroup(name: 'check', count: 1, mine: true, actors: ['human:me']),
  ReactionGroup(name: 'eyes', count: 3, mine: false, actors: ['agent:rook']),
  ReactionGroup(name: '❤️', count: 4, mine: false, actors: ['agent:rook']),
];

Widget _sectionTitle(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(text, style: sans(15, weight: W.title, color: AppColors.fg1)),
    );

Widget _desktopScene() => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 330,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _sectionTitle('Desktop reaction chips'),
              DeskReactionRow(reactions: _chipGroups, onReact: (_) {}),
              const SizedBox(height: 28),
              _sectionTitle('Focus-overlay reaction sheet'),
              MessageReactionGrid(reactions: kMoreReactions.take(10).toList()),
            ]),
          ),
          const SizedBox(width: 28),
          SizedBox(
            width: 390,
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _sectionTitle('Quick reactions and more sheet'),
              const MessageActionsView(text: 'Preview reaction target'),
            ]),
          ),
        ]),
      ),
    );

Widget _mobileScene() => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _sectionTitle('Mobile reaction chips'),
          MessageReactionChips(
            reactions: _chipGroups,
            mine: false,
            onReact: (_) {},
          ),
          const SizedBox(height: 28),
          _sectionTitle('Mobile action-sheet reactions'),
          const MessageActionsView(text: 'Preview reaction target'),
        ]),
      ),
    );

Future<void> _pumpCapture(
  WidgetTester t, {
  required Size size,
  required bool light,
  required Widget Function() scene,
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  await t.pumpWidget(_shell(scene()));
  await t.pump(const Duration(milliseconds: 150));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final light in [false, true]) {
    final theme = light ? 'light' : 'dark';

    testWidgets('reaction emoji desktop capture $theme', (t) async {
      const dir = String.fromEnvironment('SHOT_DIR');
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(t.view.reset);
      try {
        await t.runAsync(_loadHostColorEmoji);
        await _pumpCapture(t,
            size: const Size(840, 900), light: light, scene: _desktopScene);
        expect(t.takeException(), isNull);
        if (dir.isNotEmpty) await _shot(t, dir, 'reaction-desktop-$theme');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('reaction emoji mobile capture $theme', (t) async {
      const dir = String.fromEnvironment('SHOT_DIR');
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(t.view.reset);
      try {
        await t.runAsync(_loadHostColorEmoji);
        await _pumpCapture(t,
            size: const Size(430, 900), light: light, scene: _mobileScene);
        expect(t.takeException(), isNull);
        if (dir.isNotEmpty) await _shot(t, dir, 'reaction-mobile-$theme');
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
}
