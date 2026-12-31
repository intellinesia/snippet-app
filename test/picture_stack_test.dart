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

  // A narrow, tall first picture makes a narrow card; the controls under it
  // keep their own width, centred on the card, at any count and text size.
  for (final (count, scale, width, shape) in [
    (2, 1.0, 700.0, const Size(300, 1100)),
    (48, 1.0, 700.0, const Size(300, 1100)),
    (48, 2.0, 700.0, const Size(200, 1400)),
    (12, 2.0, 320.0, const Size(90, 1600)),
    (48, 1.0, 700.0, const Size(1600, 200)),
  ]) {
    testWidgets(
        'controls never overflow: $count, text x$scale, ${width.round()} wide, '
        '${shape.width.round()}x${shape.height.round()}',
        variant: mac, (t) async {
      final many = [
        for (var i = 0; i < count; i++)
          (path: '/w/shot$i.png', caption: 'Shot $i'),
      ];
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: MediaQuery(
          data: MediaQueryData(
              size: const Size(1200, 900),
              textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: PictureStack(
                  client: DaemonClient('http://127.0.0.1:9', 't'),
                  items: many,
                  onOpen: (_) {},
                  picture: (_) => true,
                  cover: (item, small, onSize) {
                    onSize(shape);
                    return const ColoredBox(color: Color(0xFF808080));
                  },
                ),
              ),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      final controls = find.byKey(const ValueKey('stack-controls'));
      expect(controls, findsOneWidget);
      expect(find.text('1 of $count'), findsOneWidget);
      // The arrows and the count sit on the stack's centre line, or as near
      // as the row allows, and inside the row.
      final row = t.getRect(find.byType(PictureStack));
      final next = t.getRect(find.byTooltip('Next'));
      final prev = t.getRect(find.byTooltip('Previous'));
      expect(prev.left, greaterThanOrEqualTo(row.left - .5));
      expect(next.right, lessThanOrEqualTo(row.right + .5));
      await t.tap(find.byTooltip('Next'));
      await t.pumpAndSettle();
      expect(find.text('2 of $count'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
