import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/approval_answers.dart';
import 'package:snippet/desk/approval_card.dart' show DeskNeedsButton;
import 'package:snippet/desk/desk_button.dart';
import 'package:snippet/desk/desk_list_model.dart';
import 'package:snippet/desk/desk_rows.dart';
import 'package:snippet/models.dart';
import 'package:snippet/notification_card.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/session_quick_send.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// One approval has a copy in its chat, the list, the thread and a toast.

final _answers = ApprovalAnswers.instance;

void testWidgets(String name, Future<void> Function(WidgetTester) body) =>
    ft.testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      SharedPreferences.setMockInitialValues({});
      _answers.reset();
      try {
        await body(t);
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 16));
      } finally {
        DaemonClient.wsConnector = null;
        debugDefaultTargetPlatformOverride = null;
      }
    });

const _command = 'git fetch\ngit push origin main';

SessionInfo _session([String? id = 'r1']) => SessionInfo.fromJson({
      'id': 's',
      'title': 'Ship it',
      'status': 'waiting_for_input',
      if (id != null)
        'attention': {
          'type': 'approval',
          'id': id,
          'tool': 'bash',
          'text': _command,
        },
    });

class _Client extends DaemonClient {
  _Client() : super('http://m', 't');
  String? waitingOn = 'r1';

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async =>
      [_session(waitingOn)];
}

/// Every copy but the chat's, on one page.
Widget _copies(DaemonClient client, List<(String, bool)> sent) => MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(children: [
            DeskNeedsCard(
              key: const ValueKey('list'),
              item: DeskItem(
                  key: 'session:s',
                  title: 'Ship it',
                  session: _session(),
                  ask: deskSessionAsk(_session())),
              onOpen: () {},
              onOpenNew: () {},
              onDecide: (ok) async {
                sent.add(('list', ok));
                return true;
              },
            ),
            NotificationMessageCard(
              key: const ValueKey('toast'),
              payload: {
                'kind': 'waiting',
                'title': 'Lead',
                'session': 's',
                'url': 'http://m',
                'attention': _session().attention,
              },
              onOpen: () {},
              onDismiss: () {},
              onHold: (_) {},
              onSent: () {},
              send: (_, a) async {
                sent.add(('toast', a is QuickApprove));
                return true;
              },
            ),
            DeskApprovalCard(
              key: const ValueKey('thread'),
              event: CoordinationEvent.fromJson({
                'event_id': 'e1',
                'sequence': 1,
                'actor_kind': 'agent',
                'created_at': DateTime.now().toUtc().toIso8601String(),
                'payload': {'body': ''},
              }),
              approval: const {
                'session': 's',
                'approval_id': 'r1',
                'tool': 'bash',
                'summary': _command,
                'command': _command,
              },
              client: client,
            ),
          ]),
        ),
      ),
    );

Finder _in(String copy, Finder f) =>
    find.descendant(of: find.byKey(ValueKey(copy)), matching: f);

// The list's card has its own small buttons; the rest use DeskButton.
VoidCallback? _press(WidgetTester t, String copy, String label) {
  final button = t.widget(find.ancestor(
      of: _in(copy, find.text(label)),
      matching: find.byWidgetPredicate(
          (w) => w is DeskButton || w is DeskNeedsButton)));
  return button is DeskNeedsButton ? button.onTap : (button as DeskButton).onTap;
}

