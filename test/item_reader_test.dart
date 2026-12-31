import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/item_reader.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/drafts.dart';
import 'package:snippet/composer/message_item_strip.dart';
import 'package:snippet/theme.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('https://daemon.invalid', 'test');
  final reads = <String>[];
  Object? fails;

  @override
  Future<MessageItemContent> readMessageItem(String ownerId, String itemId) async {
    reads.add('$ownerId/$itemId');
    if (fails case final error?) throw error;
    return MessageItemContent('Stored words'.codeUnits, 'text/plain');
  }
}

const _why = {'id': 'why', 'title': 'Why now', 'md': 'It is cheaper.'};

void _on(String name, TargetPlatform platform, WidgetTesterCallback body) =>
    testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = platform;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = platform == TargetPlatform.android
          ? const Size(430, 900)
          : const Size(1100, 750);
      addTearDown(t.view.reset);
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

Future<_Daemon> _show(WidgetTester t, String body, List<Object?> meta) async {
  final daemon = _Daemon();
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: ChatMessageBody(
                  client: daemon,
                  body: body,
                  mine: false,
                  meta: meta,
                  eventId: 'e1'),
            ),
          ],
        ),
      ),
    ),
  ));
  await t.pump();
  return daemon;
}

Finder _words(String text) => find.text(text);

