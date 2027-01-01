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
import 'package:snippet/media_views.dart' show DaemonScope, FileChip;
import 'package:snippet/composer/desk_plus_menu.dart' show ItemsPlusButton;
import 'package:snippet/composer/message_item_strip.dart';
import 'package:snippet/screens/artifacts_screen.dart' show ArtifactsScreen;
import 'package:snippet/theme.dart';
import 'package:snippet/screens/file_viewer.dart' show FileViewer;

class _Daemon extends DaemonClient {
  _Daemon() : super('https://daemon.invalid', 'test');
  final reads = <String>[];
  Object? fails;
  String? file;
  final fetched = <bool>[];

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

  _on('Message info lists only what the bubble does not show',
      TargetPlatform.android, (t) async {
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: MessageItemList(
                items: MessageItems(client: _Daemon(), meta: const [
          _why,
          {'id': 'b', 'title': 'Costs', 'md': 'x', 'attach': true}
        ])))));
    expect(find.text('Sent with this message'), findsOneWidget);
    expect(find.text('Costs'), findsNothing);
    expect(find.text('Hidden'), findsNothing);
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
    // On a phone it opens straight in the file viewer, with no sheet
    // holding only its chip first.
    expect(find.byType(FileChip), findsNothing);
    final viewer = t.widget<FileViewer>(find.byType(FileViewer));
    expect(viewer.name, 'contract.pdf');
    expect(viewer.path, daemon.file);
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

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    _on('an attached file is a plain tile on ${platform.name}', platform,
        (t) async {
      final tray = ComposerAttachmentController(
          client: _Daemon(),
          onToast: (_, {danger = false}) {})
        ..restore([
          const DraftAttachment(
              name: 'costs.csv', itemId: 'costs', uploadRef: 'upload:a')
        ]);
      final input = MessageItemInput(text: 'Old uploads grew');
      addTearDown(tray.dispose);
      addTearDown(input.dispose);
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: Center(
                  child: SizedBox(
                      width: 360,
                      child: MessageItemStrip(
                          attachments: tray, input: input))))));
      expect(find.textContaining('costs'), findsOneWidget);
      for (final words in ['Attached', 'In your words', 'Hidden']) {
        expect(find.text(words), findsNothing);
      }
      expect(tray.outgoing(input.text).single.toSend(),
          containsPair('attach', true));
    });
  }

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    _on('the + menu offers only files and photos on ${platform.name}', platform,
        (t) async {
      final tray = ComposerAttachmentController(
          client: _Daemon(),
          onToast: (_, {danger = false}) {});
      addTearDown(tray.dispose);
      await t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(body: Center(child: ItemsPlusButton(tray)))));
      await t.tap(find.byType(ItemsPlusButton));
      await t.pumpAndSettle();
      expect(find.text('Photos'), findsOneWidget);
      expect(
          find.text(platform == TargetPlatform.linux ? 'Choose files' : 'Files'),
          findsOneWidget);
      expect(find.text('Write a note'), findsNothing);
      expect(find.text('From Snippet'), findsNothing);
    });
  }

  _on('Artifacts in the phone + menu opens the list', TargetPlatform.android,
      (t) async {
    final daemon = _Daemon();
    final tray = ComposerAttachmentController(
        client: daemon, onToast: (_, {danger = false}) {});
    addTearDown(tray.dispose);
    await t.pumpWidget(DaemonScope(
        client: daemon,
        child: MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(body: Center(child: ItemsPlusButton(tray))))));
    await t.tap(find.byType(ItemsPlusButton));
    await t.pumpAndSettle();
    await t.tap(find.text('Artifacts'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(ArtifactsScreen), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('a note named by its number reads as a note; an agent\'s name stays', () {
    String title(String id, [String? title]) => messageItemTitle(MessageItem(
        id: id, title: title ?? id, ref: 'sha256:x.md', kind: 'note'));
    expect(title('item1'), 'Note');
    expect(title('checks'), 'checks');
    expect(title('a', 'item1'), 'item1', reason: 'someone wrote that');
  });
}
