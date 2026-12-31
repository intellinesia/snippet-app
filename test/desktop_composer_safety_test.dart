import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_items.dart' show MessageUpload;
import 'package:snippet/composer/attachment_tile.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/composer/composer_queue.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/drafts.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';
import 'package:snippet/widgets.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'support/uploads.dart';

// What the message box sends, and what it keeps when it cannot.

final _sockets = <_Socket>[];
_Socket get _attach =>
    _sockets.lastWhere((s) => s.uri.path.contains('attach'));

void testWidgets(String name, Future<void> Function(WidgetTester) body,
        {TargetPlatform on = TargetPlatform.linux}) =>
    ft.testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = on;
      SharedPreferences.setMockInitialValues({});
      _sockets.clear();
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        _sockets.add(_Socket(uri));
        return _sockets.last;
      };
      t.view.physicalSize = const Size(1000, 800);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      try {
        await body(t);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 20));
      } finally {
        DaemonClient.wsConnector = null;
        debugDefaultTargetPlatformOverride = null;
      }
    });

const _url = 'http://127.0.0.1:9090';

/// Reads a stored file and takes it again under a new name.
class _Files extends DaemonClient {
  _Files() : super(_url, 't');

  @override
  Future<Uint8List> downloadFile(String path) async => Uint8List(1);

  @override
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
          {String? name, void Function(double sent)? onProgress}) async =>
      uploadedAt('/u/again-$name');
}

Future<void> _open(WidgetTester t, String id, {String status = 'running'}) async {
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
        key: ValueKey(id),
        client: _Files(),
        sessionId: id,
        title: 'Fix',
        embedded: true),
  ));
  await t.pump(const Duration(milliseconds: 500));
  await _say(t, id, status);
}

Future<void> _say(WidgetTester t, String id, String status) async {
  _attach.controller.add(jsonEncode({
    'wire': 'snapshot',
    'session_id': id,
    'status': status,
    'events': const [],
  }));
  await t.pump(const Duration(milliseconds: 200));
  await t.pump(const Duration(milliseconds: 200));
}

DeskSendButton _button(WidgetTester t) => t.widget(find.byType(DeskSendButton));

String _text(WidgetTester t) =>
    t.widget<EditableText>(find.byType(EditableText)).controller.text;

