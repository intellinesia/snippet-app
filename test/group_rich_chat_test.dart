import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/desk/reader/density.dart';
import 'package:snippet/chat/reply_focus.dart';
import 'package:snippet/platform.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/chat/choices.dart';
import 'package:snippet/chat/chat_style.dart' show ChatBubble;
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/composer/message_item_strip.dart';
import 'package:snippet/composer/composer_card.dart';
import 'package:snippet/desktop_pick.dart';
import 'package:snippet/message_reactions.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';
import 'package:snippet/widgets.dart' show AppIcon, MarkdownBody;

import 'support/temp_dir.dart';
import 'support/uploads.dart';

class _RichFakeClient extends DaemonClient {
  _RichFakeClient(this.thread) : super('https://daemon.invalid', 'test-token');

  final List<CoordinationEvent> thread;
  final List<
      ({
        String groupId,
        String body,
        String? inReplyTo,
        String? idempotencyKey,
        List<MessageAttachment> attachments
      })> groupPosts = [];
  final _committedGroupSends = <String, CoordinationEvent>{};
  bool loseNextGroupResponse = false;
  final List<({String to, String body, String? replyTo})> directSent = [];
  Future<void> Function()? beforeGroupPost;
  final List<({String? name, int length})> uploads = [];
  final _deviceEvents = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _deviceEvents;

  @override
  Future<List<CoordinationEvent>> groupEvents(
    String id, {
    int after = 0,
    int limit = 100,
  }) async =>
      List<CoordinationEvent>.of(thread);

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
      DirectThreadPage(events: List<CoordinationEvent>.of(thread));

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
    groupPosts.add((
      groupId: id,
      body: body,
      inReplyTo: inReplyTo,
      idempotencyKey: idempotencyKey,
      attachments: attachments
    ));
    final prior = _committedGroupSends[idempotencyKey];
    if (prior != null) return prior;
    await beforeGroupPost?.call();
    final ev = CoordinationEvent.fromJson({
      'event_id': 'gp-${groupPosts.length}',
      'sequence': thread.length + 1,
      'event_type': 'group_message',
      'actor_kind': 'human',
      'actor_id': 'local',
      'idempotency_key': idempotencyKey ?? 'kgp-${groupPosts.length}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'payload': {
        'body': body,
        if (inReplyTo != null) 'in_reply_to': inReplyTo,
      },
    });
    thread.add(ev);
    if (idempotencyKey != null) _committedGroupSends[idempotencyKey] = ev;
    if (loseNextGroupResponse) {
      loseNextGroupResponse = false;
      throw TimeoutException('Response lost after commit');
    }
    return ev;
  }

  @override
  Future<CoordinationEvent> sendAgentMessage({
    required String toAgentId,
    required String body,
    String fromKind = 'human',
    String fromId = 'local',
    String? idempotencyKey,
    String? originSession,
    String? replyTo,
    String? reaction,
    bool remove = false,
    List<MessageAttachment> attachments = const [],
  }) async {
    directSent.add((to: toAgentId, body: body, replyTo: replyTo));
    final ev = CoordinationEvent.fromJson({
      'event_id': 'dm-${directSent.length}',
      'sequence': thread.length + 1,
      'event_type': 'direct_message.sent',
      'actor_kind': fromKind,
      'actor_id': fromId,
      'idempotency_key': idempotencyKey ?? 'kdm-${directSent.length}',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'payload': {
        'body': body,
        if (replyTo != null) 'reply_to': replyTo,
      },
    });
    thread.add(ev);
    return ev;
  }

  @override
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) async {
    uploads.add((name: name, length: bytes.length));
    return uploadedAt('/tmp/uploads/${name ?? 'file'}');
  }

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({
          'id': 'argon',
          'display_name': 'Argon',
          'handle': 'argon',
          'status': 'active',
        }),
      ];

  @override
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {}

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => const [];
}

CoordinationEvent _event(
  String id,
  int seq,
  String actorKind,
  String body, {
  String actorId = 'argon',
  Map<String, dynamic> extra = const {},
  String? eventType,
}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      if (eventType != null) 'event_type': eventType,
      'sequence': seq,
      'actor_kind': actorKind,
      'actor_id': actorId,
      'idempotency_key': 'k-$id',
      'created_at': DateTime.utc(2026, 11, 14, 10, 0, seq).toIso8601String(),
      'payload': {'body': body, ...extra},
    });

