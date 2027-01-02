import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/desk_status_row.dart';
import 'package:snippet/models.dart';
import 'package:snippet/profile_marks.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show ProviderLogo, providerLogoAsset;

// A session's model mark shows its profile's provider, whatever the profile
// is called: a custom-named Anthropic-compatible profile shows the Anthropic
// mark. A profile made after the first read still gets its mark, a deleted
// one shows faded, and nothing is guessed before the profiles are read.

class _Machine extends DaemonClient {
  _Machine(String name) : super('http://$name', 't');

  List<Map<String, Object?>> profiles = [
    {'name': 'opus', 'provider': 'anthropic', 'active': true},
  ];
  Completer<void>? hold;
  int reads = 0;

  @override
  Future<ServerConfig> getConfig({bool force = false}) async {
    reads++;
    await hold?.future;
    return ServerConfig.fromJson({'active': 'opus', 'profiles': profiles});
  }
}

Future<void> _mark(WidgetTester t, DaemonClient m, String? profile) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Material(
      child: Center(
          child: DeskProfileMark(
              key: ValueKey(profile), client: m, profile: profile, size: 14)),
    ),
  ));
  await t.pump();
  await t.pump();
}

String? _drawn(WidgetTester t) {
  final f = find.byType(ProviderLogo);
  return f.evaluate().isEmpty ? null : t.widget<ProviderLogo>(f).provider;
}

void main() {
  setUp(ProfileMarks.instance.forget);

  for (final (provider, name, model) in const [
    (
      'anthropic-compatible',
      'artex',
      'accounts/fireworks/models/deepseek-v4p1'
    ),
    ('openai-compatible', 'nexus-local', 'qwen3-coder-480b'),
    ('openrouter', 'cheap-and-cheerful', 'z-ai/glm-5'),
    ('opencode-zen', 'zen', 'kimi-k3'),
    ('xai', 'my-grok', 'grok-4.7'),
    ('gemini', 'helium-api', 'gemini-helium'),
    ('chatgpt', 'work', 'gpt-6-luna'),
    ('claude-code', 'cc', 'claude-sonnet-5-6'),
    ('antigravity', 'agy-x', 'gemini-4-neon'),
    ('devin', 'swe', 'swe-2.1'),
  ]) {
    testWidgets('a profile named "$name" on $provider shows its mark',
        (t) async {
      final m = _Machine(name)
        ..profiles.add({'name': name, 'provider': provider, 'model': model});
      await _mark(t, m, name);
      expect(find.byKey(const ValueKey('profile-mark')), findsOneWidget);
      expect(providerLogoAsset(_drawn(t)), isNotNull);
      expect(_drawn(t), provider);
    });
  }

  testWidgets('a profile made after the first read still gets its mark',
      (t) async {
    final m = _Machine('later');
    await _mark(t, m, 'opus');
    expect(_drawn(t), 'anthropic');
    // Made since, perhaps on the phone: this machine's client still holds
    // the old list, but the new name has it read again.
    m.profiles.add({'name': 'artex', 'provider': 'anthropic-compatible'});
    final later = DateTime.now().add(const Duration(seconds: 31));
    ProfileMarks.instance.now = () => later;
    await _mark(t, m, 'artex');
    await t.pump();
    expect(_drawn(t), 'anthropic-compatible');
    expect(find.byKey(const ValueKey('profile-mark-plain')), findsNothing);
  });

  testWidgets('a renamed profile shows its mark as soon as it is saved',
      (t) async {
    final m = _Machine('renamed')
      ..profiles.add({'name': 'artex', 'provider': 'anthropic-compatible'});
    await _mark(t, m, 'artex');
    m.profiles.last['name'] = 'artex-nexus';
    m.invalidateConfig(); // what a save does
    await _mark(t, m, 'artex-nexus');
    await t.pump();
    expect(_drawn(t), 'anthropic-compatible');
  });

  testWidgets(
      'a deleted profile shows faded, and a provider with no mark '
      'shows the plain model chip, not a ring', (t) async {
    final m = _Machine('gone')
      ..profiles.add({'name': 'local', 'provider': 'ollama'});
    await _mark(t, m, 'sonnet-old');
    expect(DeskProfileMark.resolve(m.baseUrl, 'sonnet-old').gone, isTrue);
    await _mark(t, m, 'local');
    expect(find.byKey(const ValueKey('profile-mark-plain')), findsOneWidget);
    expect(
        find.byWidgetPredicate((w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).shape == BoxShape.circle),
        findsNothing);
  });

  testWidgets(
      'before the profiles are read nothing is drawn, then the right '
      'mark', (t) async {
    final m = _Machine('slow')
      ..profiles.add({'name': 'gpt-ish', 'provider': 'anthropic-compatible'})
      ..hold = Completer();
    await _mark(t, m, 'gpt-ish');
    // Not the OpenAI mark its name suggests.
    expect(find.byType(ProviderLogo), findsNothing);
    expect(find.byKey(const ValueKey('profile-mark-wait')), findsOneWidget);
    m.hold!.complete();
    await t.pump();
    await t.pump();
    expect(_drawn(t), 'anthropic-compatible');
  });
}
