import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/theme.dart';

void main() {
  test('a kept preview reads from the machine', () {
    final d = LinkPreviewData.fromJson({
      'title': ' Repo ',
      'description': 'About it',
      'site': 'GitHub',
      'image': base64Encode([1, 2, 3]),
      'image_width': 480,
      'image_height': 270,
    });
    expect(d.title, 'Repo');
    expect(d.snippet, 'About it');
    expect(d.site, 'GitHub');
    expect(d.image, [1, 2, 3]);
    expect(d.isEmpty, isFalse);
    expect(LinkPreviewData.fromJson({}).isEmpty, isTrue);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('a link card shows the kept title on ${platform.name}',
        (t) async {
      debugDefaultTargetPlatformOverride = platform;
      final client = DaemonClient('http://127.0.0.1:1', 't');
      final saved = linkPreviewLoader;
      linkPreviewClient = client;
      var asked = 0;
      linkPreviewLoader = (uri) async {
        asked++;
        return const LinkPreviewData(title: 'Kept title', site: 'Example');
      };
      addTearDown(() {
        linkPreviewClient = null;
        linkPreviewLoader = saved;
      });
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 400,
            child: ChatMessageBody(
                client: client,
                body: 'see\n\nhttps://example.com/page',
                mine: false),
          ),
        ),
      ));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      expect(asked, 1);
      expect(find.text('Kept title'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
