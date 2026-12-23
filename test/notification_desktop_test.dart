import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide testWidgets;
import 'package:flutter_test/flutter_test.dart' as ft show testWidgets;
import 'package:snippet/desk/desk_rows.dart' show DeskCardButton;
import 'package:snippet/desk/desk_seam.dart';
import 'package:snippet/toast.dart';
import 'package:snippet/desk/reader/reader_header.dart';
import 'package:snippet/notification_banner.dart';
import 'package:snippet/notification_card.dart';
import 'package:snippet/notification_popovers.dart';
import 'package:snippet/notification_stack.dart';
import 'package:snippet/notification_sync.dart';
import 'package:snippet/session_quick_send.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show AppIcon;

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
  for (final i in [1, 2, 3, 4]) {
    foregroundNotifications.add({
      'kind': 'done',
      'title': i == 1 ? 'PR #$i merged' : 'Task $i done',
      'body': 'snippet-mobile - Sashy',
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
    find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first;

Finder _badge(Finder within, Color color) => find.descendant(
    of: within,
    matching: find.byWidgetPredicate((w) =>
        w is Container &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).color == color &&
        (w.decoration as BoxDecoration).border != null &&
        (w.decoration as BoxDecoration).shape == BoxShape.circle));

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

  testWidgets(
      'NT-01 desktop slim toasts: width, anchor, cap, quiet footer, auto-open',
      (t) async {
    _seedStack();
    await _pumpHost(t);
    await t.pumpAndSettle();

    // The newest actionable needs-you item opens with its actions.
    final open = find.byType(NotificationMessageCard);
    expect(open, findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
    expect(find.text('Needs you'), findsOneWidget);
    expect(_badge(open, AppColors.run), findsOneWidget);

    final pills = find.byType(NotificationBanner);
    expect(pills, findsNWidgets(2));
    final top = t.getRect(open);
    final pill = t.getRect(pills.first);
    expect(top.width, 360);
    expect(top.right, 1440 - 16);
    expect(top.top, ReaderHeader.height + 16);
    expect(t.getRect(find.text('Clear')).top,
        greaterThan(t.getRect(pills.last).bottom));
    expect(pill.height, 40);
    expect(pill.top, closeTo(top.bottom + 6, .01));

    final material = t.widget<Material>(find
        .descendant(of: pills.first, matching: find.byType(Material))
        .first);
    expect(material.color, AppColors.surface2);
    expect((material.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(20));
    expect(
        find.descendant(
            of: pills.first,
            matching: find.byWidgetPredicate((w) =>
                (w is AppIcon && w.color == AppColors.run) ||
                (w is Text && w.style?.color == AppColors.run))),
        findsNothing,
        reason: 'information toasts are neutral');

    for (final label in ['+2', 'Clear']) {
      expect(find.text(label), findsOneWidget);
      final text = t.widget<Text>(find.text(label));
      expect(text.style?.fontSize, 12);
      expect(text.style?.color, AppColors.fg3);
    }
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
      'a mixed stack stays under the header, newest first, at any draft height',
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
      expect(r.top, reader.top + ReaderHeader.height + 16);
      expect(r.right, reader.right - 16);
      expect(t.getRect(find.byType(NotificationMessageCard)).top,
          greaterThan(r.bottom));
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
        {'kind': 'done', 'title': 'Task $i', 'session': 's$i', 'url': 'u'});
    final pill = find.byType(NotificationPill);

    // One short banner ends above the button, so it stays as it is.
    add(1);
    await t.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.text('Done: Task 1'), findsOneWidget);

    add(2);
    add(3);
    await t.pumpAndSettle();
    expect(find.text('3 notifications'), findsOneWidget);
    expect(find.text('Done: Task 3'), findsNothing);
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
    expect(find.text('Done: Task 3'), findsOneWidget);
    await mouse.moveTo(const Offset(200, 700));
    await t.pumpAndSettle();
    expect(pill, findsOneWidget);

    // Scrolled clear, the cards come back.
    scroll.jumpTo(600);
    await t.pumpAndSettle();
    expect(pill, findsNothing);
    expect(find.text('Done: Task 3'), findsOneWidget);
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

  testWidgets(
      'NT-01 desktop lifetimes: information 6s, needs-you folds after 30s',
      (t) async {
    foregroundNotifications
        .add({'kind': 'done', 'title': 'Info', 'session': 'a', 'url': 'u'});
    foregroundNotifications.add({
      'kind': 'waiting',
      'title': 'Ask',
      'session': 'b',
      'url': 'u',
      'attention': {'type': 'approval', 'text': 'Approve'},
    });
    await _pumpHost(t);
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Done: Info'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    expect(find.text('Done: Info'), findsNothing);
    expect(find.text('Ask'), findsOneWidget);
    await t.pump(const Duration(seconds: 24));
    await t.pumpAndSettle();
    expect(find.text('Ask'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('NT-02 desktop approval card geometry and quick approve',
      (t) async {
    final sent = <QuickAction>[];
    final payload = <String, dynamic>{
      'kind': 'waiting',
      'title': 'Lead',
      'body': 'Approve merge of canvas-app-final? Checks are green.',
      'session': 's',
      'url': 'u',
      'attention': {'type': 'approval', 'text': 'Approve merge'},
    };
    await _pumpCard(t, payload, send: (_, action) {
      sent.add(action);
      return Completer<bool>().future;
    });

    final card = find.byType(NotificationMessageCard);
    final material = t.widget<Material>(
        find.descendant(of: card, matching: find.byType(Material)).first);
    expect(material.color, AppColors.surface2);
    expect((material.shape as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(12));
    expect(find.text('Needs you'), findsOneWidget);
    expect(find.byKey(const ValueKey('reply-field')), findsNothing);

    for (final label in ['Open', 'Approve', 'Deny']) {
      expect(t.getSize(_btn(label)).height, 26);
      final text = t.widget<Text>(find.text(label));
      expect(text.style?.fontSize, 12);
      expect(text.style?.fontWeight, FontWeight.w500);
    }
    Color fill(String label) => t
        .widget<Material>(find
            .ancestor(of: find.text(label), matching: find.byType(Material))
            .first)
        .color!;
    expect(fill('Approve'), AppColors.fg1);
    expect(fill('Deny'), AppColors.surface3);
    expect(fill('Open'), Colors.transparent);
    // Approve and Deny lead; Open trails on the right.
    expect(t.getRect(_btn('Deny')).left,
        greaterThan(t.getRect(_btn('Approve')).right));
    expect(
        t.getRect(_btn('Open')).right, closeTo(t.getRect(card).right - 10, 1));

    await t.tap(find.text('Approve'));
    await t.pump();
    expect(sent.single, isA<QuickApprove>());
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a toast offers Approve only beside the whole command',
      (t) async {
    Future<void> pump(String body, String command) =>
        _pumpCard(t, <String, dynamic>{
          'kind': 'waiting',
          'title': 'Lead',
          'body': body,
          'session': 's',
          'url': 'u',
          'attention': {
            'type': 'approval',
            'tool': 'bash',
            'text': command,
            'command': command,
          },
        });
    final long = 'git push origin ${'feature/' * 60}main --force';
    for (final (body, command, whole) in [
      ('Run a command: ls -la', 'ls -la', true),
      ('Run a command: $long', long, false),
      ('Publish the branch', 'git push --force', false),
      ('Run a command: git push…', 'git push…', false),
    ]) {
      await pump(body, command);
      expect(find.text('Approve'), whole ? findsOneWidget : findsNothing,
          reason: body);
      expect(find.text('Review'), whole ? findsNothing : findsOneWidget,
          reason: body);
      expect(find.text('Deny'), findsOneWidget);
    }
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('NT-02 desktop reply card sends quick reply', (t) async {
    final sent = <QuickAction>[];
    await _pumpCard(t, <String, dynamic>{
      'kind': 'message',
      'title': 'Sashy',
      'body': 'Can you look at the notification stack?',
      'session': 's',
      'url': 'u',
    }, send: (_, action) {
      sent.add(action);
      return Completer<bool>().future;
    });
    expect(find.text('Approve'), findsNothing);
    expect(find.byKey(const ValueKey('reply-field')), findsOneWidget);
    expect(find.byTooltip('Send'), findsNothing);
    await t.enterText(find.byType(TextField), 'yes, checking now');
    await t.pump();
    expect(find.byTooltip('Send'), findsOneWidget);
    expect(t.getSize(find.byTooltip('Send')).height, 26);
    await t.tap(find.byTooltip('Send'));
    await t.pump();
    final reply = sent.single as QuickReply;
    expect(reply.text, 'yes, checking now');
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
      expect(t.getSize(_btn(label)).height, 26);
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
