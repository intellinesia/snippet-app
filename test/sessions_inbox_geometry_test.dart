import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/sessions_inbox.dart';
import 'package:snippet/theme.dart';

void main() {
  testWidgets(
      'desktop session inbox row keeps text columns aligned and inside the row',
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
    // Two lines: the title over its summary, at least 60 high.
    expect(row.height, greaterThanOrEqualTo(60));
    final title =
        tester.getRect(find.text('Protocol filtering and swipe quote replies'));
    final preview = tester.getRect(find.textContaining('A long preview line'));
    final who = tester.getRect(find.text('Acra'));

    expect(title.bottom, lessThanOrEqualTo(preview.top + 0.5));
    expect(title.left, closeTo(preview.left, 0.5));
    expect(who.center.dy, closeTo(row.center.dy, 1));
    expect(preview.right, lessThanOrEqualTo(who.left));
    expect(title.right, lessThanOrEqualTo(who.left));
    expect(who.right, lessThanOrEqualTo(row.right - 8));
    // No agent avatar in the row: the agent is named in text.
    expect(find.byType(Image), findsNothing);
  });
}
