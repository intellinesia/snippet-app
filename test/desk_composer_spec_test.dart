import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/composer/cold_strip.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';

import 'support/wake_fakes.dart';

Future<void> _pumpComposer(
  WidgetTester tester, {
  required TextEditingController input,
  required VoiceNoteController voice,
  bool running = false,
  List<Widget> attachments = const [],
  FocusNode? focus,
  TargetPlatform platform = TargetPlatform.macOS,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: ChatComposer(
          input: input,
          focus: focus ?? FocusNode(),
          hint: 'Message agent',
          voice: voice,
          onSend: () {},
          canSend: () => input.text.trim().isNotEmpty,
          hasDraft: () => input.text.trim().isNotEmpty,
          onAttach: () {},
          running: running,
          onStop: running ? () {} : null,
          attachments: () => attachments.isEmpty
              ? null
              : ComposerAttachmentBar(tiles: attachments),
        ),
      ),
    ),
  ));
  await tester.pump();
}

DeskSendButton _action(WidgetTester tester) =>
    tester.widget<DeskSendButton>(find.byType(DeskSendButton));

void main() {
  testWidgets('desktop composer keeps send and stop in one action slot',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final input = TextEditingController();
    final voice = VoiceNoteController(client: FakeWakeClient());
    addTearDown(input.dispose);
    addTearDown(voice.dispose);

    await _pumpComposer(tester, input: input, voice: voice);
    expect(_action(tester).stop, isFalse);
    expect(_action(tester).onTap, isNull);

    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    expect(_action(tester).stop, isFalse);
    expect(_action(tester).onTap, isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    input.clear();
    await _pumpComposer(tester, input: input, voice: voice, running: true);
    expect(_action(tester).stop, isTrue);
    expect(find.byType(DeskSendButton), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-stop')), findsNothing);

    // A draft takes the slot for Send, so Stop moves beside it.
    await tester.enterText(find.byType(TextField), 'also this');
    await tester.pump();
    expect(_action(tester).stop, isFalse);
    expect(find.byKey(const ValueKey('composer-stop')), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop previews sit above the composer with metadata and a gap',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final input = TextEditingController();
    final voice = VoiceNoteController(client: FakeWakeClient());
    addTearDown(input.dispose);
    addTearDown(voice.dispose);

    await _pumpComposer(tester, input: input, voice: voice, attachments: [
      ComposerAttachmentTile(
        name: 'notes.txt',
        isImage: false,
        isAudio: false,
        uploading: false,
        onRemove: () {},
        sizeBytes: 2048,
      ),
    ]);
    expect(find.text('notes.txt'), findsOneWidget);
    expect(find.text('TXT, 2 KB'), findsOneWidget);
    final preview = tester.getRect(find.byType(ComposerAttachmentTile));
    expect(preview.size, const Size(172, 155));
    expect(tester.getTopLeft(find.byType(DeskComposerCard)).dy,
        preview.bottom + 12);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop composer focus stays ringless', (tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final input = TextEditingController();
    final voice = VoiceNoteController(client: FakeWakeClient());
    final focus = FocusNode();
    addTearDown(input.dispose);
    addTearDown(voice.dispose);
    addTearDown(focus.dispose);

    await _pumpComposer(tester, input: input, voice: voice, focus: focus);
    Color? cardBorder() {
      final card = tester
          .widgetList<Container>(find.ancestor(
              of: find.byType(TextField), matching: find.byType(Container)))
          .firstWhere((c) => c.decoration is BoxDecoration);
      return (card.decoration as BoxDecoration).border?.top.color;
    }

    final resting = cardBorder();
    focus.requestFocus();
    await tester.pump();
    // Focus must not light a ring: the resting hairline stays as it is.
    expect(cardBorder(), resting);
    expect(cardBorder(), isNot(AppColors.accent));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('offline desktop composer state reads as words', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Column(children: [
          DeskOfflineComposerNotice(
              message: 'Reconnecting', queued: 2, onRetry: () {}),
        ]),
      ),
    ));
    expect(find.text('Reconnecting · 2 messages will send on reconnect'),
        findsOneWidget);
    expect(find.text('Retry now'), findsOneWidget);
    expect(tester.getSize(find.byType(DeskOfflineComposerNotice)).height, 34);
  });

  for (final (platform, size) in const [
    (TargetPlatform.macOS, Size(1100, 700)),
    (TargetPlatform.android, Size(393, 852)),
    (TargetPlatform.iOS, Size(393, 852)),
  ]) {
    testWidgets('a cancelled recording comes back on ${platform.name}',
      (tester) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(resetToastsForTest);
    final input = TextEditingController();
    final voice = VoiceNoteController(client: FakeWakeClient());
    addTearDown(input.dispose);
    addTearDown(voice.dispose);
    await _pumpComposer(tester,
        input: input, voice: voice, platform: platform);
    expect(voice.setAside(), isNull, reason: 'nothing was recorded');

    voice.debugSeedTake(Uint8List.fromList([1, 2, 3]));
    await tester.pumpAndSettle();
    await tester.tap(platform == TargetPlatform.macOS
        ? find.text('Cancel')
        : find.bySemanticsLabel('Discard'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(voice.hasTake, isFalse);
    expect(find.text('Recording discarded'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(voice.bytes, [1, 2, 3]);
    expect(voice.elapsed, const Duration(seconds: 2));

    final late = voice.setAside()!;
    await tester.pump(const Duration(seconds: 11));
    await late();
    expect(voice.hasTake, isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
    debugDefaultTargetPlatformOverride = null;
  });
  }
}
