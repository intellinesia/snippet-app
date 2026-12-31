import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/chat_composer.dart';
import 'package:snippet/composer/message_item_strip.dart';
import 'package:snippet/drafts.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/screens/session_rail.dart'
    show sessionRailCollapsed, sessionRailFloating;
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/temp_dir.dart';
import 'support/uploads.dart';

class _FakeSocket extends StreamChannelMixin implements WebSocketChannel {
  final controller = StreamController<dynamic>.broadcast();
  final sent = <String>[];

  @override
  Stream get stream => controller.stream;

  @override
  late final WebSocketSink sink = _FakeSink(controller.sink, sent);

  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();

  void pushRunning(String sessionId) {
    controller.add(jsonEncode({
      'wire': 'snapshot',
      'session_id': sessionId,
      'status': 'running',
      'events': [],
    }));
  }
}

class _FakeSink implements WebSocketSink {
  _FakeSink(this.sink, this.sent);
  final StreamSink sink;
  final List<String> sent;

  @override
  void add(dynamic data) {
    if (data is String) sent.add(data);
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) => Future.value();
  @override
  Future close([int? closeCode, String? closeReason]) => sink.close();
  @override
  Future get done => sink.done;
}

class _UploadDaemon extends DaemonClient {
  _UploadDaemon() : super(base, 'test');

  static const base = 'http://127.0.0.1:9090';
  final uploads = <String>[];
  final failures = <String>{};
  final controlled = <Completer<MessageUpload>>[];
  bool pauseUploads = false;

  @override
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) {
    final n = name ?? 'unnamed';
    uploads.add(n);
    if (pauseUploads) {
      final c = Completer<MessageUpload>();
      controlled.add(c);
      return c.future;
    }
    if (failures.contains(n)) return Future.error(StateError('upload failed'));
    return Future.value(uploadedAt('/uploads/$n'));
  }
}

Future<_FakeSocket> _pumpSession(
  WidgetTester tester, {
  required _UploadDaemon client,
  required String sessionId,
  TargetPlatform platform = TargetPlatform.linux,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final socket = _FakeSocket();
  final uris = <Uri>[];
  DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
    uris.add(uri);
    return socket;
  };
  addTearDown(() => DaemonClient.wsConnector = null);
  SharedPreferences.setMockInitialValues({});
  sessionRailCollapsed.value = false;
  sessionRailFloating.value = false;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = platform == TargetPlatform.android
      ? const Size(390, 844)
      : const Size(1280, 800);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
      client: client,
      sessionId: sessionId,
      title: 'Upload recovery',
    ),
  ));
  for (var i = 0; i < 50 && !uris.any((u) => u.path.contains('attach')); i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pump();
  return socket;
}

Future<void> _disposeSession(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 3));
  debugDefaultTargetPlatformOverride = null;
}

/// Real file reads never finish in the fake clock, so alternate the two.
Future<void> _io(WidgetTester tester, [Future<void>? work]) async {
  var done = work == null;
  Object? failure;
  work?.then<void>((_) => done = true, onError: (Object e) {
    failure = e;
    done = true;
  });
  for (var i = 0; i < 200 && (i < 8 || !done); i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
  }
  expect(done, isTrue);
  if (failure != null) throw failure!;
}

Directory _files() => testTempDir('session-upload-recovery-');

File _file(Directory dir, String name) => File('${dir.path}/$name')
  ..writeAsBytesSync(utf8.encode('contents of $name'));

String _key(String sessionId) => Drafts.keyFor(_UploadDaemon.base, sessionId);

List<Map<String, dynamic>> _chatFrames(_FakeSocket socket) => [
      for (final raw in socket.sent)
        if (jsonDecode(raw) case final Map<String, dynamic> frame)
          if (frame['kind'] == 'queue' || frame['kind'] == 'user_message')
            frame,
    ];

ComposerAttachmentTile _tile(WidgetTester tester) =>
    tester.widget(find.byType(ComposerAttachmentTile));