void main() {
  _on('hover opens beside the words and leaving closes', TargetPlatform.linux,
      (t) async {
    await _show(t, 'We go [this week](meta:why).', [_why]);
    expect(_words('It is cheaper.'), findsNothing);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(_words('this week')));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.textContaining('It is cheaper.', findRichText: true),
        findsWidgets);
    await mouse.moveTo(const Offset(1000, 700));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump();
    expect(find.textContaining('It is cheaper.', findRichText: true),
        findsNothing);
  });

  _on('Enter opens, Esc closes and focus returns to the words',
      TargetPlatform.linux, (t) async {
    await _show(t, 'We go [this week](meta:why).', [_why]);
    // The first stop is the text itself, for selecting.
    for (var i = 0; i < 2; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
    }
    final words = FocusManager.instance.primaryFocus;
    expect(words?.debugLabel, 'item words');
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    await t.pump();
    expect(find.textContaining('It is cheaper.', findRichText: true),
        findsWidgets);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    await t.pump();
    expect(find.textContaining('It is cheaper.', findRichText: true),
        findsNothing);
    expect(FocusManager.instance.primaryFocus, words);
  });

  _on('a phone tap near the words opens a sheet', TargetPlatform.android,
      (t) async {
    await _show(t, 'We go [this week](meta:why).', [_why]);
    final words = t.getRect(_words('this week'));
    await t.tapAt(words.bottomCenter + const Offset(0, 10));
    await t.pumpAndSettle();
    expect(find.text('Why now'), findsOneWidget);
    expect(find.textContaining('It is cheaper.', findRichText: true),
        findsWidgets);
  });

  _on('a hidden item says nothing in the message', TargetPlatform.linux,
      (t) async {
    final daemon = await _show(t, 'We go this week.', [_why]);
    expect(find.textContaining('Why now', findRichText: true), findsNothing);
    expect(find.byType(MessageItemTiles), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Why now|Hidden')), findsNothing);
    expect(daemon.reads, isEmpty);
  });

  _on('linked twice and attached still shows one tile', TargetPlatform.linux,
      (t) async {
    await _show(t, '[One](meta:why) and [two](meta:why).', [
      {..._why, 'attach': true}
    ]);
    expect(find.text('Why now'), findsOneWidget);
    expect(_words('One'), findsOneWidget);
    expect(_words('two'), findsOneWidget);
  });

  _on('words for an item that is not here stay plain', TargetPlatform.linux,
      (t) async {
    await _show(t, 'See [the plan](meta:gone).', [_why]);
    expect(find.textContaining('meta:', findRichText: true), findsNothing);
    expect(find.bySemanticsLabel(RegExp('opens')), findsNothing);
  });

  for (final (error, says) in [
    (Exception('offline'), 'This could not load.'),
    (const MessageItemGone(), 'This is no longer available.'),
  ]) {
    _on('a stored item: $says', TargetPlatform.android, (t) async {
      final daemon = await _show(t, 'See [the plan](meta:a).', [
        {'id': 'a', 'title': 'Plan'}
      ]);
      daemon.fails = error;
      await t.tap(_words('the plan'));
      await t.pumpAndSettle();
      expect(find.text(says), findsOneWidget);
      expect(daemon.reads, ['e1/a']);
      final retry = find.text('Retry');
      expect(retry, error is MessageItemGone ? findsNothing : findsOneWidget);
      if (error is MessageItemGone) return;
      daemon.fails = null;
      await t.tap(retry);
      await t.pumpAndSettle();
      expect(find.textContaining('Stored words', findRichText: true),
          findsWidgets);
    });
  }

  _on('linked words grow with the text, once', TargetPlatform.android,
      (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await _show(t, 'plan\n\n[plan](meta:why)', [_why]);
    final plain = t.getSize(find.text('plan', findRichText: true).first);
    final box = t.renderObject<RenderBox>(_words('plan').last);
    final drawn = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    expect(drawn.height, closeTo(plain.height, 4));
  });

  _on('Message info lists hidden and attached items', TargetPlatform.android,
      (t) async {
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: MessageItemList(
                items: MessageItems(client: _Daemon(), meta: const [
                  _why,
                  {'id': 'b', 'title': 'Costs', 'md': 'x', 'attach': true}
                ]),
                body: 'Hello'))));
    expect(find.text('Sent with this message'), findsOneWidget);
    expect(find.text('Hidden'), findsOneWidget);
    expect(find.text('Attached'), findsOneWidget);
  });

  _on('each item in the strip has one state, and files start attached',
      TargetPlatform.linux, (t) async {
    final tray = ComposerAttachmentController(
        takesItems: true,
        client: _Daemon(),
        onToast: (_, {danger = false}) {})
      ..restore([
        const DraftAttachment(
            name: 'costs.csv', itemId: 'costs', uploadRef: 'upload:a')
      ])
      ..addItem(const MessageItem(id: 'why', title: 'Why now', md: 'x'));
    final input = MessageItemInput(text: 'Old uploads grew');
    addTearDown(tray.dispose);
    addTearDown(input.dispose);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: Center(
                child: SizedBox(
                    width: 480,
                    child:
                        MessageItemStrip(attachments: tray, input: input))))));
    expect(find.text('Attached'), findsOneWidget);
    expect(find.text('Hidden'), findsOneWidget);
    Future<void> choose(String from, String to) async {
      await t.tap(find.text(from).first);
      await t.pumpAndSettle();
      await t.tap(find.text(to).last);
      await t.pumpAndSettle();
    }

    const hiddenHint =
        'Hidden is not private. Anyone in this chat can open it.';
    Object? sentAttach() =>
        tray.outgoing(input.text).map((a) => a.toSend()['attach']).toList();
    expect(find.text(hiddenHint), findsOneWidget);
    expect(sentAttach(), [true, null]);

    // Stopping halfway changes nothing.
    await choose('Attached', 'In your words');
    expect(find.text('Select the words that open costs.csv.'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle();
    expect(input.text, 'Old uploads grew');
    expect(sentAttach(), [true, null]);

    await choose('Attached', 'In your words');
    input.selection = const TextSelection(baseOffset: 0, extentOffset: 11);
    await t.pump();
    await t.tap(find.text('Open costs.csv from here'));
    await t.pumpAndSettle();
    expect(input.text, '[Old uploads](meta:costs) grew');
    expect(find.text('In your words'), findsOneWidget);
    expect(sentAttach(), [null, null], reason: 'no tile beside its words');

    // Losing the words puts the item back where it was.
    input.text = 'grew';
    await t.pumpAndSettle();
    expect(find.text('Attached'), findsOneWidget);
    expect(sentAttach(), [true, null]);

    input.text = '[Old uploads](meta:costs) grew';
    await t.pumpAndSettle();
    await choose('In your words', 'Hidden');
    expect(input.text, 'Old uploads grew');
    expect(sentAttach(), [null, null]);
  });
}
