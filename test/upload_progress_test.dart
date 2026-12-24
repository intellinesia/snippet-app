import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/theme.dart';

void main() {
  // The widget test binding answers every request with a 400 otherwise.
  setUpAll(() => HttpOverrides.global = null);

  test('a counted upload arrives whole and reports up to 1', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    late Map<String, dynamic> got;
    late HttpRequest seen;
    server.listen((req) async {
      seen = req;
      got = jsonDecode(await utf8.decoder.bind(req).join())
          as Map<String, dynamic>;
      req.response.write(jsonEncode({'path': '/up/a.bin'}));
      await req.response.close();
    });
    final bytes = List.generate(700 * 1024, (i) => i % 251);
    final sent = <double>[];
    final client = DaemonClient('http://127.0.0.1:${server.port}', 'tok');

    final path =
        await client.uploadFile(bytes, name: 'a.bin', onProgress: sent.add);

    expect(path, '/up/a.bin');
    expect(got['name'], 'a.bin');
    expect(base64Decode(got['data_base64'] as String), bytes);
    expect(seen.headers.contentType?.mimeType, 'application/json');
    expect(sent.length, greaterThan(5));
    expect(sent, [...sent]..sort());
    expect(sent.last, 1);
  });

  test('a refused counted upload still throws', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      await req.drain<void>();
      req.response.statusCode = 500;
      await req.response.close();
    });
    final client = DaemonClient('http://127.0.0.1:${server.port}', 'tok');
    await expectLater(
        client.uploadFile(List.filled(300 * 1024, 1), onProgress: (_) {}),
        throwsA(anything));
  });

  testWidgets('an uploading file fills a line and moves nothing', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final progress = ValueNotifier<double>(0);
      Future<void> show(bool uploading) => t.pumpWidget(MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
              body: ComposerAttachmentBar(tiles: [
            ComposerAttachmentTile(
                name: 'a.zip',
                isAudio: false,
                isImage: false,
                uploading: uploading,
                progress: progress,
                onRemove: () {})
          ]))));
      await show(true);
      final fill = find.descendant(
          of: find.byType(AnimatedFractionallySizedBox),
          matching: find.byType(ColoredBox));
      expect(fill, findsNothing, reason: 'nothing is known yet');
      progress.value = .5;
      await t.pumpAndSettle();
      final half = t.getSize(fill).width;
      expect(t.getSize(fill).height, 2);
      expect(find.bySemanticsLabel(RegExp('Uploading, 50 percent')),
          findsOneWidget);
      progress.value = 1;
      await t.pumpAndSettle();
      expect(t.getSize(fill).width, closeTo(half * 1.9, .1),
          reason: 'it holds at 95% until the server confirms');
      final name = t.getTopLeft(find.text('a.zip'));
      expect(t.getTopLeft(fill).dx, lessThan(name.dx),
          reason: 'it fills from the left');
      await show(false);
      expect(fill, findsNothing);
      expect(t.getTopLeft(find.text('a.zip')), name);
      await t.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
