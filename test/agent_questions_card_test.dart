import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_questions_card.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

CoordinationEvent _ev(
  String id,
  String kind, [
  Map<String, dynamic> payload = const {},
]) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'sequence': 1,
      'actor_kind': kind,
      'idempotency_key': 'k-$id',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'payload': payload,
    });

Map<String, dynamic> _askPayload() => {
      'auto': 'ask',
      'body': 'Two quick questions',
      'question': {
        'session': 'sess-1',
        'questions': [
          {
            'id': 'target',
            'header': 'Deploy target',
            'text': 'Which deployment target?',
            'answer_kind': {
              'kind': 'single_choice',
              'choices': [
                {'value': 'staging', 'label': 'Staging', 'recommended': true},
                {'value': 'prod', 'label': 'Production'},
              ],
            },
          },
          {
            'id': 'notes',
            'text': 'Anything else?',
            'answer_kind': {'kind': 'free_text'},
          },
        ],
      },
    };

class _AnswerCall {
  _AnswerCall(this.session, this.questionEventId, this.text, this.answers);
  final String session;
  final String questionEventId;
  final String text;
  final Map<String, dynamic> answers;
}

class _Client extends DaemonClient {
  _Client() : super('https://daemon.invalid', 'test-token');
  final List<_AnswerCall> calls = [];
  Object? answerError;
  int sessionsCalls = 0;

  @override
  Future<List<SessionInfo>> sessions({String? folder, int? limit}) async {
    sessionsCalls++;
    return const [];
  }

  @override
  Future<String> answerAgentQuestion({
    required String session,
    required String questionEventId,
    required String text,
    required Map<String, dynamic> answers,
  }) async {
    calls.add(_AnswerCall(session, questionEventId, text, answers));
    final err = answerError;
    if (err != null) throw err;
    return 'human-answer-1';
  }
}

Future<void> _pump(WidgetTester t, Widget card) async {
  t.view.physicalSize = const Size(360, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(body: SingleChildScrollView(child: card)),
    ),
  );
  await t.pump();
}

