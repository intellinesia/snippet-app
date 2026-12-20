import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/theme.dart';

// v19 CM-04: full-width attachment rows, 56 high, remove target 40.
void main() {
  testWidgets('a full phone tray scrolls to the eighth file', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 640);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ComposerAttachmentBar(tiles: [
          for (var i = 1; i <= 8; i++)
            ComposerAttachmentTile(
              name: '$i.txt',
              isImage: false,
              isAudio: false,
              uploading: false,
              onRemove: () {},
            ),
        ]),
      ),
    ));
    final last = find.text('8.txt').hitTestable();
    expect(last, findsNothing);
    await t.drag(find.byType(ComposerAttachmentBar), const Offset(0, -500));
    await t.pumpAndSettle();
    expect(last, findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  for (final vw in [360.0, 393.0, 430.0]) {
    for (final scale in [1.0, 1.35, 2.0]) {
      testWidgets('attachment tray at $vw x$scale', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(vw, 852);
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(t.view.reset);
        ComposerAttachmentTile tile(String n) => ComposerAttachmentTile(
            key: Key(n),
            name: n,
            isImage: false,
            isAudio: false,
            uploading: false,
            sizeBytes: 4012,
            onRemove: () {});
        await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          builder: (c, w) => MediaQuery(
              data: MediaQuery.of(c)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: w!),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ComposerAttachmentBar(
                  tiles: [tile('a.txt'), tile('b.txt'), tile('c.txt')]),
            ),
          ),
        ));
        final a = t.getRect(find.byKey(const Key('a.txt')));
        final remove = t.getSize(find.descendant(of: find.byKey(const Key('a.txt')), matching: find.byWidgetPredicate((w) => w is SizedBox && w.width == 40 && w.height == 40)).first);
        final w = vw - 32;
        // ignore: avoid_print
        print('W $vw x$scale tile=${a.width} x ${a.height}');
        expect(a.width, closeTo(w, 0.1));
        expect(a.height, 56);
        expect(t.takeException(), isNull);
        debugDefaultTargetPlatformOverride = null;
        expect(remove, const Size(40, 40));
      });
    }
  }
}
