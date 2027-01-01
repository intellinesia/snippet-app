import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/fold_card.dart';
import 'package:snippet/chat/message_items.dart';
import 'package:snippet/desktop_pick.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/lead/lead_state.dart';
import 'package:snippet/screens/session_coordination_cards.dart';
import 'package:snippet/platform.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

import 'package:snippet/screens/tasks/task_detail_screen.dart';

import 'task_checklist_test.dart' show ChecklistDaemon;
import 'support/uploads.dart';
import 'package:snippet/chat/pdf_files.dart';
import 'package:snippet/desk/reader/preview_media.dart'
    show pdfFirstPage, resetPdfPages;

const _marker = '[attached file — Q4 report.pdf; read it at this exact path: '
    '/tmp/uploads/0a1b.pdf]';

class _MemoryFile extends PickedLocalFile {
  _MemoryFile({super.name = 'Q4 report.pdf'}) : super(path: '/local/file');
  @override
  Future<Uint8List> readAsBytes() async => Uint8List.fromList(name.codeUnits);
}

class _RoomDaemon extends ChecklistDaemon {
  final posts = <(String, List<MessageAttachment>)>[];
  var failNext = false;
  var attempts = 0;
  final keys = <String?>[];
  final sentTo = <List<String>>[];
  Completer<void>? beforePost;
  final uploads = <String>[];
  @override
  Future<MessageUpload> uploadMessageFile(List<int> bytes,
      {String? name, void Function(double sent)? onProgress}) async {
    uploads.add(name ?? 'unnamed');
    return uploadedAt(uploads.length == 1
        ? '/tmp/uploads/0a1b.pdf'
        : '/tmp/uploads/upload-${uploads.length}.pdf');
  }
  @override
  Future<CoordinationEvent> postCoordinationMessage(String threadId,
      {required String actorKind,
      required String actorId,
      required String body,
      String? idempotencyKey,
      List<String> to = const [],
      List<MessageAttachment> attachments = const []}) async {
    attempts++;
    keys.add(idempotencyKey);
    sentTo.add(to);
    await beforePost?.future;
    if (failNext) {
      failNext = false;
      throw Exception('offline');
    }
    posts.add((body, attachments));
    return CoordinationEvent.fromJson({
      'event_id': 'e${posts.length}',
      'thread_id': threadId,
      'sequence': posts.length,
      'event_type': 'coordination_message.posted',
      'actor_kind': actorKind,
      'actor_id': actorId,
      'payload': {
        'body': body,
        'attachments': [for (final a in attachments) a.toJson()],
      },
    });
  }
}

Future<void> _pump(WidgetTester t, Widget child, TargetPlatform plat) async {
  SharedPreferences.setMockInitialValues({});
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(900, 600);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  ));
  await t.pump();
}

Future<void> _openCard(WidgetTester t) async {
  if (!kMobile) return;
  await t.tap(find.byType(FoldCard));
  await t.pumpAndSettle();
}

