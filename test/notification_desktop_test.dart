import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:snippet/desk/approval_card.dart' show DeskNeedsButton;
import 'package:snippet/desk/desk_button.dart';
import 'package:snippet/desk/desk_rows.dart' show DeskCardButton;
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/desk/desk_toast.dart';
import 'package:snippet/toast.dart';
import 'package:snippet/desk/reader/reader_header.dart';
import 'package:snippet/notification_banner.dart';
import 'package:snippet/notification_card.dart';
import 'package:snippet/notification_popovers.dart';
import 'package:snippet/notification_stack.dart';
import 'package:snippet/notification_sync.dart';
import 'package:snippet/session_quick_send.dart';
import 'package:snippet/theme.dart';

void testWidgets(String name, Future<void> Function(WidgetTester) body) =>
    ft.testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

Future<void> _pumpHost(WidgetTester t,
    {Size size = const Size(1440, 900)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: const NotificationPopovers(child: Scaffold(body: SizedBox.expand())),
  ));
  await t.pump();
}

void _seedStack() {
  foregroundNotifications.drain();
  foregroundNotifications.add({
    'kind': 'done',
    'title': 'Finished work',
    'session': 's0',
    'url': 'u',
  });
  for (final i in [1, 2, 3, 4]) {
    foregroundNotifications.add({
      'kind': 'error',
      'title': 'Agent $i | Task $i',
      'body': "couldn't reach the server",
      'session': 's$i',
      'url': 'u',
    });
  }
  foregroundNotifications.add({
    'kind': 'waiting',
    'title': 'Lead',
    'body': 'Approve merge of canvas-app-final?',
    'session': 'sw',
    'url': 'u',
    'attention': {'type': 'approval', 'text': 'Approve merge'},
  });
}

Finder _btn(String label) =>
    find.ancestor(of: find.text(label), matching: find.byType(DeskButton));

Finder _toast(String text) => find.ancestor(
    of: find.textContaining(text), matching: find.byType(DeskToast));

