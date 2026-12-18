import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/screens/mobile_home/home_composer.dart';
import 'package:snippet/theme.dart';

class _Fake extends DaemonClient {
  _Fake() : super('https://daemon.invalid', 'test-token');
}

void main() {
  for (final (name, plat) in [
    ('android', TargetPlatform.android),
    ('ios', TargetPlatform.iOS)
  ]) {
    testWidgets('the home Lead composer is the same size as a chat one on $name', (t) async {
      debugDefaultTargetPlatformOverride = plat;
      SharedPreferences.setMockInitialValues({});
      await ThemeManager.instance.setName('quiet');
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = const Size(412, 300) * 2;
      addTearDown(t.view.reset);
      final input = TextEditingController();
      final focus = FocusNode();
      final voice = VoiceNoteController(client: _Fake());
      await t.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: Scaffold(
          backgroundColor: AppColors.bg,
          body: Column(children: [
            const SizedBox(height: 16),
            Text('  Home: Ask Lead', style: sans(13, color: AppColors.fg2)),
            HomeComposer(
                key: const ValueKey('home'),
                client: _Fake(),
                agentId: 'lead',
                agentName: 'Lead',
                hint: 'Ask Lead',
                onPlus: (_) {},
                onOpenChat: () {},
                openOnFocus: true),
            const SizedBox(height: 24),
            Text('  Agent chat', style: sans(13, color: AppColors.fg2)),
            ChatComposer(
              key: const ValueKey('chat'),
              input: input,
              focus: focus,
              hint: 'Message Scout',
              quietCapsule: true,
              voice: voice,
              onAttach: () {},
              sending: false,
              hasDraft: () => false,
              canSend: () => false,
              onSend: () {},
            ),
          ]),
        ),
      ));
      for (var i = 0; i < 5; i++) {
        await t.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
      final h = t.getSize(find.byKey(const ValueKey('home'))).height;
      final c = t.getSize(find.byKey(const ValueKey('chat'))).height;
      expect(h, c, reason: 'the home Lead composer matches a chat composer');
      await t.pumpWidget(const SizedBox.shrink());
      await t.pump(const Duration(seconds: 1));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
