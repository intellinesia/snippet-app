import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/markdown_preview.dart';
import 'package:snippet/mobile_kit.dart';
import 'package:snippet/models.dart';
import 'package:snippet/pins.dart';
import 'package:snippet/screens/mobile_home/agents_home.dart';
import 'package:snippet/screens/mobile_home/all_agents_phone.dart';
import 'package:snippet/screens/mobile_home/quiet_home.dart';
import 'package:snippet/theme.dart';

const _host = 'http://box:1';

CoordinationAgent _agent(String id,
        {bool lead = false, int needsYou = 0, Map? presence, String? said}) =>
    CoordinationAgent.fromJson({
      'id': id,
      'display_name': id,
      'handle': id,
      'status': 'active',
      if (lead) 'kind': 'lead',
      'needs_you': needsYou,
      if (presence != null) 'presence': presence,
      if (said != null)
        'last_message': {
          'text': said,
          'from': 'agent',
          'at': DateTime.now()
              .subtract(const Duration(minutes: 5))
              .toUtc()
              .toIso8601String(),
        },
    });

SessionInfo _session(String id, String agent, String status,
        {Map<String, dynamic>? attention}) =>
    SessionInfo.fromJson({
      'id': id,
      'agent_id': agent,
      'title': 'Task for $agent',
      'status': status,
      'running': status == 'running',
      'last_active': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 300,
      if (attention != null) 'attention': attention,
    });

const _md = '## Shipped\n- **Build** is `green`, see [the PR](https://x.y/pr/1)'
    '\n- next: *review*';
final _agents = [
  _agent('lead', lead: true),
  _agent('shop-shop', needsYou: 1, presence: {
    'state': 'waiting',
    'detail': 'user',
    'since': DateTime.now().toUtc().toIso8601String()
  }),
  _agent('asker'),
  _agent('ana', said: _md),
  _agent('runner'),
];
final _sessions = [
  _session('s-shop', 'shop-shop', 'idle'),
  _session('s-ask', 'asker', 'waiting_for_input',
      attention: {'type': 'question', 'text': 'Ship it?'}),
  _session('s-run', 'runner', 'running'),
];

class _Client extends DaemonClient {
  _Client() : super(_host, 'tok');
  @override
  Future<List<GroupSummary>> groups() async => const [];
}

Future<void> _pump(WidgetTester t, Widget child,
    {double w = 393, double scale = 1}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(w, 2400);
  addTearDown(t.view.reset);
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  await t.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    builder: (c, ch) => MediaQuery(
        data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
        child: ch!),
    home: Scaffold(body: child),
  ));
  await t.pump(const Duration(milliseconds: 100));
}

List<CoordinationAgent> opened = [];
GroupSummary _group(String id, String title,
        {String? previewBody, String previewFrom = 'ana'}) =>
    GroupSummary.fromJson({
      'id': id,
      'title': title,
      'members': [
        {'kind': 'human', 'id': 'human'},
        {'kind': 'agent', 'id': 'ana'},
        {'kind': 'agent', 'id': 'runner'},
      ],
      'created_at': '2026-11-22T10:00:00Z',
      'last_event_at': DateTime.now()
          .subtract(const Duration(minutes: 10))
          .toUtc()
          .toIso8601String(),
      if (previewBody != null)
        'last_message': {
          'from_kind': 'agent',
          'from_id': previewFrom,
          'body': previewBody,
        },
    });

Widget _home(
        {Map<String, int> unread = const {},
        List<GroupSummary> groups = const []}) =>
    QuietHomeScreen(
      sessions: _sessions,
      agents: _agents,
      unread: unread,
      groups: groups,
      pinHost: _host,
      onOpenSession: (_) {},
      onOpenSessions: () {},
      onSettings: () {},
      onSearch: () {},
      onOpenAgent: opened.add,
    );