dynamic _sessionState(WidgetTester tester) =>
    tester.state(find.byType(SessionScreen));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final how in ['queue', 'steer']) {
    testWidgets('a refused message goes back to the box, files too ($how)',
        (tester) async {
      resetToastsForTest();
      final id = 'refused-$how';
      Drafts.instance.save(
          _key(id),
          const Draft(text: 'Read this', attachments: [
            DraftAttachment(
                name: 'a.txt',
                itemId: 'file1',
                remotePath: '/uploads/a.txt',
                uploadRef: 'upload:a.txt'),
          ]),
          now: true);
      final socket =
          await _pumpSession(tester, client: _UploadDaemon(), sessionId: id);
      socket.pushRunning(id);
      await tester.pump();
      final composer = tester.widget<ChatComposer>(find.byType(ChatComposer));
      how == 'queue' ? composer.onSend() : composer.onSteer!();
      await tester.pump();
      final sent = _chatFrames(socket).single;
      expect(composer.input.text, isEmpty);
      final refusal = jsonEncode({
        'wire': 'refused',
        'input': sent['kind'],
        'nonce': sent['nonce'],
        'error': 'session workspace is unavailable',
      });
      socket.controller.add(refusal);
      await tester.pump();
      await tester.pump();
      expect(composer.input.text, 'Read this');
      expect(_sessionState(tester).debugFileAttachmentCount, 1);
      expect(find.text('Not sent. Session workspace is unavailable.'),
          findsOneWidget);

      // Said twice, put back once.
      socket.controller.add(refusal);
      await tester.pump();
      await tester.pump();
      expect(composer.input.text, 'Read this');
      await tester.pump(const Duration(seconds: 6));
      await _disposeSession(tester);
    });
  }

  testWidgets('a refused message whose item id is taken by now keeps both',
      (tester) async {
    const id = 'refused-clash';
    Drafts.instance.save(
        _key(id),
        const Draft(text: 'See [the plan](meta:item1)', attachments: [
          DraftAttachment(name: 'Plan', itemId: 'item1', item: {
            'id': 'item1',
            'title': 'Plan',
            'md': 'one',
          }),
        ]),
        now: true);
    final socket =
        await _pumpSession(tester, client: _UploadDaemon(), sessionId: id);
    socket.pushRunning(id);
    await tester.pump();
    final tray = tester
        .widget<MessageItemStrip>(find.byType(MessageItemStrip))
        .attachments;
    final composer = tester.widget<ChatComposer>(find.byType(ChatComposer));
    composer.onSend();
    await tester.pump();
    final sent = _chatFrames(socket).single;
    tray.addItem(const MessageItem(id: 'item1', title: 'Later', md: 'two'));
    socket.controller.add(jsonEncode({
      'wire': 'refused',
      'input': sent['kind'],
      'nonce': sent['nonce'],
      'error': 'no',
    }));
    await tester.pump();
    await tester.pump();
    final items = tray.items;
    expect([for (final a in items) a.itemId], ['item1', 'item2']);
    expect(composer.input.text, 'See [the plan](meta:item2)');
    expect(items.last.item!.md, 'one');
    await tester.pump(const Duration(seconds: 6));
    await _disposeSession(tester);
  });

  for (final steer in [false, true]) {
    testWidgets(
        'a reconnect resends ${steer ? 'a steer' : 'a message with its items'}',
        (tester) async {
      final id = 'resend-$steer';
      Drafts.instance.save(
          _key(id),
          const Draft(text: 'Read this', attachments: [
            DraftAttachment(
                name: 'a.txt',
                itemId: 'file1',
                remotePath: '/uploads/a.txt',
                uploadRef: 'upload:a.txt'),
          ]),
          now: true);
      final first =
          await _pumpSession(tester, client: _UploadDaemon(), sessionId: id);
      void push(_FakeSocket socket, String status) =>
          socket.controller.add(jsonEncode({
            'wire': 'snapshot',
            'session_id': id,
            'status': status,
            'events': [],
          }));
      push(first, steer ? 'running' : 'idle');
      await tester.pump();
      final composer = tester.widget<ChatComposer>(find.byType(ChatComposer));
      steer ? composer.onSteer!() : composer.onSend();
      await tester.pump();
      final sent = _chatFrames(first).single;

      final second = _FakeSocket();
      DaemonClient.wsConnector =
          (uri, {connectTimeout, pingInterval}) => second;
      await first.controller.close();
      await tester.pump(const Duration(seconds: 5));
      // The turn ended while the line was down.
      push(second, 'idle');
      await tester.pump();
      await tester.pump();

      final again = _chatFrames(second).single;
      expect(again['kind'], 'user_message');
      expect(again['value'], 'Read this');
      expect(again['nonce'], sent['nonce']);
      expect(again['meta'], sent['meta']);
      await _disposeSession(tester);
    });
  }

  testWidgets(
      'a restored failed upload retries from its local file and then sends',
      (tester) async {
    const id = 'recover-retry';
    final dir = _files();
    final file = _file(dir, 'report.txt');
    Drafts.instance.save(
      _key(id),
      Draft(attachments: [
        DraftAttachment(name: 'report.txt', localPath: file.path, failed: true),
      ]),
      now: true,
    );
    final daemon = _UploadDaemon();
    final socket = await _pumpSession(tester, client: daemon, sessionId: id);
    socket.pushRunning(id);
    await tester.pump();

    var tile = _tile(tester);
    expect(tile.missing, isFalse);
    expect(tile.onRetry, isNotNull);
    expect(tile.attachmentId, isNotNull);

    tester.widget<ChatComposer>(find.byType(ChatComposer)).onSend();
    await tester.pump();
    expect(_chatFrames(socket), isEmpty);
    expect(daemon.uploads, isEmpty);

    tile.onRetry!();
    await _io(tester);
    expect(daemon.uploads, ['report.txt']);
    tile = _tile(tester);
    expect(tile.remotePath, '/uploads/report.txt');

    tester.widget<ChatComposer>(find.byType(ChatComposer)).onSend();
    await tester.pump();
    final sent = _chatFrames(socket).single;
    expect(sent.containsKey('attachments'), isFalse);
    expect((sent['meta'] as List).single['ref'], 'upload:report.txt');
    await _disposeSession(tester);
  });

  testWidgets(
      'a restored failure whose file is gone blocks sending without Retry',
      (tester) async {
    const id = 'recover-missing';
    final gone = '${Directory.systemTemp.path}/snippet-no-such-upload.txt';
    Drafts.instance.save(
      _key(id),
      Draft(attachments: [
        DraftAttachment(name: 'missing.txt', localPath: gone, failed: true),
      ]),
      now: true,
    );
    final daemon = _UploadDaemon();
    final socket = await _pumpSession(tester, client: daemon, sessionId: id);
    socket.pushRunning(id);
    await tester.pump();

    final tile = _tile(tester);
    expect(tile.missing, isTrue);
    expect(tile.onRetry, isNull);
    tester.widget<ChatComposer>(find.byType(ChatComposer)).onSend();
    await tester.pump();
    expect(_chatFrames(socket), isEmpty);
    expect(daemon.uploads, isEmpty);
    await _disposeSession(tester);
  });

  testWidgets('a failed upload is kept in the session draft when leaving',
      (tester) async {
    const id = 'recover-save-failure';
    final dir = _files();
    final file = _file(dir, 'broken.txt');
    final daemon = _UploadDaemon()..failures.add('broken.txt');
    final socket = await _pumpSession(tester, client: daemon, sessionId: id);
    socket.pushRunning(id);
    await tester.pump();

    await _io(
        tester, _sessionState(tester).debugIngestFiles([file]) as Future<void>);
    expect(_tile(tester).onRetry, isNotNull);

    await _disposeSession(tester);
    final saved = Drafts.instance.of(_key(id))!.attachments.single;
    expect(saved.failed, isTrue);
    expect(saved.localPath, file.path);
    expect(saved.remotePath, isNull);
  });

  for (final success in [true, false]) {
    testWidgets(
        'an upload finishing after leave joins the draft as ${success ? 'finished' : 'failed'}',
        (tester) async {
      final id = success ? 'recover-late-success' : 'recover-late-failure';
      final dir = _files();
      final file = _file(dir, 'late.txt');
      final daemon = _UploadDaemon()..pauseUploads = true;
      final socket = await _pumpSession(tester, client: daemon, sessionId: id);
      socket.pushRunning(id);
      await tester.pump();

      final ingestion =
          _sessionState(tester).debugIngestFiles([file]) as Future<void>;
      await _io(tester);
      expect(daemon.controlled, hasLength(1));

      await _disposeSession(tester);
      if (success) {
        daemon.controlled.single.complete(uploadedAt('/uploads/late.txt'));
      } else {
        daemon.controlled.single.completeError(StateError('upload failed'));
      }
      await _io(tester, ingestion);

      final saved = Drafts.instance.of(_key(id))!.attachments.single;
      expect(saved.failed, success ? isFalse : isTrue);
      expect(saved.remotePath, success ? '/uploads/late.txt' : isNull);
      expect(saved.localPath, file.path);
    });
  }

  testWidgets('an open voice take reserves one of the eight attachment slots',
      (tester) async {
    const id = 'recover-voice-slots';
    final dir = _files();
    final files = [for (var i = 1; i <= 8; i++) _file(dir, '$i.txt')];
    final daemon = _UploadDaemon();
    final socket = await _pumpSession(tester, client: daemon, sessionId: id);
    socket.pushRunning(id);
    await tester.pump();

    final state = _sessionState(tester);
    state.debugSeedVoiceTake(Uint8List.fromList(const [1, 2, 3]));
    await tester.pump();
    await _io(tester, state.debugIngestFiles(files) as Future<void>);

    expect(state.debugFileAttachmentCount, 7);
    expect(daemon.uploads, [for (var i = 1; i <= 7; i++) '$i.txt']);
    await _disposeSession(tester);
  });

  testWidgets('a failed send never starts voice attachment upload first',
      (tester) async {
    const id = 'recover-guard-before-voice';
    final dir = _files();
    final file = _file(dir, 'failed.txt');
    Drafts.instance.save(
      _key(id),
      Draft(attachments: [
        DraftAttachment(name: 'failed.txt', localPath: file.path, failed: true),
      ]),
      now: true,
    );
    final daemon = _UploadDaemon();
    final socket = await _pumpSession(tester, client: daemon, sessionId: id);
    socket.pushRunning(id);
    await tester.pump();

    _sessionState(tester).debugSeedVoiceTake(Uint8List.fromList(const [1]));
    await tester.pump();
    tester.widget<ChatComposer>(find.byType(ChatComposer)).onSend();
    await tester.pump();

    expect(daemon.uploads, isEmpty);
    expect(_chatFrames(socket), isEmpty);
    await _disposeSession(tester);
  });

  testWidgets('a recorder take that fails upload does not become a failed file',
      (tester) async {
    const id = 'recover-voice-failure';
    final dir = _files();
    final file = _file(dir, 'take.m4a');
    final daemon = _UploadDaemon()..failures.add('take.m4a');
    final socket = await _pumpSession(tester, client: daemon, sessionId: id);
    socket.pushRunning(id);
    await tester.pump();

    final state = _sessionState(tester);
    await expectLater(
        _io(tester,
            state.debugIngestFiles([file], voiceNote: true) as Future<void>),
        throwsStateError);
    await tester.pump();
    expect(state.debugFileAttachmentCount, 0);
    expect(find.byType(ComposerAttachmentTile), findsNothing);
    await _disposeSession(tester);
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    for (final leave in ['closing', 'switching']) {
      testWidgets(
          '${platform.name}: a recording brought back by Undo survives $leave '
          'the session mid-upload', (tester) async {
        final id = 'undo-leave-${platform.name}-$leave';
        final daemon = _UploadDaemon()..pauseUploads = true;
        final socket = await _pumpSession(tester,
            client: daemon, sessionId: id, platform: platform);
        socket.pushRunning(id);
        await tester.pump();

        final voice =
            tester.widget<ChatComposer>(find.byType(ChatComposer)).voice;
        voice.debugSeedTake(Uint8List.fromList(const [1, 2, 3]), upload: true);
        final undo = voice.setAside()!;
        await tester.pump();
        await _io(tester, undo());
        expect(voice.isReviewing, isTrue);

        if (leave == 'switching') {
          await tester.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            home: SessionScreen(
                client: daemon, sessionId: '$id-other', title: 'Other'),
          ));
          await tester.pump();
          expect(voice.isActive, isFalse,
              reason: 'a recording stays with the session it was made in');
        } else {
          await tester.pumpWidget(const SizedBox.shrink());
        }
        expect(Drafts.instance.of(_key(id)), isNull);

        daemon.controlled.single.complete(uploadedAt('/uploads/take.m4a'));
        await tester.pump();
        final kept = Drafts.instance.of(_key(id))!.attachments.single;
        expect(kept.voiceNote, isTrue);
        expect(kept.remotePath, '/uploads/take.m4a');
        expect(Drafts.instance.has(_key('$id-other')), isFalse);
        expect(daemon.uploads, hasLength(1));
        expect(_chatFrames(socket), isEmpty);
        await _disposeSession(tester);

        final back = await _pumpSession(tester,
            client: daemon, sessionId: id, platform: platform);
        back.pushRunning(id);
        await tester.pump();
        expect(_sessionState(tester).debugFileAttachmentCount, 1);
        await _disposeSession(tester);
      });
    }
  }
}
