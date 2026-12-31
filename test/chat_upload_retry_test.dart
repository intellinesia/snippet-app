import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/composer/thread_composer_kit.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/drafts.dart';

import 'support/uploads.dart';

class _ControlledDaemon extends DaemonClient {
  _ControlledDaemon() : super('https://daemon.invalid', 'test');

  final calls = <String>[];
  final failures = <String>{};
  final deferred = <String>{};
  final pending = <String, Completer<MessageUpload>>{};

  @override
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) async {
    final n = name ?? 'unnamed';
    calls.add(n);
    if (failures.contains(n)) throw StateError('upload failed');
    if (deferred.contains(n)) {
      final c = Completer<MessageUpload>();
      pending[n] = c;
      return c.future;
    }
    return uploadedAt('/remote/${calls.length}-$n');
  }

  void finish(String name, [String? path]) {
    pending
        .remove(name)
        ?.complete(uploadedAt(path ?? '/remote/background-$name'));
  }

  void fail(String name) {
    pending.remove(name)?.completeError(StateError('upload failed'));
  }
}

typedef _Toast = ({String message, bool danger});
typedef _Fixture = ({
  ComposerAttachmentController tray,
  _ControlledDaemon daemon,
  List<_Toast> toasts,
});

_Fixture _fixture({bool teardown = true}) {
  final daemon = _ControlledDaemon();
  final toasts = <_Toast>[];
  final tray = ComposerAttachmentController(
    takesItems: true,
    client: daemon,
    onToast: (message, {danger = false}) =>
        toasts.add((message: message, danger: danger)),
  );
  if (teardown) addTearDown(tray.dispose);
  return (tray: tray, daemon: daemon, toasts: toasts);
}

PickedAttachment _picked(String name, {String? localPath}) => (
      name: name,
      localPath: localPath ?? '/missing-test-file/$name',
      readBytes: () async => Uint8List.fromList(name.codeUnits),
    );

PickedAttachment _memory(String name) => (
      name: name,
      localPath: null,
      readBytes: () async => Uint8List.fromList(name.codeUnits),
    );

