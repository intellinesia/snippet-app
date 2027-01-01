import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/agent_messaging.dart';
import 'package:snippet/screens/group_messaging.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/desk/reader/preview_media.dart'
    show pdfFirstPage, resetPdfPages, resetLocalPdfPages;
import 'package:snippet/composer/desktop_composer.dart' show DeskComposerCard;

import 'support/edge_audit.dart';

// Every row of a chat with one agent and of a group, measured against the
// message box's edges on desktop at three widths and on the phone at two
// sizes and with large text: nothing starts left of the box or ends right
// of it, and an icon sits on its words' centre line. Only the named
// exceptions may.

CoordinationEvent _ev(String id, int seq, String kind, Map<String, dynamic> p,
        {String actor = 'snippet', String thread = 'thread', int min = 0}) =>
    CoordinationEvent.fromJson({
      'event_id': id,
      'thread_id': thread,
      'sequence': seq,
      'actor_kind': kind,
      'actor_id': kind == 'human' ? 'local' : actor,
      'idempotency_key': 'k-$id',
      'created_at':
          DateTime(2026, 12, 31, 13, 10 + min, seq).toIso8601String(),
      'payload': p,
    });

List<CoordinationEvent> _events(String thread) => [
      _ev('m1', 1, 'human', {'body': 'Where are we on approval routing?'},
          thread: thread),
      _ev('m2', 2, 'agent', {'body': 'Checking the PR-only path now.'},
          thread: thread, min: 1),
      _ev('s1', 3, 'agent', {'body': 'Duke joined the chat', 'kind': 'system'},
          thread: thread, min: 2),
      _ev('s2', 4, 'agent', {'body': 'Acra restarted and is back', 'kind': 'system'},
          thread: thread, min: 2),
      _ev('s3', 5, 'agent', {'body': 'Acra passed the turn to Duke', 'kind': 'handoff'},
          thread: thread, min: 3),
      _ev('m3', 6, 'agent', {'body': 'The PR-only path works for every repo but one.'},
          thread: thread, min: 4),
      _ev('s4', 7, 'agent', {'body': 'Duke left the chat', 'kind': 'system'},
          thread: thread, min: 5),
      _ev('m4', 8, 'human', {'body': 'Which one?'}, thread: thread, min: 6),
      _ev('m5', 9, 'agent', {'body': 'The service repo. I need to push the fix branch.'}, thread: thread, min: 7),
      // PDFs sent with a message: one of the user's, two of an agent's.
      _ev('f1', 11, 'human', {'body': 'Here is the spec.', 'attachments': [_pdf('Spec.pdf')]},
          thread: thread, min: 6),
      _ev('f2', 12, 'agent', {'body': 'Both reports.', 'attachments': [_pdf('One.pdf'), _pdf('Two.pdf')]},
          thread: thread, min: 7),
      _ev('a1', 13, 'agent', {'body': '', 'approval': {'session': 's1', 'approval_id': 'ap1', 'tool': 'bash', 'command': 'git push origin fix/approval-routing', 'summary': 'Push the branch'}}, thread: thread, min: 7),
    ];

Map<String, Object> _pdf(String name) =>
    {'path': '/tmp/up/${name.toLowerCase()}', 'name': name, 'kind': 'file'};

class _Client extends DaemonClient {
  _Client(this.direct, this.group) : super('https://daemon.invalid', 't');
  final List<CoordinationEvent> direct;
  final List<CoordinationEvent> group;
  final _hub = DeviceEventHub.local();
  @override
  DeviceEventHub get deviceEvents => _hub;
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
      DirectThreadPage(events: direct);
  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      group;
  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({'id': 'snippet', 'display_name': 'Acra'}),
        CoordinationAgent.fromJson({'id': 'duke', 'display_name': 'Duke'}),
      ];
  @override
  Future<List<InboxEntry>> agentInbox(String agentId,
          {String? contains, String? kind, int? before, int limit = 50}) async =>
      const [];
  @override
  Future<void> markAgentThreadRead(
      {required String peerId,
      String actorKind = 'human',
      String actorId = 'local'}) async {}
}

