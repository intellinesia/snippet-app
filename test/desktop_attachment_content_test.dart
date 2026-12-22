import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/desktop_attachment_content.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

void main() {
  late Directory dir;

  setUpAll(() async {
    dir = await Directory.systemTemp.createTemp('attachment_content_test');
  });

  tearDownAll(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  String file(String name, List<int> bytes) {
    final path = '${dir.path}/$name';
    File(path).writeAsBytesSync(bytes, flush: true);
    return path;
  }

  ComposerAttachmentTile tile({
    required String name,
    String? localPath,
    String? pastedText,
    Uint8List? bytes,
    String? remotePath,
    DaemonClient? client,
    bool isImage = false,
    bool isAudio = false,
    bool voiceNote = false,
  }) =>
      ComposerAttachmentTile(
        name: name,
        isImage: isImage,
        isAudio: isAudio,
        voiceNote: voiceNote,
        uploading: false,
        onRemove: () {},
        localPath: localPath,
        pastedText: pastedText,
        bytes: bytes,
        remotePath: remotePath,
        client: client,
      );

  Future<void> pumpContent(WidgetTester t, ComposerAttachmentTile attachment,
      {double width = 172, double height = 110}) async {
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            height: height,
            child: DesktopAttachmentContent(tile: attachment),
          ),
        ),
      ),
    ));
    // Each file read needs a real turn, then a fake one to resume the widget.
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
      await t.pump();
    }
  }

  testWidgets('CSV shows the first six rows in aligned columns', (t) async {
    final path = file(
        'table.csv',
        utf8.encode('name,value\nalpha,1\nbeta,2\ngamma,3\n'
            'delta,4\nepsilon,5\nzeta,6\n'));
    await pumpContent(t, tile(name: 'table.csv', localPath: path));
    await t.pumpAndSettle();

    expect(find.text('alpha'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('epsilon'), findsOneWidget);
    expect(find.text('zeta'), findsNothing);
    expect(t.getTopLeft(find.text('1')).dx,
        greaterThan(t.getTopLeft(find.text('alpha')).dx));
  });

  testWidgets('text files are capped at the first 64 KB', (t) async {
    final content = 'first line\n${'x' * (70 * 1024)}\nAFTER_LIMIT';
    final path = file('notes.txt', utf8.encode(content));
    await pumpContent(t, tile(name: 'notes.txt', localPath: path));
    await t.pumpAndSettle();

    final rendered = t
        .widgetList<Text>(find.byType(Text))
        .map((w) => w.data ?? '')
        .join('\n');
    expect(rendered, contains('first line'));
    expect(rendered, isNot(contains('AFTER_LIMIT')));
    expect(rendered.length, lessThanOrEqualTo(64 * 1024));
  });

  testWidgets('a missing local text file falls back to its remote copy',
      (t) async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    String? range;
    final server = (await t.runAsync(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        range = request.headers.value('range');
        request.response.write('remote copy');
        request.response.close();
      });
      return server;
    }))!;
    addTearDown(() => server.close(force: true));
    final client = DaemonClient('http://127.0.0.1:${server.port}', 'token');

    await pumpContent(
      t,
      tile(
        name: 'draft.txt',
        localPath: '${dir.path}/gone.txt',
        remotePath: '/uploads/draft.txt',
        client: client,
      ),
    );
    await t.pumpAndSettle();

    expect(find.textContaining('remote copy'), findsOneWidget);
    expect(range, 'bytes=0-65535');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 31));
  });

  testWidgets('a valid picture renders as a cropped still image', (t) async {
    final png = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    final path = file('picture.png', png);
    await pumpContent(
        t, tile(name: 'picture.png', localPath: path, isImage: true));
    await t.pumpAndSettle();

    expect(find.byType(RawImage), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a broken picture falls back to the type icon', (t) async {
    final path = file('broken.png', utf8.encode('not a picture'));
    await pumpContent(
        t, tile(name: 'broken.png', localPath: path, isImage: true));
    await t.pumpAndSettle();

    expect(find.byType(RawImage), findsNothing);
    expect(find.byType(AppIcon), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('pasted text uses readable composer text rather than an icon',
      (t) async {
    await pumpContent(
      t,
      tile(name: 'pasted.txt', pastedText: 'first pasted line\nsecond line'),
    );
    await t.pumpAndSettle();

    expect(find.text('first pasted line\nsecond line'), findsOneWidget);
    expect(find.byType(AppIcon), findsNothing);
  });

  testWidgets('voice notes show a play control and waveform', (t) async {
    await pumpContent(
      t,
      tile(
        name: 'take.m4a',
        bytes: Uint8List.fromList([1, 2, 3, 4]),
        isAudio: true,
        voiceNote: true,
      ),
    );
    await t.pumpAndSettle();

    final play = find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == 'Play voice note');
    expect(play, findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(DesktopAttachmentContent),
            matching: find.byType(CustomPaint)),
        findsWidgets);
    await t.tap(play);
    await t.pump();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 31));
  });

  testWidgets('a broken PDF falls back to the PDF type icon', (t) async {
    final path = file('broken.pdf', utf8.encode('not a pdf'));
    await pumpContent(
      t,
      tile(name: 'broken.pdf', localPath: path),
      width: 148,
    );
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }

    expect(find.byType(RawImage), findsNothing);
    expect(find.byType(AppIcon), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
