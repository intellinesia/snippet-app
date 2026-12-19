import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/chat_style.dart' show ChatBubble;
import 'package:snippet/media_views.dart' show VoiceNote;
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/open_threads/open_thread.dart';
import 'package:snippet/screens/agent_messaging.dart' show AgentThreadScreen;
import 'package:snippet/screens/agent_records.dart' show AgentActions;
import 'package:snippet/screens/group_messaging.dart' show GroupThreadScreen;
import 'package:snippet/swr.dart' show DeviceEventHub;
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

class _FakeClient extends DaemonClient {
  _FakeClient({this.listed = 0, this.tally = 0})
      : super('http://127.0.0.1:1', 'tok');

  /// Follow-ups the owner-filtered list returns.
  final int listed;

  /// The directory's own loose-end tally for the agent.
  final int tally;

  @override
  Future<bool> health({Duration timeout = const Duration(seconds: 2)}) async =>
      false;

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => [
        CoordinationAgent.fromJson({
          'id': 'duke',
          'full_name': 'Duke',
          'handle': 'duke',
          'kind': 'agent',
          'status': 'active',
          'loose_ends': {'open': tally},
        }),
      ];

  @override
  Future<OpenThreadPage> openThreads({
    String? owner,
    String? threadId,
    String? state,
    String? cursor,
    int? limit,
  }) async =>
      OpenThreadPage(
        items: [
          if (state == 'open')
            for (var i = 0; i < listed; i++)
              OpenThread(
                  id: 'le-$i',
                  owner: owner ?? '',
                  title: 'Thread $i',
                  state: 'open',
                  version: 1,
                  cycle: 0),
        ],
        counts: OpenThreadCounts(open: listed),
      );
}

class _ThreadClient extends _FakeClient {
  _ThreadClient(this.thread);

  final List<CoordinationEvent> thread;
  final _hub = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _hub;

  @override
  Future<List<CoordinationEvent>> groupEvents(String id,
          {int after = 0, int limit = 100}) async =>
      List.of(thread);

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
      DirectThreadPage(events: List.of(thread));

  @override
  Future<void> markAgentThreadRead({
    required String peerId,
    String actorKind = 'human',
    String actorId = 'local',
  }) async {}

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => const [];
}

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// A widget test on one platform; the variant restores the override.
void _test(String name, Future<void> Function(WidgetTester t) body,
        {TargetPlatform platform = TargetPlatform.android}) =>
    testWidgets(name, body,
        variant: TargetPlatformVariant.only(platform));

