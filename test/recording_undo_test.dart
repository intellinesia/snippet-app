import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/composer/thread_composer_kit.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/drafts.dart';

import 'support/wake_fakes.dart';
import 'support/uploads.dart';

class _Client extends FakeWakeClient {
  int uploads = 0;

  @override
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) async {
    uploads++;
    return uploadedAt('/tmp/uploads/$name');
  }
}

/// A recorder that writes to a real file, so the clean-up can be checked.
void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late Directory dir;
  late _Client client;
  late VoiceNoteController voice;
  var recording = false;

  List<File> onDisk() => dir.listSync().whereType<File>().toList();
  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('recording-undo');
    client = _Client();
    String? path;
    messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (call) async =>
            call.method == 'requestPermissions' ? {(call.arguments as List).single: 1} : 1);
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path);
    messenger.setMockMethodCallHandler(
        const MethodChannel('com.llfbandit.record/messages'), (call) async {
      switch (call.method) {
        case 'start':
          path = (call.arguments as Map)['path'] as String;
          File(path!).writeAsBytesSync([1, 2, 3]);
          recording = true;
        case 'hasPermission':
          return true;
        case 'isRecording':
          return recording;
        case 'stop':
          recording = false;
          return path;
        case 'cancel':
          recording = false;
          final f = File(path!);
          if (f.existsSync()) f.deleteSync();
        case 'getAmplitude':
          return {'current': -20.0, 'max': -10.0};
      }
      return null;
    });
    messenger.setMockStreamHandler(
        const EventChannel('snippet/macos_aec_mic'),
        MockStreamHandler.inline(
            onListen: (_, sink) => sink.success(Uint8List.fromList(
                List.generate(3200, (i) => i.isOdd ? 20 : 0)))));
    voice = VoiceNoteController(client: client);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    VoiceNoteController.undoWindow = const Duration(seconds: 10);
    dir.deleteSync(recursive: true);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    Future<void> record() async {
      debugDefaultTargetPlatformOverride = platform;
      await voice.start();
      expect(voice.isRecording, isTrue);
      // A Mac writes its file when it stops; let some sound arrive first.
      if (platform == TargetPlatform.macOS) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      } else {
        expect(onDisk(), hasLength(1));
      }
    }

    test('${platform.name}: Undo brings back a live recording', () async {
      await record();
      final undo = voice.setAside()!;
      expect(voice.isActive, isFalse);
      if (platform == TargetPlatform.android) await until(() => !recording);
      expect(client.uploads, 0, reason: 'a cancelled recording stays here');
      await undo();
      expect(voice.isReviewing, isTrue);
      expect(voice.bytes, isNotEmpty);
      expect(client.uploads, 1);
      expect(onDisk(), hasLength(1));
      await voice.discard();
      expect(onDisk(), isEmpty);
      voice.dispose();
    });

    for (final stopped in [true, false]) {
      test(
          '${platform.name}: a restored recording survives leaving the chat, '
          'cancelled ${stopped ? 'after' : 'before'} Stop', () async {
        SharedPreferences.setMockInitialValues({});
        await record();
        if (stopped) await voice.stop();
        expect(client.uploads, stopped ? 1 : 0);
        final undo = voice.setAside()!;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(client.uploads, stopped ? 1 : 0,
            reason: 'discarding uploads nothing');
        await undo();
        expect(client.uploads, 1, reason: 'one copy, however it came back');

        final key = 'undo-${platform.name}-$stopped';
        final input = TextEditingController();
        final tray =
            ComposerAttachmentController(client: client, onToast: (_, {bool danger = false}) {});
        ThreadComposerKit(
          input: input,
          attachments: tray,
          voice: voice,
          draftKey: key,
          onToast: (_) {},
        ).dispose();
        voice.dispose();
        await until(
            () => Drafts.instance.of(key)?.attachments.isNotEmpty ?? false);
        final kept = Drafts.instance.of(key)!.attachments.single;
        expect(kept.voiceNote, isTrue);
        expect(kept.remotePath, startsWith('/tmp/uploads/'));
        expect(client.uploads, 1);
      });
    }

    test('${platform.name}: the file goes when Undo runs out', () async {
      VoiceNoteController.undoWindow = const Duration(milliseconds: 60);
      await record();
      await voice.stop();
      expect(onDisk(), hasLength(1));
      final undo = voice.setAside()!;
      expect(onDisk(), hasLength(1));
      await until(() => onDisk().isEmpty);
      await undo();
      expect(voice.isActive, isFalse);
      voice.dispose();
    });

    test('${platform.name}: the file goes when the chat closes', () async {
      await record();
      voice.setAside();
      voice.dispose();
      await until(() => onDisk().isEmpty);
    });

    test('${platform.name}: a new recording survives a late Undo', () async {
      await record();
      final undo = voice.setAside()!;
      await voice.start();
      expect(voice.isRecording, isTrue);
      await undo();
      expect(voice.isRecording, isTrue);
      await voice.discard();
      await until(() => onDisk().isEmpty);
      voice.dispose();
    });
  }
}
