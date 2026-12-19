import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/screens/lead/lead_state.dart';
import 'package:snippet/screens/session_coordination_cards.dart';
import 'package:snippet/theme.dart';

/// A message relayed from another agent reads as a chat bubble labelled
/// "Message from X", never a "Reply from" card, on phone and desktop.
void main() {
  for (final plat in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS
  ]) {
    testWidgets('a relayed message is a "Message from" bubble on ${plat.name}',
        (t) async {
      debugDefaultTargetPlatformOverride = plat;
      SharedPreferences.setMockInitialValues({});
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(900, 600);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: const Scaffold(
          body: Column(children: [
            DirectMessageCard(
                message: DirectMessage(
                    threadId: 't1',
                    fromId: 'acra',
                    fromKind: 'agent',
                    isReply: true,
                    messageKind: 'reply',
                    body: 'The build is green.')),
            DirectMessageCard(
                message: DirectMessage(
                    threadId: 't2',
                    fromId: 'local',
                    fromKind: 'human',
                    body: 'Thanks.')),
          ]),
        ),
      ));
      await t.pump();
      expect(find.text('Message from Acra'), findsOneWidget);
      expect(find.textContaining('Reply from'), findsNothing);
      expect(find.text('Your message'), findsNothing);
      // Sized to the words, not stretched across the transcript.
      final words = t.getRect(find.text('The build is green.'));
      expect(words.width, lessThan(400));
      // Yours sits on the right.
      final mine = t.getRect(find.text('Thanks.'));
      expect(mine.right, greaterThan(900 - 60));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
