import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/platform.dart';
import 'package:snippet/screens/lead/lead_state.dart';
import 'package:snippet/screens/session_coordination_cards.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

/// A message relayed from another agent closes to one line under its sender's
/// name; the user's own stays a bubble.
void main() {
  for (final plat in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS
  ]) {
    testWidgets('a relayed message is a one-line card on ${plat.name}',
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
      expect(find.textContaining('Acra'), findsOneWidget);
      expect(find.textContaining('Reply from'), findsNothing);
      expect(find.text('Your message'), findsNothing);
      // It all fits, so there is nothing to open.
      final card = find.byType(FoldCard);
      expect(find.descendant(of: card, matching: find.byType(DisclosureChevron)),
          findsNothing);
      expect(t.getSize(card).height,
          kMobile ? kQuietPhoneRow : kTightChat ? 22 : 26);
      // Yours sits on the right.
      final mine = t.getRect(find.text('Thanks.'));
      expect(mine.right, greaterThan(900 - 60));
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
