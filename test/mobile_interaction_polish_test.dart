import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'dart:ui' show Tristate;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/api.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/artifacts_screen.dart';
import 'package:snippet/screens/mobile_home/all_agents_phone.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

const _kb = 336.0;
const _w = 393.0, _h = 852.0;

class _Client extends DaemonClient {
  _Client(this.cards) : super('https://daemon.invalid', 'test-token');
  final List<Map<String, dynamic>> cards;
  final created = <String>[];
  @override
  Future<List<Map<String, dynamic>>> getArtifactCards() async => cards;
  @override
  Future<List<GroupSummary>> groups() async => const [];
  @override
  Future<Map<String, dynamic>> postCanvas(String title) async {
    created.add(title);
    // No id keeps the screen from navigating into a canvas.
    return const {};
  }
}

final _now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
SessionInfo _session(String id, String title, {bool running = false}) =>
    SessionInfo.fromJson({
      'id': id,
      'agent_id': 'snippet',
      'title': title,
      'branch': 'b-$id',
      'folder': '/x/f$id',
      'status': running ? 'running' : 'idle',
      'running': running,
      'last_active': _now - 600,
    });

CoordinationAgent _agent(String id, {bool lead = false}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': id[0].toUpperCase() + id.substring(1),
      'handle': id,
      'status': 'active',
      if (lead) 'kind': 'lead',
    });

final _sessions = [
  for (var i = 0; i < 12; i++)
    _session('s$i', i.isEven ? 'RAG film cut $i' : 'Phone fix $i',
        running: i == 0),
];

Future<void> _pump(WidgetTester t, Widget body,
    {TargetPlatform platform = TargetPlatform.android}) async {
  debugDefaultTargetPlatformOverride = platform;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(_w, _h);
  t.view.padding = const FakeViewPadding(top: 40, bottom: 24);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(bottom: false, child: body),
    ),
  ));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

Future<void> _keyboard(WidgetTester t) async {
  t.view.viewInsets = const FakeViewPadding(bottom: _kb);
  await _settle(t);
}

Finder get _input => find.byKey(const ValueKey('mk-search-input'));
Finder get _close => find.byKey(const ValueKey('mk-search-close'));
Finder get _clear => find.byKey(const ValueKey('mk-search-clear'));

bool _focused(WidgetTester t) => t
    .widget<EditableText>(
        find.descendant(of: _input, matching: find.byType(EditableText)))
    .focusNode
    .hasFocus;

Finder _chip(String label) =>
    find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}'));

