import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/screens/lead/lead_state.dart';
import 'package:snippet/screens/session_coordination_cards.dart';
import 'package:snippet/theme.dart';

const _id = '98d59b61-177c-4da2-a6e3-d35b9842fbae';

void main() {
  testWidgets('a woke row is one line that shows its brief once, without ids',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: const Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: EdgeInsets.all(40),
            child: SizedBox(
              width: 500,
              child: AutonomousRoundCard(
                round: AutonomousRound(
                    time: 'Wed 09:59',
                    firstRound: false,
                    quiet: false,
                    changed: [],
                    open: [],
                    due: ['Check cleanup task $_id. Confirm it was claimed.'],
                    scheduled: []),
              ),
            ),
          ),
        ),
      ),
    ));
    final brief =
        find.textContaining('Check cleanup task. Confirm it was claimed.');
    expect(brief, findsOneWidget);
    expect(find.textContaining(_id), findsNothing);
    expect(find.text('Wed 09:59'), findsOneWidget);
    // The brief sits under the words, on the grid of the tool rows.
    final words = t.getRect(find.text('Woke on schedule'));
    expect(words.left, 40 + (kTightChat ? TranscriptGrid.faces.afterIcon : 36));
    expect(t.getRect(brief).left, words.left);
    debugDefaultTargetPlatformOverride = null;
  });
}
