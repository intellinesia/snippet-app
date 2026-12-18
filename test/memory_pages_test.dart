import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:snippet/models.dart';
import 'package:snippet/screens/memory_entries.dart';
import 'package:snippet/desktop_layout.dart';
import 'package:snippet/mobile_kit/chrome.dart';
import 'package:snippet/screens/memory_screen.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart' show EmptyMochi;

import 'support/wake_fakes.dart';

const _index = '''
# Memory
- [[build]] — Signing, split APKs, systemd-run builds, goldens, CI-on-main, R8 JNI keep rules and Linux daemon memory.
- [[renderer]] — Scene renderer paths per platform, 20 fps pacing and ambient-tick kicks.
- Never commit render or golden images. [added: 2026-11-12]
- Keep replies short. [added: 2026-11-10]
''';

const _topic = '''
# Build and Release
- Android release signing reads SNIPPET_KEYSTORE. Without those env vars, release falls back to debug signing.
- Always release with --split-per-abi and ship the arm64 split.
''';

class _Client extends FakeWakeClient {
  final edits = <String>[];
  final nowS = DateTime.now().millisecondsSinceEpoch ~/ 1000;

  List<MemoryScope> get _all => [
        for (final j in [
          {
            'key': 'global',
            'kind': 'global',
            'label': 'You',
            'entries': 11,
            'last_consolidated': nowS - 2 * 86400
          },
          {
            'key': 'project:snippet-mobile',
            'kind': 'project',
            'label': 'snippet-mobile',
            'entries': 12,
            'files': 9,
            'consolidating': true
          },
          {
            'key': 'project:snippet-service',
            'kind': 'project',
            'label': 'snippet-service',
            'entries': 18,
            'last_consolidated': nowS - 18 * 3600
          },
          {
            'key': 'agent:rook',
            'kind': 'agent',
            'label': 'Rook',
            'entries': 6,
            'last_consolidated': nowS - 86400
          },
          {'key': 'agent:moss', 'kind': 'agent', 'label': 'Moss', 'entries': 3},
          {
            'key': 'session:a/conversations/b',
            'kind': 'session',
            'label': 'snippet-mobile-0123456789ab/conversations/b',
            'entries': 4,
            'last_commit': {'date': nowS - 7200, 'subject': 'x'}
          },
        ])
          MemoryScope.fromJson(j)
      ];

  @override
  List<MemoryScope>? cachedMemoryScopes() => null;

  @override
  Future<List<MemoryScope>> memoryScopes() async => _all;

  @override
  Future<({String content, List<String> files})> memoryFile(String key,
          {String path = 'MEMORY.md'}) async =>
      (
        content: path == 'MEMORY.md' ? _index : _topic,
        files: ['MEMORY.md', 'build.md', 'renderer.md']
      );

  @override
  Future<List<MemoryCommit>> memoryHistory(String key,
          {int limit = 50}) async =>
      const [];

  @override
  Future<void> editMemoryEntry(String key, String matching,
      {String? entry, String? file}) async {
    edits.add('$key|$matching|${entry ?? ''}');
  }
}

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('shot')));
    final img = await b.toImage();
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

Widget _modalApp(Widget child) => _app(Container(
      color: Colors.black.withValues(alpha: 0.28),
      child: child,
    ));

Widget _app(Widget child) => RepaintBoundary(
      key: const ValueKey('shot'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: Scaffold(backgroundColor: AppColors.bg, body: child),
      ),
    );

