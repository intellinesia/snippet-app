import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/canvas/canvas_client.dart';
import 'package:snippet/canvas/canvas_desk.dart';
import 'package:snippet/canvas/canvas_models.dart';
import 'package:snippet/canvas/canvas_pin_thread.dart';
import 'package:snippet/canvas/canvas_threads.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/theme.dart';

import 'support/uploads.dart';

class _Daemon extends DaemonClient {
  _Daemon() : super('https://daemon.invalid', 'test');
  Map<String, dynamic>? body;

  @override
  Future<Map<String, dynamic>> patchCanvasPin(
      String id, Map<String, dynamic> body,
      {String? canvasId}) async {
    this.body = body;
    return {'id': id, 'frame_id': 'f', 'text': 'x'};
  }
}

final _pin = CanvasPin.fromJson({
  'id': 'p',
  'frame_id': 'f',
  'text': 'Compare [the notes](meta:n)',
  'comments': [
    {
      'author': {'kind': 'agent', 'id': 'rook'},
      'text': 'Compare [the notes](meta:n)',
      'message_id': 'c1',
      'meta': [
        {'id': 'n', 'kind': 'note', 'title': 'Notes', 'attach': false}
      ],
    },
    {
      'author': {'kind': 'user'},
      'text': '',
      'message_id': 'c2',
      'meta': [
        {'id': 'r', 'kind': 'file', 'title': 'rows.csv', 'attach': true}
      ],
    },
  ],
});

ComposerAttachmentController _items(DaemonClient client) =>
    ComposerAttachmentController(
        client: client,
        onToast: (_, {bool danger = false}) {});

void main() {
  test('a reply carries its items and key beside the words', () async {
    final daemon = _Daemon();
    final items = _items(daemon)
      ..addItem(const MessageItem(id: 'n', title: 'Notes', md: 'one'));
    await DaemonCanvasClient(daemon).patchPin('p',
        reply: 'See [this](meta:n)',
        items: items.outgoing('See [this](meta:n)'),
        idempotencyKey: 'k');
    expect(daemon.body!['reply'], 'See [this](meta:n)');
    expect(daemon.body!['idempotency_key'], 'k');
    expect((daemon.body!['meta'] as List).single['md'], 'one');
    expect(daemon.body!.containsKey('attachments'), isFalse);
  });

  test('previews read as words, or as what is attached', () {
    expect(_pin.words, 'Compare the notes');
    expect(_pin.comments.last.words, 'rows.csv');
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets('a thread draws every item (${platform.name})', (t) async {
      debugDefaultTargetPlatformOverride = platform;
      final daemon = _Daemon();
      final thread = CanvasThread(_pin);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: platform == TargetPlatform.linux
              ? SingleChildScrollView(
                  child: CanvasThreadCard(
                      thread: thread,
                      draft: CanvasDraft(items: _items(daemon)),
                      client: daemon,
                      onReply: (_) async => true,
                      onEdit: (_) async => true,
                      onToggleResolve: () async => true,
                      onClose: () {}))
              : PinThreadView(
                  pin: _pin,
                  frameTitle: 'Home',
                  client: null,
                  daemon: daemon,
                  draft: CanvasDraft(items: _items(daemon)),
                  onPostReply: (_) async {},
                  onApprove: () async {}),
        ),
      ));
      await t.pump();
      expect(find.textContaining('the notes', findRichText: true), findsWidgets);
      expect(find.textContaining('meta:', findRichText: true), findsNothing);
      expect(find.text('rows.csv'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 1));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('an attached item can be sent without words', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    final draft = CanvasDraft(items: _items(_Daemon()));
    final sent = <String>[];
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
          body: CanvasComposer(
              draft: draft,
              onKind: (_) {},
              onSubmit: (text, _) async {
                sent.add(text);
                return true;
              })),
    ));
    await t.tap(find.text('Add'));
    expect(sent, isEmpty);
    draft.items!.addItem(
        const MessageItem(id: 'n', title: 'Notes', md: 'one', attach: true));
    await t.pump();
    await t.tap(find.text('Add'));
    expect(sent, ['']);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
    debugDefaultTargetPlatformOverride = null;
  });
}