Future<void> _enter(WidgetTester t, [LogicalKeyboardKey? held]) async {
  if (held != null) await t.sendKeyDownEvent(held);
  await t.sendKeyEvent(LogicalKeyboardKey.enter);
  if (held != null) await t.sendKeyUpEvent(held);
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  for (final (platform, now, later) in [
    (
      TargetPlatform.macOS,
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.controlLeft
    ),
    (
      TargetPlatform.linux,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft
    ),
  ]) {
    testWidgets('Enter queues, one shortcut sends into the turn', (t) async {
      await _open(t, 's');
      await t.enterText(find.byType(TextField), 'later');
      await t.pump();
      await _enter(t);
      expect(_attach.kinds, ['queue']);

      await t.enterText(find.byType(TextField), 'later too');
      await t.pump();
      await _enter(t, later);
      expect(_attach.kinds, ['queue', 'queue']);

      await t.enterText(find.byType(TextField), 'now');
      await t.pump();
      await _enter(t, now);
      expect(_attach.kinds, ['queue', 'queue', 'queue', 'steer_queued']);
      expect(_attach.sent.last['value'], _attach.sent[2]['value']['id']);
    }, on: platform);
  }

  testWidgets('Stop is offered to an empty box and pressed once', (t) async {
    await _open(t, 's');
    expect(_button(t).stop, isTrue);
    await t.tap(find.byType(DeskSendButton));
    await t.pump();
    expect(_button(t).onTap, isNull);
    expect(find.text('Stopping'), findsOneWidget);
    await t.tap(find.byType(DeskSendButton));
    await t.pump();
    expect(_attach.kinds, ['interrupt']);

    // Typing meanwhile still queues.
    await t.enterText(find.byType(TextField), 'then this');
    await t.pump();
    expect(_button(t).stop, isFalse);
    await _enter(t);
    expect(_attach.kinds, ['interrupt', 'queue']);

    // No sign of an end: it can be asked again.
    await t.pump(const Duration(seconds: 12));
    expect(find.textContaining("Couldn't confirm the turn stopped"),
        findsOneWidget);
    expect(_button(t).onTap, isNotNull);
    await t.pump(const Duration(seconds: 6));

    await t.tap(find.byType(DeskSendButton));
    await t.pump();
    await _say(t, 's', 'idle');
    expect(find.text('Stopping'), findsNothing);
  });

  testWidgets('an offline box keeps its draft and holds no stop', (t) async {
    await _open(t, 's');
    await t.enterText(find.byType(TextField), 'keep me');
    final lost = _attach;
    unawaited(lost.controller.close());
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) =>
        _Socket(uri)..controller.close();
    await t.pump();
    await t.pump(const Duration(seconds: 7));
    expect(find.byKey(const ValueKey('session-connection')), findsOneWidget);
    expect(_button(t).onTap, isNull);
    await _enter(t);
    expect(_text(t), 'keep me');

    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      _sockets.add(_Socket(uri));
      return _sockets.last;
    };
    await t.tap(find.byKey(const ValueKey('connection-strip-action')));
    await t.pump();
    await _say(t, 's', 'running');
    expect(find.byKey(const ValueKey('session-connection')), findsNothing);
    expect(_attach.kinds, isEmpty);
    expect(_text(t), 'keep me');
    await t.tap(find.byType(TextField));
    await t.pump();
    await _enter(t);
    expect(_attach.kinds, ['queue']);
  });

  testWidgets('editing a queued message keeps what is being written',
      (t) async {
    await _open(t, 's');
    await t.enterText(find.byType(TextField), 'queued one');
    await t.pump();
    await _enter(t);
    await t.enterText(find.byType(TextField), 'half a thought');
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.byTooltip('Edit queued message'));
    await t.pump(const Duration(milliseconds: 300));
    expect(_text(t), 'queued one\n\nhalf a thought');
  });

  group('a queue that moves under an open menu', () {
    Future<void> queue(WidgetTester t, List<String> held) async {
      _attach.controller.add(jsonEncode({
        'wire': 'snapshot',
        'session_id': 'm',
        'status': 'running',
        'events': const [],
        'queued_inputs': [
          for (final id in held) {'id': id, 'text': 'text $id'}
        ],
      }));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
    }

    Future<void> openSecond(WidgetTester t) async {
      resetToastsForTest();
      addTearDown(
          () => Drafts.instance.save(Drafts.keyFor(_url, 'm'), const Draft()));
      await _open(t, 'm');
      await queue(t, ['a', 'b', 'c']);
      await t.tap(find
          .byWidgetPredicate((w) => w is AppIcon && w.name == 'more-horizontal')
          .at(1));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
    }

    Future<void> pick(WidgetTester t, String label) async {
      await t.tap(find.text(label));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
    }

    List<Map> acted() => [
          for (final m in _attach.sent)
            if (const {'unqueue', 'steer_queued', 'interrupt'}
                .contains(m['kind']))
              m
        ];

    testWidgets('removes the message the menu was opened on', (t) async {
      await openSecond(t);
      await queue(t, ['b', 'c']);
      await pick(t, 'Remove');
      expect([for (final m in acted()) (m['kind'], m['value'])],
          [('unqueue', 'b')]);
    }, on: TargetPlatform.android);

    testWidgets('edits the message the menu was opened on after a reorder',
        (t) async {
      await openSecond(t);
      await queue(t, ['c', 'a', 'b']);
      await pick(t, 'Edit');
      expect(_text(t), 'text b');
      expect([for (final m in acted()) (m['kind'], m['value'])],
          [('unqueue', 'b')]);
    }, on: TargetPlatform.android);

    for (final action in ['Edit', 'Interrupt and send', 'Remove']) {
      testWidgets('$action does nothing once its message has gone',
          (t) async {
        await openSecond(t);
        await queue(t, ['a', 'c']);
        await pick(t, action);
        expect(acted(), isEmpty);
        expect(_text(t), '');
        expect(find.text('Already sent'), findsOneWidget);
      }, on: TargetPlatform.android);
    }
  });

  testWidgets('editing a queued message brings its files back', (t) async {
    final key = Drafts.keyFor(_url, 'q');
    void draft(int files) => Drafts.instance.save(
        key,
        Draft(text: 'see these', attachments: [
          for (var i = 0; i < files; i++)
            DraftAttachment(
                name: '$i.csv',
                remotePath: '/u/$i.csv',
                uploadRef: 'upload:$i.csv')
        ]));
    addTearDown(() => Drafts.instance.save(key, const Draft()));
    draft(2);
    await _open(t, 'q');
    await t.tap(find.byType(TextField));
    await t.pump();
    await _enter(t);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byType(ComposerAttachmentTile), findsNothing);
    await t.tap(find.byTooltip('Edit queued message'));
    await t.pump(const Duration(milliseconds: 400));
    expect(_text(t), 'see these');
    expect([
      for (final f
          in t.widgetList<ComposerAttachmentTile>(
              find.byType(ComposerAttachmentTile)))
        f.name
    ], ['0.csv', '1.csv']);
    expect(_attach.sent.last['kind'], 'unqueue');
    await _enter(t);
    expect([for (final item in _attach.sent.last['meta'] as List) item['ref']],
        ['upload:0.csv', 'upload:1.csv']);
  });

  testWidgets('a phone edit brings back files and keeps what is being written',
      (t) async {
    final key = Drafts.keyFor(_url, 'p');
    addTearDown(() => Drafts.instance.save(key, const Draft()));
    await _open(t, 'p');
    await t.enterText(find.byType(TextField), 'half a thought');
    await t.pump();
    _attach.controller.add(jsonEncode({
      'wire': 'snapshot',
      'session_id': 'p',
      'status': 'running',
      'events': const [],
      'queued_inputs': [
        {'id': 'a', 'text': 'see these\n[attached file — read it at this exact path: /u/0.csv]'}
      ],
    }));
    await t.pump(const Duration(milliseconds: 200));
    await t.pump(const Duration(milliseconds: 200));
    await t.tap(find.descendant(
        of: find.byType(ComposerQueueList),
        matching: find.byWidgetPredicate(
            (w) => w is AppIcon && w.name == 'more-horizontal')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Edit'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(_text(t), 'see these\n\nhalf a thought');
    expect([
      for (final f in t.widgetList<ComposerAttachmentTile>(
          find.byType(ComposerAttachmentTile)))
        f.name
    ], ['0.csv']);
  }, on: TargetPlatform.android);

  testWidgets('each session keeps its own draft', (t) async {
    await _open(t, 'a');
    await t.enterText(find.byType(TextField), 'for a');
    await _open(t, 'b');
    expect(_text(t), '');
    await t.enterText(find.byType(TextField), 'for b');
    await _open(t, 'a');
    expect(_text(t), 'for a');
    expect(_attach.kinds, isEmpty);
    await _open(t, 'b');
    expect(_text(t), 'for b');
  });

  test('a failed send goes back ahead of what was written since', () {
    const key = 'm|x';
    addTearDown(() => Drafts.instance.save(key, const Draft()));
    SharedPreferences.setMockInitialValues({});
    Drafts.instance.save(
        key,
        const Draft(
            text: 'newer',
            attachments: [DraftAttachment(name: 'b', remotePath: '/b')]));
    Drafts.instance.putBack(
        key,
        const Draft(
            text: 'lost',
            attachments: [DraftAttachment(name: 'a', remotePath: '/a')]));
    final d = Drafts.instance.of(key)!;
    expect(d.text, 'lost\n\nnewer');
    expect([for (final a in d.attachments) a.name], ['a', 'b']);
  });

  testWidgets('a failed file stops the message and says so', (t) async {
    Drafts.instance.save(
        Drafts.keyFor(_url, 'f'),
        const Draft(text: 'see file', attachments: [
          DraftAttachment(name: 'gone.csv', failed: true, localPath: '/no/file')
        ]));
    addTearDown(
        () => Drafts.instance.save(Drafts.keyFor(_url, 'f'), const Draft()));
    await _open(t, 'f', status: 'idle');
    expect(find.text(missingFileNotice), findsOneWidget);
    expect(_button(t).onTap, isNull);
    expect(_text(t), 'see file');
  });
}

class _Socket extends StreamChannelMixin<dynamic> implements WebSocketChannel {
  _Socket(this.uri);
  final Uri uri;
  final controller = StreamController<dynamic>.broadcast();
  final sent = <Map>[];
  List<String> get kinds => [
        for (final m in sent)
          if (const {'queue', 'steer_queued', 'interrupt', 'user_message'}
              .contains(m['kind']))
            '${m['kind']}'
      ];
  @override
  Stream<dynamic> get stream => controller.stream;
  @override
  late final WebSocketSink sink = _Sink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _Sink implements WebSocketSink {
  _Sink(this.socket);
  final _Socket socket;
  @override
  void add(dynamic data) => socket.sent.add(jsonDecode('$data') as Map);
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) async {}
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
  @override
  Future<void> get done => Future.value();
}
