import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/sessions_inbox.dart';
import 'package:snippet/screens/session_status_mark.dart';
import 'package:snippet/theme.dart';

void main() {
  testWidgets(
      'desktop session inbox row is one dense line with aligned columns',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final session = SessionInfo.fromJson({
      'id': 's1',
      'title': 'Protocol filtering and swipe quote replies',
      'folder': '/home/snippet/snippet-mobile',
      'last_active': now - 60,
      'result_summary':
          'A long preview line that would otherwise be squeezed and clipped at the row edge',
      'agent_id': 'acra',
    });

    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 720,
            child: SessionInboxRow(
              session: session,
              agentName: 'Acra',
              onTap: () {},
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    final row = tester.getRect(find.byType(SessionInboxRow));
    // One dense line, as in an issue list: the title, then its latest line
    // muted after it, then the agent and age as columns on the right.
    expect(row.height, SessionInboxRow.height);
    final title =
        tester.getRect(find.text('Protocol filtering and swipe quote replies'));
    final preview = tester.getRect(find.textContaining('A long preview line'));
    final who = tester.getRect(find.text('Acra'));

    expect(title.right, lessThanOrEqualTo(preview.left));
    expect(title.center.dy, closeTo(row.center.dy, 1));
    expect(preview.center.dy, closeTo(row.center.dy, 1));
    expect(who.center.dy, closeTo(row.center.dy, 1));
    expect(preview.right, lessThanOrEqualTo(who.left));
    expect(who.right, lessThanOrEqualTo(row.right - 8));
    // A status mark leads the row.
    expect(find.byType(SessionStatusMark), findsOneWidget);
    // No agent avatar in the row: the agent is named in text.
    expect(find.byType(Image), findsNothing);
  });
}
