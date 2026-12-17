import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/markdown_preview.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

const _pdf = {
  'path': '/tmp/uploads/0a1b.pdf',
  'name': 'Q4 report.pdf',
  'kind': 'file',
  'mime': 'application/pdf',
  'size': 2048,
};

void main() {
  group('MessageAttachment', () {
    test('writes the marker the daemon writes, and reads it back', () {
      final a = MessageAttachment.local('/tmp/a/0a1b.png',
          name: 'Screen: shot [1].png');
      expect(a.kind, 'image');
      expect(
          a.marker,
          '[attached image — Screen shot 1 .png; call view_image on this '
          'exact path to see it: /tmp/a/0a1b.png]');
      final back = parseAttachmentMarkers('look\n\n${a.marker}').single;
      expect(back.path, '/tmp/a/0a1b.png');
      expect(back.name, 'Screen shot 1 .png');
      expect(back.kind, 'image');
    });

    test('legacy markers keep working; audio files read as audio', () {
      final items = parseAttachmentMarkers(
          '[attached file — read it at this exact path: /tmp/note.m4a]\n'
          '[attached image — open or download it: /tmp/in.png]');
      expect(items.map((a) => (a.name, a.kind)), [
        ('note.m4a', 'audio'),
        ('in.png', 'image'),
      ]);
    });

    test('the field wins over body markers', () {
      final items = messageAttachments([_pdf],
          '[attached file — read it at this exact path: /tmp/other.txt]');
      expect(items.single.name, 'Q4 report.pdf');
      expect(items.single.size, 2048);
    });

    test('sends a name only when the stored file differs', () {
      expect(MessageAttachment.local('/tmp/x/a.pdf', name: 'a.pdf').toSend(),
          {'path': '/tmp/x/a.pdf'});
      expect(MessageAttachment.local('/tmp/x/1f2e.pdf', name: 'a.pdf').toSend(),
          {'path': '/tmp/x/1f2e.pdf', 'name': 'a.pdf'});
    });
  });

  group('previews', () {
    test('label the attachment instead of showing its marker', () {
      const body =
          '[attached file — Q4 report.pdf; read it at this exact path: /tmp/uploads/0a1b.pdf]';
      expect(describeAttachments(body), 'File Q4 report.pdf');
      expect(describeAttachments(body, field: [_pdf]), 'File Q4 report.pdf');
      expect(plainPreview('see this\n\n$body'),
          'File Q4 report.pdf · see this');
    });
  });

  testWidgets('an attachment-only chat message renders just the chip',
      (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    var wrapped = 0;
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ChatMessageWithAttachments(
          client: client,
          body: '[attached file — Q4 report.pdf; read it at this exact path: '
              '/tmp/uploads/0a1b.pdf]',
          attachments: const [_pdf],
          mine: true,
          wrapText: (child) {
            wrapped++;
            return child;
          },
        ),
      ),
    ));
    expect(find.byType(FileChip), findsOneWidget);
    expect(find.text('Q4 report.pdf'), findsOneWidget);
    expect(find.textContaining('attached file'), findsNothing);
    expect(wrapped, 0, reason: 'no empty text bubble');
  });

  testWidgets('a session turn draws the field as a chip, not marker text',
      (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Bubble(
          mine: true,
          text: 'Can you read this?\n\n[attached file — Q4 report.pdf; read '
              'it at this exact path: /tmp/uploads/0a1b.pdf]',
          attachments: const [_pdf],
          client: client,
        ),
      ),
    ));
    expect(find.byType(FileChip), findsOneWidget);
    expect(find.text('Q4 report.pdf'), findsOneWidget);
    expect(find.textContaining('exact path'), findsNothing);
  });
}