GroupSummary get _group => GroupSummary.fromJson({
      'id': 'group:g1',
      'title': 'Approvals',
      'members': [
        {'kind': 'human', 'id': 'local'},
        {'kind': 'agent', 'id': 'snippet'},
        {'kind': 'agent', 'id': 'duke'},
      ],
      'lead': 'snippet',
      'created_at': '2026-12-01T00:00:00Z',
    });


/// What may sit outside the box's edges in a chat, and why.
final _exempt = [
  EdgeExemption('the day and other centred dividers run across the page',
      (e) => e.widget is RichText &&
          const {'Today', 'Yesterday'}.contains((e.widget as RichText).text.toPlainText())),
];

Rect _box(WidgetTester t) {
  final desk = find.byType(DeskComposerCard);
  if (desk.evaluate().isNotEmpty) return t.getRect(desk.first);
  // The phone's box: the field's rounded card around the placeholder.
  final hint = find.textContaining('Message ', findRichText: true).last;
  final card = find.ancestor(of: hint, matching: find.byType(DecoratedBox));
  return t.getRect(card.last);
}

void main() {
  SharedPreferences.setMockInitialValues({});
  late ui.Image page;
  setUpAll(() async {
    final r = ui.PictureRecorder();
    Canvas(r).drawRect(const Rect.fromLTWH(0, 0, 60, 84),
        Paint()..color = const Color(0xFFFFFFFF));
    page = await r.endRecording().toImage(60, 84);
  });
  setUp(() {
    resetPdfPages();
    resetLocalPdfPages();
    pdfFirstPage = (uri, _) async => page;
  });
  for (final (desk, size, scale) in const [
    (true, Size(900, 800), 1.0),
    (true, Size(1280, 860), 1.0),
    (true, Size(1800, 1000), 1.0),
    (false, Size(360, 740), 1.0),
    (false, Size(430, 932), 1.0),
    (false, Size(390, 844), 1.6),
  ]) {
    final tag = '${desk ? 'desktop' : 'phone'} ${size.width.round()}'
        '${scale == 1 ? '' : ', text x$scale'}';
    for (final page in ['chat with one agent', 'group']) {
      testWidgets('$page rows sit on the box edges, $tag', (t) async {
        debugDefaultTargetPlatformOverride =
            desk ? TargetPlatform.macOS : TargetPlatform.iOS;
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = size;
        addTearDown(t.view.reset);
        final c = _Client(_events('thread'), _events('group:g1'));
        final screen = page == 'group'
            ? GroupThreadScreen(client: c, group: _group)
            : AgentThreadScreen(client: c, agentId: 'snippet', agentName: 'Acra');
        await t.pumpWidget(MaterialApp(
            theme: buildAppTheme(),
            home: Builder(
                builder: (ctx) => MediaQuery(
                    data: MediaQuery.of(ctx)
                        .copyWith(textScaler: TextScaler.linear(scale)),
                    child: screen))));
        for (var i = 0; i < 12; i++) {
          await t.pump(const Duration(milliseconds: 100));
        }
        for (var i = 0; i < 4; i++) {
          await t.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 200)));
          await t.pump(const Duration(milliseconds: 100));
        }
        expect(t.takeException(), isNull);
        final box = _box(t);
        final list = find.byType(Scrollable).first;
        final issues = edgeAudit(t,
            within: list, left: box.left, right: box.right, exempt: _exempt);
        expect(issues, isEmpty, reason: issues.join('\n'));
        // The PDFs' first pages, a picture each, inside the box's edges too.
        final pages = find.byKey(const ValueKey('pdf-first-page'));
        expect(pages, findsWidgets);
        for (final e in pages.evaluate()) {
          final r = t.getRect(find.byElementPredicate((x) => x == e));
          expect(r.left, greaterThanOrEqualTo(box.left - .5), reason: 'a PDF page starts left of the box: $r');
          expect(r.right, lessThanOrEqualTo(box.right + .5), reason: 'a PDF page ends right of the box: $r');
        }
        await t.pumpWidget(const SizedBox());
        debugDefaultTargetPlatformOverride = null;
      });
    }
  }
}