void _view(WidgetTester t, TargetPlatform p, Size size) {
  debugDefaultTargetPlatformOverride = p;
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  test('parseMemoryEntries reads topics and notes', () {
    final e = parseMemoryEntries(_index);
    expect(e.length, 4);
    expect(e[0].file, 'build');
    expect(e[0].match, '[[build]]');
    expect(e[2].added, '2026-11-12');
    expect(memoryEntryMatches(e[1], 'RENDERER'), isTrue);
    expect(memoryEntryMatches(e[1], 'zzz'), isFalse);
  });

  testWidgets('phone: scopes page, scope search, topic and forget', (t) async {
    _view(t, TargetPlatform.android, const Size(390, 844));
    final c = _Client();
    await t.pumpWidget(
        _app(MemoryScreen(client: c, embedded: true, onBack: () {})));
    await t.pumpAndSettle();
    expect(find.text('11 entries · consolidated 2 days ago'), findsOneWidget);
    expect(find.text('12 entries · consolidating now'), findsOneWidget);
    expect(find.text('3 entries · not consolidated yet'), findsOneWidget);
    await _shot(t, 'memory-phone');

    await t.tap(find.text('snippet-mobile').first);
    await t.pumpAndSettle();
    expect(find.text('build.md'), findsOneWidget);
    await _shot(t, 'memory-scope');
    await t.enterText(find.byType(TextField), 'golden');
    await t.pumpAndSettle();
    expect(find.text('build.md'), findsOneWidget);
    expect(find.text('renderer.md'), findsNothing);
    await t.enterText(find.byType(TextField), '');
    await t.pumpAndSettle();

    await t.tap(find.text('build.md'));
    await t.pumpAndSettle();
    expect(find.textContaining('SNIPPET_KEYSTORE'), findsOneWidget);
    await _shot(t, 'memory-topic');
    await t.tap(find.text('Forget'));
    await t.pumpAndSettle();
    await t.tap(find.text('Forget').last);
    await t.pumpAndSettle();
    expect(c.edits, ['project:snippet-mobile|[[build]]|']);
    debugDefaultTargetPlatformOverride = null;
  });

  // le-bd70a9c4 class: each level below the scope index is its own route,
  // so the iPhone edge swipe and system back step back exactly one level.
  testWidgets('phone: memory levels pop one at a time and keep the index',
      (t) async {
    _view(t, TargetPlatform.iOS, const Size(390, 844));
    try {
      await t.pumpWidget(
          _app(MemoryScreen(client: _Client(), embedded: true, onBack: () {})));
      await t.pumpAndSettle();
      await t.tap(find.text('snippet-mobile').first);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'build');
      await t.pumpAndSettle();

      Future<void> edgeSwipe() async {
        await t.timedDragFrom(const Offset(8, 400), const Offset(300, 0),
            const Duration(milliseconds: 300));
        await t.pumpAndSettle();
      }

      // Topic, then a note: the swipe lands on the index with the query kept.
      await t.tap(find.text('build.md'));
      await t.pumpAndSettle();
      expect(find.textContaining('SNIPPET_KEYSTORE'), findsOneWidget);
      await edgeSwipe();
      expect(find.textContaining('SNIPPET_KEYSTORE'), findsNothing);
      expect(find.text('build.md'), findsOneWidget);
      expect(find.text('renderer.md'), findsNothing);
      expect(find.widgetWithText(TextField, 'build'), findsOneWidget);

      await t.enterText(find.byType(TextField), 'replies');
      await t.pumpAndSettle();
      await t.tap(find.text('Keep replies short.'));
      await t.pumpAndSettle();
      expect(find.text('Edit'), findsOneWidget);
      await edgeSwipe();
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Keep replies short.'), findsOneWidget);

      // The header back and system back also step one level, not two.
      await t.tap(find.text('Keep replies short.'));
      await t.pumpAndSettle();
      await t.tap(find.bySemanticsLabel('Back').last);
      await t.pumpAndSettle();
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Keep replies short.'), findsOneWidget);
      await t.tap(find.text('Keep replies short.'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('Edit'), findsNothing);
      expect(find.text('Keep replies short.'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('phone: Android back leaves a topic for the scope index',
      (t) async {
    _view(t, TargetPlatform.android, const Size(390, 844));
    try {
      await t.pumpWidget(
          _app(MemoryScreen(client: _Client(), embedded: true, onBack: () {})));
      await t.pumpAndSettle();
      await t.tap(find.text('snippet-mobile').first);
      await t.pumpAndSettle();
      await t.tap(find.text('build.md'));
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.textContaining('SNIPPET_KEYSTORE'), findsNothing);
      expect(find.text('build.md'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(find.text('build.md'), findsNothing);
      expect(find.text('snippet-mobile'), findsWidgets);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  // Memory's inline search is on the page from the start: it must not take
  // focus, but it shares the phone clear and no-result behaviour.
  testWidgets('phone: memory search waits for a tap, clears, quiet miss',
      (t) async {
    _view(t, TargetPlatform.iOS, const Size(390, 844));
    try {
      await t.pumpWidget(
          _app(MemoryScreen(client: _Client(), embedded: true, onBack: () {})));
      await t.pumpAndSettle();
      await t.tap(find.text('snippet-mobile').first);
      await t.pumpAndSettle();
      final input = find.byKey(const ValueKey('mk-search-input'));
      expect(input, findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.context?.widget,
          isNot(isA<EditableText>()));

      await t.enterText(input, 'zzz');
      await t.pumpAndSettle();
      expect(find.text('No results for \u201czzz\u201d'), findsOneWidget);
      expect(find.byType(EmptyMochi), findsNothing);
      await t.tap(find.byKey(const ValueKey('mk-search-clear')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('mk-search-no-results')), findsNothing);
      expect(find.text('build.md'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('desktop memory dialog keeps tabs clear of the chrome hairline',
      (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    _view(t, TargetPlatform.linux, const Size(1000, 780));
    for (final light in [true, false]) {
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      final c = _Client();
      await t.pumpWidget(_modalApp(Center(
        child: Container(
          width: 880,
          height: 690,
          decoration: BoxDecoration(
            color: AppColors.panelBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.line),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.24),
                  blurRadius: 32,
                  offset: const Offset(0, 12)),
            ],
          ),
          child: SettingsChromeScope(
            breadcrumb: SettingsBreadcrumbController(),
            child: Column(children: [
              SizedBox(
                height: 48,
                child: Row(children: [
                  const SizedBox(width: 24),
                  Text('Memory / snippet-mobile',
                      style: sans(14,
                          weight: FontWeight.w600, color: AppColors.fg1)),
                ]),
              ),
              Container(
                  key: const ValueKey('dialog-hairline'),
                  height: 1,
                  color: AppColors.line),
              Expanded(
                  child: MemoryScreen(
                      key: ValueKey('desktop-memory-$light'),
                      client: c,
                      embedded: true)),
            ]),
          ),
        ),
      )));
      await t.pumpAndSettle();
      await _shot(t, 'memory-desktop-index-${light ? 'light' : 'dark'}');
      await t.tap(find.text('snippet-mobile').first);
      await t.pumpAndSettle();

      final tabs = find.byKey(const ValueKey('memory-scope-tabs'));
      expect(tabs, findsOneWidget);
      final gap = t.getRect(tabs).top -
          t.getRect(find.byKey(const ValueKey('dialog-hairline'))).bottom;
      expect(gap, closeTo(12, 0.6));
      await _shot(t, 'memory-desktop-modal-${light ? 'light' : 'dark'}');
    }
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('phone settings memory page consumes the status inset once',
      (t) async {
    _view(t, TargetPlatform.android, const Size(390, 844));
    t.view.padding = const FakeViewPadding(top: 44, bottom: 20);
    for (final light in [true, false]) {
      await ThemeManager.instance.setName(light ? 'quiet-light' : 'quiet');
      final c = _Client();
      await t.pumpWidget(_app(MkPage(
        title: 'Memory',
        slivers: [
          SliverFillRemaining(
            child: MemoryScreen(
                key: ValueKey('phone-memory-$light'),
                client: c,
                embedded: true,
                initialKey: 'project:snippet-mobile'),
          ),
        ],
      )));
      await t.pumpAndSettle();
      await _shot(t, 'memory-phone-settings-${light ? 'light' : 'dark'}');
      expect(find.byType(TextField), findsOneWidget);
      final titleBottom = t.getRect(find.text('Memory').first).bottom;
      final scopeTop = t.getRect(find.text('snippet-mobile').first).top;
      final headerGap = scopeTop - titleBottom;
      expect(headerGap, greaterThanOrEqualTo(8));
      expect(headerGap, lessThan(48));
    }
    debugDefaultTargetPlatformOverride = null;
  });
}
