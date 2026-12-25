import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/desk_list.dart';
import 'package:snippet/screens/shell_window_bar.dart';

import 'support/agent_shell_harness.dart';

void main() {
  testWidgets('deleting a session closes its tab, and only when it worked',
      (t) async {
    final gone = <String>{};
    var works = false;
    final daemon = (await t.runAsync(() => FakeDaemon.start(extra: (path) {
          if (path == '/session/delete') {
            if (!works) return null;
            gone.add('s1');
            return {'ok': true};
          }
          if (path != '/sessions') return null;
          return [
            for (final (id, title) in [('s1', 'First'), ('s2', 'Second')])
              if (!gone.contains(id))
                {
                  'id': id,
                  'title': title,
                  'status': 'idle',
                  'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000,
                }
          ];
        })))!;
    Finder row(String title) => find
        .descendant(of: find.byType(DeskList), matching: find.text(title))
        .first;
    Finder tab(String title) => find.descendant(
        of: find.byType(MainTabsStrip), matching: find.text(title));
    Future<void> delete() async {
      await t.tap(row('First'),
          buttons: kSecondaryButton, warnIfMissed: false);
      await settle(t);
      await t.tap(find.text('Delete').last);
      await settle(t);
      await t.tap(find.text('Delete').last);
      await settle(t);
    }

    try {
      await mountShell(t, daemon);
      for (final title in ['First', 'Second']) {
        await t.tap(row(title), warnIfMissed: false);
        await settle(t);
      }
      expect(tab('First'), findsOneWidget);
      expect(tab('Second'), findsOneWidget);

      await delete();
      expect(daemon.requests, contains('POST /session/delete'));
      expect(tab('First'), findsOneWidget);

      works = true;
      await delete();
      expect(gone, {'s1'});
      expect(tab('First'), findsNothing);
      expect(tab('Second'), findsOneWidget);
    } finally {
      await closeShell(t);
      await t.runAsync(() => daemon.server.close(force: true));
      // A reload cut off here still holds its 30 second timeout.
      await t.pump(const Duration(seconds: 31));
    }
  });
}
