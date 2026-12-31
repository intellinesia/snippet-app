import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/item_reader.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/desk/reader/preview_media.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/theme.dart';

class _Client extends DaemonClient {
  _Client() : super('http://t', 't');
  final reads = <String>[];
  @override
  Future<MessageItemContent> readMessageItem(String ownerId, String itemId,
      {bool bytes = true}) async {
    reads.add('$ownerId/$itemId');
    if (itemId == 'gone') throw const MessageItemGone();
    return MessageItemContent(const [], 'application/pdf',
        path: '/srv/uploads/$itemId.pdf');
  }
}

late ui.Image _page;
final _asked = <Uri>[];

Future<void> _pump(WidgetTester t, Widget child,
    {TargetPlatform platform = TargetPlatform.android,
    Size size = const Size(390, 844)}) async {
  debugDefaultTargetPlatformOverride = platform;
  SharedPreferences.setMockInitialValues({});
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Material(
          child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: size.width - 32, child: child)))));
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _done(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  debugDefaultTargetPlatformOverride = null;
}

Map<String, Object> _pdf(String name) =>
    {'path': '/tmp/up/${name.toLowerCase()}', 'name': name, 'kind': 'file'};

void main() {
  setUpAll(() async {
    final r = ui.PictureRecorder();
    Canvas(r).drawRect(const Rect.fromLTWH(0, 0, 60, 84),
        Paint()..color = const Color(0xFFFFFFFF));
    _page = await r.endRecording().toImage(60, 84);
  });
  setUp(() {
    resetPdfPages();
    resetLocalPdfPages();
    _asked.clear();
    pdfFirstPage = (uri, _) async {
      _asked.add(uri);
      return uri.toString().contains('locked') ? null : _page;
    };
  });

  testWidgets('a PDF sent with a message shows its first page, not its name',
      (t) async {
    final c = _Client();
    await _pump(
        t,
        SentAttachmentMedia(
            client: c, text: '', attachments: [_pdf('Report.pdf')]));
    expect(find.byKey(const ValueKey('pdf-first-page')), findsOneWidget);
    expect(find.byType(FileChip), findsNothing);
    // Read from the machine by its path, as the file viewer does.
    expect(_asked.single.path, '/fs/download');
    expect(_asked.single.queryParameters['path'], '/tmp/up/report.pdf');
    // The width an agent's PDF takes: the chat less its side room.
    final one = t.getSize(find.byKey(const ValueKey('phone-one')));
    expect(one.width, 390 - 32 - 24);
    await _done(t);
  });

  testWidgets('several PDFs are one row; other files keep their tiles',
      (t) async {
    final c = _Client();
    await _pump(
        t,
        SentAttachmentMedia(client: c, text: '', attachments: [
          _pdf('One.pdf'),
          _pdf('Two.pdf'),
          {'path': '/tmp/up/notes.zip', 'name': 'notes.zip', 'kind': 'file'},
        ]));
    expect(find.byKey(const ValueKey('phone-row')), findsOneWidget);
    expect(find.byKey(const ValueKey('pdf-first-page')), findsNWidgets(2));
    expect(find.byType(FileChip), findsOneWidget);
    await _done(t);
  });

  testWidgets('a locked or broken PDF keeps its icon tile with its name',
      (t) async {
    final c = _Client();
    await _pump(
        t,
        SentAttachmentMedia(
            client: c, text: '', attachments: [_pdf('Locked.pdf')]));
    expect(find.byKey(const ValueKey('pdf-first-page')), findsNothing);
    expect(find.byKey(const ValueKey('phone-one-plain')), findsOneWidget);
    expect(find.text('Locked.pdf'), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    await _done(t);
  });

  testWidgets('while a slow PDF loads its tile has the page shape', (t) async {
    final c = _Client();
    final slow = Completer<ui.Image?>();
    pdfFirstPage = (_, __) => slow.future;
    await _pump(
        t,
        SentAttachmentMedia(
            client: c, text: '', attachments: [_pdf('Big.pdf')]));
    expect(find.byKey(const ValueKey('pdf-loading')), findsOneWidget);
    final one = t.getSize(find.byKey(const ValueKey('phone-one')));
    // A page's shape from the start, cut to the tallest an artifact's
    // tile goes, so nothing jumps when it draws.
    expect(one.height, closeTo(one.width * 1.25, 1));
    slow.complete(_page);
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('pdf-first-page')), findsOneWidget);
    await _done(t);
  });

  testWidgets('on the desktop a sent PDF is the artifacts\' stack card',
      (t) async {
    final c = _Client();
    await _pump(
        t,
        SentAttachmentMedia(
            client: c,
            text: '',
            crossAxisAlignment: CrossAxisAlignment.start,
            attachments: [_pdf('Report.pdf')]),
        platform: TargetPlatform.macOS,
        size: const Size(900, 700));
    expect(find.byKey(const ValueKey('message-pdfs')), findsOneWidget);
    expect(find.byKey(const ValueKey('pdf-first-page')), findsOneWidget);
    expect(find.byType(FileChip), findsNothing);
    await _done(t);
  });

  testWidgets('on the desktop one that won\'t open is its name and kind',
      (t) async {
    final c = _Client();
    await _pump(
        t,
        SentAttachmentMedia(
            client: c,
            text: '',
            crossAxisAlignment: CrossAxisAlignment.start,
            attachments: [_pdf('Locked.pdf')]),
        platform: TargetPlatform.macOS,
        size: const Size(900, 700));
    expect(find.byKey(const ValueKey('pdf-first-page')), findsNothing);
    expect(find.byKey(const ValueKey('plain-name')), findsOneWidget);
    expect(find.text('Locked.pdf'), findsOneWidget);
    await _done(t);
  });

  testWidgets('the user\'s own PDFs end at the right edge', (t) async {
    final c = _Client();
    await _pump(
        t,
        SentAttachmentMedia(
            client: c,
            text: '',
            attachments: [_pdf('One.pdf'), _pdf('Two.pdf')]));
    final row = t.getRect(find.byKey(const ValueKey('phone-row')));
    expect(row.right, 390 - 32);
    expect(row.width, lessThan(390 - 32 - 24));
    await _done(t);
  });

  testWidgets('a PDF sent as a message item is read where the service keeps it',
      (t) async {
    final c = _Client();
    final items = MessageItems(client: c, ownerId: 'm1', meta: [
      {'id': 'deck', 'ref': 'upload:a1', 'title': 'Deck.pdf', 'attach': true},
      {'id': 'gone', 'ref': 'upload:a2', 'title': 'Old.pdf', 'attach': true},
      {'id': 'cost', 'ref': 'upload:a3', 'title': 'Costs.csv', 'attach': true},
    ]);
    await _pump(t, MessageItemTiles(items: items, filesShown: false));
    expect(c.reads, containsAll(['m1/deck', 'm1/gone']));
    expect(c.reads, isNot(contains('m1/cost')));
    expect(_asked.single.queryParameters['path'], '/srv/uploads/deck.pdf');
    expect(find.byKey(const ValueKey('phone-row')), findsOneWidget);
    expect(find.byKey(const ValueKey('pdf-first-page')), findsOneWidget);
    // The one that can't be opened keeps its icon and name in the row.
    expect(find.text('Old.pdf'), findsOneWidget);
    // Anything else keeps its quiet tile.
    expect(find.text('Costs.csv'), findsOneWidget);
    await _done(t);
  });

  testWidgets('a PDF in the message box shows a small first page', (t) async {
    final drawn = <int>[];
    localPdfFirstPage = ({path, bytes, required width}) async {
      drawn.add(width);
      return bytes!.isEmpty ? null : _page;
    };
    Widget tile(String name, Uint8List bytes) => ComposerAttachmentTile(
        name: name,
        isImage: false,
        isAudio: false,
        uploading: false,
        bytes: bytes,
        onRemove: () {});
    await _pump(t, tile('Brief.pdf', Uint8List.fromList([1, 2, 3])));
    expect(find.byKey(const ValueKey('pdf-thumb')), findsOneWidget);
    expect(find.text('PDF'), findsOneWidget);
    expect(drawn, [252]);
    await _done(t);

    // One that won't open keeps its icon.
    await _pump(t, tile('Broken.pdf', Uint8List(0)));
    expect(find.byKey(const ValueKey('pdf-thumb')), findsNothing);
    expect(find.text('Broken.pdf'), findsOneWidget);
    await _done(t);
  });
}