// The platform override must be cleared before the binding checks it.
void _on(String name, TargetPlatform plat,
        Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      debugDefaultTargetPlatformOverride = plat;
      try {
        await body(t);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

void main() {
  // No PDF engine runs in these tests: a PDF keeps its icon tile with its
  // name, as one that can't be opened does.
  setUp(() {
    resetPdfPages();
    pdfFirstPage = (_, __) async => null;
  });

  final client = DaemonClient('https://daemon.invalid', 'test');

  for (final plat in [TargetPlatform.android, TargetPlatform.macOS]) {
    _on(
        'a relayed message shows its attachment, not the marker '
        '(${plat.name})',
        plat, (t) async {
      await _pump(
          t,
          DirectMessageCard(
              client: client,
              message: const DirectMessage(
                  threadId: 't1',
                  fromId: 'acra',
                  fromKind: 'agent',
                  body: 'Numbers attached.\n\n$_marker')),
          plat);
      expect(find.text('Numbers attached.'), findsOneWidget);
      await _openCard(t);
      expect(find.text('Q4 report.pdf'), findsOneWidget);
      expect(find.text('Numbers attached.'), findsOneWidget);
      expect(find.textContaining('attached file'), findsNothing);
    });

    _on('an agent-to-agent card shows its attachment (${plat.name})', plat,
        (t) async {
      await _pump(
          t,
          AgentMessageCard(
              client: client, agentId: 'acra', outbound: false, body: _marker),
          plat);
      await _openCard(t);
      expect(find.text('Q4 report.pdf'), findsOneWidget);
      expect(find.textContaining('attached file'), findsNothing);
    });
  }

  for (final plat in [TargetPlatform.android, TargetPlatform.macOS]) {
    _on(
        'a group message relayed into a session shows its attachment '
        '(${plat.name})',
        plat, (t) async {
      await _pump(
          t,
          GroupMessageCard(
              client: client,
              message: const GroupMessage(
                  threadId: 'group:g1',
                  title: 'Release',
                  fromId: 'acra',
                  fromKind: 'agent',
                  body: 'For the release.\n\n$_marker')),
          plat);
      await _openCard(t);
      expect(find.text('Q4 report.pdf'), findsOneWidget);
      expect(find.text('For the release.'), findsOneWidget);
      expect(find.textContaining('attached file'), findsNothing);
    });
  }

  _on('a relayed message without attachments is unchanged',
      TargetPlatform.android, (t) async {
    await _pump(
        t,
        DirectMessageCard(
            client: client,
            message: const DirectMessage(
                threadId: 't1',
                fromId: 'acra',
                fromKind: 'agent',
                body: 'The build is green.')),
        TargetPlatform.android);
    expect(find.text('The build is green.'), findsOneWidget);
  });

  _on('the task room composer sends picked files as attachments',
      TargetPlatform.linux, (t) async {
    final c = _RoomDaemon();
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1100, 750);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
          body: TaskDetailScreen(
          client: c,
          taskId: 't1',
          pane: true,
          pickFiles: () async => [
            _MemoryFile(),
            _MemoryFile(name: 'appendix.pdf'),
          ])),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byTooltip('Add'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Attach files'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Q4 report.pdf'), findsWidgets);
    expect(find.text('appendix.pdf'), findsWidgets);
    await t.enterText(
        find.byType(TextField), 'see this');
    await t.tap(
        find.byWidgetPredicate((w) => w is AppIcon && w.name == 'arrow-up'));
    await t.pump();
    await t.pump();
    expect(c.uploads, ['Q4 report.pdf', 'appendix.pdf']);
    expect(c.posts, hasLength(1));
    final (body, files) = c.posts.single;
    expect(body, 'see this');
    expect(files.map((a) => a.toSend()), [
      for (final (id, title) in [
        ('0a1b', 'Q4 report.pdf'),
        ('upload-2', 'appendix.pdf')
      ])
        allOf(containsPair('ref', 'upload:$id.pdf'),
            containsPair('title', title), containsPair('attach', true)),
    ]);
    // The room shows the sent PDFs by their first page, known by their
    // original names.
    expect(
        t
            .widget<MessagePdfStack>(find.byType(MessagePdfStack))
            .items
            .map((i) => i.caption),
        ['Q4 report.pdf', 'appendix.pdf']);
    expect(find.textContaining('attached file'), findsNothing);
    await t.pump(const Duration(seconds: 5));
  });

  _on('a pending task send leaves one draft intact through failure',
      TargetPlatform.linux, (t) async {
    final gate = Completer<void>();
    final c = _RoomDaemon()
      ..failNext = true
      ..beforePost = gate;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1100, 750);
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
          body: TaskDetailScreen(
          client: c,
          taskId: 't1',
          pane: true,
          pickFiles: () async => [_MemoryFile()])),
    ));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byTooltip('Add'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Attach files'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    await t.enterText(
        find.byType(TextField), 'see this');
    final send =
        find.byWidgetPredicate((w) => w is AppIcon && w.name == 'arrow-up');
    await t.tap(send);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(c.attempts, 1);
    expect(find.text('see this'), findsOneWidget);
    expect(find.text('Q4 report.pdf'), findsOneWidget);
    gate.complete();
    await t.pump();
    await t.pump();
    expect(c.posts, isEmpty);
    expect(find.text('see this'), findsOneWidget);
    expect(find.text('Q4 report.pdf'), findsOneWidget);
    await t.tap(send);
    await t.pump();
    await t.pump();
    expect(c.posts.single.$2.single.path, '/tmp/uploads/0a1b.pdf');
    await t.pump(const Duration(seconds: 5));
  });

  _on('an unanswered task note keeps its key and reader after a restart',
      TargetPlatform.linux, (t) async {
    final c = _RoomDaemon()..failNext = true;
    SharedPreferences.setMockInitialValues({});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1100, 750);
    addTearDown(t.view.reset);
    Future<void> open() async {
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
            body: TaskDetailScreen(client: c, taskId: 't1', pane: true)),
      ));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
    }

    final send =
        find.byWidgetPredicate((w) => w is AppIcon && w.name == 'arrow-up');
    await open();
    await t.tap(find.byTooltip('Add'));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Attach files'), findsOneWidget);
    expect(find.text('Write a note'), findsNothing);
    await t.tap(find.text('Lead').last);
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    await t.enterText(find.byType(TextField), 'only for Lead');
    await t.pump();
    await t.tap(send);
    await t.pump();
    await t.pump();
    expect(c.posts, isEmpty);

    await t.pumpWidget(const SizedBox.shrink());
    await t.pump(const Duration(seconds: 5));
    await open();
    expect(find.text('only for Lead'), findsOneWidget);
    await t.tap(send);
    await t.pump();
    await t.pump();
    expect(c.posts, hasLength(1));
    expect(c.sentTo, [
      ['lead'],
      ['lead']
    ]);
    expect(c.keys.first, isNotNull);
    expect(c.keys.toSet(), hasLength(1));
    await t.pump(const Duration(seconds: 5));
  });
}