Widget _sessionsScreen([List<SessionInfo>? s]) => QuietSessionsScreen(
    sessions: s ?? _sessions,
    agents: [_agent('snippet')],
    onOpenSession: (_) {});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('control sizing', () {
    testWidgets('kit icon buttons use smaller faces inside full targets',
        (t) async {
      await _pump(t,
          Center(child: MkIconButton(icon: 'plus', label: 'Add', onTap: () {})),
          platform: TargetPlatform.iOS);
      expect(t.getSize(find.byType(MkIconButton)), const Size(44, 44));
      expect(
          t.getSize(find.descendant(
              of: find.byType(MkIconButton), matching: find.byType(MkGlass))),
          const Size(36, 36));
      final iosIcon = t.widget<AppIcon>(find.byType(AppIcon));
      expect(iosIcon.size, 19);

      await _pump(t,
          Center(child: MkIconButton(icon: 'plus', label: 'Add', onTap: () {})),
          platform: TargetPlatform.android);
      expect(t.getSize(find.byType(MkIconButton)), const Size(48, 48));
      final androidIcon = t.widget<AppIcon>(find.byType(AppIcon));
      expect(androidIcon.size, 20);
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('search mode', () {
    testWidgets('replaces the compact header, autofocuses, keeps the chips',
        (t) async {
      await _pump(t, _sessionsScreen());
      expect(find.byType(MkCompactHeader), findsOneWidget);
      expect(_input, findsNothing);

      await t.tap(find.bySemanticsLabel('Search'));
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;

      expect(find.byType(MkCompactHeader), findsNothing);
      expect(_input, findsOneWidget);
      expect(_focused(t), isTrue);
      // The filter in force stays pinned under the field.
      final header = find.byKey(const ValueKey('mk-search-header'));
      expect(
          find.descendant(
              of: header,
              matching: find.byWidgetPredicate((w) => w is MkFilterGroup)),
          findsOneWidget);
      // The field clears the status bar.
      expect(t.getRect(_input).top, greaterThanOrEqualTo(40 + 8));
    });

    testWidgets('clear empties the query and keeps focus; close restores',
        (t) async {
      await _pump(t, _sessionsScreen());
      // The capsule filter lives in search mode.
      await t.tap(find.bySemanticsLabel('Search'));
      await _settle(t);
      await t.tap(_chip('Working').first);
      await _settle(t);

      expect(_clear, findsNothing);
      await t.enterText(_input, 'zzz');
      await _settle(t);
      expect(_clear, findsOneWidget);
      expect(find.byKey(const ValueKey('mk-search-empty')), findsOneWidget);
      expect(find.textContaining('Nothing in Working matches'), findsOneWidget);

      await t.tap(_clear);
      await _settle(t);
      expect(t.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);
      expect(_clear, findsNothing);
      expect(_focused(t), isTrue);

      await t.tap(_close);
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(_input, findsNothing);
      expect(find.byType(MkCompactHeader), findsOneWidget);
      // The filter chosen before searching is still the one in force.
      final sel = t.getSemantics(_chip('Working').first);
      expect(sel.flagsCollection.isSelected, Tristate.isTrue);
    });

    testWidgets('system back closes search before leaving', (t) async {
      await _pump(t, _sessionsScreen());
      await t.tap(find.bySemanticsLabel('Search'));
      await _settle(t);
      await t.binding.handlePopRoute();
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(_input, findsNothing);
      expect(find.byType(MkCompactHeader), findsOneWidget);
    });

    testWidgets('closing search returns to the scroll position', (t) async {
      await _pump(t, _sessionsScreen());
      await t.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await _settle(t);
      final before = t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels;
      expect(before, greaterThan(100));
      await t.tap(find.bySemanticsLabel('Search').first);
      await _settle(t);
      await t.tap(_close);
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      final after = t
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position
          .pixels;
      expect(after, moreOrLessEquals(before, epsilon: 1));
    });

    testWidgets('keyboard open: results start right under the header',
        (t) async {
      await _pump(t, _sessionsScreen());
      await t.tap(find.bySemanticsLabel('Search'));
      await _keyboard(t);
      await t.enterText(_input, 'rag');
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      final header = t.getRect(find.byKey(const ValueKey('mk-search-header')));
      // Search row plus chips: well under the old title+field+chips stack.
      expect(header.bottom, lessThan(40 + kMkSearchBarHeight + 64));
      final first = t.getRect(find.text('RAG film cut 0'));
      expect(first.bottom, lessThan(_h - _kb));
      // At least four results show above the keyboard.
      final visible = [
        for (var i = 0; i < 12; i += 2)
          if (find.text('RAG film cut $i').evaluate().isNotEmpty &&
              t.getRect(find.text('RAG film cut $i')).bottom < _h - _kb)
            i
      ];
      expect(visible.length, greaterThanOrEqualTo(3));
    });

    testWidgets('iPhone: trailing Cancel closes', (t) async {
      await _pump(t, _sessionsScreen(), platform: TargetPlatform.iOS);
      await t.tap(find.bySemanticsLabel('Search'));
      await _settle(t);
      expect(find.text('Cancel'), findsOneWidget);
      expect(t.getRect(_close).left, greaterThan(t.getRect(_input).right));
      await t.tap(_close);
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(_input, findsNothing);
    });

    testWidgets('the field grows open and animates out on close', (t) async {
      await _pump(t, _sessionsScreen());
      await t.tap(find.bySemanticsLabel('Search'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      Finder pill() =>
          find.ancestor(of: _input, matching: find.byType(SizeTransition));
      final early = t.getSize(pill()).width;
      await _settle(t);
      final open = t.getSize(pill()).width;
      expect(early, lessThan(open * 0.9));

      await t.tap(_close);
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      // Still on screen while it closes, but the keyboard is already going.
      expect(_input, findsOneWidget);
      expect(_focused(t), isFalse);
      expect(t.getSize(pill()).width, lessThan(open));
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(_input, findsNothing);
      expect(find.byType(MkCompactHeader), findsOneWidget);
    });

    testWidgets('reopening mid-close focuses the field again', (t) async {
      await _pump(t, _sessionsScreen());
      await t.tap(find.bySemanticsLabel('Search'));
      await _settle(t);
      await t.tap(_close);
      await t.pump();
      await t.pump(const Duration(milliseconds: 40));
      expect(_focused(t), isFalse);
      await t.tap(find.bySemanticsLabel('Search').first);
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(_input, findsOneWidget);
      expect(_focused(t), isTrue);
    });

    testWidgets('reduced motion keeps the fade and drops the growth',
        (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await _pump(t, _sessionsScreen());
      await t.tap(find.bySemanticsLabel('Search'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 20));
      expect(find.ancestor(of: _input, matching: find.byType(SizeTransition)),
          findsNothing);
      final fade = t.widget<FadeTransition>(find
          .ancestor(of: _input, matching: find.byType(FadeTransition))
          .first);
      expect(fade.opacity.value, inExclusiveRange(0, 1));
      await t.pump(const Duration(milliseconds: 40));
      expect(fade.opacity.value, inExclusiveRange(0, 1));
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(_focused(t), isTrue);
    });

    testWidgets('All agents uses the same search mode', (t) async {
      await _pump(
          t,
          QuietAgentsScreen(
              client: _Client(const []),
              agents: [_agent('lead', lead: true), _agent('rook')],
              sessions: const [],
              groups: const [],
              onOpenAgent: (_) {},
              onOpenLead: () {}));
      await t.tap(find.bySemanticsLabel('Search'));
      await _keyboard(t);
      expect(find.byType(MkCompactHeader), findsNothing);
      await t.enterText(_input, 'nobody');
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      final empty = find.byKey(const ValueKey('mk-search-empty'));
      expect(empty, findsOneWidget);
      final title = t.getRect(find.textContaining('No results for'));
      expect(title.bottom, lessThan(_h - _kb));
      expect(title.center.dx, moreOrLessEquals(_w / 2, epsilon: 2));
    });
    testWidgets('Artifacts and All agents share the same search motion',
        (t) async {
      for (final screen in <Widget>[
        ArtifactsScreen(
            client: _Client([
          {'id': 'd1', 'kind': 'document', 'title': 'Notes'}
        ])),
        QuietAgentsScreen(
            client: _Client(const []),
            agents: [_agent('lead', lead: true), _agent('rook')],
            sessions: const [],
            groups: const [],
            onOpenAgent: (_) {},
            onOpenLead: () {}),
      ]) {
        await _pump(t, screen);
        await t.tap(find.bySemanticsLabel('Search').first);
        await t.pump();
        await t.pump(const Duration(milliseconds: 40));
        Finder pill() =>
            find.ancestor(of: _input, matching: find.byType(SizeTransition));
        final early = t.getSize(pill()).width;
        await _settle(t);
        expect(early, lessThan(t.getSize(pill()).width * 0.9),
            reason: '${screen.runtimeType}');
        await t.tap(_close);
        await _settle(t);
        expect(_input, findsNothing, reason: '${screen.runtimeType}');
      }
      debugDefaultTargetPlatformOverride = null;
    });
  });

  group('empty states', () {
    testWidgets('Agents Pinned: centred house state, not an edge row',
        (t) async {
      await _pump(
          t,
          QuietHomeScreen(
            sessions: const [],
            agents: [_agent('lead', lead: true), _agent('rook')],
            onOpenSession: (_) {},
            onOpenSessions: () {},
            onSettings: () {},
            onSearch: () {},
          ));
      await t.tap(find.text('Pinned'));
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(find.byType(MkEmpty), findsNothing);
      final title = t.getRect(find.text('Nothing pinned yet'));
      expect(title.center.dx, moreOrLessEquals(_w / 2, epsilon: 2));
      // Centred in the room under the filters, not hugging them.
      expect(title.top, greaterThan(300));
      expect(
          find.text('Press and hold an agent to pin it here.'), findsOneWidget);
    });

    testWidgets('Sessions filter empty names the filter', (t) async {
      await _pump(t, _sessionsScreen([_session('a', 'Done thing')]));
      await t.tap(find.bySemanticsLabel('Search'));
      await _settle(t);
      await t.tap(_chip('Working').first);
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(find.text('Nothing working'), findsOneWidget);
      expect(find.textContaining('No all'), findsNothing);
    });

    testWidgets('Groups empty is centred', (t) async {
      await _pump(
          t,
          QuietAgentsScreen(
              client: _Client(const []),
              agents: [_agent('rook')],
              sessions: const [],
              groups: const [],
              initialGroups: true,
              onOpenAgent: (_) {},
              onOpenLead: () {}));
      debugDefaultTargetPlatformOverride = null;
      final title = t.getRect(find.text('No groups yet'));
      expect(title.center.dx, moreOrLessEquals(_w / 2, epsilon: 2));
      expect(title.top, greaterThan(300));
    });

    testWidgets('Artifacts Canvases empty offers New canvas', (t) async {
      await _pump(
          t,
          ArtifactsScreen(
              client: _Client([
            {'id': 'd1', 'kind': 'document', 'title': 'Notes'}
          ])));
      await t.tap(find.bySemanticsLabel('Search'));
      await _settle(t);
      await t.tap(find.text('Canvases'));
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(find.text('No canvases yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('empty-new-canvas')), findsOneWidget);
      expect(find.text('Nothing matches your search.'), findsNothing);
    });

    testWidgets('EmptyState keeps a half disc in a keyboard-short box',
        (t) async {
      await _pump(
          t,
          const Center(
              child: SizedBox(
                  height: 310,
                  child: EmptyState(
                      title: 'No results', body: 'Try another word.'))));
      debugDefaultTargetPlatformOverride = null;
      expect(find.byType(EmptyMochi), findsOneWidget);
      expect(find.text('No results'), findsOneWidget);
      expect(find.text('Try another word.'), findsOneWidget);
    });
  });

  group('new canvas', () {
    testWidgets('sheet rides on the keyboard; empty name is Untitled',
        (t) async {
      final client = _Client(const []);
      await _pump(t, ArtifactsScreen(client: client));
      await t.tap(find.bySemanticsLabel('Start a canvas').first);
      await _settle(t);
      await _keyboard(t);
      expect(find.byType(AlertDialog), findsNothing);
      final name = find.byKey(const ValueKey('new-canvas-name'));
      final create = find.byKey(const ValueKey('new-canvas-create'));
      final cancel = find.byKey(const ValueKey('new-canvas-cancel'));
      expect(name, findsOneWidget);
      // Field, compact Create and quiet Cancel all sit above the keyboard.
      expect(t.getRect(cancel).bottom, lessThanOrEqualTo(_h - _kb));
      expect(t.getRect(create).width, lessThan(220));
      expect(t.getRect(create).width, greaterThan(100));
      expect(t.getRect(create).height, 48);
      expect(t.getRect(cancel).height, 48);
      expect(t.getRect(create).top, t.getRect(cancel).top);
      expect(
          find.descendant(
              of: find.byType(NewCanvasSheet),
              matching: find.byType(MkBigButton)),
          findsNothing);
      // Starts empty with the default as hint, so typing does not fight it.
      expect(t.widget<TextField>(name).controller!.text, isEmpty);
      await t.tap(create);
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(client.created, ['Untitled canvas']);
    });

    testWidgets('typed name is used; Cancel creates nothing', (t) async {
      final client = _Client(const []);
      await _pump(t, ArtifactsScreen(client: client));
      await t.tap(find.bySemanticsLabel('Start a canvas').first);
      await _settle(t);
      await t.tap(find.byKey(const ValueKey('new-canvas-cancel')));
      await _settle(t);
      expect(client.created, isEmpty);
      await t.tap(find.bySemanticsLabel('Start a canvas').first);
      await _settle(t);
      await t.enterText(
          find.byKey(const ValueKey('new-canvas-name')), 'Launch plan');
      await t.tap(find.byKey(const ValueKey('new-canvas-create')));
      await _settle(t);
      debugDefaultTargetPlatformOverride = null;
      expect(client.created, ['Launch plan']);
    });
  });
}
