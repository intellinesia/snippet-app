import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/composer/composer_card.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/theme.dart';

// Phone: attachments sit inside the composer as square tiles above the
// words, with the buttons on a row of their own; with none, the composer is
// the single row it always was.
void main() {
  Future<void> pump(WidgetTester t, List<Widget> tiles,
      {double scale = 1}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 640);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      builder: (c, w) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
          child: w!),
      home: Scaffold(
        body: Column(children: [
          const Spacer(),
          ChatComposer(
            input: TextEditingController(),
            focus: FocusNode(),
            hint: 'Message Snippet',
            voice: VoiceNoteController(
                client: DaemonClient('http://127.0.0.1:9', 'tok')),
            quietCapsule: true,
            onSend: () {},
            canSend: () => true,
            hasDraft: () => tiles.isNotEmpty,
            onAttach: () {},
            attachments: () =>
                tiles.isEmpty ? null : ComposerAttachmentBar(tiles: tiles),
          ),
        ]),
      ),
    ));
    await t.pump(const Duration(milliseconds: 400));
  }

  ComposerAttachmentTile tile(String n, {VoidCallback? onRemove}) =>
      ComposerAttachmentTile(
          key: Key(n),
          name: n,
          isImage: false,
          isAudio: false,
          uploading: false,
          onRemove: onRemove ?? () {});

  testWidgets('no attachment: the composer is one row', (t) async {
    await pump(t, []);
    expect(find.byType(ComposerAttachmentBar), findsNothing);
    final card = t.getRect(find.byType(ComposerCard));
    final field = t.getRect(find.byType(TextField));
    expect(card.height, lessThan(70));
    expect(field.center.dy, closeTo(card.center.dy, 4));
    debugDefaultTargetPlatformOverride = null;
  });

  for (final scale in [1.0, 1.4]) {
    testWidgets('files sit inside the card, above the words (x$scale)',
        (t) async {
      final removed = <String>[];
      await pump(
          t,
          [
            tile('a.pdf', onRemove: () => removed.add('a.pdf')),
            tile('b.dart'),
            tile('c.zip'),
            tile('d.txt'),
          ],
          scale: scale);
      expect(t.takeException(), isNull);
      expect(
          find.descendant(
              of: find.byType(ComposerCard),
              matching: find.byType(ComposerAttachmentBar)),
          findsOneWidget);
      final card = t.getRect(find.byType(ComposerCard));
      final a = t.getRect(find.byKey(const Key('a.pdf')));
      final field = t.getRect(find.byType(TextField));
      expect(a.top, greaterThan(card.top));
      expect(a.bottom, lessThan(field.top), reason: 'files above the words');
      expect(a.width, a.height, reason: 'square');
      // The PDF's type shows in its label.
      expect(find.text('PDF'), findsOneWidget);
      // The row is wider than the card, so the last one peeks in.
      final d = t.getRect(find.byKey(const Key('d.txt')));
      expect(d.right, greaterThan(card.right));
      await t.tap(find.byKey(const ValueKey('remove-a.pdf')));
      expect(removed, ['a.pdf']);
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
