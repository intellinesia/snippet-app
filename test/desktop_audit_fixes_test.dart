import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:snippet/api.dart';
import 'package:snippet/github_models.dart';
import 'package:snippet/models.dart';
import 'package:snippet/open_threads/open_thread.dart';
import 'package:snippet/screens/open_threads_screen.dart';
import 'package:snippet/screens/pull_request_detail.dart';
import 'package:snippet/swr.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/widgets.dart';

void main() {
  testWidgets(
      'desktop typed-name confirm stays gated until exact match',
      (tester) => _desktop(() async {
            bool? result;
            await tester.pumpWidget(MaterialApp(
              theme: buildAppTheme(),
              home: Builder(
                builder: (context) => Center(
                  child: Btn('Delete group', onTap: () {
                    confirmAction(
                      context,
                      title: 'Delete group',
                      body: 'This cannot be undone.',
                      typedName: 'App Redesign',
                    ).then((value) => result = value);
                  }),
                ),
              ),
            ));
            await tester.pumpAndSettle();

            await tester.tap(find.text('Delete group'));
            await tester.pumpAndSettle();

            expect(find.text('Type App Redesign to confirm'), findsOneWidget);
            final confirm = find.widgetWithText(Btn, 'Delete');
            expect(tester.widget<Btn>(confirm).disabled, isTrue);

            await tester.enterText(find.byType(TextField), 'app redesign');
            await tester.pump();
            expect(tester.widget<Btn>(confirm).disabled, isTrue);

            await tester.enterText(find.byType(TextField), '  App Redesign  ');
            await tester.pump();
            expect(tester.widget<Btn>(confirm).disabled, isFalse);

            await tester.tap(find.text('Delete'));
            await tester.pumpAndSettle();
            expect(result, isTrue);
          }));

  testWidgets(
      'open threads refresh keeps show-more pages',
      (tester) => _desktop(() async {
            final client = _ThreadsClient();
            await tester.pumpWidget(MaterialApp(
              theme: buildAppTheme(),
              home: OpenThreadsScreen(client: client),
            ));
            await tester.pumpAndSettle();

            final more = find.byKey(const ValueKey('open-more-open'));
            expect(more, findsOneWidget);
            await tester.ensureVisible(more);
            await tester.pumpAndSettle();
            await tester.tap(more);
            await tester.pumpAndSettle();
            await tester.ensureVisible(more);
            await tester.pumpAndSettle();
            await tester.tap(more);
            await tester.pumpAndSettle();
            expect(more, findsNothing);
            expect(
                find.text('Thread 120', skipOffstage: false), findsOneWidget);

            client.deviceEvents.add({'kind': 'open_thread'});
            await tester.pump(const Duration(milliseconds: 200));
            await tester.pumpAndSettle();

            expect(
                find.text('Thread 120', skipOffstage: false), findsOneWidget);
            expect(more, findsNothing);
          }));

  testWidgets(
      'PR files reparse when refreshed diff changes',
      (tester) => _desktop(() async {
            final client = _PrClient();
            await tester.pumpWidget(MaterialApp(
              theme: buildAppTheme(),
              home: DesktopPrDetailScreen(
                client: client,
                session: 's',
                number: 7,
                status: const GithubStatus(available: true, repo: 'o/r'),
              ),
            ));
            await tester.pumpAndSettle();

            await tester.tap(find.text('Files 1'));
            await tester.pumpAndSettle();
            expect(find.textContaining('alpha', findRichText: true), findsOneWidget);

            await tester.tap(find.byTooltip('More'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Convert to draft'));
            await tester.pumpAndSettle();

            expect(client.stateCalls, 1);
            expect(client.prCalls, 2);
            expect(client.diffCalls, 2);
            expect(find.textContaining('beta', findRichText: true), findsOneWidget);
            expect(find.textContaining('alpha', findRichText: true), findsNothing);
          }));

  testWidgets(
      'PR files: lines copy one to a line, and S puts the sides side by side',
      (tester) => _desktop(() async {
            final client = _PrClient();
            String? copied;
            tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
                SystemChannels.platform, (call) async {
              if (call.method == 'Clipboard.setData') {
                copied = (call.arguments as Map)['text'] as String?;
              }
              return null;
            });
            addTearDown(() => tester.binding.defaultBinaryMessenger
                .setMockMethodCallHandler(SystemChannels.platform, null));
            await tester.pumpWidget(MaterialApp(
              theme: buildAppTheme(),
              home: DesktopPrDetailScreen(
                client: client,
                session: 's',
                number: 7,
                status: const GithubStatus(available: true, repo: 'o/r'),
              ),
            ));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Files 1'));
            await tester.pumpAndSettle();

            // The file's header is pinned over its lines in one scroll.
            expect(find.byKey(const ValueKey('pr-file-head-lib/a.dart')),
                findsOneWidget);

            // Select both lines and copy: one to a line, no numbers or signs.
            final keep = find.textContaining('keep', findRichText: true);
            final alpha = find.textContaining('alpha', findRichText: true);
            final g = await tester.startGesture(
                tester.getTopLeft(keep.first) + const Offset(1, 6),
                kind: PointerDeviceKind.mouse);
            await tester.pump();
            await g.moveTo(tester.getTopLeft(alpha.first) + const Offset(60, 6));
            await tester.pump();
            await g.up();
            await tester.pumpAndSettle();
            await tester.sendKeyDownEvent(LogicalKeyboardKey.control);
            await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
            await tester.sendKeyUpEvent(LogicalKeyboardKey.control);
            await tester.pumpAndSettle();
            expect(copied, isNotNull);
            expect(copied!.trimRight().split('\n'), ['keep', 'alpha']);

            await tester.tapAt(const Offset(5, 5));
            await tester.pumpAndSettle();
            expect(find.byKey(const ValueKey('pr-diff-split')), findsOneWidget);
            await tester.tap(find.byKey(const ValueKey('pr-diff-split')));
            await tester.pumpAndSettle();
            // Side by side, the kept line shows on both sides.
            expect(find.textContaining('keep', findRichText: true),
                findsNWidgets(2));
            await tester.tap(find.byKey(const ValueKey('pr-diff-unified')));
            await tester.pumpAndSettle();
            expect(find.textContaining('keep', findRichText: true),
                findsOneWidget);
          }));
}

Future<void> _desktop(Future<void> Function() body) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.linux;
  try {
    await body();
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

class _ThreadsClient extends DaemonClient {
  _ThreadsClient() : super('https://daemon.invalid', 'test-token');

  final _events = DeviceEventHub.local();

  @override
  DeviceEventHub get deviceEvents => _events;

  static final _items = [
    for (var i = 1; i <= 120; i++)
      OpenThread(
        id: 't$i',
        owner: 'scout',
        title: 'Thread $i',
        state: 'open',
        version: 1,
        cycle: 1,
      )
  ];

  @override
  Future<List<CoordinationAgent>> coordinationAgents() async => const [];

  @override
  Future<List<GroupSummary>> groups() async => const [];

  @override
  Future<OpenThreadPage> openThreads({
    String? owner,
    String? threadId,
    String? state,
    String? cursor,
    int? limit,
  }) async {
    if (state != 'open') {
      return const OpenThreadPage(
        items: [],
        counts: OpenThreadCounts(open: 120),
      );
    }
    final offset = cursor == null ? 0 : int.parse(cursor.substring(1));
    final take = (limit ?? 50).clamp(1, 100);
    final end = (offset + take).clamp(0, _items.length);
    return OpenThreadPage(
      items: _items.sublist(offset, end),
      nextCursor: end < _items.length ? 'c$end' : null,
      counts: const OpenThreadCounts(open: 120),
    );
  }
}

class _PrClient extends DaemonClient {
  _PrClient() : super('https://daemon.invalid', 'test-token');

  var _prCalls = 0;
  var _diffCalls = 0;
  var _stateCalls = 0;

  int get prCalls => _prCalls;
  int get diffCalls => _diffCalls;
  int get stateCalls => _stateCalls;

  static const _diff1 = '''diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,1 +1,2 @@
 keep
+alpha
''';
  static const _diff2 = '''diff --git a/lib/a.dart b/lib/a.dart
--- a/lib/a.dart
+++ b/lib/a.dart
@@ -1,1 +1,2 @@
 keep
+beta
''';

  Map<String, dynamic> _prJson(String headOid) => {
        'number': 7,
        'title': 'Audit fix',
        'author': {'login': 'me'},
        'headRefName': 'fix/audit',
        'baseRefName': 'main',
        'isDraft': false,
        'state': 'OPEN',
        'reviewDecision': '',
        'statusCheckRollup': const [],
        'additions': 1,
        'deletions': 0,
        'updatedAt': '2026-01-01T00:00:00Z',
        'url': 'https://github.com/o/r/pull/7',
        'reviewRequests': const [],
        'body': '',
        'mergeable': 'MERGEABLE',
        'mergeStateStatus': 'CLEAN',
        'createdAt': '2026-01-01T00:00:00Z',
        'headRefOid': headOid,
        'files': const [
          {
            'path': 'lib/a.dart',
            'additions': 1,
            'deletions': 0,
            'changeType': 'MODIFIED',
          }
        ],
        'commits': const [],
        'reviews': const [],
        'comments': const [],
        'threads': const [],
      };

  @override
  Future<PrDetail> githubPr(String session, int number) async {
    _prCalls++;
    return PrDetail.fromJson(_prJson(_prCalls == 1 ? 'a' : 'b'));
  }

  @override
  Future<String> githubPrDiff(String session, int number) async {
    _diffCalls++;
    return _diffCalls == 1 ? _diff1 : _diff2;
  }

  @override
  Future<void> prState(String session, int number, String action) async {
    _stateCalls++;
  }
}
