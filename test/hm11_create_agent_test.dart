import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/agent_character.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/mobile_home/create_agent_phone.dart';

import 'hm_pump.dart';

class _C extends DaemonClient {
  _C() : super('http://127.0.0.1:9', 'tok');
  @override
  Future<ServerConfig> getConfig({bool force = false}) async =>
      ServerConfig.fromJson({'profiles': []});
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(CharacterRoster.load);
  hmSpec('phone agent setup can pick a new avatar', (t) async {
    final semantics = t.ensureSemantics();
    try {
      await hmPump(t, PhoneCreateAgentPage(client: _C()), 390, 1, h: 1800);
      expect(find.bySemanticsLabel('Character 46'), findsNothing);
      await t.tap(find.text('Show all avatars'));
      await t.pump();
      final lastAvatar = find.bySemanticsLabel('Character 46');
      expect(lastAvatar, findsOneWidget);
      await t.ensureVisible(lastAvatar);
      await t.tap(lastAvatar);
      await t.pump();
      expect(
          t.getSemantics(lastAvatar).flagsCollection.isSelected, Tristate.isTrue);
    } finally {
      semantics.dispose();
    }
  });

  for (final w in hmWidths) {
    for (final s in hmScales) {
      hmSpec('HM-11 at $w x $s', (t) async {
        await hmPump(t, PhoneCreateAgentPage(client: _C()), w, s, h: 3200);
        hmExpectTargets(t);
        final field = t.getSize(find.byType(TextField).first.evaluate().isEmpty
            ? find.byType(Scaffold)
            : find
                .ancestor(
                    of: find.byType(TextField).first,
                    matching: find.byType(Container))
                .first);
        expect(field.width, closeTo(w - 32, 0.6));
        expect(field.height, greaterThanOrEqualTo(48));
        final btn = t.getSize(find.byKey(const ValueKey('create-button')));
        expect(btn.width, closeTo(w - 32, 0.6));
        expect(btn.height, greaterThanOrEqualTo(48));
        expect(find.text('Add a name'), findsOneWidget);
        expect(find.byType(MkToggle), findsNWidgets(2));
        await t.enterText(find.byType(TextField).first, 'Ada');
        await t.pump();
        expect(find.text('Add a name'), findsNothing);
        // ignore: avoid_print
        print('HM11 w=$w s=$s field=$field button=$btn');
      });
    }
  }
}