Future<File> _sourceFile(String name) async {
  final dir = await Directory.systemTemp.createTemp('chat-upload-retry-test');
  addTearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(name.codeUnits);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('failed shared uploads', () {
    test('stay in place without a failure toast while later uploads continue',
        () async {
      final f = _fixture();
      f.daemon.failures.add('bad.txt');

      await f.tray.ingest(
          [_picked('good.txt'), _picked('bad.txt'), _picked('late.txt')]);

      expect(
          f.tray.items.map((a) => a.name), ['good.txt', 'bad.txt', 'late.txt']);
      expect(f.tray.items[1].failed, isTrue);
      expect(f.tray.items[1].uploading, isFalse);
      expect(f.tray.outgoing().map((a) => a.name), ['good.txt', 'late.txt']);
      expect(f.toasts, isEmpty);
    });

    test('retry uploads the same file in the same position', () async {
      final f = _fixture();
      f.daemon.failures.add('bad.txt');
      await f.tray.ingest(
          [_picked('good.txt'), _memory('bad.txt'), _picked('late.txt')]);
      final failedAt = f.tray.items.indexWhere((a) => a.name == 'bad.txt');

      f.daemon.failures.remove('bad.txt');
      f.tray.retry(f.tray.items[failedAt]);
      await pumpEventQueue();

      expect(f.daemon.calls, ['good.txt', 'bad.txt', 'late.txt', 'bad.txt']);
      expect(
          f.tray.items.map((a) => a.name), ['good.txt', 'bad.txt', 'late.txt']);
      expect(f.tray.items[failedAt].failed, isFalse);
      expect(f.tray.items[failedAt].remotePath, '/remote/4-bad.txt');
      expect(f.tray.outgoing(), hasLength(3));
    });

    test('send validation reports failure without discarding the draft',
        () async {
      final f = _fixture();
      final source = await _sourceFile('bad.txt');
      f.daemon.failures.add('bad.txt');
      await f.tray.ingest([_picked('bad.txt', localPath: source.path)]);

      expect(f.tray.checkSendable(focusFailure: false), isFalse);

      expect(f.toasts.single.message,
          'Retry or remove failed uploads before sending.');
      expect(f.tray.items.single.failed, isTrue);
      expect(f.tray.readyDrafts(), hasLength(1));
    });

    test('upload validation uses the exact wait message', () async {
      final f = _fixture();
      f.daemon.deferred.add('slow.txt');
      final uploading = f.tray.ingest([_picked('slow.txt')]);
      await pumpEventQueue();

      expect(f.tray.isUploading, isTrue);
      expect(f.tray.checkSendable(focusFailure: false), isFalse);
      expect(f.toasts.single.message, 'Please wait for attachments to upload');

      f.daemon.finish('slow.txt');
      await uploading;
    });
  });

  group('failure persistence and missing files', () {
    test('a failed disk file is drafted and restored without retrying itself',
        () async {
      final f = _fixture();
      final source = await _sourceFile('disk.txt');
      f.daemon.failures.add('disk.txt');
      await f.tray.ingest([_picked('disk.txt', localPath: source.path)]);

      final draft = f.tray.readyDrafts().single;
      expect(draft.failed, isTrue);
      expect(draft.localPath, source.path);
      expect(draft.remotePath, isNull);

      final restored = _fixture();
      restored.tray.restore([DraftAttachment.fromJson(draft.toJson())]);
      await pumpEventQueue();

      expect(restored.tray.items.single.failed, isTrue);
      expect(restored.tray.items.single.retryable, isTrue);
      expect(restored.daemon.calls, isEmpty);
    });

    test('a failed memory-only attachment retries but is not saved', () async {
      final f = _fixture();
      f.daemon.failures.add('clipboard.png');
      await f.tray.ingest([_memory('clipboard.png')]);

      final item = f.tray.items.single;
      expect(item.failed, isTrue);
      expect(item.retryable, isTrue);
      expect(item.bytes, isNotEmpty);
      expect(f.tray.readyDrafts(), isEmpty);
    });

    test('deleting the source makes a restored failure missing and unretryable',
        () async {
      final f = _fixture();
      final source = await _sourceFile('gone.txt');
      f.daemon.failures.add('gone.txt');
      await f.tray.ingest([_picked('gone.txt', localPath: source.path)]);
      final item = f.tray.items.single;
      expect(item.retryable, isTrue);

      await source.delete();

      expect(item.missing, isTrue);
      expect(item.retryable, isFalse);
      expect(f.tray.checkSendable(focusFailure: false), isFalse);
      expect(f.toasts.single.message, 'Remove missing files before sending.');
      f.tray.retry(item);
      await pumpEventQueue();
      expect(f.daemon.calls, ['gone.txt']);
    });
  });

  group('background completion', () {
    test('a successful upload joins the draft after its composer leaves',
        () async {
      SharedPreferences.setMockInitialValues({});
      const key = 'test-background-success';
      final f = _fixture();
      f.tray.draftKey = key;
      f.daemon.deferred.add('slow.txt');
      final uploading = f.tray.ingest([_picked('slow.txt')]);
      await pumpEventQueue();

      f.tray.beginBackgroundUploads(key);
      f.daemon.finish('slow.txt', '/remote/finished-slow.txt');
      await uploading;

      final saved = Drafts.instance.of(key)?.attachments.single;
      expect(saved?.failed, isFalse);
      expect(saved?.remotePath, '/remote/finished-slow.txt');
    });

    test('a failed upload joins the draft as failed after its composer leaves',
        () async {
      SharedPreferences.setMockInitialValues({});
      const key = 'test-background-failure';
      final f = _fixture();
      f.tray.draftKey = key;
      f.daemon.deferred.add('bad.txt');
      final uploading = f.tray.ingest([_picked('bad.txt')]);
      await pumpEventQueue();

      f.tray.beginBackgroundUploads(key);
      f.daemon.fail('bad.txt');
      await uploading;

      final saved = Drafts.instance.of(key)?.attachments.single;
      expect(saved?.failed, isTrue);
      expect(saved?.remotePath, isNull);
      expect(saved?.localPath, '/missing-test-file/bad.txt');
    });
  });

  group('voice attachment slots', () {
    test('an open recording reserves one slot but its own take can fill it',
        () async {
      final f = _fixture();
      for (var i = 0; i < 6; i++) {
        f.tray.debugSeed('seed-$i.txt');
      }
      f.tray.reservedFileSlots = 1;

      await f.tray.ingest([_picked('one.txt'), _picked('two.txt')]);

      expect(f.tray.items.map((a) => a.name).where((n) => n.startsWith('one')),
          hasLength(1));
      expect(f.tray.fileCount, 7);
      expect(f.toasts.single.message,
          'Up to 8 attachments per message. 1 file not added.');

      await f.tray.attachRecordedTake(Uint8List.fromList(const [1, 2]),
          'take.m4a', (bytes, name) async => uploadedAt('/remote/take.m4a'));
      expect(f.tray.fileCount, 8);
      await expectLater(
        f.tray.attachRecordedTake(Uint8List.fromList(const [3]), 'second.m4a',
            (bytes, name) async => uploadedAt('/remote/second.m4a')),
        throwsStateError,
      );
    });

    test('a recording that fails upload returns instead of becoming a file',
        () async {
      final f = _fixture();

      await expectLater(
        f.tray.attachRecordedTake(Uint8List.fromList(const [1]), 'take.m4a',
            (bytes, name) async => throw StateError('upload failed')),
        throwsStateError,
      );

      expect(f.tray.items, isEmpty);
    });
  });

  test('composer shortcuts still submit while uploads block Send', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final f = _fixture();
    final input = TextEditingController(text: 'hello');
    final voice = VoiceNoteController(client: f.daemon);
    final kit = ThreadComposerKit(
      input: input,
      attachments: f.tray,
      voice: voice,
      draftKey: 'test-shortcut-key',
      onToast: (_) {},
    );
    addTearDown(() async {
      kit.dispose();
      voice.dispose();
      input.dispose();
    });
    f.daemon.deferred.add('slow.txt');
    final uploading = f.tray.ingest([_picked('slow.txt')]);
    await pumpEventQueue();
    var attempts = 0;
    final shortcuts = kit.shortcuts(
      canSend: () => false,
      onSend: () => attempts++,
    );

    shortcuts[const SingleActivator(LogicalKeyboardKey.enter)]?.call();
    shortcuts[const SingleActivator(LogicalKeyboardKey.enter, meta: true)]
        ?.call();
    shortcuts[const SingleActivator(LogicalKeyboardKey.enter, control: true)]
        ?.call();

    expect(attempts, 3);
    f.daemon.finish('slow.txt');
    await uploading;
  });

  test('a pasted card put back as text stays text', () async {
    final f = _fixture();
    final input = TextEditingController(text: 'look at this');
    final voice = VoiceNoteController(client: f.daemon);
    final kit = ThreadComposerKit(
      input: input,
      attachments: f.tray,
      voice: voice,
      draftKey: 'test-put-back-key',
      onToast: (_) {},
    )..start();
    addTearDown(() async {
      kit.dispose();
      voice.dispose();
      input.dispose();
    });
    final long = 'x' * 900;
    kit.putBackText(long);
    await pumpEventQueue();
    expect(input.text, 'look at this\n\n$long');
    expect(f.tray.items, isEmpty);
  });
}
