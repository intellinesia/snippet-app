import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/composer/attachment_preview.dart';
import 'package:snippet/theme.dart';

void main() {
  late Directory dir;
  setUpAll(() => dir = Directory.systemTemp.createTempSync('preview_sizing'));
  tearDownAll(() => dir.deleteSync(recursive: true));

  String file(String name) =>
      (File('${dir.path}/$name')..writeAsStringSync('x')).path;

  test('only kinds without an inline preview are card-only', () {
    expect(
        const PreviewAttachment(name: 'p', pastedText: 'hi').cardOnly, isFalse);
    expect(const PreviewAttachment(name: 'a.png', isImage: true).cardOnly,
        isFalse);
    expect(PreviewAttachment(name: 'a.pdf', localPath: file('a.pdf')).cardOnly,
        isTrue);
    expect(
        const PreviewAttachment(name: 'v.m4a', isAudio: true).cardOnly, isTrue);
    expect(PreviewAttachment(name: 'n.md', localPath: file('n.md')).cardOnly,
        isFalse);
    expect(const PreviewAttachment(name: 'gone.md').cardOnly, isTrue);
  });

  Future<double> sheetHeight(
      WidgetTester t, PreviewAttachment a, String title) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
          body: Builder(
              builder: (c) => TextButton(
                  onPressed: () => showAttachmentPreview(c, [a], 0),
                  child: const Text('open')))),
    ));
    await t.tap(find.text('open'));
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final h = t
        .getRect(find
            .ancestor(of: find.text(title), matching: find.byType(ClipRRect))
            .first)
        .height;
    debugDefaultTargetPlatformOverride = null;
    return h;
  }

  testWidgets('a file card sheet sizes to its content', (t) async {
    final h = await sheetHeight(
        t, PreviewAttachment(name: 'b.pdf', localPath: file('b.pdf')), 'b.pdf');
    expect(h, lessThan(844 * 0.6 - 100));
  });

  testWidgets('an image sheet keeps the 60% snap height', (t) async {
    final h = await sheetHeight(
        t,
        PreviewAttachment(
            name: 'i.png',
            isImage: true,
            imageProvider: MemoryImage(Uint8List(0))),
        'i.png');
    expect(h, closeTo(844 * 0.6, 0.5));
  });
}