Future<void> _pump(WidgetTester t, Widget child,
    {Size size = const Size(390, 640)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(RepaintBoundary(
    key: const ValueKey('shot'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      home: Scaffold(backgroundColor: AppColors.bg, body: child),
    ),
  ));
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('voice note duration', () {
    Iterable<String> shownTimes(WidgetTester t) => t
        .widgetList<Text>(find.descendant(
            of: find.byType(VoiceNote), matching: find.byType(Text)))
        .where((w) =>
            find
                .ancestor(
                    of: find.byWidget(w),
                    matching: find.byWidgetPredicate(
                        (v) => v is Visibility && !v.visible))
                .evaluate()
                .isEmpty)
        .map((w) => w.data ?? '');

    _test('unknown duration shows no placeholder on phone', (t) async {
      await _pump(
          t, Center(child: VoiceNote(client: _FakeClient(), path: '/a.m4a')));
      expect(find.text('--:--'), findsNothing);
      expect(shownTimes(t).where((s) => s.isNotEmpty), isEmpty);
    });

    _test('known duration metadata is shown', (t) async {
      await _pump(
          t,
          Center(
              child: VoiceNote(
                  client: _FakeClient(),
                  path: '/a.m4a',
                  duration: const Duration(seconds: 42))));
      expect(shownTimes(t), contains('0:42'));
    });
  });

  group('button sizes', () {
    _test('IconBtn face honours size; the target stays full', (t) async {
      var taps = 0;
      await _pump(
          t,
          Center(
              child: IconBtn('x',
                  size: 32, iconSize: 16, active: true, onTap: () => taps++)));
      // The platform floor, not the 32 asked for.
      expect(t.getSize(find.byType(IconBtn)).width, greaterThanOrEqualTo(44));
      final face = find.descendant(
          of: find.byType(IconBtn), matching: find.byType(Material));
      expect(t.getSize(face.first), const Size(32, 32));
      // Inside the target, outside the face.
      final r = t.getRect(find.byType(IconBtn));
      await t.tapAt(r.topLeft + const Offset(4, 4));
      await t.pump(const Duration(milliseconds: 400));
      expect(taps, 1);
    });

    _test('MkIconButton face never grows as size shrinks', (t) async {
      double faceFor(double size) =>
          t.getSize(find.descendant(
                  of: find.byType(MkIconButton), matching: find.byType(MkGlass)))
              .width;
      final faces = <double>[];
      for (final s in [32.0, 40.0, 44.0, 48.0]) {
        await _pump(
            t,
            Center(
                child: MkIconButton(
                    icon: 'plus', label: 'Add', size: s, onTap: () {})));
        expect(t.getSize(find.byType(MkIconButton)).width,
            greaterThanOrEqualTo(44));
        faces.add(faceFor(s));
      }
      expect(faces, [32, 36, 36, 40]);
      await _pump(
          t,
          Center(
              child: MkIconButton(
                  icon: 'plus', label: 'Add', size: 32, onTap: () {})));
      expect(t.widget<AppIcon>(find.byType(AppIcon)).size, lessThan(19));
    }, platform: TargetPlatform.iOS);

    _test('phone Btn draws a 40 face in a 48 target', (t) async {
      var taps = 0;
      await _pump(t, Center(child: Btn('Approve', onTap: () => taps++)));
      expect(t.getSize(find.byType(Btn)).height, 48);
      final face = find.descendant(
          of: find.byType(Btn), matching: find.byType(Material));
      expect(t.getSize(face.first).height, 40);
      final r = t.getRect(find.byType(Btn));
      await t.tapAt(Offset(r.center.dx, r.top + 2));
      await t.pump(const Duration(milliseconds: 400));
      expect(taps, 1);
      await _shot(t, 'btn-phone-after');
    });

    /// Every tappable semantics node on screen: label or tooltip, and size.
    List<(String, Size)> tapNodes(WidgetTester t) {
      final out = <(String, Size)>[];
      void visit(SemanticsNode n) {
        final d = n.getSemanticsData();
        if (!n.isMergedIntoParent && d.hasAction(SemanticsAction.tap)) {
          out.add((d.label.isEmpty ? d.tooltip : d.label, n.rect.size));
        }
        n.visitChildren((c) {
          visit(c);
          return true;
        });
      }

      visit(t.binding.renderViews.first.owner!.semanticsOwner!
          .rootSemanticsNode!);
      return out;
    }

    for (final (platform, floor) in [
      (TargetPlatform.android, androidTapTargetGuideline),
      (TargetPlatform.iOS, iOSTapTargetGuideline),
    ]) {
      _test('phone Btn is one labelled node at the full target', (t) async {
        final handle = t.ensureSemantics();
        await _pump(t, Center(child: Btn('Approve', onTap: () {})));
        final nodes = tapNodes(t);
        expect(nodes, hasLength(1));
        expect(nodes.single.$1, 'Approve');
        expect(nodes.single.$2.height, 48);
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(t, meetsGuideline(floor));
        handle.dispose();
      }, platform: platform);

      _test('IconBtn is one labelled node at the full target', (t) async {
        final handle = t.ensureSemantics();
        await _pump(
            t,
            Center(
                child: IconBtn('x', size: 28, tooltip: 'Close', onTap: () {})));
        final nodes = tapNodes(t);
        expect(nodes, hasLength(1));
        expect(nodes.single.$1, 'Close');
        expect(nodes.single.$2, t.getSize(find.byType(IconBtn)));
        expect(nodes.single.$2.shortestSide, greaterThanOrEqualTo(44));
        await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
        handle.dispose();
      }, platform: platform);
    }

    _test('a busy or disabled button ignores taps on face and edge', (t) async {
      var taps = 0;
      for (final w in [
        Btn('Approve', busy: true, onTap: () => taps++),
        Btn('Approve', disabled: true, onTap: () => taps++),
        const IconBtn('x', size: 28, onTap: null),
      ]) {
        await _pump(t, Center(child: w));
        final r = t.getRect(find.byWidget(w));
        await t.tapAt(r.center);
        await t.tapAt(Offset(r.center.dx, r.top + 2));
        await t.pump(const Duration(milliseconds: 400));
        expect(t.takeException(), isNull);
      }
      expect(taps, 0);
    });

    _test('desktop Btn keeps its compact face', (t) async {
      await _pump(t, Center(child: Btn('Approve', onTap: () {})));
      final face = find.descendant(
          of: find.byType(Btn), matching: find.byType(Material));
      expect(t.getSize(face.first).height, t.getSize(find.byType(Btn)).height);
      expect(t.getSize(find.byType(Btn)).height, lessThan(40));
    }, platform: TargetPlatform.linux);
  });

  group('agent page follow-ups', () {
    _test('phone row is Follow-ups with the listed count', (t) async {
      await _pump(
          t,
          SingleChildScrollView(
            child: AgentActions(
                client: _FakeClient(listed: 2, tally: 5),
                agentId: 'duke',
                agentName: 'Duke'),
          ),
          size: const Size(390, 1600));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.text('Open threads'), findsNothing);
      expect(find.text('Follow-ups'), findsOneWidget);
      expect(find.text('2 open'), findsOneWidget);
      expect(find.text('5 open'), findsNothing);
    });
  });

  group('forwards stay in one bubble', () {
    const quoted = 'Can we ship the new onboarding screens this week?';

    CoordinationEvent forward(String actorKind, String body,
            {bool attached = false}) =>
        CoordinationEvent.fromJson({
          'event_id': 'f1',
          'event_type': 'message',
          'sequence': 1,
          'actor_kind': actorKind,
          'actor_id': actorKind == 'human' ? 'local' : 'duke',
          'idempotency_key': 'k-f1',
          'created_at': DateTime.utc(2026, 11, 14, 10).toIso8601String(),
          'payload': {
            'body': body,
            'forwarded_from': {
              'actor_kind': 'human',
              'actor_id': 'local',
              'thread_id': 'group:launch',
              'text': quoted,
            },
            if (attached)
              'attachments': [
                {'path': '/tmp/plan.txt', 'name': 'plan.txt', 'kind': 'file'},
              ],
          },
        });

    Future<void> open(WidgetTester t, bool group, CoordinationEvent e) async {
      final client = _ThreadClient([e]);
      await _pump(
          t,
          group
              ? GroupThreadScreen(
                  client: client,
                  group: GroupSummary.fromJson({
                    'id': 'launch',
                    'name': 'Launch',
                    'members': [
                      {'kind': 'agent', 'id': 'duke'},
                      {'kind': 'human', 'id': 'local'},
                    ],
                  }))
              : AgentThreadScreen(
                  client: client, agentId: 'duke', agentName: 'Duke'),
          size: const Size(390, 844));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 80));
      }
    }

    for (final group in [false, true]) {
      final where = group ? 'group' : 'DM';
      for (final actor in ['agent', 'human']) {
        _test('$where: $actor short reply keeps a readable quote', (t) async {
          await open(t, group, forward(actor, 'ok'));
          final bubble = find.ancestor(
              of: find.text('Forwarded from you in a group'),
              matching: find.byType(ChatBubble));
          expect(bubble, findsOneWidget);
          expect(find.byType(ChatBubble), findsOneWidget);
          await _shot(t, 'forward-$where-$actor');
          expect(t.getSize(bubble).width, greaterThan(200));
          await t.pumpWidget(const SizedBox());
        });

        _test('$where: $actor attachment without words keeps the quote',
            (t) async {
          await open(t, group, forward(actor, '', attached: true));
          expect(find.text('plan.txt'), findsOneWidget);
          await _shot(t, 'forward-media-$where-$actor');
          expect(find.text('Forwarded from you in a group'), findsOneWidget);
          await t.pumpWidget(const SizedBox());
        });
      }
    }
  });
}
