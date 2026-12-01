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
    expect(row.height, 32);
    final title =
        tester.getRect(find.text('Protocol filtering and swipe quote replies'));
    final preview = tester.getRect(find.textContaining('A long preview line'));
    final who = tester.getRect(find.text('Acra'));

    expect(title.center.dy, closeTo(row.center.dy, 0.01));
    expect(preview.center.dy, closeTo(row.center.dy, 0.01));
    expect(who.center.dy, closeTo(row.center.dy, 0.01));
    expect(preview.right, lessThanOrEqualTo(who.left));
    expect(who.right, lessThanOrEqualTo(row.right - 8));
  });
}
