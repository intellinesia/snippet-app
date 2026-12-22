import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/desk/desk_press.dart';
import 'package:snippet/desk_tokens.dart';
import 'package:snippet/theme.dart';
import 'support/wake_fakes.dart';

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('eight attachments and keyboard recovery at ${scale}x',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(420, 1000);
        addTearDown(t.view.reset);
        final files = List.generate(8, (_) => Object());
        final failed = files.last;
        final next = files[6];
        var retried = false;
        final focus = FocusNode();
        addTearDown(focus.dispose);
        await t.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            home: MediaQuery(
                data: MediaQueryData(
                    size: const Size(420, 1000),
                    textScaler: TextScaler.linear(scale)),
                child: Scaffold(
                    body: StatefulBuilder(
                        builder: (context, update) => Column(children: [
                              AttachmentField(
                                  focus: focus,
                                  child: ComposerAttachmentBar(tiles: [
                                    for (final file in files)
                                      ComposerAttachmentTile(
                                        attachmentId: file,
                                        name: '${files.indexOf(file)}.zip',
                                        isAudio: false,
                                        isImage: false,
                                        uploading: false,
                                        onRetry: file == failed
                                            ? () => retried = true
                                            : null,
                                        onOpen: () {},
                                        onRemove: () =>
                                            update(() => files.remove(file)),
                                      )
                                  ])),
                              TextField(focusNode: focus),
                            ]))))));
        await t.pumpAndSettle();
        Finder press(String label) =>
            find.byWidgetPredicate((w) => w is DeskPress && w.label == label);
        final first = t.getRect(find.byType(ComposerAttachmentTile).first);
        expect(first.width, 172 * scale);
        expect(t.getSize(press('Remove 0.zip')), Size.square(28 * scale));
        expect(press('Next attachment').hitTestable(), findsOneWidget);
        await t.tap(press('Next attachment'));
        await t.pumpAndSettle();
        expect(press('Previous attachment').hitTestable(), findsOneWidget);
        focusFailedAttachment(failed);
        await t.pumpAndSettle();
        expect(press('Retry 7.zip').hitTestable(), findsOneWidget);
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await t.pumpAndSettle();
        expect(retried, true);
        await t.sendKeyEvent(LogicalKeyboardKey.delete);
        await t.pumpAndSettle();
        expect(files.last, next);
        expect(t.widget<DeskPress>(press('6.zip, ZIP')).focusNode!.hasFocus,
            isTrue);
        while (files.isNotEmpty) {
          final n = files.length;
          await t.sendKeyEvent(LogicalKeyboardKey.backspace);
          await t.pumpAndSettle();
          expect(files.length, n - 1);
        }
        expect(focus.hasFocus, true);
        expect(t.takeException(), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
  for (final scale in [1.0, 2.0]) {
    testWidgets('a scrolling row keeps the whole focus ring at ${scale}x',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final strategy = FocusManager.instance.highlightStrategy;
      FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.alwaysTraditional;
      try {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(700, 1000);
        addTearDown(t.view.reset);
        final root = GlobalKey();
        await t.pumpWidget(RepaintBoundary(
            key: root,
            child: MaterialApp(
                theme: buildAppTheme(),
                home: MediaQuery(
                    data: MediaQueryData(
                        size: const Size(700, 1000),
                        textScaler: TextScaler.linear(scale)),
                    child: Scaffold(
                        body: Padding(
                            padding: const EdgeInsets.all(40),
                            child: ComposerAttachmentBar(tiles: [
                              for (var i = 0; i < 8; i++)
                                ComposerAttachmentTile(
                                    name: '$i.zip',
                                    isAudio: false,
                                    isImage: false,
                                    uploading: false,
                                    onOpen: () {},
                                    onRemove: () {})
                            ])))))));
        await t.pumpAndSettle();
        for (final name in ['0.zip', '7.zip']) {
          final press = find.byWidgetPredicate(
              (w) => w is DeskPress && (w.label ?? '').startsWith('$name,'));
          t.widget<DeskPress>(press).focusNode!.requestFocus();
          await t.pump();
          await Scrollable.ensureVisible(t.element(press), alignment: .5);
          await t.pumpAndSettle();
          final box = t.getRect(press);
          final pixels = (await t.runAsync(() async {
            final boundary = root.currentContext!.findRenderObject()
                as RenderRepaintBoundary;
            final image = await boundary.toImage();
            final data = await image.toByteData();
            image.dispose();
            return data!;
          }))!;
          Color at(Offset o) {
            final i = (o.dy.floor() * 700 + o.dx.floor()) * 4;
            return Color.fromARGB(255, pixels.getUint8(i),
                pixels.getUint8(i + 1), pixels.getUint8(i + 2));
          }

          for (final side in [
            Offset(box.left - 3, box.center.dy),
            Offset(box.right + 2, box.center.dy),
            Offset(box.center.dx, box.top - 3),
          ]) {
            expect(at(side), Desk.focusRing, reason: '$name at $side');
          }
        }
      } finally {
        FocusManager.instance.highlightStrategy = strategy;
        debugDefaultTargetPlatformOverride = null;
      }
    });
  }
  testWidgets(
      'a full tray does not discard the recording when a file is removed',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final voice = VoiceNoteController(client: FakeWakeClient())
        ..debugSeedTake(Uint8List.fromList([1, 2]));
      final input = TextEditingController();
      final focus = FocusNode();
      addTearDown(voice.dispose);
      addTearDown(input.dispose);
      addTearDown(focus.dispose);
      final files = List.generate(8, (_) => Object());
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: StatefulBuilder(
                  builder: (context, update) => ChatComposer(
                      input: input,
                      focus: focus,
                      hint: 'Message',
                      voice: voice,
                      fileCount: files.length,
                      onSend: () {},
                      canSend: () => true,
                      hasDraft: () => true,
                      onAttach: () {},
                      attachments: () => ComposerAttachmentBar(tiles: [
                            for (final file in files)
                              ComposerAttachmentTile(
                                  attachmentId: file,
                                  name: '${files.indexOf(file)}.zip',
                                  isAudio: false,
                                  isImage: false,
                                  uploading: false,
                                  onRemove: () =>
                                      update(() => files.remove(file)))
                          ]))))));
      await t.pumpAndSettle();
      expect(find.byType(ComposerAttachmentTile), findsNWidgets(8));
      expect(find.text('Remove a file to add this recording'), findsOneWidget);
      DeskButton action(String name) =>
          t.widget<DeskButton>(find.widgetWithText(DeskButton, name));
      expect(action('Send').onTap, isNull);
      expect(action('Add more').onTap, isNull);
      await t.tap(find.byWidgetPredicate(
          (w) => w is DeskPress && w.label == 'Remove 0.zip'));
      await t.pumpAndSettle();
      expect(find.byType(ComposerAttachmentTile), findsNWidgets(7));
      expect(action('Send').onTap, isNotNull);
      expect(action('Add more').onTap, isNotNull);
      expect(voice.bytes, [1, 2]);
      await t.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
