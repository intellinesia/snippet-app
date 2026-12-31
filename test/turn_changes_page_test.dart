import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/screens/turn_changes_page.dart';
import 'package:snippet/theme.dart';

Map<String, dynamic> _event(int n, {bool newer = true}) => {
      'total_files': n,
      'add': 96603,
      'del': 38037,
      'files': [
        for (var i = 0; i < 12 && i < n; i++)
          {'path': 'lib/screens/big_$i.dart', 'add': 900 - i, 'del': i},
      ],
      if (newer)
        'more': [
          for (var i = 12; i < n; i++)
            {
              'path': i % 3 == 0 ? 'test/t_$i.dart' : 'lib/desk/f_$i.dart',
              'add': i,
              'del': 1,
              if (i == 13) 'status': 'deleted',
              if (i == 14) ...{'status': 'renamed', 'from': 'lib/old/name_14.dart'},
              if (i == 16) 'status': 'added',
            },
        ],
      if (newer) 'from': 'a1b2',
      if (newer) 'to': 'c3d4',
    };

Future<void> _open(WidgetTester t, Map<String, dynamic> e, List<String> opened) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  t.view.devicePixelRatio = 3;
  t.view.physicalSize = const Size(393, 852) * 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: TurnChangesPage(event: e, onOpenFile: (f) => opened.add(f.path)),
  ));
  await t.pump();
}

Future<void> _search(WidgetTester t) async {
  await t.tap(find.bySemanticsLabel('Search files').first);
  await t.pump();
  expect(find.byType(TextField), findsOneWidget);
}

void main() {
  openingTests();
  testWidgets('900 files: grouped by folder, built as they scroll, with search', (t) async {
    final opened = <String>[];
    await _open(t, _event(910), opened);
    expect(find.text('910 files changed'), findsOneWidget);
    // The totals sit small in the bar, beside search.
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('turn-changes-totals')),
            matching: find.text('+96,603')),
        findsOneWidget);
    expect(find.text('\u221238,037'), findsOneWidget);
    // Search is an icon until it is opened.
    expect(find.byType(TextField), findsNothing);
    await _search(t);
    // Folder heads, and only the rows on screen are built.
    expect(find.text('lib/desk'), findsOneWidget);
    final built = find.byWidgetPredicate((w) => w.key is ValueKey<String> &&
        (w.key! as ValueKey<String>).value.startsWith('turn-file-'));
    expect(built.evaluate().length, lessThan(40));
    // Every file is there: search finds one from the end of the list.
    await t.enterText(find.byType(TextField), 't_909');
    await t.pump();
    expect(find.text('t_909.dart'), findsOneWidget);
    await t.tap(find.text('t_909.dart'));
    expect(opened, ['test/t_909.dart']);
    await t.enterText(find.byType(TextField), 'nothing like this');
    await t.pump();
    expect(find.textContaining('No results'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'name_14');
    await t.pump();
    expect(find.text('Renamed from lib/old/name_14.dart'), findsOneWidget,
        reason: 'a rename is found by its old name too');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('deleted and new files say so', (t) async {
    await _open(t, _event(20), []);
    await _search(t);
    await t.enterText(find.byType(TextField), 'f_1');
    await t.pump();
    expect(find.text('Deleted'), findsOneWidget);
    expect(find.text('New file'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('an older daemon lists the biggest twelve and says the rest are not listed',
      (t) async {
    await _open(t, _event(910, newer: false), []);
    await t.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    // The sheet bounces at its end, as Settings does, then settles.
    await t.pumpAndSettle();
    expect(find.textContaining('898 smaller changes aren\u2019t listed'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  test('digits group in threes', () {
    expect(groupDigits(7), '7');
    expect(groupDigits(96603), '96,603');
    expect(groupDigits(1234567), '1,234,567');
  });
}

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 't');
  final asked = <String>[];
  @override
  Future<String> turnDiff(String session,
      {required String from, required String to, required String path, String? old}) async {
    asked.add('$session $from $to $path ${old ?? ''}');
    return 'diff --git a/$path b/$path\n--- a/$path\n+++ b/$path\n@@ -1,2 +1,3 @@\n keep\n-old\n+new\n+more\n';
  }
}

void openingTests() {
  for (final newer in [true, false]) {
    testWidgets('a tap opens the file\u2019s changes ${newer ? 'from the snapshots' : 'as the file is now'}',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final c = _Client();
      final files = <String>[];
      final e = _event(20, newer: newer);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => openTurnFileChange(context,
                client: c,
                session: 's1',
                event: e,
                file: TurnFileChange.fromJson(e['files'][0])!,
                onOpenFile: files.add),
            child: const Text('go'),
          ),
        ),
      ));
      await t.tap(find.text('go'));
      await t.pumpAndSettle();
      if (newer) {
        expect(c.asked, ['s1 a1b2 c3d4 lib/screens/big_0.dart ']);
        expect(find.text('more'), findsOneWidget);
        expect(files, isEmpty);
      } else {
        expect(c.asked, isEmpty);
        expect(files, ['lib/screens/big_0.dart']);
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
