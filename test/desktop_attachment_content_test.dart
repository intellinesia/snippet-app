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
