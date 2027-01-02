import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/desk/reader/artifact_stack.dart' show PhoneArtifactRow;
import 'package:snippet/chat/reply_focus.dart';
import 'package:snippet/chat/inline_refs.dart' show MentionPill;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:snippet/chat/group_post.dart';
import 'package:snippet/chat/message_info.dart';
import 'package:snippet/api.dart';
import 'package:snippet/composer/voice_note.dart';
import 'package:snippet/models.dart';
import 'package:snippet/motion.dart' show TabShown;
import 'package:snippet/mochi.dart';
import 'package:snippet/screens/agent_questions_card.dart';
import 'package:snippet/screens/agent_thread_cards.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/chat/chat_style.dart';
import 'package:snippet/chat/stage_bar.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/screens/tasks/task_detail_screen.dart';
import 'package:snippet/theme.dart';

import 'support/uploads.dart';

void main() {
  group('GroupSummary', () {
    test('parses the wire shape', () {
      final g = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'agent', 'id': 'fable'},
          {'kind': 'human', 'id': 'local'},
        ],
        'lead': 'argon',
        'created_at': '2026-11-12T10:00:00Z',
        'last_event_at': '2026-11-12T11:00:00Z',
        'unread': 3,
      });
      expect(g.id, 'g1');
      expect(g.title, 'Launch');
      expect(g.members, hasLength(3));
      expect(g.agentIds, ['argon', 'fable']);
      expect(g.lead, 'argon');
      expect(g.lastEventAt, '2026-11-12T11:00:00Z');
      expect(g.unread, 3);
      expect(g.hasUnread, isTrue);
    });

    test('tolerates missing fields', () {
      final g = GroupSummary.fromJson({'id': 'g2'});
      expect(g.members, isEmpty);
      expect(g.lead, isNull);
      expect(g.unread, 0);
    });
  });

  testWidgets('a hidden desktop group tab loads nothing until it is shown',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    SharedPreferences.setMockInitialValues({});
    final client = _GroupClient([
      CoordinationEvent.fromJson({
        'event_id': 'e1',
        'thread_id': 'g1',
        'sequence': 1,
        'actor_kind': 'agent',
        'actor_id': 'argon',
        'created_at': '2026-11-22T12:00:00Z',
        'payload': {'body': 'hi'},
      }),
    ]);
    final group = GroupSummary.fromJson({'id': 'g1', 'title': 'Launch'});
    Future<int> loads({required bool shown, bool message = false}) async {
      final before = client.groupEventsCalls;
      await tester.pumpWidget(MaterialApp(
        home: TabShown(
            shown: shown,
            child: GroupThreadScreen(client: client, group: group)),
      ));
      if (message) {
        client.deviceEvents.add({
          'kind': 'coordination_event',
          'event': {'thread_id': 'g1'},
        });
      }
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return client.groupEventsCalls - before;
    }

    expect(await loads(shown: true), greaterThan(0));
    expect(await loads(shown: false, message: true), 0,
        reason: 'loading marks the group read');
    expect(await loads(shown: true), 1);
    expect(await loads(shown: false), 0);
    expect(await loads(shown: true), 0, reason: 'nothing was missed');

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    debugDefaultTargetPlatformOverride = null;
  });

  group('group receipts', () {
    GroupSummary group() => GroupSummary.fromJson({
          'id': 'g1',
          'title': 'Launch',
          'members': [
            {'kind': 'agent', 'id': 'argon'},
            {'kind': 'agent', 'id': 'fable'},
            {'kind': 'agent', 'id': 'skipper'},
            {'kind': 'human', 'id': 'local'},
          ],
        });

    CoordinationEvent post(List<Map<String, Object>> receipts) =>
        CoordinationEvent.fromJson({
          'event_id': 'e1',
          'thread_id': 'g1',
          'sequence': 1,
          'actor_kind': 'human',
          'actor_id': 'local',
          'created_at': '2026-11-22T12:00:00Z',
          'payload': {
            'body': 'hi',
            'receipts': {'agents': receipts},
          },
        });

    test('double tick ignores skipped recipients and counts seen or replied',
        () {
      final event = post([
        {'agent_id': 'argon', 'state': 'replied'},
        {'agent_id': 'fable', 'state': 'seen'},
        {'agent_id': 'skipper', 'state': 'skipped'},
      ]);
      expect(groupPostFullyDelivered(event, group()), isTrue);
    });

    test('missing or queued recipients keep the post at one tick', () {
      final queued = post([
        {'agent_id': 'argon', 'state': 'replied'},
        {'agent_id': 'fable', 'state': 'queued'},
        {'agent_id': 'skipper', 'state': 'skipped'},
      ]);
      expect(groupPostFullyDelivered(queued, group()), isFalse);
      final withoutReceipts = CoordinationEvent.fromJson({
        'event_id': 'e1',
        'thread_id': 'g1',
        'sequence': 1,
        'actor_kind': 'human',
        'actor_id': 'local',
        'created_at': '2026-11-22T12:00:00Z',
        'payload': {'body': 'hi'},
      });
      expect(groupPostFullyDelivered(withoutReceipts, group()), isFalse);
    });

    test('human and agent receipt rows include skipped recipients', () {
      final event = CoordinationEvent.fromJson({
        'event_id': 'e1',
        'thread_id': 'g1',
        'sequence': 1,
        'actor_kind': 'agent',
        'actor_id': 'argon',
        'created_at': '2026-11-22T12:00:00Z',
        'payload': {
          'body': 'hi',
          'receipts': {
            'agents': [
              {'agent_id': 'fable', 'state': 'skipped'},
            ],
            'human': {
              'delivered_at': '2026-11-22T12:01:00Z',
              'read_at': '2026-11-22T12:02:00Z',
            },
          },
        },
      });
      final rows = groupMessageInfoRows(event, agentName: (id) => id);
      expect(rows.map((r) => r.name), ['fable', 'You']);
      expect(rows.first.state, 'Skipped');
      expect(rows.last.state, 'Seen');
    });
  });

  group('receipt frames', () {
    test('match both bare and group-prefixed thread ids', () {
      final frame = {
        'kind': 'group_message.delivered',
        'event_id': 'e1',
        'thread_id': 'g1',
        'agent_id': 'argon',
        'at': '2026-11-22T12:01:00Z',
      };
      expect(GroupReceiptFrame.parse(frame)?.agentId, 'argon');
      expect(Swr.coordinationForThread(frame, 'g1'), isTrue);
      expect(Swr.coordinationForThread(frame, 'group:g1'), isTrue);
      expect(Swr.coordinationForThread(frame, 'g2'), isFalse);
    });
  });

  group('extractGroupMentions', () {
    const ids = {'argon', 'fable'};

    test('finds member tokens in order, once each', () {
      expect(
        extractGroupMentions('hey @argon and @fable, @argon again', ids),
        ['argon', 'fable'],
      );
    });

    test('keeps everyone and drops non-members', () {
      expect(
        extractGroupMentions('@everyone please review @nobody', ids),
        ['everyone'],
      );
    });

    test('ignores mid-word and unknown tokens', () {
      expect(
        extractGroupMentions('mail@argon is not a mention, @zed is', ids),
        isEmpty,
      );
    });
  });

  group('groupMarkdownWithMentions', () {
    const ids = {'argon', 'fable'};
    test('bolds member mentions and leaves code alone', () {
      expect(
        groupMarkdownWithMentions(
            'hi @argon, see `@fable` and **done**\n```\n@argon\n```', ids),
        'hi **@argon**, see `@fable` and **done**\n```\n@argon\n```',
      );
      expect(groupMarkdownWithMentions('@nobody here', ids), '@nobody here');
    });

    test('bubble markdown separates chat-written lists without touching fences',
        () {
      expect(groupBubbleMarkdown('Intro\n- one\n- two\nNext', ids),
          'Intro\n\n- one\n- two\n\nNext');
      expect(groupBubbleMarkdown('- one\n  continued\nNext', ids),
          '- one\n  continued\n\nNext');
      expect(groupBubbleMarkdown('Before\n```\n- one\n```\nAfter', ids),
          'Before\n```\n- one\n```\nAfter');
      expect(groupBubbleMarkdown('hi @argon\n- one', ids),
          'hi **@argon**\n\n- one');
    });
  });

  group('GroupThreadScreen', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('agent event shows sender name and highlights a mention',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'agent', 'id': 'fable'},
          {'kind': 'human', 'id': 'local'},
        ],
        'lead': 'argon',
      });
      final client = _GroupClient([
        CoordinationEvent.fromJson({
          'event_id': 'e1',
          'sequence': 1,
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'k1',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'payload': {'body': 'shipping today, @fable owns the notes'},
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(
        find.descendant(
          of: find.byType(GroupPostHeader),
          matching: find.text('Argon'),
        ),
        findsOneWidget,
      );

      // A mention reads as a soft pill in the accent ink.
      final pill = tester
          .widgetList<MentionPill>(find.byType(MentionPill))
          .where((p) => p.name == '@fable');
      expect(pill, hasLength(1));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('a reaction on a post renders as a chip, not a message',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final at = DateTime.now().toUtc().toIso8601String();
      final client = _GroupClient([
        CoordinationEvent.fromJson({
          'event_id': 'e1',
          'sequence': 1,
          'event_type': 'group_message',
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'k1',
          'created_at': at,
          'payload': {'body': 'shipped'},
        }),
        CoordinationEvent.fromJson({
          'event_id': 'e2',
          'sequence': 2,
          'event_type': 'group_message',
          'actor_kind': 'human',
          'actor_id': 'human',
          'idempotency_key': 'k2',
          'created_at': at,
          'payload': {
            'body': '',
            'kind': 'reaction',
            'reaction': 'thumbs_up',
            'reply_to': 'e1',
            'in_reply_to': 'e1',
          },
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.text('shipped'), findsOneWidget);
      expect(find.byType(ReactionPill), findsOneWidget);
      expect(find.text('Show more'), findsNothing,
          reason: 'the reaction is a chip on the full inline post');
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('header status, system lines and compact receipts',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'agent', 'id': 'fable'},
          {'kind': 'agent', 'id': 'skipper'},
          {'kind': 'human', 'id': 'local'},
        ],
        'lead': 'argon',
      });
      final t0 = DateTime.now().toUtc();
      final client = _GroupClient([
        CoordinationEvent.fromJson({
          'event_id': 'e1',
          'sequence': 1,
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'k1',
          'created_at': t0.toIso8601String(),
          'payload': {'body': 'On it.', 'auto': 'ack'},
        }),
        CoordinationEvent.fromJson({
          'event_id': 'e2',
          'sequence': 2,
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'k2',
          'created_at': t0.add(const Duration(minutes: 1)).toIso8601String(),
          'payload': {'body': 'First message in run'},
        }),
        CoordinationEvent.fromJson({
          'event_id': 'e3',
          'sequence': 3,
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'k3',
          'created_at': t0.add(const Duration(minutes: 2)).toIso8601String(),
          'payload': {'body': 'Second message in run'},
        }),
        CoordinationEvent.fromJson({
          'event_id': 'e4',
          'sequence': 4,
          'actor_kind': 'human',
          'actor_id': 'local',
          'idempotency_key': 'k4',
          'created_at': t0.add(const Duration(minutes: 3)).toIso8601String(),
          'payload': {
            'body': 'Thanks @argon',
            'read_by': ['argon', 'fable'],
            'receipts': {
              'agents': [
                {
                  'agent_id': 'argon',
                  'state': 'replied',
                  'delivered_at':
                      t0.add(const Duration(minutes: 4)).toIso8601String(),
                  'seen_at':
                      t0.add(const Duration(minutes: 5)).toIso8601String(),
                  'replied_at':
                      t0.add(const Duration(minutes: 6)).toIso8601String(),
                },
                {
                  'agent_id': 'fable',
                  'state': 'seen',
                  'delivered_at':
                      t0.add(const Duration(minutes: 4)).toIso8601String(),
                  'seen_at':
                      t0.add(const Duration(minutes: 5)).toIso8601String(),
                },
                {'agent_id': 'skipper', 'state': 'skipped'},
              ],
            },
          },
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byType(StageBar), findsOneWidget);
      // The member line moved from the header face into its semantics hint.
      expect(
          find.byWidgetPredicate((w) =>
              w is Semantics && (w.properties.hint ?? '').contains(' and you')),
          findsOneWidget);
      expect(find.byType(GroupPostHeader), findsOneWidget);
      expect(find.text('Show more'), findsNothing);
      expect(find.textContaining('Thanks ', findRichText: true), findsWidgets);
      expect(
          tester
              .widgetList<MentionPill>(find.byType(MentionPill))
              .map((p) => p.name),
          contains('@argon'));
      expect(find.textContaining('Replied by Argon · Seen by Fable'),
          findsNothing);
      // No ticks; the faces of who read it, then the words, sit under your
      // last bubble.
      expect(
        find.byWidgetPredicate((w) =>
            w is Semantics &&
            w.properties.label == 'Delivered to all recipients'),
        findsNothing,
      );
      expect(find.textContaining('Seen by'), findsOneWidget);
      final seen = tester.widget<SeenFaces>(find.byType(SeenFaces));
      expect(seen.names, contains('Fable'));

      await tester
          .longPress(find.textContaining('Thanks ', findRichText: true).first);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.tap(find.text('Message info'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Message info'), findsOneWidget);
      expect(
          find.byKey(const ValueKey('message-info-row-Argon')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('message-info-row-Fable')), findsOneWidget);
      expect(find.byKey(const ValueKey('message-info-row-Skipper')),
          findsOneWidget);
      expect(find.text('Replied'), findsOneWidget);
      expect(find.text('Seen'), findsOneWidget);
      expect(find.text('Skipped'), findsOneWidget);
      expect(find.textContaining('Delivered '), findsWidgets);
      await tester.tapAt(const Offset(20, 20));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      client.presence.handle({
        'kind': 'agent_presence',
        'session': 's1',
        'agent': 'argon',
        'state': 'typing',
        'detail': '',
        'since': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      });
      await tester.pump();
      expect(
          find.byWidgetPredicate((w) =>
              w is Semantics &&
              (w.properties.hint ?? '').contains('Argon is typing')),
          findsNothing);

      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
        'sending a confirmed voice note uploads it and posts it attached',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final client = _GroupClient([]);
      final voice = VoiceNoteController(client: client);
      addTearDown(voice.dispose);

      await tester.pumpWidget(MaterialApp(
        home: GroupThreadScreen(
          client: client,
          group: group,
          voiceController: voice,
        ),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      voice.debugSeedTake(Uint8List.fromList([1, 2, 3, 4]));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(find.byType(VoiceNoteRecorderStrip), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Send voice note'));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(client.uploads, hasLength(1));
      expect(client.posted, hasLength(1));
      expect(client.postedAttachments.single.kind, 'audio');
      expect(client.postedAttachments.single.path, startsWith('/tmp/uploads/'));
      expect(voice.hasTake, isFalse);

      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('approval payload renders DeskApprovalCard without a bubble',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final ch = _FakeWsChannel();
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        Timer(const Duration(milliseconds: 10),
            () => ch.incoming.add('{"wire":"snapshot"}'));
        return ch;
      };
      addTearDown(() => DaemonClient.wsConnector = null);

      final group = GroupSummary.fromJson({
        'id': 'g-approval',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final client = _GroupClient([
        CoordinationEvent.fromJson({
          'event_id': 'e-app',
          'sequence': 1,
          'event_type': 'group_message',
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'ka1',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'payload': {
            'body': 'Approval needed: run tests',
            'approval': {
              'session': 'sess-app-1',
              'approval_id': 'attn-app-1',
              'tool': 'bash',
              'summary': 'cargo test --lib',
              'task_id': 't1',
              'task_title': 'Auth fix',
              'session_title': 'Worker session',
            },
          },
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byType(DeskApprovalCard), findsOneWidget);
      expect(find.byType(ChatBubble), findsNothing);
      expect(
        find.descendant(
          of: find.byType(GroupPostHeader),
          matching: find.text('Argon'),
        ),
        findsOneWidget,
      );
      expect(find.byType(AgentMochi), findsWidgets);
      expect(find.text('Waiting for approval · t1 · Auth fix · Worker session'),
          findsOneWidget);

      await tester.tap(find.text('Approve'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 2));

      final sent = jsonDecode(ch.sent.single as String) as Map;
      expect(sent['kind'], 'approve');
      expect(find.textContaining('Approved'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
        'session question payload renders AgentQuestionsCard and quickSends',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final ch = _FakeWsChannel();
      Uri? wsUri;
      DaemonClient.wsConnector = (uri, {connectTimeout, pingInterval}) {
        wsUri = uri;
        Timer(const Duration(milliseconds: 10),
            () => ch.incoming.add('{"wire":"snapshot"}'));
        return ch;
      };
      addTearDown(() => DaemonClient.wsConnector = null);

      final group = GroupSummary.fromJson({
        'id': 'g-question',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'agent', 'id': 'fable'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final at = DateTime.now().toUtc().toIso8601String();
      final client = _GroupClient([
        CoordinationEvent.fromJson({
          'event_id': 'e-q1',
          'sequence': 1,
          'event_type': 'group_message',
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'kq1',
          'created_at': at,
          'payload': {
            'body': 'Which environment?',
            'question': {
              'session': 'sess-q-1',
              'question_id': 'attn-q-1',
              'task_id': 't-q1',
              'task_title': 'Deploy job',
              'questions': [
                {
                  'id': 'env',
                  'text': 'Which environment?',
                  'answer_kind': {
                    'kind': 'single_choice',
                    'choices': [
                      {
                        'value': 'staging',
                        'label': 'Staging',
                        'recommended': true
                      },
                      {'value': 'prod', 'label': 'Production'},
                    ],
                  },
                },
              ],
            },
          },
        }),
        CoordinationEvent.fromJson({
          'event_id': 'e-fable',
          'sequence': 2,
          'event_type': 'group_message',
          'actor_kind': 'agent',
          'actor_id': 'fable',
          'idempotency_key': 'kq2',
          'created_at': at,
          'payload': {'body': 'Standing by while you pick.'},
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byType(AgentQuestionsCard), findsOneWidget);
      expect(find.text('Show more'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(GroupPostHeader),
          matching: find.text('Argon'),
        ),
        findsOneWidget,
      );
      expect(find.text('Deploy job'), findsOneWidget);

      await tester.tap(find.text('Production'));
      await tester.pump();
      await tester.tap(find.text('Answer Production'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 2));

      expect(wsUri?.queryParameters['session'], 'sess-q-1');
      final sent = jsonDecode(ch.sent.single as String) as Map;
      expect(sent['kind'], 'answer');
      expect(sent['value'], 'Which environment?\n→ Production (prod)');
      expect(find.text('Production'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
        'GroupThreadScreen refreshes on coordination_event_updated for its group',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final group = GroupSummary.fromJson({
        'id': 'g-refresh',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      CoordinationEvent makeApproval({Map<String, dynamic>? outcome}) =>
          CoordinationEvent.fromJson({
            'event_id': 'e-app-g',
            'thread_id': 'g-refresh',
            'sequence': 1,
            'event_type': 'group_message',
            'actor_kind': 'agent',
            'actor_id': 'argon',
            'idempotency_key': 'ka1',
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'payload': {
              'body': 'Approval needed: run tests',
              'approval': {
                'session': 'sess-app-1',
                'approval_id': 'attn-app-1',
                'tool': 'bash',
                'summary': 'cargo test --lib',
                if (outcome != null) 'outcome': outcome,
              },
            },
          });

      final client = _GroupClient([makeApproval()]);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final before = client.groupEventsCalls;
      expect(find.text('Approve'), findsOneWidget);

      client.thread = [
        makeApproval(
          outcome: {'state': 'outdated', 'at': '2026-11-15T12:00:00Z'},
        ),
      ];
      client.deviceEvents.add({
        'kind': 'coordination_event_updated',
        'thread_id': 'other-group',
        'event_id': 'e-app-g',
      });
      await tester.pump(const Duration(milliseconds: 400));
      expect(client.groupEventsCalls, before);
      expect(find.text('Approve'), findsOneWidget);

      client.deviceEvents.add({
        'kind': 'coordination_event_updated',
        'thread_id': 'g-refresh',
        'event_id': 'e-app-g',
      });
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();

      expect(client.groupEventsCalls, before + 1);
      expect(find.text('No longer waiting on this'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);

      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
        'task_result payload renders TaskResultCard and goes to its task',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final ch = _FakeWsChannel();
      DaemonClient.wsConnector = (_, {connectTimeout, pingInterval}) => ch;
      addTearDown(() => DaemonClient.wsConnector = null);

      final group = GroupSummary.fromJson({
        'id': 'g-result',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final client = _GroupClient([
        CoordinationEvent.fromJson({
          'event_id': 'e-res',
          'sequence': 1,
          'event_type': 'group_message',
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'kr1',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'payload': {
            'body': 'Task finished: Build API',
            'task_result': {
              'task_id': 't-res-1',
              'title': 'Build API',
              'status': 'done',
              'summary': 'Shipped **v2** endpoint.',
              'session_id': 'sess-res-1',
            },
          },
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byType(TaskResultCard), findsOneWidget);
      // The summary is the agent's own message, in its bubble.
      expect(find.byType(ChatBubble), findsOneWidget);
      expect(find.text('Task'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(GroupPostHeader),
          matching: find.text('Argon'),
        ),
        findsOneWidget,
      );
      expect(find.text('Build API'), findsOneWidget);
      expect(find.text('Done'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('task-line-title')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final opened =
          tester.widget<TaskDetailScreen>(find.byType(TaskDetailScreen));
      expect(opened.taskId, 't-res-1');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 20));
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
        'artifact payload renders the phone artifact row without a bubble',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final group = GroupSummary.fromJson({
        'id': 'g-artifact',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final client = _GroupClient([
        CoordinationEvent.fromJson({
          'event_id': 'e-art',
          'sequence': 1,
          'event_type': 'group_message',
          'actor_kind': 'agent',
          'actor_id': 'argon',
          'idempotency_key': 'kart1',
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'payload': {
            'body': '',
            'artifact': {
              'id': 'art-1',
              'session': 'sess-art-1',
              'title': 'Coverage report',
              'kind': 'html',
              'version': 2,
              'caption': 'Full run',
            },
          },
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      // The phone shows an agent's artifacts as one row of tiles, or one at
      // full width; a web page with no picture is its icon and name.
      expect(find.byType(PhoneArtifactRow), findsOneWidget);
      expect(find.byType(ChatBubble), findsNothing);
      expect(
        find.descendant(
          of: find.byType(GroupPostHeader),
          matching: find.text('Argon'),
        ),
        findsOneWidget,
      );
      expect(find.text('Coverage report'), findsOneWidget);
      expect(find.textContaining('v2'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  });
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
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) async {
    uploads.add((name: name, length: bytes.length));
    return uploadedAt('/tmp/uploads/${name ?? 'voice'}');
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
  void add(dynamic data) {
    if (data != '{"kind":"ping"}') ch.sent.add(data);
  }
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future addStream(Stream stream) async {}
  @override
  Future close([int? closeCode, String? closeReason]) async => ch.closed = true;
  @override
  Future get done => Future.value();
}
