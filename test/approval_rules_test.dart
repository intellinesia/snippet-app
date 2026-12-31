import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/approval_code.dart';
import 'package:snippet/models.dart';
import 'package:snippet/notification_text.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/screens/session.dart';
import 'package:snippet/session_quick_send.dart';
import 'package:snippet/theme.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

final _ts = DateTime(2026, 11, 16, 9, 52).millisecondsSinceEpoch ~/ 1000;

Map<String, dynamic> _request({
  String? title,
  String? reason,
  Map<String, dynamic>? rule,
  int total = 1,
}) =>
    {
      'kind': 'approval_request',
      'tool_name': 'bash',
      'summary': 'git push --force-with-lease origin lane/sidebar-polish',
      'index': 1,
      'total': total,
      if (title != null) 'title': title,
      if (reason != null) 'reason': reason,
      if (rule != null) 'rule': rule,
    };

/// Pumps a SessionScreen, a phone's unless [platform] says otherwise, fed one snapshot; returns the attach socket.
Future<_Socket> _pumpSession(WidgetTester tester,
    {required List<Map<String, dynamic>> events,
    Map<String, dynamic>? question,
    TargetPlatform platform = TargetPlatform.android,
    String sessionId = 'sess-rules'}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  SharedPreferences.setMockInitialValues({});
  final sockets = <_Socket>[];
  DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
    final s = _Socket(uri);
    sockets.add(s);
    return s;
  };
  addTearDown(() => DaemonClient.wsConnector = null);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.reset);

  final client = DaemonClient('http://127.0.0.1:9090', 'tok');
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: SessionScreen(
      client: client,
      sessionId: sessionId,
      title: 'Rules test',
      embedded: true,
    ),
  ));
  await tester.pump(const Duration(milliseconds: 500));
  final attach = sockets.lastWhere((s) => s.uri.path.contains('attach'));
  attach.controller.add(jsonEncode({
    'wire': 'snapshot',
    'session_id': sessionId,
    'status': 'waiting_for_input',
    'events': events,
    if (question != null) 'pending_question': question,
  }));
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(milliseconds: 200));
  return attach;
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 16));
  debugDefaultTargetPlatformOverride = null;
}

List<Map> _sentKinds(_Socket s) => [
      for (final f in (s.sink as _Sink).sent)
        if (f is String) jsonDecode(f) as Map
    ];