Future<void> _pumpCard(WidgetTester t, Map<String, dynamic> payload,
    {Future<bool> Function(Map<String, dynamic>, QuickAction)? send}) async {
  t.view.physicalSize = const Size(1440, 900);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.only(top: 44, right: 24),
          child: SizedBox(
            width: 360,
            child: NotificationMessageCard(
              payload: payload,
              onOpen: () {},
              onDismiss: () {},
              onHold: (_) {},
              onSent: () {},
              send: send ?? (_, __) async => true,
            ),
          ),
        ),
      ),
    ),
  ));
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  setUp(() {
    foregroundNotifications.drain();
  });
  tearDown(() {
    foregroundNotifications.drain();
  });

  test('information titles carry done and failed in words', () {
    expect(
        informationTitle({'kind': 'done', 'title': 'Deploy'}), 'Done: Deploy');
    expect(
        informationTitle({'kind': 'done', 'title': 'PR merged'}), 'PR merged');
    expect(informationTitle({'kind': 'error', 'title': 'Deploy'}),
        'Failed: Deploy');
  });

  testWidgets('requests come first, then the newest, three at most',
      (t) async {
    _seedStack();
    // Newer than the request, and still under it.
    foregroundNotifications.add({
      'kind': 'message',
      'title': 'Sashy',
      'body': 'Search finds renamed settings',
      'session': 'm',
      'url': 'u',
    });
    await _pumpHost(t);
    await t.pumpAndSettle();

    final toasts = find.byType(DeskToast);
    expect(toasts, findsNWidgets(3));
    final top = t.getRect(toasts.first);
    expect(find.descendant(of: toasts.first, matching: find.text('Approve')),
        findsOneWidget);
    expect(top.width, 360);
    expect(top.right, 1440 - 16);
    expect(top.top, ReaderHeader.height + 16);
    expect(t.getRect(toasts.at(1)).top, closeTo(top.bottom + 6, .01));
    expect(find.descendant(of: toasts.at(1), matching: find.text('Sashy')),
        findsOneWidget);
    expect(find.text('Failed'), findsOneWidget);
    expect(find.text("Task 4: couldn't reach the server"), findsOneWidget);
    expect(find.textContaining('Finished work'), findsNothing,
        reason: 'finished work only marks the list');
    expect(find.text('Show all 6'), findsOneWidget);
    await t.tap(find.text('Clear'));
    await t.pumpAndSettle();
    expect(toasts, findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('messages of one chat share a toast with the newest text',
      (t) async {
    await _pumpHost(t);
    for (final body in ['First', 'Second', 'Third']) {
      foregroundNotifications.add({
        'kind': 'message',
        'title': 'Sashy',
        'body': body,
        'session': 'm',
        'url': 'u',
      });
      await t.pumpAndSettle();
    }
    expect(find.byType(DeskToast), findsOneWidget);
    expect(find.text('3 updates'), findsOneWidget);
    expect(find.text('Third'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('nothing leaves or arrives while the pointer is inside',
      (t) async {
    void ask(String session) => foregroundNotifications.add({
          'kind': 'waiting',
          'title': session,
          'session': session,
          'url': 'u',
          'notification_id': 'n-$session',
          'attention': {'type': 'approval', 'text': 'make $session'},
        });
    await _pumpHost(t);
    ask('one');
    await t.pumpAndSettle();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(find.text('make one')));
    addTearDown(mouse.removePointer);
    await t.pumpAndSettle();
    expect(find.bySemanticsLabel('Close'), findsOneWidget);
    await t.pump(const Duration(seconds: 40));
    ask('two');
    await t.pumpAndSettle();
    expect(find.text('make one'), findsOneWidget);
    expect(find.text('make two'), findsNothing);

    // Answered in another place: it says so, with nothing left to press.
    foregroundNotifications.revoke({'n-one'});
    await t.pumpAndSettle();
    expect(find.text('Already answered'), findsOneWidget);
    expect(find.text('make two'), findsNothing);
    expect(find.text('Approve').hitTestable(), findsNothing);

    await mouse.moveTo(const Offset(200, 700));
    await t.pumpAndSettle();
    expect(find.text('make two'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.text('Already answered'), findsNothing);
    expect(find.text('make two'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('F6 goes to the toasts, Esc closes one and goes back',
      (t) async {
    final field = FocusNode();
    addTearDown(field.dispose);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: NotificationPopovers(
            child: Scaffold(body: TextField(focusNode: field)))));
    field.requestFocus();
    await t.pump();
    foregroundNotifications.add({
      'kind': 'waiting',
      'title': 'Ask',
      'session': 'b',
      'url': 'u',
      'attention': {'type': 'approval', 'text': 'make it'},
    });
    await t.pumpAndSettle();
    expect(field.hasFocus, isTrue, reason: 'a toast never takes the keyboard');
    await t.sendKeyEvent(LogicalKeyboardKey.f6);
    await t.pumpAndSettle();
    expect(field.hasFocus, isFalse);
    expect(
        FocusManager.instance.primaryFocus!.context!
            .findAncestorWidgetOfExactType<DeskToast>(),
        isNotNull);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.byType(DeskToast), findsNothing);
    expect(field.hasFocus, isTrue);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'a mixed stack stays under the header at any draft height',
      (t) async {
    t.view.physicalSize = const Size(880, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(resetToastsForTest);
    foregroundNotifications.drain();
    const reader = Rect.fromLTRB(440, 8, 872, 592);
    final stage = DeskSeam.instance.stage;
    stage.value = (reader: reader, listShown: true, toolOpen: true);
    addTearDown(() => stage.value = null);
    final height = ValueNotifier<double>(78);
    await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: NotificationPopovers(
            child: Scaffold(
                body: Stack(children: [
          Positioned(
              right: 32,
              bottom: 8,
              width: 360,
              child: SizedBox(
                  key: const ValueKey('draft'),
                  child: ValueListenableBuilder<double>(
                      valueListenable: height,
                      builder: (_, h, __) => SizedBox(height: h)))),
        ])))));
    _seedStack();
    await t.pumpAndSettle();
    toast(t.element(find.byKey(const ValueKey('draft'))), 'Copied');
    await t.pumpAndSettle();
    for (final h in [78.0, 190.0]) {
      height.value = h;
      await t.pumpAndSettle();
      final r = t.getRect(find.byKey(const Key('toastCard-Copied')));
      final ask = t.getRect(_toast('Approve merge'));
      expect(ask.top, reader.top + ReaderHeader.height + 16);
      expect(r.right, reader.right - 16);
      expect(r.top, greaterThan(ask.bottom));
      final stack = t.getRect(find.byKey(const ValueKey('desk-transients')));
      expect(stack.height, lessThanOrEqualTo(reader.height * .45));
      expect(stack.left, greaterThanOrEqualTo(reader.left + 16));
    }
    await t.pumpWidget(const SizedBox());
    height.dispose();
  });

  testWidgets('the stack folds to one pill rather than cover a page button',
      (t) async {
    t.view.physicalSize = const Size(1440, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var approved = 0;
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    foregroundNotifications.drain();
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: NotificationPopovers(
        child: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: SizedBox(
              height: 3000,
              child: Stack(children: [
                Positioned(
                    right: 60,
                    top: 170,
                    child: DeskCardButton('Approve page',
                        onTap: () => approved++)),
              ]),
            ),
          ),
        ),
      ),
    ));
    void add(int i) => foregroundNotifications.add(
        {'kind': 'error', 'title': 'Task $i', 'session': 's$i', 'url': 'u'});
    final pill = find.byType(NotificationPill);

    // One short banner ends above the button, so it stays as it is.
    add(1);
    await t.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.text('Task 1'), findsOneWidget);

    add(2);
    add(3);
    await t.pumpAndSettle();
    expect(find.text('3 notifications'), findsOneWidget);
    expect(find.text('Task 3'), findsNothing);
    expect(t.getRect(pill).right, 1440 - 16);
    await t.tap(find.text('Approve page'));
    expect(approved, 1);

    // Opened by hand it stays open until the pointer leaves.
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: t.getCenter(pill));
    addTearDown(mouse.removePointer);
    await t.pump();
    await t.tap(pill);
    await t.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.text('Task 3'), findsOneWidget);
    await mouse.moveTo(const Offset(200, 700));
    await t.pumpAndSettle();
    expect(pill, findsOneWidget);

    // Scrolled clear, the cards come back.
    scroll.jumpTo(600);
    await t.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.text('Task 3'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an ask pops up only while the inbox list is out of sight',
      (t) async {
    const reader = Rect.fromLTRB(500, 8, 1432, 892);
    final stage = DeskSeam.instance.stage;
    addTearDown(() => stage.value = null);
    foregroundNotifications.drain();
    void ask() => foregroundNotifications.add({
          'kind': 'waiting',
          'title': 'Ask',
          'session': 'b',
          'url': 'u',
          'attention': {'type': 'approval', 'text': 'Approve'},
        });
    stage.value = (reader: reader, listShown: true, toolOpen: false);
    await _pumpHost(t);
    ask();
    await t.pumpAndSettle();
    expect(find.text('Ask'), findsNothing);

    for (final hidden in <DeskStage>[
      (reader: reader, listShown: false, toolOpen: false),
      (reader: reader, listShown: true, toolOpen: true),
    ]) {
      stage.value = hidden;
      ask();
      await t.pumpAndSettle();
      final card = t.getRect(find.byType(NotificationMessageCard));
      expect(card.right, reader.right - 16);
      expect(card.top, greaterThan(reader.top + ReaderHeader.height));
      expect(card.bottom, lessThan(reader.bottom));

      stage.value = (reader: reader, listShown: true, toolOpen: false);
      await t.pumpAndSettle();
      expect(find.text('Ask'), findsNothing);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an update leaves after 6 s, an ask after 30 s, a failure stays',
      (t) async {
    foregroundNotifications
        .add({'kind': 'message', 'title': 'Info', 'session': 'a', 'url': 'u'});
    foregroundNotifications
        .add({'kind': 'error', 'title': 'Broken', 'session': 'c', 'url': 'u'});
    foregroundNotifications.add({
      'kind': 'waiting',
      'title': 'Ask',
      'session': 'b',
      'url': 'u',
      'attention': {'type': 'approval', 'text': 'Approve'},
    });
    await _pumpHost(t);
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Info'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(find.text('Info'), findsNothing);
    expect(find.text('Ask'), findsOneWidget);
    await t.pump(const Duration(seconds: 24));
    await t.pumpAndSettle();
    expect(find.text('Ask'), findsNothing);
    await t.pump(const Duration(minutes: 5));
    expect(find.text('Broken'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('an answer from a toast shows sending, then Retry if it is lost',
      (t) async {
    final sent = <QuickAction>[];
    var reply = Completer<bool>();
    await _pumpCard(t, <String, dynamic>{
      'kind': 'waiting',
      'title': 'Lead',
      'session': 's',
      'url': 'u',
      'attention': {'type': 'approval', 'text': 'make deploy'},
    }, send: (_, action) {
      sent.add(action);
      return reply.future;
    });
    expect(find.text('Needs your approval'), findsOneWidget);
    Finder needs(String label) => find.ancestor(
        of: find.text(label), matching: find.byType(DeskNeedsButton));
    expect(t.getSize(needs('Deny')).height, 32);
    expect(
        t.getRect(needs('Approve')).left, t.getRect(needs('Deny')).right + 8);

    await t.tap(find.text('Approve'));
    await t.pump();
    expect(sent.single, isA<QuickApprove>());
    for (final label in ['Deny', 'Approve']) {
      expect(
          t
              .widget<DeskNeedsButton>(find.ancestor(
                  of: find.text(label),
                  matching: find.byType(DeskNeedsButton)))
              .onTap,
          isNull);
    }
    reply.complete(false);
    await t.pump();
    expect(find.text("Couldn't send your approval"), findsOneWidget);
    reply = Completer<bool>();
    await t.tap(find.text('Retry'));
    await t.pump();
    expect(sent, hasLength(2));
    expect(sent.last, isA<QuickApprove>());
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a toast offers Approve only beside the whole command',
      (t) async {
    final long = 'git push origin ${'feature/' * 60}main --force';
    for (final (text, command, whole) in [
      ('ls -la', 'ls -la', true),
      ('git push', 'git push --force', true),
      (long, long, false),
      ('git push…', 'git push…', false),
      ('uses vault secret(s) [TOKEN] — gh pr list', 'gh pr list', false),
    ]) {
      await _pumpCard(t, <String, dynamic>{
        'kind': 'waiting',
        'title': 'Lead',
        'body': 'Publish the branch',
        'session': 's',
        'url': 'u',
        'attention': {
          'type': 'approval',
          'tool': 'bash',
          'text': text,
          'command': command,
        },
      });
      expect(find.text(command), findsOneWidget);
      expect(find.text('Approve'), whole ? findsOneWidget : findsNothing,
          reason: text);
      expect(find.text('Review'), whole ? findsNothing : findsOneWidget,
          reason: text);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('NT-02 desktop question choices use compact quick actions',
      (t) async {
    final sent = <QuickAction>[];
    await _pumpCard(t, <String, dynamic>{
      'kind': 'waiting',
      'title': 'Lead',
      'body': 'Which branch?',
      'session': 's',
      'url': 'u',
      'attention': {
        'type': 'question',
        'text': 'Which branch?',
        'choices': [
          {'label': 'main'},
          {'label': 'release'}
        ],
      },
    }, send: (_, action) {
      sent.add(action);
      return Completer<bool>().future;
    });
    for (final label in ['main', 'release']) {
      expect(t.getSize(_btn(label)).height, 32);
    }
    await t.tap(find.text('main'));
    await t.pump();
    expect(sent.single, isA<QuickAnswer>());
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('NT-02 bare waiting payload opens only when ask data is missing',
      (t) async {
    await _pumpCard(t, <String, dynamic>{
      'kind': 'waiting',
      'title': 'Lead',
      'body': 'Input needed',
      'session': 's',
      'url': 'u',
    });
    expect(
        cardActionFor({
          'kind': 'waiting',
          'session': 's',
        }),
        CardAction.none);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Approve'), findsNothing);
    expect(find.text('Reply'), findsNothing);
    expect(find.byKey(const ValueKey('reply-field')), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
}
