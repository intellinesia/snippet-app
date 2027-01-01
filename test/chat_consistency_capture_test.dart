import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_info.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/desk/reader/preview_media.dart'
    show pdfFirstPage, resetPdfPages;

CoordinationEvent _ev(
  String id,
  int seq,
  String actorKind,
  String body, {
  String actorId = 'growth',
  String threadId = 'thread',
}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': threadId,
      'sequence': seq,
      'actor_kind': actorKind,
      'actor_id': actorKind == 'human' ? 'local' : actorId,
      'idempotency_key': 'k-$id',
      'created_at': DateTime(2026, 11, 12, 10, 0, seq).toIso8601String(),
      'payload': {'body': body},
    });

class _Client extends DaemonClient {
  _Client(this.directEvents, this.groupEventsForThread)
      : super('https://daemon.invalid', 'test-token');

  final List<CoordinationEvent> directEvents;
  final List<CoordinationEvent> groupEventsForThread;
  final _events = DeviceEventHub.local();

  @override
  ImageProvider imageProvider(String path) => MemoryImage(base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAASsJTYQAAAAASUVORK5CYII='));

  @override
  DeviceEventHub get deviceEvents => _events;

  @override
  Future<DirectThreadPage> agentThreadPage({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
    int afterSequence = 0,
    int? beforeSequence,
    bool latest = false,
    int limit = 100,
  }) async =>
      DirectThreadPage(events: directEvents);

  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      groupEventsForThread;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'growth', 'display_name': 'Growth'}),
        CoordinationAgent.fromJson(
            {'id': 'snippet', 'display_name': 'Snippet'}),
      ];

  @override
  Future<List<InboxEntry>> agentInbox(
    String agentId, {
    String? contains,
    String? kind,
    int? before,
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {}
}

String get _long => [
      for (var i = 1; i <= 18; i++)
        'Full transcript line $i with enough words to stay visible inline.'
    ].join('\n');

String get _attachmentBody =>
    'Here are the capture files.\n\n[attached image — open or download it: /tmp/snippet-capture-attachment.png]\n[attached file — open or download it: /tmp/snippet-capture-notes.pdf]';

List<CoordinationEvent> get _direct => [
      _ev('d1', 1, 'agent', _long),
      _ev('d2', 2, 'human', 'Use the session attachment treatment here too.'),
      _ev('d3', 3, 'agent', _attachmentBody),
    ];

List<CoordinationEvent> get _groupEvents => [
      _ev('g1', 1, 'agent', _long, actorId: 'growth', threadId: 'group:g1'),
      _ev('g2', 2, 'human',
          'Can everyone see the whole message and attachments?',
          threadId: 'group:g1'),
      _ev('g3', 3, 'agent', _attachmentBody,
          actorId: 'snippet', threadId: 'group:g1'),
    ];

GroupSummary get _group => GroupSummary.fromJson({
      'id': 'group:g1',
      'title': 'Harness Improvements',
      'members': [
        {'kind': 'human', 'id': 'local'},
        {'kind': 'agent', 'id': 'growth'},
        {'kind': 'agent', 'id': 'snippet'},
      ],
      'lead': 'growth',
      'created_at': '2026-11-12T00:00:00Z',
    });

List<CoordinationEvent> _questionOutcomeThread(String threadId) {
  CoordinationEvent event(
    String id,
    int sequence,
    String actorKind,
    Map<String, dynamic> payload,
  ) =>
      CoordinationEvent.fromJson({
        'event_id': id,
        'thread_id': threadId,
        'sequence': sequence,
        'actor_kind': actorKind,
        'actor_id': actorKind == 'human' ? 'local' : 'growth',
        'idempotency_key': 'k-$id',
        'created_at':
            DateTime.utc(2026, 11, 12, 10, 0, sequence).toIso8601String(),
        'payload': payload,
      });

  Map<String, dynamic> question(String text) => {
        'session': 'sess-1',
        'questions': [
          {
            'id': 'target',
            'text': text,
            'answer_kind': {
              'kind': 'single_choice',
              'choices': [
                {'value': 'staging', 'label': 'Staging'},
                {'value': 'prod', 'label': 'Production'},
              ],
            },
          },
        ],
      };

  return [
    event('q-answer', 1, 'agent', {
      'auto': 'ask',
      'body': 'Need a deployment target.',
      'question': question('Which deployment target?'),
    }),
    event('a-answer', 2, 'human', {
      'auto': 'answer',
      'answer_to': 'q-answer',
      'answers': {'target': 'prod'},
      'body': 'Which deployment target?\n→ Production',
    }),
    event('q-skip', 3, 'agent', {
      'auto': 'ask',
      'body': 'Need a rollout location.',
      'question': question('Where should this go?'),
    }),
    event('a-skip', 4, 'human', {
      'auto': 'answer',
      'answer_to': 'q-skip',
      'answers': {'target': 'user skipped the question'},
      'body': 'Where should this go?\n→ user skipped the question',
    }),
  ];
}

void _expectResolvedQuestionCardsOnly() {
  expect(find.text('Which deployment target?'), findsOneWidget);
  expect(find.text('Production'), findsOneWidget);
  expect(find.text('Where should this go?'), findsOneWidget);
  expect(find.text('Answered'), findsOneWidget);
  expect(find.text('Skipped'), findsOneWidget);
  expect(find.textContaining('→ Production'), findsNothing);
  expect(find.textContaining('→ user skipped the question'), findsNothing);
}

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('chat-consistency-shot')));
    final img = await b.toImage(pixelRatio: 1);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Future<void> _pump(
  WidgetTester t,
  Widget child, {
  required bool light,
  TargetPlatform platform = TargetPlatform.android,
  Size size = const Size(390, 844),
}) async {
  debugDefaultTargetPlatformOverride = platform;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('chat-consistency-shot'),
    child: MaterialApp(theme: buildAppTheme(), home: child),
  ));
  for (var i = 0; i < 12; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  // No PDF engine runs in these tests: a PDF keeps its icon tile with its
  // name, as one that can't be opened does.
  setUp(() {
    resetPdfPages();
    pdfFirstPage = (_, __) async => null;
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  for (final light in [true, false]) {
    final suffix = light ? 'light' : 'dark';
    testWidgets('agent and group chat consistency captures $suffix',
        (tester) async {
      addTearDown(tester.view.reset);
      final client = _Client(_direct, _groupEvents);

      await _pump(
        tester,
        AgentThreadScreen(
            client: client, agentId: 'growth', agentName: 'Growth'),
        light: light,
      );
      expect(find.text('Show more'), findsNothing);
      expect(find.textContaining('Full transcript line 18'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shot(tester, 'agent-chat-consistency-$suffix');

      await _pump(
        tester,
        GroupThreadScreen(client: client, group: _group),
        light: light,
      );
      expect(find.text('Show more'), findsNothing);
      expect(find.textContaining('Full transcript line 18'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _shot(tester, 'group-chat-consistency-$suffix');

      await _pump(
        tester,
        Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showGroupInfo(ctx,
                    client: client, group: _group, onOpenTasks: () {}),
                child: const Text('open group info'),
              ),
            ),
          ),
        ),
        light: light,
      );
      await tester.tap(find.text('open group info'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Add member'), findsOneWidget);
      expect(find.text('Leave group'), findsOneWidget);
      await _shot(tester, 'group-info-actions-$suffix');
      expect(tester.takeException(), isNull);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('question outcome captures $suffix', (tester) async {
      addTearDown(tester.view.reset);
      final events = _questionOutcomeThread('group:g1');
      final client = _Client(events, events);

      await _pump(
        tester,
        AgentThreadScreen(
            client: client, agentId: 'growth', agentName: 'Growth'),
        light: light,
        size: const Size(393, 852),
      );
      expect(tester.takeException(), isNull);
      await _shot(tester, 'question-outcomes-agent-phone-$suffix');

      await _pump(
        tester,
        GroupThreadScreen(client: client, group: _group),
        light: light,
        size: const Size(393, 852),
      );
      expect(tester.takeException(), isNull);
      await _shot(tester, 'question-outcomes-group-phone-$suffix');

      if (!light) {
        await _pump(
          tester,
          AgentThreadScreen(
              client: client, agentId: 'growth', agentName: 'Growth'),
          light: light,
          platform: TargetPlatform.macOS,
          size: const Size(1100, 780),
        );
        expect(tester.takeException(), isNull);
        await _shot(tester, 'question-outcomes-agent-desktop-dark');
      }
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('relayed question answers resolve only on their cards',
      (tester) async {
    addTearDown(tester.view.reset);
    final events = _questionOutcomeThread('group:g1');
    final client = _Client(events, events);

    await _pump(
      tester,
      AgentThreadScreen(
          client: client, agentId: 'growth', agentName: 'Growth'),
      light: false,
    );
    _expectResolvedQuestionCardsOnly();

    await _pump(
      tester,
      GroupThreadScreen(client: client, group: _group),
      light: false,
    );
    _expectResolvedQuestionCardsOnly();
    debugDefaultTargetPlatformOverride = null;
  });
}
