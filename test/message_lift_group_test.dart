import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:snippet/api.dart';
import 'package:snippet/chat/message_focus_overlay.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/swr.dart';

CoordinationEvent _ev(String id, int seq, String kind, String actor,
        String body, {Map<String, dynamic> extra = const {}}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': 'g1',
      'sequence': seq,
      'actor_kind': kind,
      'actor_id': actor,
      'created_at': DateTime.utc(2026, 11, 22, 12, 0, seq).toIso8601String(),
      'payload': {'body': body, ...extra},
    });

final _tall = List.generate(
    30,
    (i) => 'Line ${i + 1} of a long report about the sandbox, the target '
        'and the checks we ran.').join('\n\n');

Finder _inOverlay(String text) => find.descendant(
    of: find.byType(MessageFocusOverlay),
    matching: find.textContaining(text, findRichText: true));
Finder _inList(String text) => find.descendant(
    of: find.byType(GroupThreadScreen),
    matching: find.textContaining(text, findRichText: true));

bool _hidden(WidgetTester t, Finder f) => t
    .widgetList<Opacity>(find.ancestor(of: f, matching: find.byType(Opacity)))
    .any((o) => o.opacity == 0);

Future<void> _frames(WidgetTester t, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _open(WidgetTester t, List<CoordinationEvent> events) async {
  SharedPreferences.setMockInitialValues({});
  t.view.physicalSize = const Size(390, 844) * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final group = GroupSummary.fromJson({
    'id': 'g1',
    'title': 'Launch',
    'members': [
      {'kind': 'agent', 'id': 'argon'},
      {'kind': 'agent', 'id': 'fable'},
      {'kind': 'human', 'id': 'local'},
    ],
  });
  await t.pumpWidget(MaterialApp(
      home: GroupThreadScreen(client: _GroupClient(events), group: group)));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);

void main() {
  testWidgets('a group reply with a quote lifts in place', (t) async {
    await _open(t, [
      _ev('e1', 1, 'agent', 'argon', 'Should the demo run in a sandbox?'),
      _ev('e2', 2, 'human', 'local', 'Yes, one we build ourselves.',
          extra: {'reply_to': 'e1'}),
      _ev('e3', 3, 'agent', 'fable', 'Setting up the sandbox target now.',
          extra: {'reply_to': 'e2'}),
    ]);
    for (final text in ['Setting up the sandbox', 'one we build ourselves']) {
      final before = t.getRect(_inList(text).last);
      await t.longPress(_inList(text).last);
      await _frames(t);
      final copy = t.getRect(_inOverlay(text).last);
      expect((copy.top - before.top).abs(), lessThan(0.5),
          reason: '$text: copy at ${copy.top}, message at ${before.top}');
      expect(_hidden(t, _inList(text).last), isTrue);
      await t.tapAt(const Offset(195, 120));
      await _frames(t);
      expect(find.byType(MessageFocusOverlay), findsNothing);
      expect(_hidden(t, _inList(text).last), isFalse);
    }
    expect(t.takeException(), isNull);
  }, variant: _phone);

  testWidgets('a very tall message starts on itself and stays clear of the menu',
      (t) async {
    await _open(t, [
      _ev('e1', 1, 'human', 'local', 'How did the run go?'),
      _ev('e2', 2, 'agent', 'argon', _tall),
    ]);
    final before = t.getRect(_inList('Line 30 of').last);
    await t.longPress(_inList('Line 30 of').last);
    // First frame: the copy sits on the message.
    await t.pump();
    final first = t.getRect(_inOverlay('Line 30 of').last);
    expect((first.top - before.top).abs(), lessThan(2),
        reason: 'copy starts at ${first.top}, message at ${before.top}');
    await _frames(t);
    expect(_hidden(t, _inList('Line 30 of').last), isTrue);
    // Settled: the menu stays on screen, beside the copy, not over it.
    final menu = t.getRect(find.byType(QuietFocusMenu));
    expect(menu.bottom, lessThanOrEqualTo(844));
    expect(menu.top, greaterThanOrEqualTo(0));
    await t.tapAt(const Offset(380, 838));
    await _frames(t);
    expect(_hidden(t, _inList('Line 30 of').last), isFalse);
    expect(t.takeException(), isNull);
  }, variant: _phone);
}
class _GroupClient extends DaemonClient {
  _GroupClient(this.thread) : super('https://daemon.invalid', 'test-token');
  List<CoordinationEvent> thread;
  final List<({String? name, int length})> uploads = [];
  final List<MessageAttachment> postedAttachments = [];
  final List<({String groupId, String body, List<String>? mentions})> posted =
      [];
  int groupEventsCalls = 0;
  final _deviceEvents = DeviceEventHub.local();

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [];

  @override
  DeviceEventHub get deviceEvents => _deviceEvents;

  @override
  Future<List<CoordinationEvent>> groupEvents(
    String id, {
    int after = 0,
    int limit = 100,
  }) async {
    groupEventsCalls++;
    return thread;
  }

  @override
  Future<String> uploadFile(List<int> bytes,
      {String? name,
      String? dir,
      void Function(double sent)? onProgress}) async {
    uploads.add((name: name, length: bytes.length));
    return '/tmp/uploads/${name ?? 'voice'}';
  }

  @override
  Future<CoordinationEvent> postGroup(
    String id, {
    required String body,
    List<String>? mentions,
    String? inReplyTo,
    String? reaction,
    String? idempotencyKey,
    bool remove = false,
    List<MessageAttachment> attachments = const [],
  }) async {
    posted.add((groupId: id, body: body, mentions: mentions));
    postedAttachments.addAll(attachments);
    final ev = CoordinationEvent.fromJson({
      'event_id': 'posted-${posted.length}',
      'sequence': thread.length + 1,
      'event_type': 'group_message',
      'actor_kind': 'human',
      'actor_id': 'local',
      'idempotency_key': 'kp-${posted.length}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'payload': {'body': body},
    });
    thread.add(ev);
    return ev;
  }

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({
          'id': 'argon',
          'display_name': 'Argon',
          'handle': 'argon',
          'status': 'active',
        }),
        CoordinationAgent.fromJson({
          'id': 'fable',
          'display_name': 'Fable',
          'handle': 'fable',
          'status': 'active',
        }),
        CoordinationAgent.fromJson({
          'id': 'skipper',
          'display_name': 'Skipper',
          'handle': 'skipper',
          'status': 'active',
        }),
      ];

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => const [];
}

class _FakeWsChannel extends StreamChannelMixin implements WebSocketChannel {
  final incoming = StreamController<dynamic>.broadcast();
  final sent = <dynamic>[];
  bool closed = false;

  @override
  Stream get stream => incoming.stream;
  @override
  late final WebSocketSink sink = _FakeWsSink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _FakeWsSink implements WebSocketSink {
  _FakeWsSink(this.ch);
  final _FakeWsChannel ch;

  @override
  void add(dynamic data) => ch.sent.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async => ch.closed = true;
  @override
  Future get done => Future.value();
}
