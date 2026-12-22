import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/diff_counts.dart';
import 'package:snippet/models.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/theme.dart';

SessionInfo _session(int added, int removed) => SessionInfo.fromJson({
      'id': 's-$added-$removed',
      'title': 'Merged into main and built a fresh phone app file',
      'folder': '/home/snippet/snippet-mobile',
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60,
      'result_summary': 'A long preview line that fills the middle of the row',
      'changes': {'files': 40, 'added': added, 'removed': removed},
    });

void main() {
  test('line counts shorten once they pass three digits', () {
    expect(compactCount(0), '0');
    expect(compactCount(999), '999');
    expect(compactCount(1245), '1.2k');
    expect(compactCount(2000), '2k');
    expect(compactCount(9484), '9.5k');
    expect(compactCount(14015), '14k');
    expect(compactCount(250400), '250k');
    expect(compactCount(1300000), '1.3M');
    expect(diffLabel(14015, 9484), '+14k \u22129.5k');
    expect(diffLabel(46, 0), '+46');
    expect(diffLabel(0, 12), '\u221212');
    expect(diffLabel(0, 0), isNull);
  });

  for (final width in [760.0, 980.0, 1400.0]) {
    testWidgets('desktop session row fits big line counts at $width',
        (t) async {
      final counts = [
        (14015, 9484),
        (6326, 3048),
        (1023, 41),
        (99999, 99999),
        (2052, 0),
        (11, 1),
      ];
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: Column(children: [
                for (final (a, r) in counts)
                  DeskListRow(
                      item: deskItems(sessions: [_session(a, r)]).single,
                      onOpen: () {},
                      onOpenNew: () {},
                      onReply: () {}),
              ]),
            ),
          ),
        ),
      ));
      await t.pump();
      // An overflow is reported as an exception during layout.
      expect(t.takeException(), isNull);
      expect(find.text('+14k'), findsOneWidget);
      expect(find.text('\u22129.5k'), findsOneWidget);
      expect(find.text('+2.1k'), findsOneWidget);
      // A zero side is left out rather than printed as "-0".
      expect(find.text('\u22120'), findsNothing);
      // Every count stays inside its column, left of the project name.
      for (final diff
          in find.byKey(const ValueKey('session-diff')).evaluate()) {
        final box = t.getRect(find.byWidget(diff.widget));
        final project = t.getRect(find.text('snippet-mobile').first);
        expect(box.right, lessThanOrEqualTo(project.left));
      }
    });
  }
}
