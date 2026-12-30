import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/reader/picture_stack.dart';
import 'package:snippet/theme.dart';

// What an agent showed, as one stack: "1 of 3", arrows that flip, a grid
// that spreads them out and gathers them back.

void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);
  const items = <StackItem>[
    (path: '/w/notes.md', caption: 'Release notes'),
    (path: '/w/report.pdf', caption: 'Spacing report'),
    (path: '/w/preview.html', caption: 'Preview'),
  ];

  Widget app(List<StackItem> items, {void Function(StackItem)? onOpen}) =>
      MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 700,
              child: PictureStack(
                client: DaemonClient('http://127.0.0.1:9', 't'),
                items: items,
                onOpen: onOpen ?? (_) {},
              ),
            ),
          ),
        ),
      );

  testWidgets('arrows flip through the stack and say where you are',
      variant: mac, (t) async {
    await t.pumpWidget(app(items));
    expect(find.text('1 of 3'), findsOneWidget);
    await t.tap(find.byTooltip('Next'));
    await t.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
    await t.tap(find.byTooltip('Previous'));
    await t.pumpAndSettle();
    expect(find.text('1 of 3'), findsOneWidget);
  });

  testWidgets('the grid spreads them out; a pick goes to the front',
      variant: mac, (t) async {
    await t.pumpWidget(app(items));
    await t.tap(find.byTooltip('Show all'));
    await t.pumpAndSettle();
    expect(find.text('report.pdf'), findsOneWidget);
    await t.tap(find.text('report.pdf'));
    await t.pumpAndSettle();
    expect(find.text('2 of 3'), findsOneWidget);
    expect(find.byTooltip('Show all'), findsOneWidget);
  });

  testWidgets('one picture has no controls; a click opens it', variant: mac,
      (t) async {
    StackItem? opened;
    await t.pumpWidget(app(items.take(1).toList(), onOpen: (i) => opened = i));
    expect(find.byTooltip('Next'), findsNothing);
    expect(find.textContaining(' of '), findsNothing);
    await t.tap(find.text('notes.md'));
    expect(opened?.path, '/w/notes.md');
  });
}
