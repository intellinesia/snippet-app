import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/direct_notifications.dart';
import 'package:snippet/markdown_preview.dart';
import 'package:snippet/notifications.dart';

class _Plugin implements FlutterLocalNotificationsPlugin {
  final shown =
      <({int id, String? title, String? body, NotificationDetails d})>[];
  final cancelled = <int>[];

  @override
  T? resolvePlatformSpecificImplementation<
          T extends FlutterLocalNotificationsPlatform>() =>
      null;

  @override
  Future<void> show(
      {required int id,
      String? title,
      String? body,
      NotificationDetails? notificationDetails,
      String? payload}) async {
    shown.add((id: id, title: title, body: body, d: notificationDetails!));
  }

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      cancelled.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _url = 'http://box:1';
final _thread = directThreadIdFor('ana');
Map<String, dynamic> _payload(String body) => {
      'url': _url,
      'kind': 'direct_message',
      'agent_id': 'ana',
      'title': 'Ana',
      'body': body,
      'thread_id': _thread,
      'destination': {'type': 'conversation', 'id': _thread},
    };

const _reply =
    '## Build\n\n**All green** on `main`, see [the run](https://ci.test/r/1_a_b).\n\n- lint\n- tests\n\n---\n_Shipped._';

void main() {
  test('agent chat: own channel and group, agent sender, no raw markdown', () {
    final d = sessionNotificationDetails(
        payload: _payload(_reply),
        title: 'Ana',
        body: _reply,
        kind: 'direct_message');
    final a = d.android!;
    expect(a.channelId, 'snippet_messages');
    expect(a.channelName, 'Messages');
    expect(a.channelDescription, 'Messages agents send you');
    expect(a.importance, Importance.defaultImportance);
    expect(a.groupKey, 'snippet_messages_$_url');
    expect(a.category, AndroidNotificationCategory.message);
    // No override: the monochrome ic_stat_snippet set at initialise is used.
    expect(a.icon, isNull);
    // Reply needs a direct-message send path; none is wired, so no button.
    expect(a.actions, isEmpty);
    final style = a.styleInformation! as MessagingStyleInformation;
    // The style's person is the device user, never the agent: Android
    // tells incoming messages from your own by this key.
    expect(style.person.name, 'You');
    expect(style.person.key, 'human:local');
    expect(style.person.bot, isNot(isTrue));
    expect(style.conversationTitle, isNull);
    expect(style.groupConversation, isFalse);
    final m = style.messages!.single;
    expect(m.person, isNotNull, reason: 'null would mean sent by the user');
    expect(m.person!.name, 'Ana');
    expect(m.person!.key, 'agent:ana');
    expect(m.person!.key, isNot(style.person.key));
    expect(m.person!.bot, isTrue);
    expect(m.person!.icon, isNull);
    expect(m.text,
        'Build\n\nAll green on main, see the run.\n\n• lint\n• tests\n\nShipped.');
  });

  test('session updates keep their channel, group and Snippet sender', () {
    final d = sessionNotificationDetails(
        payload: {'session': 's', 'url': _url},
        title: 'Fix login',
        body: 'Finished **ok**',
        kind: 'done');
    final a = d.android!;
    expect(a.channelId, 'snippet_updates');
    expect(a.channelName, 'Updates');
    expect(a.groupKey, 'snippet_machine_$_url');
    final style = a.styleInformation! as MessagingStyleInformation;
    expect(style.person.key, 'human:local');
    expect(style.messages!.single.person!.name, 'Snippet');
    expect(style.messages!.single.person!.key, isNot(style.person.key));
    expect(style.conversationTitle, 'Fix login');
    expect(style.messages!.single.text, 'Finished ok');
  });

  test('earlier agent messages stay incoming when a chat updates', () {
    final first = sessionNotificationDetails(
        payload: _payload('One'),
        title: 'Ana',
        body: 'One',
        kind: 'direct_message');
    final prior = first.android!.styleInformation! as MessagingStyleInformation;
    final next = sessionNotificationDetails(
        payload: _payload('Two'),
        title: 'Ana',
        body: 'Two',
        kind: 'direct_message',
        previous: prior);
    final style = next.android!.styleInformation! as MessagingStyleInformation;
    expect(style.messages!.map((m) => m.text), ['One', 'Two']);
    for (final m in style.messages!) {
      expect(m.person!.key, 'agent:ana');
    }
    expect(style.person.key, 'human:local');
  });

  test('the ten-message cap keeps the newest message', () {
    final prior = MessagingStyleInformation(
        const Person(name: 'You', key: 'human:local'),
        messages: [
          for (var i = 1; i <= 10; i++)
            Message('m$i', DateTime(2024, 1, i),
                const Person(name: 'Ana', key: 'agent:ana', bot: true))
        ]);
    final next = sessionNotificationDetails(
        payload: _payload('m11'),
        title: 'Ana',
        body: 'm11',
        kind: 'direct_message',
        previous: prior);
    final style = next.android!.styleInformation! as MessagingStyleInformation;
    expect(style.messages!, hasLength(10));
    expect(style.messages!.map((m) => m.text),
        [for (var i = 2; i <= 11; i++) 'm$i']);
  });

  group('posting', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    test('a chat keeps the id its sync clears, with a silent summary',
        () async {
      final plugin = _Plugin();
      final id = directNotificationId(_url, _thread);
      await notifySessionEvent(
          notificationId: id,
          title: 'Ana',
          body: _reply,
          payload: jsonEncode(_payload(_reply)),
          kind: 'direct_message',
          plugin: plugin);
      expect(plugin.shown, hasLength(2));
      final child = plugin.shown.first;
      expect(child.id, id);
      expect(child.title, 'Ana');
      expect(child.body,
          'Build · All green on main, see the run. · lint · tests · Shipped.');
      final summary = plugin.shown.last;
      expect(summary.body, 'Messages');
      expect(summary.d.android!.setAsGroupSummary, isTrue);
      expect(summary.d.android!.groupKey, 'snippet_messages_$_url');
      expect(summary.d.android!.channelId, 'snippet_messages');
      expect(
          summary.d.android!.groupAlertBehavior, GroupAlertBehavior.children);
    });

    test('a session event is still keyed by its session', () async {
      final plugin = _Plugin();
      await notifySessionEvent(
          notificationId: 7,
          title: 'Fix login',
          body: 'done',
          payload: jsonEncode({'session': 's1', 'url': _url}),
          kind: 'done',
          plugin: plugin);
      expect(plugin.shown.first.id, sessionNotificationId(_url, 's1'));
      expect(plugin.shown.last.body, 'Session updates');
    });
  });

  test('plain multiline markdown keeps breaks and bare URLs', () {
    expect(plainMultilineMarkdown('See https://x.test/a_b_c and *this*'),
        'See https://x.test/a_b_c and this');
    expect(plainMultilineMarkdown('1. one\n2. two\n\n\n> quoted'),
        '1. one\n2. two\n\nquoted');
    expect(
        plainOneLineMarkdown('Steps:\n- one\n- two'), 'Steps: one \u00b7 two');
    expect(
        plainMultilineMarkdown('```dart\nfinal x = 1;\n```'), 'final x = 1;');
  });

  test('the small icon ships in every density', () {
    for (final dpi in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      expect(
          File('android/app/src/main/res/drawable-$dpi/ic_stat_snippet.png')
              .existsSync(),
          isTrue,
          reason: dpi);
    }
  });
}