class _FakePickedFile extends PickedLocalFile {
  final Uint8List bytes;
  const _FakePickedFile({
    required super.name,
    required super.path,
    required this.bytes,
  });

  @override
  Future<Uint8List> readAsBytes() async => bytes;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    resetToastsForTest();
  });

  group('ChatChoices', () {
    testWidgets('renders outlined pills with a reply arrow, and taps answer',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;

      final picked = <String>[];
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: SizedBox(
            width: 240,
            child: ChatChoices(
              choices: const ['Ship it', 'Hold off', 'Need edits'],
              onPick: picked.add,
            ),
          ),
        ),
      ));

      expect(find.text('Ship it'), findsOneWidget);
      expect(find.text('Hold off'), findsOneWidget);
      expect(find.text('Need edits'), findsOneWidget);
      // The pill hugs its words; a finger still gets a taller area.
      final pillBox = tester.getSize(find
          .ancestor(of: find.text('Ship it'), matching: find.byType(InkWell))
          .first);
      expect(pillBox.height, lessThanOrEqualTo(32));
      final reach =
          tester.getSize(find.byKey(const ValueKey('choice-reach Ship it')));
      expect(reach.height, greaterThanOrEqualTo(pillBox.height + 8));

      expect(
          find.byWidgetPredicate(
              (w) => w is AppIcon && w.name == 'corner-down-right'),
          findsNWidgets(3));
      await tester.tap(find.text('Hold off'));
      expect(picked, ['Hold off']);
      debugDefaultTargetPlatformOverride = null;
    });

    test('a question is answered by a reply to it, tapped or typed, not by '
        'earlier messages or reactions', () {
      final target = _event('e2', 2, 'agent', 'Which direction?', extra: {
        'choices': ['Option A', 'Option B'],
      });
      final events = [
        _event('e1', 1, 'human', 'Option A',
            actorId: 'local', extra: {'in_reply_to': 'e2'}),
        target,
        _event('e3', 3, 'human', '',
            actorId: 'local',
            extra: {'kind': 'reaction', 'reaction': '👍', 'reply_to': 'e2'}),
        _event('other', 3, 'human', 'Unrelated',
            actorId: 'local', extra: {'in_reply_to': 'elsewhere'}),
        _event('typed', 4, 'human', 'Which environment?',
            extra: {'in_reply_to': 'e2'}),
      ];
      expect(questionAnswered(target, events.sublist(0, 4)), isFalse);
      expect(openChoices(target, events.sublist(0, 4)),
          ['Option A', 'Option B']);
      expect(questionAnswered(target, events), isTrue);
      expect(openChoices(target, events), isEmpty);
      // In a group, answering one question leaves another's open.
      final other = _event('q2', 5, 'agent', 'And the date?', extra: {
        'choices': ['Today', 'Tomorrow'],
      });
      expect(openChoices(other, [...events, other]), ['Today', 'Tomorrow']);
    });

    test('a message typed straight in answers the question only while it is '
        'the last thing an agent posted', () {
      final q = _event('q', 1, 'agent', 'Which one?', extra: {
        'choices': ['A', 'B'],
      });
      final plain = _event('p', 3, 'human', 'A please', actorId: 'local');
      expect(questionAnswered(q, [q, plain]), isTrue);
      // Another agent spoke after the question: a plain message may be for
      // them, so the buttons stay.
      final later = _event('l', 2, 'agent', 'Also, the date?');
      expect(questionAnswered(q, [q, later, plain]), isFalse);
      // A reply to something else answers nothing.
      final elsewhere = _event('x', 3, 'human', 'Yes',
          actorId: 'local', extra: {'in_reply_to': 'zzz'});
      expect(questionAnswered(q, [q, elsewhere]), isFalse);
      // A reaction is not an answer.
      final react = _event('r', 3, 'human', '',
          actorId: 'local', extra: {'kind': 'reaction', 'reaction': '👍'});
      expect(questionAnswered(q, [q, react]), isFalse);
    });

    testWidgets('GroupThreadScreen tap posts in_reply_to and locks choices',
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
      final client = _RichFakeClient([
        _event('e1', 1, 'agent', 'Ready to publish?', extra: {
          'choices': ['Publish now', 'Save draft'],
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }

      expect(find.byType(ChatChoices), findsOneWidget);
      await tester.tap(find.text('Publish now'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(client.groupPosts, hasLength(1));
      expect(client.groupPosts.single.groupId, 'g1');
      expect(client.groupPosts.single.body, 'Publish now');
      expect(client.groupPosts.single.inReplyTo, 'e1');
      // Answered: the buttons go, and the answer shows as the person's own.
      expect(find.byType(ChatChoices), findsNothing);
      expect(find.text('Save draft'), findsNothing);
      expect(find.text('Publish now'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('desktop agent body sits inside its fill and choices line up with it',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final client = _RichFakeClient([
        _event('e1', 1, 'agent', 'Ready to publish?', extra: {
          'choices': ['Publish now', 'Save draft'],
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }

      final head = tester.getTopLeft(find.byType(ReaderBubble)).dx;
      final body = tester.getTopLeft(find.text('Ready to publish?')).dx;
      final choices = tester.getTopLeft(find.byType(ChatChoices)).dx;
      // The face sits in its own column; the words sit inside the grey fill.
      expect(body - head, ReaderBubble.faceColumn + (kTightChat ? 12 : 14));
      // The answers sit under the bubble, level with its left edge.
      expect(choices - head, ReaderBubble.faceColumn);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('AgentThreadScreen renders choices and replies with replyTo',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      final client = _RichFakeClient([
        _event('e1', 1, 'agent', 'Pick a tone:', actorId: 'growth', extra: {
          'choices': ['Direct', 'Warm'],
        }),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: AgentThreadScreen(
          client: client,
          agentId: 'growth',
          agentName: 'Growth',
        ),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }

      expect(find.byType(ChatChoices), findsOneWidget);
      await tester.tap(find.text('Warm'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(client.directSent, hasLength(1));
      expect(client.directSent.single.to, 'growth');
      expect(client.directSent.single.body, 'Warm');
      expect(client.directSent.single.replyTo, 'e1');
      expect(find.byType(ChatChoices), findsNothing);
      expect(find.text('Direct'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('Draft blockquote copy card', () {
    testWidgets('an ordinary chat quote is not a draft on either layout',
        (tester) async {
      try {
        for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
          debugDefaultTargetPlatformOverride = platform;
          await tester.pumpWidget(MaterialApp(
              theme: buildAppTheme(),
              home: Scaffold(
                  body: ChatMessageBody(
                      client: DaemonClient('https://daemon.invalid', 'test'),
                      body: '> Error: build failed',
                      mine: false))));
          expect(find.textContaining('Error: build failed', findRichText: true),
              findsWidgets);
          expect(find.text('Draft message'), findsNothing);
          expect(find.text('Post to group'), findsNothing);
          expect(find.text('Use draft'), findsNothing);
        }
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('renders card with Copy button, copies plain text and toasts',
        (tester) async {
      String? clipboardText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboardText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final client = DaemonClient('https://daemon.invalid', 'test');
      const body = 'Here is your draft:\n\n'
          '> First line of **the** draft.\n>\n'
          '> Second paragraph here.';
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: ChatMessageBody(client: client, body: body, mine: false),
        ),
      ));

      // A labeled legacy draft still works without a structured flag.
      final action = find.text(kMobile ? 'Copy' : 'Use draft');
      expect(action, findsOneWidget);
      if (kMobile) expect(find.text('Use draft'), findsOneWidget);
      expect(find.textContaining('First line of the draft.'), findsOneWidget);

      await tester.tap(action);
      await tester.pump();
      expect(
        clipboardText,
        'First line of the draft.\n\nSecond paragraph here.',
      );
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
    });
  });

  group('Link cards', () {
    test('describeLinkUrl formats LinkedIn post and generic URLs', () {
      final li = describeLinkUrl(Uri.parse(
          'https://www.linkedin.com/posts/jane-doe_building-fast-agents-in-dart-activity-7261234567890123456-AbCd'));
      expect(li.host, 'linkedin.com');
      expect(li.title, 'jane doe · building fast agents in dart');

      final generic = describeLinkUrl(
          Uri.parse('https://docs.example.com/guides/getting-started/'));
      expect(generic.host, 'docs.example.com');
      expect(generic.title, 'getting started');

      final root = describeLinkUrl(Uri.parse('https://example.com/'));
      expect(root.host, 'example.com');
      expect(root.title, 'example.com');
    });

    testWidgets(
        'renders standalone URLs as cards, preserves mention bolding and inline links',
        (tester) async {
      final client = DaemonClient('https://daemon.invalid', 'test');
      const body = 'Hey @argon read this:\n'
          'https://www.linkedin.com/posts/jane-doe_shipping-rich-chat-activity-7269999999999999999-XyZ\n'
          'Also see https://example.com/inline-ref in context.';

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: ChatMessageBody(
            client: client,
            body: body,
            mine: false,
            markdown: (t) => groupMarkdownWithMentions(t, {'argon'}),
          ),
        ),
      ));

      expect(find.text('jane doe · shipping rich chat'), findsOneWidget);
      expect(find.text('linkedin.com'), findsOneWidget);
      expect(find.textContaining('@argon', findRichText: true), findsOneWidget);
      expect(
          find.textContaining('https://example.com/inline-ref',
              findRichText: true),
          findsOneWidget);
    });
  });

  testWidgets('retrying a lost group send does not post the draft twice',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    tester.view.physicalSize = const Size(900, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final group = GroupSummary.fromJson({
      'id': 'g1',
      'title': 'Launch',
      'members': [
        {'kind': 'agent', 'id': 'argon'},
        {'kind': 'human', 'id': 'local'},
      ],
    });
    final client = _RichFakeClient([])..loseNextGroupResponse = true;
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }

    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: GroupThreadScreen(client: client, group: group),
    ));
    await settle();
    final editor = find.byType(EditableText);
    const draft = 'Check the build';
    await tester.enterText(editor, draft);
    await tester.pump();
    await tester.tap(find.byType(DeskSendButton));
    await settle();

    expect(client.thread, hasLength(1)); // The daemon committed the first send.
    // The post stays, marked not sent; the box is free for the next message.
    expect(tester.widget<EditableText>(editor).controller.text, isEmpty);
    expect(find.byKey(const ValueKey('not-sent-line')), findsOneWidget);
    final key = client.groupPosts.single.idempotencyKey;
    expect(key, isNotNull);

    await tester.tap(find.byKey(const ValueKey('not-sent-retry')));
    await settle();
    expect(find.byKey(const ValueKey('not-sent-line')), findsNothing);
    expect(client.groupPosts, hasLength(2));
    expect(client.groupPosts.last.idempotencyKey, key);
    expect(client.thread, hasLength(1));

    // Sending the same words again after a successful receipt is a new send.
    await tester.enterText(editor, draft);
    await tester.pump();
    await tester.tap(find.byType(DeskSendButton));
    await settle();
    expect(client.groupPosts, hasLength(3));
    expect(client.groupPosts.last.idempotencyKey, isNot(key));
    expect(client.thread, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.linux, TargetPlatform.android]) {
    testWidgets('a group send shows before the server answers on $platform',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = platform == TargetPlatform.linux
          ? const Size(900, 700)
          : const Size(420, 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final reply = Completer<void>();
      final client = _RichFakeClient([])..beforeGroupPost = () => reply.future;
      Future<void> settle() async {
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 60));
        }
      }

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      await settle();
      final editor = find.byType(EditableText);
      Future<void> send(String text) async {
        await tester.enterText(editor, text);
        await tester.pump();
        await tester.tap(find.byType(platform == TargetPlatform.linux
            ? DeskSendButton
            : ComposerSendButton));
        await settle();
      }

      final sent = find.textContaining('Ship it now', findRichText: true);
      await send('Ship it now');
      expect(client.thread, isEmpty);
      expect(tester.widget<EditableText>(editor).controller.text, isEmpty);
      expect(sent, findsOneWidget);

      reply.complete();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(sent, findsOneWidget);
      }
      await settle();
      expect(client.thread, hasLength(1));
      expect(sent, findsOneWidget);

      // A refused send keeps its bubble, marked not sent; Edit takes the
      // words back into the box.
      client.beforeGroupPost = () async => throw StateError('refused');
      await send('Never arrives');
      expect(tester.widget<EditableText>(editor).controller.text, isEmpty);
      expect(find.text('Never arrives', findRichText: true), findsOneWidget);
      expect(find.byKey(const ValueKey('not-sent-line')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('not-sent-edit')));
      await settle();
      expect(
          tester.widget<EditableText>(editor).controller.text, 'Never arrives');
      expect(find.byKey(const ValueKey('not-sent-line')), findsNothing);
      await tester.enterText(editor, '');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      debugDefaultTargetPlatformOverride = null;
    });
  }

  group('Group composer attachments', () {
    testWidgets('picked file shows tile in group composer and posts attachment',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final tmp = testTempDir('group_attach_test_');
      final docFile = File('${tmp.path}/notes.txt')
        ..writeAsStringSync('launch notes');

      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final client = _RichFakeClient([]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(
          client: client,
          group: group,
          pickFiles: () async => [
            _FakePickedFile(
              name: 'notes.txt',
              path: docFile.path,
              bytes: Uint8List.fromList('launch notes'.codeUnits),
            ),
          ],
        ),
      ));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      await _chooseFiles(tester);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(client.uploads, hasLength(1));
      expect(find.text('notes.txt'), findsOneWidget);

      await tester.tap(find.byType(DeskSendButton));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(client.groupPosts, hasLength(1));
      expect(client.groupPosts.single.body, isEmpty);
      final item = client.groupPosts.single.attachments.single.toSend();
      expect(item['ref'], 'upload:notes.txt');
      expect(item['attach'], isTrue);
      expect(find.byType(MessageItemStrip), findsNothing);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    for (final scenario in [
      'untouched',
      'new attachment',
      'edited then cleared'
    ]) {
      testWidgets(
        'failed group send handles a composer that is $scenario',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.linux;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          tester.view.physicalSize = const Size(900, 700);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);

          final tmp = testTempDir('group_failed_send_');
          final post = Completer<void>();
          final client = _RichFakeClient([])
            ..beforeGroupPost = () => post.future;
          var picked = 0;
          await tester.pumpWidget(
            MaterialApp(
              theme: buildAppTheme(),
              home: GroupThreadScreen(
                client: client,
                group: GroupSummary.fromJson({
                  // Its own group, so the draft a scenario leaves stays there.
                  'id': 'failed-send-$scenario',
                  'title': 'Launch',
                  'members': [
                    {'kind': 'agent', 'id': 'argon'},
                    {'kind': 'human', 'id': 'local'},
                  ],
                }),
                pickFiles: () async {
                  final prefix = picked++ == 0 ? 'first' : 'next';
                  return [
                    for (final name in ['$prefix-a.txt', '$prefix-b.txt'])
                      _FakePickedFile(
                        name: name,
                        path: (File('${tmp.path}/$name')
                              ..writeAsStringSync(name))
                            .path,
                        bytes: Uint8List.fromList(name.codeUnits),
                      ),
                  ];
                },
              ),
            ),
          );
          Future<void> frames() async {
            for (var i = 0; i < 8; i++) {
              await tester.pump(const Duration(milliseconds: 60));
            }
          }

          final input = find.byType(TextField);
          final send = find.byType(DeskSendButton);
          await frames();
          await tester.enterText(input, 'first draft');
          await _chooseFiles(tester);
          await frames();
          await tester.tap(send);
          await frames();
          expect(client.groupPosts, hasLength(1));
          final firstPost = client.groupPosts.single;
          expect(firstPost.attachments.map((a) => a.path), [
            '/tmp/uploads/first-a.txt',
            '/tmp/uploads/first-b.txt',
          ]);

          if (scenario == 'edited then cleared') {
            await tester.enterText(input, 'different text');
            await tester.enterText(input, '');
          }
          if (scenario == 'new attachment') {
            await tester.enterText(input, 'next draft');
            await _chooseFiles(tester);
            await frames();
            expect(find.textContaining('next-'), findsNWidgets(2));
          }
          final added = scenario == 'new attachment';
          post.completeError(TimeoutException('response lost'));
          await frames();

          // The failed post stays put with Retry; whatever the box holds
          // now is left exactly as it is.
          expect(
            tester.widget<TextField>(input).controller!.text,
            added ? 'next draft' : '',
          );
          expect(find.textContaining('next-'), findsNWidgets(added ? 2 : 0));
          expect(find.byKey(const ValueKey('not-sent-line')), findsOneWidget);
          client.beforeGroupPost = null;
          await tester.tap(find.byKey(const ValueKey('not-sent-retry')));
          await frames();
          expect(client.groupPosts, hasLength(2));
          final retried = client.groupPosts.last;
          expect(retried.body, 'first draft');
          expect(retried.attachments.map((a) => a.path), [
            '/tmp/uploads/first-a.txt',
            '/tmp/uploads/first-b.txt',
          ]);
          // The same message again is one the service can recognise.
          expect(retried.idempotencyKey, firstPost.idempotencyKey);
          expect(find.byKey(const ValueKey('not-sent-line')), findsNothing);
          expect(
            tester.widget<TextField>(input).controller!.text,
            added ? 'next draft' : '',
          );
          await tester.pumpWidget(const SizedBox());
          debugDefaultTargetPlatformOverride = null;
        },
      );
    }

    testWidgets('picked image posts an image attachment', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      tester.view.physicalSize = const Size(900, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      // Minimal valid 1x1 transparent PNG.
      final pngBytes = Uint8List.fromList([
        137,
        80,
        78,
        71,
        13,
        10,
        26,
        10,
        0,
        0,
        0,
        13,
        73,
        72,
        68,
        82,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        1,
        8,
        6,
        0,
        0,
        0,
        31,
        21,
        196,
        137,
        0,
        0,
        0,
        13,
        73,
        68,
        65,
        84,
        120,
        156,
        99,
        96,
        0,
        0,
        0,
        2,
        0,
        1,
        226,
        33,
        188,
        51,
        0,
        0,
        0,
        0,
        73,
        69,
        78,
        68,
        174,
        66,
        96,
        130,
      ]);
      final tmp = testTempDir('group_img_test_');
      final imgFile = File('${tmp.path}/shot.png')..writeAsBytesSync(pngBytes);

      final group = GroupSummary.fromJson({
        'id': 'g1',
        'title': 'Launch',
        'members': [
          {'kind': 'agent', 'id': 'argon'},
          {'kind': 'human', 'id': 'local'},
        ],
      });
      final client = _RichFakeClient([]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(
          client: client,
          group: group,
          pickFiles: () async => [
            _FakePickedFile(
              name: 'shot.png',
              path: imgFile.path,
              bytes: pngBytes,
            ),
          ],
        ),
      ));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      await _chooseFiles(tester);
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      await tester.tap(find.byType(DeskSendButton));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }

      expect(client.groupPosts, hasLength(1));
      final sent = client.groupPosts.single.attachments.single;
      expect((sent.path, sent.kind), ('/tmp/uploads/shot.png', 'image'));
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('Group reply quoting', () {
    final group = GroupSummary.fromJson({
      'id': 'g1',
      'title': 'Launch',
      'members': [
        {'kind': 'agent', 'id': 'argon'},
        {'kind': 'human', 'id': 'local'},
      ],
    });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }
    }

    MessageBubbleInteractive bubbleFor(WidgetTester tester, String text) =>
        tester.widget<MessageBubbleInteractive>(find.byWidgetPredicate(
            (w) => w is MessageBubbleInteractive && w.text == text));

    testWidgets('phone: Reply quotes the post and sends in_reply_to',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final client = _RichFakeClient([
        _event('e1', 1, 'agent', 'Build is green on main',
            extra: const {}, eventType: 'group_message'),
      ]);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      await settle(tester);

      bubbleFor(tester, 'Build is green on main').onReply!();
      await settle(tester);
      // The focused reply opens with Argon's face and name on top.
      expect(find.byType(PhoneReplyFocus), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(PhoneReplyFocus), matching: find.text('Argon')),
          findsOneWidget);

      await tester.enterText(
          find.byKey(const ValueKey('reply-focus-field')), 'Ship it');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('reply-focus-send')));
      await settle(tester);

      expect(find.byType(PhoneReplyFocus), findsNothing);
      expect(client.groupPosts, hasLength(1));
      expect(client.groupPosts.single.body, 'Ship it');
      expect(client.groupPosts.single.inReplyTo, 'e1');
      expect(find.byType(PendingReplyBanner), findsNothing);
      // The sent post shows its context as a quiet line above the bubble.
      expect(
        find.ancestor(
            of: find.byType(ReplyContextLine),
            matching: find.byType(ChatBubble)),
        findsNothing,
      );
      final quote =
          tester.widget<ReplyContextLine>(find.byType(ReplyContextLine));
      expect(quote.text, 'Build is green on main');
      expect(quote.author, 'Argon');
      expect(quote.mine, isTrue);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('clearing the banner sends without in_reply_to',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      tester.view.physicalSize = const Size(390, 844) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final client = _RichFakeClient([
        _event('e1', 1, 'agent', 'Build is green on main',
            eventType: 'group_message'),
      ]);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      await settle(tester);
      bubbleFor(tester, 'Build is green on main').onReply!();
      await settle(tester);
      // Closing the focused reply with text keeps it as a pending reply.
      await tester.enterText(
          find.byKey(const ValueKey('reply-focus-field')), 'Unrelated');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('reply-focus-close')));
      await settle(tester);
      expect(find.byType(PendingReplyBanner), findsOneWidget);
      tester
          .widget<PendingReplyBanner>(find.byType(PendingReplyBanner))
          .onClear();
      await tester.pump();
      expect(find.byType(PendingReplyBanner), findsNothing);
      await tester.pump();
      await tester.tap(find.bySemanticsLabel('Send').last);
      await settle(tester);
      expect(client.groupPosts.single.inReplyTo, isNull);
      expect(find.byType(ReplyContextLine), findsNothing);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('renders stored in_reply_to; only group posts offer Reply',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = _RichFakeClient([
        _event('h1', 1, 'human', 'Can someone check CI?',
            actorId: 'local', eventType: 'group_message'),
        // A post in between, so the reply below is not right under its
        // message and keeps its quote line (desktop drops an adjacent one).
        _event('x1', 2, 'agent', 'Unrelated note', eventType: 'group_message'),
        _event('e2', 3, 'agent', 'On it, CI is green',
            eventType: 'group_message', extra: {'in_reply_to': 'h1'}),
        _event('e3', 4, 'agent', 'Following up on an old post',
            eventType: 'group_message', extra: {'in_reply_to': 'gone'}),
        _event('t1', 5, 'agent', 'Not a group post'),
      ]);
      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      await settle(tester);

      expect(
          find.descendant(
              of: find.byType(ReplyContextLine),
              matching: find.text('Can someone check CI?')),
          findsOneWidget);
      // Only the quoted words show; who wrote them is read out.
      expect(find.textContaining('You:'), findsNothing);
      expect(
          find.bySemanticsLabel('In reply to You: Can someone check CI?'),
          findsOneWidget);
      expect(find.text('Original message unavailable'), findsOneWidget);
      expect(bubbleFor(tester, 'On it, CI is green').onReply, isNotNull);
      expect(bubbleFor(tester, 'Not a group post').onReply, isNull);

      // Escape drops the message being answered and keeps the draft.
      bubbleFor(tester, 'On it, CI is green').onReply!();
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'Thanks');
      await tester.pump();
      expect(find.byType(PendingReplyBanner), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(PendingReplyBanner), findsNothing);
      expect(find.text('Thanks'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('Group markdown structure', () {
    testWidgets('phone post keeps authored line breaks and closes lists',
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
      const body = 'Moto install findings:\n'
          'Ruled out:\n'
          '- The APK is valid and signed.\n'
          '- Android 13 and 64-bit ARM are supported.\n'
          'Next: reinstall over adb.';
      final client = _RichFakeClient([
        _event('e1', 1, 'agent', body, eventType: 'group_message'),
      ]);

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: GroupThreadScreen(client: client, group: group),
      ));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 80));
      }

      String plain(Text w) => w.data ?? w.textSpan?.toPlainText() ?? '';
      final texts = [
        for (final e in find
            .descendant(
                of: find.byType(MarkdownBody), matching: find.byType(Text))
            .evaluate())
          e.widget as Text,
      ];
      Text containing(String needle) => texts.firstWhere(
            (w) => plain(w).contains(needle),
            orElse: () => throw StateError('no markdown text contains $needle'),
          );

      final intro = containing('Moto install findings:');
      final firstBullet = containing('The APK is valid and signed.');
      final secondBullet = containing('Android 13 and 64-bit ARM');
      final next = containing('Next: reinstall over adb.');

      expect(plain(intro), contains('findings:\nRuled out:'));
      expect(plain(firstBullet), isNot(contains('Android 13')));
      expect(plain(secondBullet), contains('Android 13 and 64-bit ARM'));
      expect(plain(secondBullet), isNot(contains('Next: reinstall')));
      expect(plain(next), isNot(contains('Android 13')));
      expect(tester.getTopLeft(find.byWidget(next)).dx,
          closeTo(tester.getTopLeft(find.byWidget(intro)).dx, 0.1));
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  });
}

/// The desktop + opens its menu; Choose files picks them.
Future<void> _chooseFiles(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Add'));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
  await tester.tap(find.text('Choose files'));
}
