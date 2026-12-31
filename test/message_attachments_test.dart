import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/drafts.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/markdown_preview.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

import 'support/uploads.dart';
import 'package:snippet/chat/pdf_files.dart';

class _UploadDaemon extends DaemonClient {
  _UploadDaemon() : super('https://daemon.invalid', 'test');

  final calls = <String>[];
  final failures = <String>{};

  @override
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) async {
    final n = name ?? 'unnamed';
    calls.add(n);
    if (failures.contains(n)) throw StateError('upload failed');
    return uploadedAt('/tmp/uploads/${calls.length}-$n');
  }
}

typedef _Toast = ({String message, bool danger});

typedef _Fixture = ({
  ComposerAttachmentController tray,
  _UploadDaemon daemon,
  List<_Toast> toasts,
});

_Fixture _fixture() {
  final daemon = _UploadDaemon();
  final toasts = <_Toast>[];
  final tray = ComposerAttachmentController(
    client: daemon,
    onToast: (message, {danger = false}) =>
        toasts.add((message: message, danger: danger)),
  );
  addTearDown(tray.dispose);
  return (tray: tray, daemon: daemon, toasts: toasts);
}

PickedAttachment _picked(String name) => (
      name: name,
      localPath: '/local/$name',
      readBytes: () async => Uint8List.fromList(name.codeUnits),
    );

