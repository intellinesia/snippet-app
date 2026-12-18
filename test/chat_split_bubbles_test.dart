import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/canvas/artifact_cards.dart';
import 'package:snippet/canvas/artifact_link_card.dart';
import 'package:snippet/canvas/canvas_link.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/theme.dart';

// A 1x1 transparent PNG.
final _png = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 't');
  @override
  ImageProvider canvasImage(String thumbUrl, {int? rev}) => MemoryImage(_png);
  @override
  Future<Map<String, dynamic>?> resolveArtifactCard(String ref) async => {
        'id': 'master',
        'kind': 'file',
        'subkind': 'video',
        'title': 'Corrected master',
        'author': 'renders/master.mp4',
        'rev': 1,
        'thumb_url': '/thumb.png',
      };
}

void main() {
  test('a message splits at its cards and keeps text runs together', () {
    expect(chatBodyPieces('Just words.'), isNull);
    final pieces = chatBodyPieces(
        'First line.\n\nSecond line.\n\n[Master](artifact:master)\n\nAfter.')!;
    expect(pieces, hasLength(3));
    expect((pieces[0] as ChatTextPiece).text, 'First line.\n\nSecond line.');
    expect(pieces[1], isA<ChatCardPiece>());
    expect((pieces[2] as ChatTextPiece).text, 'After.');
  });

  testWidgets('each text run gets its own bubble with the card between',
      (t) async {
    final client = _Client();
    var bubbles = 0;
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ChatMessageWithAttachments(
          client: client,
          body: 'The master is ready.\n\n[Master](artifact:master)\n\n'
              'The second still reads best.',
          mine: false,
          wrapText: (child) {
            bubbles++;
            return Container(
                key: ValueKey('bubble-$bubbles'),
                color: Colors.grey,
                child: child);
          },
        ),
      ),
    ));
    await t.pump();
    await t.pump();
    expect(bubbles, 2);
    final first = t.getRect(find.byKey(const ValueKey('bubble-1')));
    final card = t.getRect(find.byType(ArtifactLinkCard));
    final second = t.getRect(find.byKey(const ValueKey('bubble-2')));
    expect(first.bottom, lessThanOrEqualTo(card.top));
    expect(card.bottom, lessThanOrEqualTo(second.top));
    // The card is outside both bubbles.
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('bubble-1')),
            matching: find.byType(ArtifactLinkCard)),
        findsNothing);
    // Each bubble hugs its own run.
    expect(find.byType(ChatPieceText), findsNWidgets(2));
  });

  testWidgets('a picture or video leads with its preview and no Open button',
      (t) async {
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ArtifactLinkCard(
          title: 'Master',
          artifactRef: const ArtifactRef('master'),
          daemonClient: _Client(),
          resolver: (id) async => ArtifactCard(
              id: id,
              kind: 'file',
              subkind: 'video',
              title: 'Corrected master',
              author: 'renders/master.mp4',
              rev: 1,
              thumbUrl: '/thumb.png'),
        ),
      ),
    ));
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('artifact-card-media')), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    // Rev 1 says nothing; the type does.
    expect(find.text('MP4'), findsOneWidget);
    final card = t.getSize(find.byKey(const ValueKey('artifact-card-media')));
    expect(card.width, lessThanOrEqualTo(340));
  });
}
