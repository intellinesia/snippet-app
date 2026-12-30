import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/chat/signal_row.dart' show knownAgentId;
import 'package:snippet/desk/reader/agent_notes.dart';
import 'package:snippet/mochi.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

void main() {
  group('senderAgentId', () {
    test('names the agent the way the agents list keys it', () {
      expect(senderAgentId('acra'), 'acra');
      expect(senderAgentId('agent:acra'), 'acra');
      expect(senderAgentId(' agent:acra '), 'acra');
      expect(senderAgentId('session:inbox-acra/conversations/x'), 'acra');
      expect(senderAgentId('lead'), 'lead');
    });

    test('names no agent for a person or an unknown sender', () {
      for (final raw in [
        '',
        'you',
        'local',
        'human',
        'user',
        'session:snippet-mobile-8f8d29/conversations/x',
        'lane 3',
        'http://x/y',
      ]) {
        expect(senderAgentId(raw), isNull, reason: raw);
      }
    });
  });

  test('the raw id made a real but wrong face: the cause of the bug', () {
    rememberAgentCharacters([('acra', '22'), ('lead', '14')]);
    // Before: the face came from "agent:acra", which no agent is keyed by,
    // so it fell back to a face hashed from that string.
    expect(defaultAgentCharacter('agent:acra'), isNot('22'));
    // Now: the same id the agents list uses, so the same face.
    expect(characterForAgent('agent:acra'), '22');
    expect(characterForAgent(senderAgentId('agent:acra')!), '22');
  });

  test('a sender named by its display name finds its own id', () {
    rememberAgentCharacters(const []);
    final names = {'a7f3': 'Acra', 'b21c': 'Lumen'};
    expect(knownAgentId('Acra', names), 'a7f3');
    expect(knownAgentId('acra', names), 'a7f3');
    expect(knownAgentId('agent:b21c', names), 'b21c');
    // Ended or renamed away: no face of anyone else, a neutral mark.
    expect(knownAgentId('Orin', names), isNull);
    expect(knownAgentId('lead', names), 'lead');
  });

  testWidgets('a sender we cannot name gets a neutral mark, no face',
      (tester) async {
    rememberAgentCharacters([('acra', '22')]);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: Row(children: [
          FaceDot('', key: ValueKey('none')),
          FaceDot('acra', key: ValueKey('acra')),
        ]),
      ),
    ));
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('none')),
            matching: find.byWidgetPredicate(
                (w) => w is AppIcon && w.name == 'user')),
        findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('none')),
            matching: find.byType(AgentCharacter)),
        findsNothing);
    final face = tester.widget<AgentCharacter>(find.descendant(
        of: find.byKey(const ValueKey('acra')),
        matching: find.byType(AgentCharacter)));
    expect(face.characterId, '22');
  });
}