Future<void> _filter(WidgetTester t, HomeFilter f) async {
  t
      .widget<MkFilterGroup<HomeFilter>>(find.byType(MkFilterGroup<HomeFilter>))
      .onSelect(f);
  await t.pump();
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _hold(WidgetTester t, Finder f) async {
  await t.longPress(f);
  await _settle(t);
}

void _spec(String name, Future<void> Function(WidgetTester) body) {
  testWidgets(name, (t) async {
    SharedPreferences.setMockInitialValues({});
    Pins.instance.clear();
    Pins.instance.debugWrite = null;
    opened = [];
    try {
      await body(t);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      Pins.instance.debugWrite = null;
      Pins.instance.clear();
    }
  });
}

bool _pinned(String id) => Pins.instance.isPinned(Pins.agent, id, host: _host);


Finder _rowsKeyed(String prefix) => find.byWidgetPredicate((w) =>
    w is MkIndexRow &&
    (w.key as ValueKey?)?.value.toString().startsWith(prefix) == true);

List<String> _rowIds(WidgetTester t, String prefix) => [
      for (final e in _rowsKeyed(prefix).evaluate())
        (e.widget.key! as ValueKey<String>).value.substring(prefix.length)
    ];

void main() {
  group('Press and hold to pin', () {
    _spec('a Recent row offers Pin, then Unpin, and drives Pinned', (t) async {
      await _pump(t, _home());
      final row = find.byKey(const ValueKey('home-recent-ana'));
      await _hold(t, row);
      expect(find.text('Pin'), findsOneWidget);
      expect(find.text('Unpin'), findsNothing);
      expect(opened, isEmpty, reason: 'holding must not open the agent');
      await t.tap(find.text('Pin'));
      await _settle(t);
      expect(_pinned('ana'), isTrue);
      // Survives a reload from storage.
      await Pins.instance.load();
      expect(_pinned('ana'), isTrue);

      await _filter(t, HomeFilter.pinned);
      expect(find.text('Pinned  1', findRichText: true), findsOneWidget);
      expect(find.text('ana'), findsOneWidget);

      // The pinned row carries the same hold menu, now as Unpin.
      await _hold(t, _rowsKeyed('home-pinned-'));
      expect(find.text('Unpin'), findsOneWidget);
      await t.tap(find.text('Unpin'));
      await _settle(t);
      expect(_pinned('ana'), isFalse);
      expect(find.text('Nothing pinned yet'), findsOneWidget);
    });

    _spec('tap still opens the agent', (t) async {
      await _pump(t, _home());
      await t.tap(find.byKey(const ValueKey('home-recent-ana')));
      await _settle(t);
      expect(opened.map((a) => a.id), ['ana']);
      expect(find.text('Pin'), findsNothing);
    });

    _spec('Working tile and Needs you row pin; exact-once and badges hold',
        (t) async {
      await _pump(t, _home(unread: {'shop-shop': 2, 'runner': 1}));
      await _hold(t, _rowsKeyed('home-working-'));
      await t.tap(find.text('Pin'));
      await _settle(t);
      expect(_pinned('runner'), isTrue);

      await _hold(t, find.byKey(const ValueKey('home-needs-shop-shop')));
      await t.tap(find.text('Pin'));
      await _settle(t);
      expect(_pinned('shop-shop'), isTrue);

      // All keeps one Needs you row, one ask card, and its counts.
      expect(
          find.byKey(const ValueKey('home-needs-shop-shop')), findsOneWidget);
      expect(find.byType(MkAskCard), findsOneWidget);
      expect(find.byKey(const ValueKey('home-needs-asker')), findsNothing);
      expect(
          find.byKey(const ValueKey('home-unread-shop-shop')), findsOneWidget);
      expect(
          find.descendant(
              of: _rowsKeyed('home-working-'), matching: find.text('1')),
          findsOneWidget);

      // Pinned lists most recently pinned first.
      await _filter(t, HomeFilter.pinned);
      expect(find.text('Pinned  2', findRichText: true), findsOneWidget);
      final xs = _rowIds(t, 'home-pinned-');
      expect(xs.toSet(), {'shop-shop', 'runner'});
    });

    _spec('a failed save reverts and says so', (t) async {
      Pins.instance.debugWrite = (_, __) async => false;
      await _pump(t, _home());
      await _hold(t, find.byKey(const ValueKey('home-recent-ana')));
      await t.tap(find.text('Pin'));
      await _settle(t);
      expect(_pinned('ana'), isFalse);
      expect(find.text("Couldn't pin ana"), findsOneWidget);
      await t.pump(const Duration(seconds: 10));
      await _settle(t);
    });

    _spec('All agents rows offer the same Pin', (t) async {
      await _pump(
          t,
          QuietAgentsScreen(
            client: _Client(),
            agents: _agents,
            sessions: _sessions,
            groups: const [],
            onOpenAgent: opened.add,
            onOpenLead: () {},
          ));
      expect(find.textContaining('Build is green'), findsOneWidget);
      expect(find.textContaining('**'), findsNothing);
      await _hold(t, find.widgetWithText(MkRow, 'ana'));
      await t.tap(find.text('Pin'));
      await _settle(t);
      expect(_pinned('ana'), isTrue);
      expect(opened, isEmpty);
    });
  });

  group('Markdown-aware previews', () {
    String plain(String s) =>
        markdownPreviewSpan(s, const TextStyle()).toPlainText();
    test('marks become text, not symbols', () {
      expect(plain('**bold** and *soft* and __strong__'),
          'bold and soft and strong');
      expect(plain('run `flutter test` now'), 'run flutter test now');
      expect(plain('see [the PR](https://x.y/pr/1)'), 'see the PR');
      expect(
          plain('## Plan\n- one\n- two\n1. three'), 'Plan · one · two · three');
      expect(
          plain('first line\n\n  second   line'), 'first line · second line');
      expect(plain(_md), 'Shipped · Build is green, see the PR · next: review');
    });
    test('ordinary text and URLs are untouched', () {
      for (final s in [
        'Costs 3 * 4 = 12, ok?',
        'https://example.com/a_b_c?x=1&y=2',
        'snake_case_name stays',
        'Wait - is it done? Yes: 100%.',
      ]) {
        expect(plain(s), s);
      }
    });

    String rowText(WidgetTester t, Finder row) => [
          for (final e in find
              .descendant(of: row, matching: find.byType(RichText))
              .evaluate())
            (e.widget as RichText).text.toPlainText()
        ].join('|');

    _spec('Home rows carry flattened latest-message previews', (t) async {
      for (final (w, s) in [(360.0, 1.0), (360.0, 2.0), (430.0, 1.0)]) {
        await _pump(t, _home(), w: w, scale: s);
        final row = find.byKey(const ValueKey('home-recent-ana'));
        final texts = rowText(t, row);
        expect(texts.contains('Shipped'), isTrue);
        expect(texts.contains('5m · '), isFalse);
        expect(texts.contains('Build is green'), isTrue);
        for (final m in ['**', '`', '](', '## ', '- ']) {
          expect(texts.contains(m), isFalse, reason: '$m at $w x $s');
        }
        expect(t.takeException(), isNull);
      }
      // Semantics still give the compact row state rather than reading the
      // whole conversation into the accessibility label.
      final sem = t.ensureSemantics();
      await _pump(t, _home());
      expect(find.bySemanticsLabel(RegExp(r'^ana, (Idle|Needs you|Working)')),
          findsOneWidget);
      sem.dispose();
    });

    _spec('Home group rows prefer the latest group-message preview',
        (t) async {
      await _pump(
          t,
          _home(groups: [
            _group('g1', 'scraper crew', previewBody: 'Found **42** leads'),
          ]));
      final row = find.byKey(const ValueKey('home-group-g1'));
      expect(row, findsOneWidget);
      final texts = rowText(t, row);
      expect(texts.contains('ana: Found 42 leads'), isTrue);
      expect(texts.contains('10m · '), isFalse);
      expect(texts.contains('**'), isFalse);
      expect(texts.contains('3 members'), isFalse);
      expect(t.takeException(), isNull);
    });

    _spec('Working tile preview flattens and ellipsises', (t) async {
      await _pump(
          t,
          Center(
            child: AgentGrid(cards: [
              AgentCardData(_agents[3], 'Working · 2m',
                  '**Refactor** the `very_long_module_name` and [docs](https://x.y)',
                  working: true),
            ], onOpen: (_) {}),
          ),
          w: 360,
          scale: 2);
      final rich = find
          .descendant(
              of: find.byType(MkWorkingTile), matching: find.byType(RichText))
          .evaluate()
          .map((e) => e.widget as RichText)
          .firstWhere((r) => r.text.toPlainText().startsWith('Refactor'));
      expect(rich.text.toPlainText(),
          'Refactor the very_long_module_name and docs');
      expect(rich.maxLines, 1);
      expect(rich.overflow, TextOverflow.ellipsis);
      expect(t.takeException(), isNull);
    });
  });
}