List<PickedAttachment> _batch(String prefix, int first, int last) => [
      for (var i = first; i <= last; i++) _picked('$prefix-$i.txt'),
    ];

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
      const a = MessageAttachment(
          path: '/tmp/a/0a1b.png', name: 'Screen: shot [1].png', kind: 'image');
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

    test('recorded take keeps its origin through draft, send and reply preview; a picked M4A does not', () async {
      final tray = ComposerAttachmentController(
        client: DaemonClient('https://daemon.invalid', 'test'),
        onToast: (message, {danger = false}) {},
      );
      addTearDown(tray.dispose);
      final files = [
        (name: 'clip.m4a', localPath: null, readBytes: () async => Uint8List(1))
      ];
      Future<MessageUpload> upload(Uint8List b, String name) async =>
          uploadedAt('/tmp/123.m4a');
      for (final recorded in [true, false]) {
        if (recorded) {
          await tray.attachRecordedTake(Uint8List(1), 'clip.m4a', upload);
        } else {
          await tray.ingest(files, upload: upload);
        }
        final draft = DraftAttachment.fromJson(tray.readyDrafts().single.toJson());
        tray.clear();
        tray.restore([draft]);
        final sent = tray.outgoing().single;
        expect(sent.toSend()['voice_note'],
            recorded ? true : null);
        final echoed = parseAttachmentMarkers(sent.marker).single;
        expect(echoed.label, recorded ? 'Voice note' : 'Audio');
        expect(describeAttachments(sent.marker, field: [sent.toJson()]), echoed.label);
        tray.clear();
      }
    });
    test('the field wins over body markers', () {
      final items = messageAttachments([_pdf],
          '[attached file — read it at this exact path: /tmp/other.txt]');
      expect(items.single.name, 'Q4 report.pdf');
      expect(items.single.size, 2048);
    });

    test('a file is sent as an item, never by its path', () async {
      final f = _fixture();
      await f.tray.ingest([_picked('a.pdf')]);
      final sent = f.tray.outgoing().single.toSend();
      expect(sent['ref'], 'upload:1-a.pdf');
      expect(sent['title'], 'a.pdf');
      expect(sent['attach'], isTrue);
      expect('$sent', isNot(contains('/tmp/')));
    });
  });

  group('ComposerAttachmentController multiple attachments', () {
    test('a later pick adds files instead of replacing the current one',
        () async {
      final f = _fixture();
      await f.tray.ingest([_picked('first.pdf')]);
      await f.tray.ingest([_picked('second.pdf'), _picked('third.pdf')]);

      expect(f.tray.items.map((a) => a.name),
          ['first.pdf', 'second.pdf', 'third.pdf']);
      expect(f.tray.outgoing().map((a) => a.name),
          ['first.pdf', 'second.pdf', 'third.pdf']);
      expect(f.toasts, isEmpty);
    });

    test('a multi-file pick keeps its order through upload and send', () async {
      final f = _fixture();
      await f.tray.ingest(
          [_picked('zeta.txt'), _picked('alpha.txt'), _picked('mid.txt')]);

      expect(f.daemon.calls, ['zeta.txt', 'alpha.txt', 'mid.txt']);
      expect(f.tray.items.map((a) => a.name),
          ['zeta.txt', 'alpha.txt', 'mid.txt']);
      expect(f.tray.outgoing().map((a) => a.name),
          ['zeta.txt', 'alpha.txt', 'mid.txt']);
    });

    test('duplicate picks are separate attachment entries', () async {
      final f = _fixture();
      await f.tray.ingest([_picked('same.txt'), _picked('same.txt')]);

      expect(f.tray.items, hasLength(2));
      expect(f.tray.outgoing(), hasLength(2));
      expect(f.daemon.calls, ['same.txt', 'same.txt']);
    });

    test('the eight-file cap accepts the first available slots and warns about the surplus',
        () async {
      final f = _fixture();
      await f.tray.ingest(_batch('already', 1, 7));
      await f.tray.ingest(_batch('incoming', 8, 10));

      expect(f.tray.items.map((a) => a.name), [
        for (var i = 1; i <= 7; i++) 'already-$i.txt',
        'incoming-8.txt',
      ]);
      expect(f.tray.outgoing(), hasLength(8));
      expect(f.daemon.calls, hasLength(8));
      expect(f.toasts, hasLength(1));
      expect(f.toasts.single.message,
          'Up to 8 attachments per message. 2 files not added.');
    });

    test('removing a queued file skips its upload and frees its slot', () async {
      final f = _fixture();
      final batch = f.tray.ingest(_batch('file', 1, 8));
      f.tray.remove(f.tray.items[1]);
      await batch;
      await f.tray.ingest([_picked('replacement.txt')]);
      expect(f.daemon.calls, isNot(contains('file-2.txt')));
      expect(f.tray.outgoing(), hasLength(8));
      expect(f.tray.outgoing().last.name, 'replacement.txt');
      expect(f.toasts, isEmpty);
    });

    test('an oversized restored draft stays editable until it fits', () {
      final f = _fixture();
      f.tray.restore([
        for (var i = 0; i < 9; i++)
          DraftAttachment(name: '$i.txt', remotePath: '/u/$i.txt'),
      ]);
      expect(f.tray.checkSendLimit(), isFalse);
      expect(f.tray.items, hasLength(9));
      f.tray.remove(f.tray.items.first);
      expect(f.tray.checkSendLimit(), isTrue);
    });

    test('pasted text does not consume attachment slots', () async {
      final f = _fixture();
      f.tray.addPasted('first pasted block', 'Pasted text');
      f.tray.addPasted('second pasted block', 'Pasted text');
      await f.tray.ingest(_batch('file', 1, 8));

      expect(f.tray.items, hasLength(10));
      expect(f.tray.outgoing(), hasLength(8));
      expect(f.toasts, isEmpty);
    });

    test('draft restoration brings back every saved file in order', () {
      final f = _fixture();
      const saved = [
        DraftAttachment(
            name: 'alpha.pdf',
            remotePath: '/uploads/alpha',
            uploadRef: 'upload:alpha'),
        DraftAttachment(name: 'notes', pastedText: 'remember this'),
        DraftAttachment(
            name: 'beta.png',
            isImage: true,
            remotePath: '/uploads/beta',
            uploadRef: 'upload:beta'),
        DraftAttachment(
            name: 'gamma.m4a',
            isAudio: true,
            remotePath: '/uploads/gamma',
            uploadRef: 'upload:gamma'),
      ];

      f.tray.restore(saved);

      expect(f.tray.items.map((a) => a.name),
          ['alpha.pdf', 'notes', 'beta.png', 'gamma.m4a']);
      expect(f.tray.items.every((a) => !a.uploading), isTrue);
      expect(f.tray.outgoing().map((a) => (a.name, a.path)), [
        ('alpha.pdf', '/uploads/alpha'),
        ('beta.png', '/uploads/beta'),
        ('gamma.m4a', '/uploads/gamma'),
      ]);
      expect(f.tray.readyDrafts().map((a) => a.name),
          saved.map((a) => a.name));
    });

    test('one failed upload keeps its place while later uploads continue',
        () async {
      final f = _fixture();
      f.daemon.failures.add('bad.txt');

      await f.tray.ingest(
          [_picked('good.txt'), _picked('bad.txt'), _picked('late.txt')]);

      expect(f.daemon.calls, ['good.txt', 'bad.txt', 'late.txt']);
      expect(f.tray.items.map((a) => a.name),
          ['good.txt', 'bad.txt', 'late.txt']);
      expect(f.tray.items.map((a) => a.failed), [false, true, false]);
      expect(f.tray.outgoing().map((a) => a.name), ['good.txt', 'late.txt']);
      expect(f.toasts, isEmpty);
      expect(f.tray.checkSendable(), isFalse);
    });

    test('recorded voice notes and picked files stay mixed in order', () async {
      final f = _fixture();
      await f.tray.ingest([_picked('picked.m4a')]);
      await f.tray.attachRecordedTake(
          Uint8List.fromList(const [1, 2, 3]),
          'take.m4a',
          (bytes, name) async => uploadedAt('/uploads/voice-take.m4a'));
      await f.tray.ingest([_picked('after.pdf')]);

      final sent = f.tray.outgoing();
      expect(sent.map((a) => a.name), ['picked.m4a', 'take.m4a', 'after.pdf']);
      expect(sent.map((a) => a.toSend()['voice_note']),
          [null, true, null]);
      expect(sent[1].label, 'Voice note');
      expect(sent[0].label, 'Audio');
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

  testWidgets('a playable upload never inherits another clip’s transcript or an unconfirmed pending state', (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    Future<VoiceNote> show(String source) async {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: SentAttachmentMedia(
        client: client,
        text: '[attached file — read it at this exact path: /tmp/clip.m4a]\n\n'
          '[Audio transcript for $source]\nSpoken example',
      ))));
      return tester.widget<VoiceNote>(find.byType(VoiceNote));
    }
    final missing = await show('/tmp/other.m4a');
    expect(missing.recorded, isFalse);
    expect(missing.words, isEmpty);
    final matching = await show('/tmp/clip.m4a');
    expect(matching.words, 'Spoken example');
  });

  testWidgets('posted audio remains playable on both daemon wire versions',
      (tester) async {
    const path = '/uploads/voice-clip.m4a';
    final client = DaemonClient('https://daemon.invalid', 'test');
    final semantics = tester.ensureSemantics();
    try {
      for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
        debugDefaultTargetPlatformOverride = platform;
        for (final persistedAsVoiceNote in [false, true]) {
          final marker = persistedAsVoiceNote
              ? 'recorded voice note'
              : 'read it at this exact path';
          final body = '[attached file — $marker: $path]';
          final attachments = [
            {
              'path': path,
              'name': 'voice-clip.m4a',
              'kind': 'audio',
              'mime': 'audio/mp4',
              if (persistedAsVoiceNote) 'voice_note': true,
            },
          ];
          await tester.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            home: Scaffold(
              body: ChatMessageWithAttachments(
                client: client,
                body: body,
                attachments: attachments,
                mine: true,
              ),
            ),
          ));
          expect(tester.widget<VoiceNote>(find.byType(VoiceNote)).path, path);
          expect(find.bySemanticsLabel(
              persistedAsVoiceNote ? 'Play voice note' : 'Play audio'),
              findsOneWidget);
          expect(describeAttachments(body, field: attachments),
              persistedAsVoiceNote ? 'Voice note' : 'Audio');
          expect(find.textContaining('Transcribing'), findsNothing);
        }
      }
    } finally {
      semantics.dispose();
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('an attachment-only chat message renders just the file',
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
    // A PDF shows its first page, known by its original name.
    expect(find.byType(FileChip), findsNothing);
    expect(
        tester
            .widget<MessagePdfStack>(find.byType(MessagePdfStack))
            .items
            .single
            .caption,
        'Q4 report.pdf');
    expect(find.textContaining('attached file'), findsNothing);
    expect(wrapped, 0, reason: 'no empty text bubble');
  });

  testWidgets('a session turn draws the field, not marker text',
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
    expect(
        tester
            .widget<MessagePdfStack>(find.byType(MessagePdfStack))
            .items
            .single
            .caption,
        'Q4 report.pdf');
    expect(find.textContaining('exact path'), findsNothing);
  });
}