void _wide(WidgetTester t) {
  t.view.physicalSize = const Size(900, 1200);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  const copies = ['list', 'toast', 'thread'];

  testWidgets('one answer under way turns every copy off', (t) async {
    _wide(t);
    final sent = <(String, bool)>[];
    await t.pumpWidget(_copies(_Client(), sent));
    for (final c in copies) {
      expect(_press(t, c, 'Approve'), isNotNull, reason: c);
    }

    final answer = _answers.start('s', 'r1', 'deny')!;
    await t.pump();
    for (final c in copies) {
      expect(_press(t, c, 'Approve'), isNull, reason: c);
      expect(_press(t, c, 'Deny'), isNull, reason: c);
    }

    _answers.finish(answer, arrived: false);
    await t.pump();
    for (final c in copies) {
      expect(_in(c, find.text("Couldn't send your denial")), findsOneWidget,
          reason: c);
    }

    _answers.finish(_answers.start('s', 'r1', 'deny')!, arrived: true);
    await t.pump();
    expect(_in('toast', find.text('Already answered')), findsOneWidget);
    expect(_in('toast', find.byType(DeskButton)), findsNothing);
    expect(_press(t, 'list', 'Approve'), isNull);
    expect(_in('thread', find.byType(DeskButton)), findsNothing);
    expect(_in('thread', find.textContaining('Denied', findRichText: true)),
        findsWidgets);
    expect(_in('thread', find.text(_command)), findsOneWidget);
    expect(sent, isEmpty);
  });

  testWidgets('a lost standing approval is only repeated where it is offered',
      (t) async {
    _wide(t);
    await t.pumpWidget(_copies(_Client(), []));
    _answers.finish(_answers.start('s', 'r1', 'approve_rule')!, arrived: false);
    await t.pump();
    expect(_in('thread', find.text('Retry')), findsOneWidget);
    expect(_press(t, 'list', 'Approve'), isNotNull);
    expect(_press(t, 'toast', 'Approve'), isNotNull);
  });

  testWidgets('no copy can be answered while its machine is out of reach',
      (t) async {
    _wide(t);
    await t.pumpWidget(_copies(_Client(), []));
    _answers.setOffline('http://m', true);
    await t.pump();
    expect(_press(t, 'toast', 'Approve'), isNull);
    expect(_press(t, 'thread', 'Deny'), isNull);
    _answers.setOffline('http://m', false);
    await t.pump();
    expect(_press(t, 'toast', 'Approve'), isNotNull);
  });

  testWidgets('two quick answers send one, and only an answered one succeeds',
      (t) async {
    final sockets = <_Socket>[];
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      final s = _Socket(uri);
      sockets.add(s);
      Timer(const Duration(milliseconds: 5),
          () => s.controller.add('{"wire":"snapshot"}'));
      return s;
    };
    final client = _Client();
    Future<bool> send(QuickAction a) => quickSend(
        client: client, session: 's', action: a, requestId: 'r1');
    List<Object?> kinds() => [
          for (final s in sockets)
            for (final f in s.sent) jsonDecode(f)['kind']
        ];

    // The service never takes it, so it is not reported as answered.
    var approve = send(const QuickApprove());
    await t.pump(const Duration(milliseconds: 50));
    expect(_answers.of('s', 'r1')!.sending, isTrue);
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 6));
    await t.pump(const Duration(seconds: 6));
    expect(await approve, isFalse);
    expect(_answers.of('s', 'r1')!.failed, isTrue);

    sockets.clear();
    approve = send(const QuickApprove());
    final again = send(const QuickApprove());
    expect(await send(const QuickDeny()), isFalse);
    await t.pump(const Duration(milliseconds: 50));
    client.waitingOn = 'r2';
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 400));
    expect(await approve, isTrue);
    expect(await again, isTrue);
    expect(kinds(), ['approve']);
    // The next request on the same session starts clean.
    expect(_answers.of('s', 'r2'), isNull);
  });

  testWidgets('the chat and the other copies follow each other', (t) async {
    final sockets = <_Socket>[];
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      final s = _Socket(uri);
      sockets.add(s);
      return s;
    };
    _wide(t);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: SessionScreen(
          client: DaemonClient('http://127.0.0.1:9090', 't'),
          sessionId: 's',
          title: 'Ship it',
          embedded: true),
    ));
    await t.pump(const Duration(milliseconds: 500));
    final attach = sockets.lastWhere((s) => s.uri.path.contains('attach'));
    const request = {
      'kind': 'approval_request',
      'tool_name': 'bash',
      'request_id': 'r1',
      'summary': _command,
      'index': 1,
      'total': 1,
    };
    Future<void> feed(List<Map> events, String status) async {
      attach.controller.add(jsonEncode({
        'wire': 'snapshot',
        'session_id': 's',
        'status': status,
        'events': events,
      }));
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
    }

    DeskNeedsButton button(String label) => t.widget(find.ancestor(
        of: find.text(label), matching: find.byType(DeskNeedsButton)));

    await feed([request], 'waiting_for_input');
    final elsewhere = _answers.start('s', 'r1', 'approve')!;
    await t.pump();
    expect(button('Approve').onTap, isNull);
    _answers.finish(elsewhere, arrived: false);
    await t.pump();
    expect(find.text('Retry'), findsOneWidget);

    await t.tap(find.text('Deny'));
    await t.pump();
    expect(_answers.of('s', 'r1')!.sending, isTrue);
    expect(_answers.start('s', 'r1', 'approve'), isNull);

    // A rule deciding another call settles nothing.
    const byRule = {
      'kind': 'decision',
      'request': 'approval',
      'request_id': 'r0',
      'outcome': 'approved',
      'via': 'rule',
    };
    await feed([request, byRule], 'waiting_for_input');
    expect(_answers.of('s', 'r1')!.sending, isTrue);

    // What the service recorded wins over what was pressed here.
    await feed([
      request,
      byRule,
      {...byRule, 'request_id': 'r1', 'via': 'app'},
    ], 'running');
    expect(_answers.of('s', 'r1')!.sent, isTrue);
    expect(_answers.of('s', 'r1')!.denied, isFalse);
  });
}

class _Socket extends StreamChannelMixin<dynamic> implements WebSocketChannel {
  _Socket(this.uri);
  final Uri uri;
  final controller = StreamController<dynamic>.broadcast();
  final sent = <String>[];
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
  void add(dynamic data) {
    if (data != '{"kind":"ping"}') socket.sent.add('$data');
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) async {}
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}
  @override
  Future<void> get done => Future.value();
}