void main() {
  group('approvalTitle', () {
    test('adds a question mark unless the title already ends in ? . or !', () {
      expect(approvalTitle('Push the rebased branch'),
          'Push the rebased branch?');
      expect(approvalTitle('Push it?'), 'Push it?');
      expect(approvalTitle('Push it.'), 'Push it.');
      expect(approvalTitle('Push it!'), 'Push it!');
      expect(approvalTitle('  '), isNull);
      expect(approvalTitle(null), isNull);
    });
  });

  test('QuickApproveRule sends approve_rule with optional via', () {
    expect(const QuickApproveRule(via: 'desk').frame('n1'),
        {'kind': 'approve_rule', 'nonce': 'n1', 'via': 'desk'});
    expect(const QuickApproveRule().frame('n2'),
        {'kind': 'approve_rule', 'nonce': 'n2'});
  });

  testWidgets('a flagged Vault request cannot create a standing shell approval', (tester) async {
    const reason = 'The classifier flagged a possible risk. Review the request.';
    await _pumpSession(tester, events: [{
      ..._request(reason:reason, rule:{'id':'bash:gh','label':'gh commands'}),
      'summary':'uses vault secret(s) [SAMPLE_TOKEN] — gh repo view example/project',
    }]);
    expect(find.text(reason),findsOneWidget);
    expect(find.textContaining('Always allow'),findsNothing);
    await _unmount(tester);
  });

  testWidgets('pinned card shows title, reason and the rule link',
      (tester) async {
    final attach = await _pumpSession(tester, events: [
      _request(
        title: 'Push the rebased branch',
        reason: 'Rewrites lane/sidebar-polish on origin.',
        rule: {'id': 'bash:git push', 'label': 'pushes'},
      ),
    ]);

    expect(find.text('Push the rebased branch?'), findsOneWidget);
    expect(find.text('Run this command?'), findsNothing);
    expect(find.text('Rewrites lane/sidebar-polish on origin.'),
        findsOneWidget);
    expect(find.text('Always allow'), findsOneWidget);

    await tester.tap(find.text('Always allow'));
    await tester.pump(const Duration(milliseconds: 100));
    final sent = _sentKinds(attach).where((m) => m['kind'] != null).toList();
    expect(sent.last['kind'], 'approve_rule');
    expect(sent.last['via'], 'app');
    expect(sent.last['nonce'], isNotNull);
    await _unmount(tester);
  });

  testWidgets('without new fields the card keeps today\'s look and approve_all',
      (tester) async {
    final attach = await _pumpSession(tester, events: [_request(total: 2)]);

    expect(find.text('Run this command?'), findsOneWidget);
    expect(find.textContaining('in this session'), findsNothing);
    expect(find.text('Always allow'), findsOneWidget);

    await tester.tap(find.text('Always allow'));
    await tester.pump(const Duration(milliseconds: 100));
    final sent = _sentKinds(attach).where((m) => m['kind'] != null).toList();
    expect(sent.last['kind'], 'approve_all');
    await _unmount(tester);
  });

  testWidgets('Lead session pins the same card with the new fields',
      (tester) async {
    await _pumpSession(tester, sessionId: 'lead', events: [
      _request(
        title: 'Push the rebased branch',
        reason: 'Rewrites lane/sidebar-polish on origin.',
        rule: {'id': 'bash:git push', 'label': 'pushes'},
      ),
    ]);

    expect(find.byType(ApprovalBar), findsOneWidget);
    expect(find.text('Push the rebased branch?'), findsOneWidget);
    expect(find.text('Rewrites lane/sidebar-polish on origin.'),
        findsOneWidget);
    expect(find.text('Always allow'), findsOneWidget);
    await _unmount(tester);
  });

  testWidgets('rule auto-approval and always-approve echoes stay out',
      (tester) async {
    await _pumpSession(tester, events: [
      {
        'kind': 'decision',
        'request': 'approval',
        'request_id': '',
        'outcome': 'approved',
        'tool_name': 'bash',
        'summary': 'git push origin main',
        'by': 'rule',
        'via': 'rule',
        'rule': 'pushes',
        'at': _ts,
      },
      {
        'kind': 'decision',
        'request': 'approval',
        'request_id': '1:2026-11-16T09:52:00Z',
        'outcome': 'approved',
        'tool_name': 'bash',
        'summary': 'git push --force-with-lease',
        'by': 'human',
        'via': 'app',
        'rule': 'pushes',
        'at': _ts,
      },
      _request(),
    ]);

    expect(find.text('Allowed by rule · git push origin main · 9:52'),
        findsNothing);
    expect(
        find.text(
            'You approved · always for pushes · git push --force-with-lease · 9:52'),
        findsNothing);
    await _unmount(tester);
  });

  group('a covered call beside a waiting approval', () {
    Map<String, dynamic> call(String command, {String? label}) => {
          'kind': 'tool_call',
          'tool_name': 'bash',
          'arguments': {
            'command': command,
            if (label != null) 'label': label,
          },
        };
    Map<String, dynamic> decision(String via) => {
          'kind': 'decision',
          'request': 'approval',
          'request_id': '',
          'outcome': 'approved',
          'tool_name': 'bash',
          'summary': 'cargo test',
          'by': via == 'rule' ? 'rule' : 'human',
          'via': via,
          'at': _ts,
        };
    const result = {'kind': 'tool_result', 'tool_name': 'bash', 'result': {}};
    const text = {'kind': 'assistant_text', 'text': 'Tests are running.'};

    testWidgets('leaves it on show, and the answer names the request',
        (t) async {
      final socket = await _pumpSession(t, events: [
        {..._request(), 'request_id': '0:2026-12-23T16:00:00.5Z'},
        decision('rule'),
        call('cargo test'),
        result,
        text,
      ]);
      expect(find.byType(ApprovalBar), findsOneWidget);
      expect(find.textContaining('git push --force-with-lease'),
          findsOneWidget);
      await t.tap(find.text('Approve'));
      await t.pump();
      final sent = _sentKinds(socket).singleWhere((f) => f['kind'] == 'approve');
      expect(sent['request_id'], '0:2026-12-23T16:00:00.5Z');
      await _unmount(t);
    });

    testWidgets('on desktop it stays up until the answer lands, or says so',
        (t) async {
      final socket = await _pumpSession(t,
          platform: TargetPlatform.linux,
          events: [{..._request(), 'request_id': 'a'}]);
      await t.tap(find.text('Approve'));
      await t.pump();
      expect(_sentKinds(socket).where((f) => f['kind'] == 'approve'),
          hasLength(1));
      expect(find.byType(ApprovalBar), findsOneWidget);
      await t.tap(find.text('Approve'));
      await t.tap(find.text('Deny'));
      expect(_sentKinds(socket).where((f) => f['request_id'] != null),
          hasLength(1));
      // Nothing answers for 15 s.
      await t.pump(const Duration(seconds: 16));
      expect(t.widget<ApprovalBar>(find.byType(ApprovalBar)).failed, 'approve');
      await _unmount(t);
    });

    testWidgets('a person\'s answer still closes it', (t) async {
      await _pumpSession(t,
          events: [_request(), decision('rule'), decision('app')]);
      expect(find.byType(ApprovalBar), findsNothing);
      await _unmount(t);
    });

    testWidgets('an approval with no recorded answer stays out of a question',
        (t) async {
      final question = {
        'questions': [
          {
            'id': 'q',
            'text': 'Ship it?',
            'answer_kind': {'kind': 'yes_no'},
          },
        ],
      };
      await _pumpSession(t, question: question, events: [
        _request(),
        decision('rule'),
        result,
        {'kind': 'user_question', 'questions': question},
      ]);
      expect(find.text('Ship it?'), findsOneWidget);
      expect(find.byType(ApprovalBar), findsNothing);
      await _unmount(t);
    });

    test('the newest request is the one waiting', () {
      final next = _request(title: 'Next');
      expect(pendingApprovalRequest([_request(), decision('app'), next]), next);
      expect(
          pendingApprovalRequest([_request(), next, decision('rule')]), next);
      expect(pendingApprovalRequest([decision('rule')]), isNull);
    });

    test('its command never stands in for the one being asked about', () {
      const shared = 'cd /srv/app/releases/current/service/worker && ';
      String? shown(String ran, String summary) {
        final request = {
          'kind': 'approval_request',
          'tool_name': 'bash',
          'summary': summary,
        };
        return fullApprovalCommand([call(ran), request], request, summary);
      }

      expect(shown('${shared}cargo test', '${shared}rm -rf build'), isNull);
      expect(shown('$shared\n  rm -rf build', '${shared}rm -rf build'),
          '$shared\n  rm -rf build');
      expect(
          shown('git push', '⚠ uses vault secret(s) [KEY] — git push'),
          'git push');
      final long = 'echo ${'a' * 200}';
      expect(shown(long, '${long.substring(0, 120)}…'), long);
      expect(shown('cargo test', '${long.substring(0, 120)}…'), isNull);
    });

    testWidgets('its label is not the headline', (t) async {
      await _pumpSession(t, events: [
        call('cargo test', label: 'Run the tests'),
        _request(),
      ]);
      expect(find.byType(ApprovalBar), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(ApprovalBar),
              matching: find.text('Run the tests')),
          findsNothing);
      await _unmount(t);
    });
  });

  group('mirrored DeskApprovalCard', () {
    CoordinationEvent ev({bool withRule = true}) => CoordinationEvent.fromJson({
          'event_id': 'e-rule',
          'thread_id': 'group:g1',
          'sequence': 1,
          'actor_kind': 'agent',
          'actor_id': 'snippet',
          'idempotency_key': 'k-e-rule',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'payload': {
            'body': 'waiting on an approval',
            'approval': {
              'session': 's1',
              'session_title': 'Sidebar density',
              'task_id': 't1',
              'task_title': 'Sidebar polish',
              'tool': 'bash',
              'summary': 'git push --force-with-lease origin lane/sidebar-polish',
              'approval_id': '3:2026-11-16',
              if (withRule) ...{
                'title': 'Push the rebased branch',
                'reason': 'Rewrites lane/sidebar-polish on origin.',
                'rule': {'id': 'bash:git push', 'label': 'pushes'},
              },
            },
          },
        });

    Future<_Socket> pump(WidgetTester t, CoordinationEvent e) async {
      final ch = _Socket(Uri.parse('ws://x/attach'));
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        Timer(const Duration(milliseconds: 10),
            () => ch.controller.add('{"wire":"snapshot"}'));
        return ch;
      };
      addTearDown(() => DaemonClient.wsConnector = null);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: DeskApprovalCard(
            event: e,
            approval: e.payload['approval'] as Map,
            client: _NoSessions('http://127.0.0.1:9090', 'tok'),
            agentId: 'snippet',
          ),
        ),
      ));
      await t.pump();
      return ch;
    }

    testWidgets('shows headline, reason and link; the link sends approve_rule',
        (t) async {
      final ch = await pump(t, ev());
      expect(find.text('Push the rebased branch?'), findsOneWidget);
      expect(
          find.text('Rewrites lane/sidebar-polish on origin.'), findsOneWidget);
      expect(find.text('Always allow'), findsOneWidget);

      await t.tap(find.text('Always allow'));
      await t.pump(const Duration(milliseconds: 50));
      await t.pump(const Duration(seconds: 2));

      final sent = _sentKinds(ch).single;
      expect(sent['kind'], 'approve_rule');
      expect(sent['via'], 'desk');
      expect(sent['request_id'], '3:2026-11-16');
      expect(find.textContaining('Approved'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);
    });

    testWidgets('without the new fields it has no link or headline',
        (t) async {
      await pump(t, ev(withRule: false));
      expect(find.textContaining('Always allow'), findsNothing);
      expect(find.text('Push the rebased branch?'), findsNothing);
      expect(find.text('Approve'), findsOneWidget);
    });

    testWidgets('an approved_rule outcome reads as approved', (t) async {
      final e = ev();
      (e.payload['approval'] as Map)['outcome'] = {'state': 'approved_rule'};
      await pump(t, e);
      expect(find.textContaining('Approved'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);
    });
  });
}

class _Socket extends StreamChannelMixin implements WebSocketChannel {
  _Socket(this.uri);
  final Uri uri;
  final controller = StreamController<dynamic>.broadcast();
  @override
  Stream get stream => controller.stream;
  @override
  late final WebSocketSink sink = _Sink();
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
  final sent = <dynamic>[];
  @override
  void add(dynamic data) {
    if (data != '{"kind":"ping"}') sent.add(data);
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async {}
  @override
  Future get done => Future.value();
}

class _NoSessions extends DaemonClient {
  _NoSessions(super.baseUrl, super.token);
  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async => [];
}
