import 'dart:io' show SocketException;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/item_reader.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/drafts.dart';
import 'package:snippet/media_views.dart' show FileChip;
import 'package:snippet/composer/message_item_strip.dart';
import 'package:snippet/theme.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('https://daemon.invalid', 'test');
  final reads = <String>[];
  Object? fails;
  String? file;
  final fetched = <bool>[];

  /// The picker's list, or what loading it throws.
  Object cards = const <Map<String, dynamic>>[];
  int cardLoads = 0;

  @override
  Future<List<Map<String, dynamic>>> getArtifactCards() async {
    cardLoads++;
    if (cards case final List<Map<String, dynamic>> list) return list;
    throw cards;
  }

  @override
  Future<MessageItemContent> readMessageItem(String ownerId, String itemId,
      {bool bytes = true}) async {
    reads.add('$ownerId/$itemId');
    fetched.add(bytes);
    if (file case final path?) {
      return MessageItemContent(const [], 'application/pdf', path: path);
    }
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

Future<_Daemon> _show(WidgetTester t, String body, List<Object?> meta,
    {String owner = 'e1'}) async {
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
                  eventId: owner),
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

  _on('each item in the strip has one state, and starts attached',
      TargetPlatform.linux, (t) async {
    final tray = ComposerAttachmentController(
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
    // An attached item says nothing, but its arrow still says so aloud.
    final attached =
        find.bySemanticsLabel('costs.csv: Attached. Change how it shows');
    expect(find.text('Attached'), findsNothing);
    expect(attached, findsOneWidget);
    expect(find.text('Hidden'), findsNothing);
    expect(tray.outgoing().map((a) => a.toSend()['attach']), [true, true]);
    tray.items.last.attach = false;
    tray.changed();
    await t.pump();
    expect(find.text('Hidden'), findsOneWidget);
    Future<void> choose(String from, String to) async {
      await t.tap(from == 'Attached' ? attached : find.text(from).first);
      await t.pumpAndSettle();
      await t.tap(find.text(to).last);
      await t.pumpAndSettle();
    }

    Object? sentAttach() =>
        tray.outgoing(input.text).map((a) => a.toSend()['attach']).toList();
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
    expect(find.text('These words will open costs.csv.'), findsOneWidget);
    await t.tap(find.text('Link'));
    await t.pumpAndSettle();
    expect(input.text, '[Old uploads](meta:costs) grew');
    expect(find.text('In your words'), findsOneWidget);
    expect(sentAttach(), [null, null], reason: 'no tile beside its words');

    // Losing the words puts the item back where it was.
    input.text = 'grew';
    await t.pumpAndSettle();
    expect(attached, findsOneWidget);
    expect(sentAttach(), [true, null]);

    input.text = '[Old uploads](meta:costs) grew';
    await t.pumpAndSettle();
    await choose('In your words', 'Hidden');
    expect(input.text, 'Old uploads grew');
    expect(sentAttach(), [null, null]);
  });

  _on('on a phone the type opens the menu, which says who can open Hidden',
      TargetPlatform.android, (t) async {
    final tray = ComposerAttachmentController(
        client: _Daemon(), onToast: (_, {danger = false}) {})
      ..restore([
        const DraftAttachment(
            name: 'costs.csv', itemId: 'costs', uploadRef: 'upload:a')
      ]);
    addTearDown(tray.dispose);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(body: MessageItemStrip(attachments: tray))));
    expect(t.getSize(find.byType(ComposerAttachmentBar)).height,
        ComposerAttachmentBar.phoneSide);
    await t.tap(
        find.bySemanticsLabel('costs.csv: Attached. Change how it shows'));
    await t.pumpAndSettle();
    expect(find.text('Not shown, but anyone here can open it'), findsOneWidget);
    await t.tap(find.text('Hidden'));
    await t.pumpAndSettle();
    expect(find.text('Hidden'), findsOneWidget);
    expect(tray.items.single.attach, isFalse);
  });

  _on('a linked PDF names itself and opens in the viewer, not fetched first',
      TargetPlatform.android, (t) async {
    final daemon = await _show(t, 'Sign [the contract](meta:c).', [
      {
        'id': 'c',
        'kind': 'file',
        'ref': 'sha256:${'a' * 64}.pdf',
        'title': 'contract.pdf',
        'size': 2048
      }
    ]);
    daemon.file = '/s/item-files/${'a' * 64}.pdf';
    await t.tap(_words('the contract'));
    await t.pumpAndSettle();
    expect(find.text('This kind of file cannot be shown here.'), findsNothing);
    final chip = t.widget<FileChip>(find.byType(FileChip));
    expect(chip.name, 'contract.pdf');
    expect(chip.path, daemon.file);
    expect(daemon.fetched, [false]);
  });

  _on('an item of a message on its way says when it opens',
      TargetPlatform.android, (t) async {
    final daemon = await _show(t, 'See [this](meta:n).', [
      {'id': 'n', 'kind': 'file', 'title': 'rows.csv', 'ref': 'upload:x.csv'}
    ], owner: 'local-1');
    await t.tap(_words('this'));
    await t.pumpAndSettle();
    expect(find.text('This opens once the message is sent.'), findsOneWidget);
    expect(daemon.reads, isEmpty);
  });

  test('an untitled note is called by its first words', () {
    expect(noteTitle('\n## Release *plan*\n\nMore'), 'Release plan');
    expect(noteTitle('- See [the rows](meta:rows)'), 'See the rows');
    expect(noteTitle('नमस्ते दुनिया'), 'नमस्ते दुनिया');
    expect(noteTitle('---\n***'), 'Note');
    final long = noteTitle('word ' * 40);
    expect(long.length, lessThanOrEqualTo(60));
    expect(long, endsWith('…'));
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    _on('a note without a title goes out under its first words, ${platform.name}',
        platform, (t) async {
      final items = ComposerAttachmentController(
          client: _Daemon(), onToast: (_, {danger = false}) {});
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: Builder(
                  builder: (context) => TextButton(
                      onPressed: () => writeMessageNote(context, items),
                      child: const Text('open'))))));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.text('Add'));
      await t.pump();
      expect(find.text('Write a note first.'), findsOneWidget);
      await t.tap(find.byType(TextField).last);
      await t.pump();
      await t.enterText(find.byType(TextField).last, 'Buy milk\nand eggs');
      await t.pump();
      await t.tap(find.text('Add'));
      await t.pumpAndSettle();
      expect(items.items.single.item!.title, 'Buy milk');
      expect(items.items.single.name, 'Buy milk');
    });

    _on('the picker loads once and searches what it has, ${platform.name}',
        platform, (t) async {
      final daemon = _Daemon()..cards = const SocketException('down');
      final items = ComposerAttachmentController(
          client: daemon, onToast: (_, {danger = false}) {});
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: Center(
                  child: Builder(
                      builder: (context) => TextButton(
                          onPressed: () => pickMessageItem(context, items),
                          child: const Text('open')))))));
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.textContaining('Exception'), findsNothing);
      daemon.cards = [
        {'id': 's/report', 'kind': 'document', 'title': 'Report', 'rev': 2},
        {'id': 's/shot', 'kind': 'image', 'title': 'Sidebar', 'rev': 1},
      ];
      await t.tap(find.text('Retry'));
      await t.pumpAndSettle();
      expect(find.text('Sidebar'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'rep');
      // The next frame already has the answer: nothing loads again.
      await t.pump();
      expect(find.text('Report'), findsOneWidget);
      expect(find.text('Sidebar'), findsNothing);
      await t.enterText(find.byType(TextField), 'zzz');
      await t.pump();
      expect(find.text('No results for “zzz”'), findsOneWidget);
      expect(daemon.cardLoads, 2);
      await t.enterText(find.byType(TextField), '');
      await t.pump();
      await t.tap(find.text('Report'));
      await t.pumpAndSettle();
      expect(items.items.single.item!.ref, 'artifact:s/report@2');
    });
  }

  test('a note named by its number reads as a note; an agent\'s name stays', () {
    String title(String id, [String? title]) => messageItemTitle(MessageItem(
        id: id, title: title ?? id, ref: 'sha256:x.md', kind: 'note'));
    expect(title('item1'), 'Note');
    expect(title('checks'), 'checks');
    expect(title('a', 'item1'), 'item1', reason: 'someone wrote that');
  });
}
