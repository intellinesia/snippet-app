import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/ask_kit.dart';
import 'package:snippet/chat/choices.dart';
import 'package:snippet/chat/hit_pad.dart';
import 'package:snippet/chat/reply_focus.dart';
import 'package:snippet/chat/tool_output_sheet.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/composer/composer_tray.dart';
import 'package:snippet/composer/pin_card.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/platform.dart';
import 'package:snippet/theme.dart';

import 'support/wake_fakes.dart';

void main() {
  void android(String name, Future<void> Function(WidgetTester t) body) =>
      testWidgets(name, (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(393, 852);
        final semantics = t.ensureSemantics();
        try {
          await body(t);
        } finally {
          semantics.dispose();
          t.view.reset();
          debugDefaultTargetPlatformOverride = null;
        }
      });

  void big(WidgetTester t, Finder f) {
    final s = t.getSemantics(f).rect.size;
    expect(s.width, greaterThanOrEqualTo(kPhoneTarget), reason: '$f');
    expect(s.height, greaterThanOrEqualTo(kPhoneTarget), reason: '$f');
  }

  android('the focused reply sends and closes from 48px targets', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: PhoneReplyFocus(
        animation: kAlwaysCompleteAnimation,
        header: const SizedBox(),
        bubbleBuilder: (_) => const Text('Hi'),
        mine: false,
        initialText: 'Yes',
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    for (final k in ['reply-focus-send', 'reply-focus-close']) {
      expect(t.getSize(find.byKey(ValueKey(k))), const Size(48, 48));
    }
    // The pill and the round button keep their places.
    final send = t.getRect(find.byKey(const ValueKey('reply-focus-send')));
    expect(393 - send.center.dx, 12 + 1 + 6 + 24);
  });

  android('composer controls reach 48px', (t) async {
    final voice = VoiceNoteController(client: FakeWakeClient());
    final input = TextEditingController(text: 'hello');
    addTearDown(input.dispose);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: ChatComposer(
            input: input,
            focus: FocusNode(),
            hint: 'Message',
            voice: voice,
            onSend: () {},
            canSend: () => true,
            hasDraft: () => true,
            onAttach: () {},
            running: false,
            quietCapsule: true,
            above: [
              PendingReplyBanner(author: 'Acra', text: 'Hi', onClear: () {}),
              ComposerTrayHeader(title: 'Hand off to', onBack: () {}),
            ],
            attachments: () => ComposerAttachmentBar(tiles: [
              ComposerAttachmentTile(
                  name: 'a.pdf',
                  isImage: false,
                  isAudio: false,
                  uploading: false,
                  onRemove: () {}),
            ]),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    for (final l in ['Send', 'Attach', 'Clear reply', 'Back', 'Remove a.pdf']) {
      big(t, find.bySemanticsLabel(l));
    }
    await t.pumpWidget(const SizedBox());
    voice.dispose();
  });

  android('question, pin and tool output buttons reach 48px', (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: HitPadScope(
          child: Column(children: [
            AskButton('Approve', onTap: () {}),
            ComposerPinCard(
                pin: const ComposerPinnedMessage(id: 'p', title: 'Plan'),
                onUnpin: () {},
                onOpen: () {}),
            const ToolOutputSheet(input: 'a', output: 'b', error: 'c'),
          ]),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    for (final l in ['Approve', 'Unpin', 'Open', 'Input', 'Error', 'Copy']) {
      big(t, find.text(l));
    }
  });

  android('a control with no scope above it still builds and taps', (t) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      home: Center(
        child: HitPad(
          child: GestureDetector(
              onTap: () => taps++,
              child: const SizedBox.square(
                  dimension: 20, child: ColoredBox(color: Color(0xFF000000)))),
        ),
      ),
    ));
    await t.tap(find.byType(HitPad));
    expect(taps, 1);
  });

  android('a touch just outside a chip or quote still lands on it', (t) async {
    final got = <String>[];
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: HitPadScope(
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ReplyContextLine(
                      text: 'The first one', onTap: () => got.add('quote')),
                  const SizedBox(height: 60),
                  ChatChoices(
                      choices: const ['Ship it', 'Hold off'],
                      chosen: null,
                      onPick: got.add),
                ],
              ),
            ),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(milliseconds: 300));
    final quote = t.getRect(find.byType(ReplyContextLine));
    expect(quote.height, lessThan(kPhoneTarget));
    await t.tapAt(quote.center - const Offset(0, 23));
    final chip = t.getRect(
        find.ancestor(of: find.text('Ship it'), matching: find.byType(HitPad)));
    expect(chip.height, 40);
    await t.tapAt(chip.center + const Offset(0, 23));
    await t.pump(const Duration(milliseconds: 300));
    await t.tapAt(chip.center + const Offset(0, 40));
    await t.pump(const Duration(milliseconds: 300));
    expect(got, ['quote', 'Ship it']);
  });
}