void main() {
  testWidgets('renders every question and sends composed text and answers', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client();
    final q = _ev('eq', 'agent', _askPayload());
    final question = q.payload['question'] as Map<dynamic, dynamic>;
    await _pump(
      t,
      AgentQuestionsCard(
        event: q,
        question: question,
        client: client,
        events: [q],
      ),
    );

    expect(find.text('Deploy target'), findsOneWidget);
    expect(find.text('Which deployment target?'), findsOneWidget);
    expect(find.text('Staging'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.text('Send'), findsNothing);

    await t.tap(find.text('Next'));
    await t.pump();
    expect(find.text('Anything else?'), findsOneWidget);

    final send = find.text('Send');
    await t.tap(send);
    await t.pump();
    expect(client.calls, isEmpty);

    await t.enterText(find.byType(TextField), 'ship it');
    await t.pump();
    await t.tap(send);
    await t.pump();

    expect(client.calls, hasLength(1));
    final call = client.calls.single;
    expect(call.session, 'sess-1');
    expect(call.questionEventId, 'eq');
    expect(call.answers, {'target': 'staging', 'notes': 'ship it'});
    expect(
      call.text,
      'Which deployment target?\n→ Staging\n\nAnything else?\n→ ship it',
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('answer event renders read-only with chosen choice highlighted', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client();
    final q = _ev('eq', 'agent', _askPayload());
    final question = q.payload['question'] as Map<dynamic, dynamic>;
    final answer = _ev('ea', 'human', {
      'auto': 'answer',
      'answer_to': 'eq',
      'answers': {'target': 'prod', 'notes': 'looks good'},
      'body':
          'Which deployment target?\n→ Production\n\nAnything else?\n→ looks good',
    });
    await _pump(
      t,
      AgentQuestionsCard(
        event: q,
        question: question,
        client: client,
        events: [q, answer],
      ),
    );

    expect(find.text('Production'), findsOneWidget);
    expect(find.text('looks good'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Send'), findsNothing);
    expect(client.calls, isEmpty);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('409 shows the error inline and disables the inputs', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client()
      ..answerError = const QuestionAnswerConflict(
        'This question is no longer waiting',
      );
    final q = _ev('eq', 'agent', _askPayload());
    final question = q.payload['question'] as Map<dynamic, dynamic>;
    await _pump(
      t,
      AgentQuestionsCard(
        event: q,
        question: question,
        client: client,
        events: [q],
      ),
    );

    await t.tap(find.text('Next'));
    await t.pump();
    await t.enterText(find.byType(TextField), 'ship it');
    await t.pump();
    await t.tap(find.text('Send'));
    await t.pump();

    expect(find.text('This question is no longer waiting'), findsOneWidget);
    expect(t.widget<AppField>(find.byType(AppField)).enabled, isFalse);
    await t.tap(find.text('Send'));
    await t.pump();
    expect(client.calls, hasLength(1));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('older single-question payload still uses the read-only card', (
    t,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final client = _Client();
    final ev = _ev('eq', 'agent', {
      'question': {
        'text': 'Pick a strategy',
        'kind': 'single_choice',
        'choices': [
          {'value': 'a', 'label': 'Alpha'},
          {'value': 'b', 'label': 'Beta'},
        ],
      },
    });
    final card = agentThreadEventCard(ev, client: client, agentId: 'growth');
    expect(card, isNot(isA<AgentQuestionsCard>()));
    await _pump(t, card!);
    expect(find.byType(AgentQuestionsCard), findsNothing);
    expect(find.text('Pick a strategy'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('session question uses quickSend with QuestionBar answer format',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final ch = _WsChannel();
    Uri? wsUri;
    DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
      wsUri = uri;
      Timer(const Duration(milliseconds: 10),
          () => ch.incoming.add('{"wire":"snapshot"}'));
      return ch;
    };
    addTearDown(() => DaemonClient.wsConnector = null);

    final client = _Client();
    final q = _ev('eq-sess', 'agent', {
      'body': 'Session needs input',
      'question': {
        'session': 'sess-work-1',
        'question_id': 'attn-work-1',
        'task_id': 't-1',
        'task_title': 'Ship feature',
        'questions': [
          {
            'id': 'q1',
            'text': 'Which target?',
            'answer_kind': {
              'kind': 'single_choice',
              'choices': [
                {'value': 'staging', 'label': 'Staging', 'recommended': true},
                {'value': 'prod', 'label': 'Production'},
              ],
            },
          },
          {
            'id': 'q2',
            'text': 'Platforms?',
            'answer_kind': {
              'kind': 'multi_choice',
              'choices': [
                {'value': 'ios', 'label': 'iOS', 'recommended': true},
                {'value': 'android', 'label': 'Android'},
              ],
            },
          },
        ],
      },
    });
    final question = q.payload['question'] as Map<dynamic, dynamic>;
    await _pump(
      t,
      AgentQuestionsCard(
        event: q,
        question: question,
        client: client,
        events: [q],
      ),
    );

    expect(find.text('Ship feature'), findsOneWidget);
    await t.tap(find.text('Production'));
    await t.pump();
    await t.tap(find.text('Next'));
    await t.pump();
    await t.tap(find.text('Android'));
    await t.pump();
    await t.tap(find.text('Send'));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(seconds: 2));

    expect(client.calls, isEmpty);
    expect(wsUri?.queryParameters['session'], 'sess-work-1');
    final frame = jsonDecode(ch.sent.single as String) as Map;
    expect(frame['kind'], 'answer');
    expect(
      frame['value'],
      'Which target?\n→ Production (prod)\n\nPlatforms?\n→ iOS, Android',
    );
    expect(frame['nonce'], isNotEmpty);
    expect(find.text('Production'), findsOneWidget);
    expect(find.text('iOS, Android'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('session question shows error when quickSend fails', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DaemonClient.wsConnector = (_, {connectTimeout, pingInterval}) {
      throw Exception('offline');
    };
    addTearDown(() => DaemonClient.wsConnector = null);

    final client = _Client();
    final q = _ev('eq-fail', 'agent', {
      'question': {
        'session': 'sess-work-2',
        'question_id': 'attn-work-2',
        'questions': [
          {
            'id': 'q1',
            'text': 'Proceed?',
            'answer_kind': {'kind': 'yes_no'},
          },
        ],
      },
    });
    await _pump(
      t,
      AgentQuestionsCard(
        event: q,
        question: q.payload['question'] as Map<dynamic, dynamic>,
        client: client,
        events: [q],
      ),
    );

    await t.tap(find.text('Yes'));
    await t.pump();
    // The phone button names the pick: "Answer Yes".
    await t.tap(find.text('Answer Yes'));
    await t.pump();

    expect(find.text('Could not reach the session.'), findsOneWidget);
    expect(find.text('Answer Yes'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  group('stored outcomes', () {
    CoordinationEvent sessionAsk({Map<String, dynamic>? outcome}) =>
        _ev('eq-out', 'agent', {
          'auto': 'ask',
          'body': 'Two quick questions',
          'question': {
            'session': 'sess-1',
            'question_id': 'attn-1',
            if (outcome != null) 'outcome': outcome,
            'questions': [
              {
                'id': 'target',
                'header': 'Deploy target',
                'text': 'Which deployment target?',
                'answer_kind': {
                  'kind': 'single_choice',
                  'choices': [
                    {'value': 'staging', 'label': 'Staging', 'recommended': true},
                    {'value': 'prod', 'label': 'Production'},
                  ],
                },
              },
              {
                'id': 'notes',
                'text': 'Anything else?',
                'answer_kind': {'kind': 'free_text'},
              },
            ],
          },
        });

    testWidgets('live card with no outcome renders inputs and makes no network call',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final client = _Client();
      final q = sessionAsk();
      await _pump(
        t,
        AgentQuestionsCard(
          event: q,
          question: q.payload['question'] as Map<dynamic, dynamic>,
          client: client,
          events: [q],
        ),
      );

      expect(client.sessionsCalls, 0);
      expect(find.text('Which deployment target?'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      expect(find.text('Skip'), findsOneWidget);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('answered outcome without later event renders Answered with no network call',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final client = _Client();
      final q = sessionAsk(
        outcome: {'state': 'answered', 'at': '2026-11-15T12:00:00Z'},
      );
      await _pump(
        t,
        AgentQuestionsCard(
          event: q,
          question: q.payload['question'] as Map<dynamic, dynamic>,
          client: client,
          events: [q],
        ),
      );

      expect(client.sessionsCalls, 0);
      expect(find.text('Answered'), findsNWidgets(2));
      expect(find.text('Next'), findsNothing);
      expect(find.text('Send'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('answered outcome derives answer text from later answer event',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final client = _Client();
      final q = sessionAsk(
        outcome: {'state': 'answered', 'at': '2026-11-15T12:00:00Z'},
      );
      final answer = _ev('ea-out', 'human', {
        'auto': 'answer',
        'answer_to': 'eq-out',
        'answers': {'target': 'prod', 'notes': 'looks good'},
      });
      await _pump(
        t,
        AgentQuestionsCard(
          event: q,
          question: q.payload['question'] as Map<dynamic, dynamic>,
          client: client,
          events: [q, answer],
        ),
      );

      expect(client.sessionsCalls, 0);
      expect(find.text('Production'), findsOneWidget);
      expect(find.text('looks good'), findsOneWidget);
      expect(find.text('Send'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('outdated outcome renders outdated look with no network call',
        (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final client = _Client();
      final q = sessionAsk(
        outcome: {'state': 'outdated', 'at': '2026-11-15T12:00:00Z'},
      );
      await _pump(
        t,
        AgentQuestionsCard(
          event: q,
          question: q.payload['question'] as Map<dynamic, dynamic>,
          client: client,
          events: [q],
        ),
      );

      expect(client.sessionsCalls, 0);
      expect(find.text('No longer waiting on this'), findsOneWidget);
      expect(find.text('Next'), findsNothing);
      expect(find.text('Send'), findsNothing);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  testWidgets('session question card renders daemon decision across restarts',
      (t) async {
    final client = DaemonClient('https://daemon.invalid', 'tok');
    final answeredEv = _ev('q1', 'agent', {
      'question': {
        'session': 'sess-1',
        'question_id': '2:2026-11-16',
        'questions': [
          {
            'id': 'target',
            'text': 'Which target?',
            'answer_kind': {'kind': 'free_text'},
          },
        ],
      },
      'decision': {
        'kind': 'decision',
        'request': 'question',
        'request_id': '2:2026-11-16',
        'outcome': 'answered',
        'answer': 'Staging',
        'by': 'human',
        'via': 'desk',
        'at': 1763250000,
      },
    });
    final skippedEv = _ev('q2', 'agent', {
      'question': {
        'session': 'sess-1',
        'question_id': '4:2026-11-16',
        'questions': [
          {
            'id': 'env',
            'text': 'Which env?',
            'answer_kind': {'kind': 'free_text'},
          },
        ],
      },
      'decision': {
        'kind': 'decision',
        'request': 'question',
        'request_id': '4:2026-11-16',
        'outcome': 'skipped',
        'answer': null,
        'by': 'human',
        'via': 'app',
        'at': 1763250010,
      },
    });
    final outdatedEv = _ev('q3', 'agent', {
      'question': {
        'session': 'sess-1',
        'question_id': '6:2026-11-16',
        'questions': [
          {
            'id': 'other',
            'text': 'Still needed?',
            'answer_kind': {'kind': 'free_text'},
          },
        ],
      },
      'decision': {
        'kind': 'decision',
        'request': 'question',
        'request_id': '6:2026-11-16',
        'outcome': 'outdated',
        'answer': null,
        'by': 'human',
        'via': 'app',
        'at': 1763250020,
      },
    });

    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ListView(
          children: [
            AgentQuestionsCard(
              event: answeredEv,
              question: answeredEv.payload['question'] as Map,
              client: client,
            ),
            AgentQuestionsCard(
              event: skippedEv,
              question: skippedEv.payload['question'] as Map,
              client: client,
            ),
            AgentQuestionsCard(
              event: outdatedEv,
              question: outdatedEv.payload['question'] as Map,
              client: client,
            ),
          ],
        ),
      ),
    ));

    expect(find.text('Staging'), findsOneWidget);
    expect(find.text('Skipped'), findsOneWidget);
    expect(find.text('No longer waiting on this'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}

class _WsChannel extends StreamChannelMixin implements WebSocketChannel {
  final incoming = StreamController<dynamic>.broadcast();
  final sent = <dynamic>[];
  @override
  Stream get stream => incoming.stream;
  @override
  late final WebSocketSink sink = _WsSink(this);
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;
  @override
  Future<void> get ready => Future.value();
}

class _WsSink implements WebSocketSink {
  _WsSink(this.ch);
  final _WsChannel ch;
  @override
  void add(dynamic data) {
    if (data != '{"kind":"ping"}') ch.sent.add(data);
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
