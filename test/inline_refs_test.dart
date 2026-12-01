import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:snippet/api.dart';
import 'package:snippet/chat/inline_refs.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/chat_links.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/toast.dart';
import 'package:snippet/widgets.dart' show Bubble;

const _task = '1a2b3c4d-0000-4000-8000-00000000abcd';

class _FakeResolver implements InlineRefResolver {
  _FakeResolver(this.byKey);
  final Map<String, RefInfo?> byKey;
  final calls = <String>[];

  @override
  Future<RefInfo?> resolve(InlineRef ref) async {
    calls.add(ref.cacheKey);
    return byKey[ref.cacheKey];
  }
}

String _html(String text) => md.markdownToHtml(text,
    inlineSyntaxes: refInlineSyntaxes,
    extensionSet: md.ExtensionSet.gitHubFlavored);

List<String> _refs(String text) => [
      for (final m
          in RegExp(r'<snippet-ref href="([^"]+)"').allMatches(_html(text)))
        m.group(1)!,
    ];

Widget _host(Widget child, {InlineRefResolver? resolver, double? width}) =>
    MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: InlineRefResolverScope(
          resolver: resolver ?? _FakeResolver(const {}),
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    );

Future<void> _shot(WidgetTester t, String name) async {
  const dir = String.fromEnvironment('SHOT_DIR');
  if (dir.isEmpty) return;
  await t.runAsync(() async {
    final b = t.renderObject<RenderRepaintBoundary>(
        find.byKey(const ValueKey('inline-refs-shot')));
    final img = await b.toImage(pixelRatio: 2);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    File('$dir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

void main() {
  group('parseInlineRef', () {
    test('parses every kind and keeps the original href', () {
      final c = parseInlineRef('canvas:board/f1@3')!;
      expect((c.kind, c.id, c.href),
          (InlineRefKind.canvas, 'board', 'canvas:board/f1@3'));
      final a = parseInlineRef('artifact:s1/report@2')!;
      expect((a.kind, a.id), (InlineRefKind.artifact, 's1/report'));
      expect(parseInlineRef('task:task:$_task')!.id, _task);
      expect(parseInlineRef('session:8b9248d5')!.kind, InlineRefKind.session);
      expect(parseInlineRef('agent:acra')!.kind, InlineRefKind.agent);
      final th = parseInlineRef('thread:group:g1')!;
      expect((th.kind, th.id, th.noun),
          (InlineRefKind.thread, 'group:g1', 'group'));
      expect(parseInlineRef('https://x.dev'), isNull);
      expect(parseInlineRef('canvas:'), isNull);
    });

    test('bare refs reject ids that read as prose', () {
      expect(parseInlineRef('task:fix', bare: true), isNull);
      expect(parseInlineRef('task:fix'), isNotNull);
      expect(parseInlineRef('session:later', bare: true), isNull);
      expect(parseInlineRef('task:$_task', bare: true), isNotNull);
    });
  });

  group('markdown syntax', () {
    test('markdown links and bare refs become chips in place', () {
      expect(
        _refs('See [Plan](task:$_task), canvas:board/f1@3 and agent:acra.'),
        ['task:$_task', 'canvas:board/f1@3', 'agent:acra'],
      );
      expect(_refs('(session:8b9248d5) or thread:group:g1!'),
          ['session:8b9248d5', 'thread:group:g1']);
      expect(_html('[Plan](task:$_task)'), contains('>Plan</snippet-ref>'));
    });

    test('inline code, fences, urls and embedded words are left alone', () {
      expect(_refs('use `task:$_task` or `[x](canvas:a/b)`'), isEmpty);
      expect(_refs('```\ncanvas:board/f1\nagent:acra\n```'), isEmpty);
      expect(_refs('https://x.dev/task:$_task and mytask:$_task'), isEmpty);
      expect(_refs('The next task: write tests'), isEmpty);
      expect(_refs('[Docs](https://x.dev) ok'), isEmpty);
    });
  });

  test('task room thread ids parse as thread links', () {
    expect(parseChatLink('thread:task:$_task'),
        (kind: ChatLinkKind.thread, id: 'task:$_task'));
  });

  group('rendering', () {
    final daemon = DaemonClient('https://daemon.invalid', 'test');

    testWidgets('chips sit inside the paragraph with resolved titles',
        (tester) async {
      final resolver = _FakeResolver({
        'task:$_task': const RefInfo(title: 'Ship inline refs'),
        'agent:acra': const RefInfo(title: 'Acra'),
      });
      await tester.pumpWidget(_host(
        ChatMessageBody(
          client: daemon,
          mine: false,
          body:
              'Picked up task:$_task with agent:acra, see [Board](canvas:b/f1@3).',
        ),
        resolver: resolver,
        width: 600,
      ));
      await tester.pump();
      expect(find.byType(InlineRefChip), findsNWidgets(3));
      expect(find.text('Ship inline refs'), findsOneWidget);
      expect(find.text('Acra'), findsOneWidget);
      expect(find.text('Board'), findsOneWidget);
      // One paragraph: every chip is a WidgetSpan of the same RichText.
      final paragraphs = find.ancestor(
          of: find.byType(InlineRefChip), matching: find.byType(RichText));
      final owners = {
        for (final e in paragraphs.evaluate())
          if ((e.widget as RichText).text.toPlainText().contains('Picked up')) e
      };
      expect(owners, hasLength(1));
      for (final chip in find.byType(InlineRefChip).evaluate()) {
        expect(tester.getSize(find.byWidget(chip.widget)).height, lessThan(26));
      }
    });

    testWidgets('missing target is a small unavailable chip with a tooltip',
        (tester) async {
      resetToastsForTest();
      final resolver = _FakeResolver({
        'artifact:s1/gone': const RefInfo.missing(),
      });
      await tester.pumpWidget(_host(
        ChatMessageBody(
          client: daemon,
          mine: false,
          body: 'The draft at [Old report](artifact:s1/gone) was replaced.',
        ),
        resolver: resolver,
        width: 600,
      ));
      await tester.pump();
      expect(find.text('Old report'), findsOneWidget);
      expect(find.text(' · unavailable'), findsOneWidget);
      expect(tester.getSize(find.byType(InlineRefChip)).height, lessThan(26));
      expect(
          find.byWidgetPredicate((w) =>
              w is Tooltip &&
              (w.message ?? '').startsWith('Artifact unavailable')),
          findsOneWidget);
      await tester.tap(find.byType(InlineRefChip));
      await tester.pump();
      expect(
          find.text('That artifact is no longer available.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      resetToastsForTest();
    });

    testWidgets('archived targets show their state', (tester) async {
      resetToastsForTest();
      final resolver = _FakeResolver({
        'thread:group:g1': const RefInfo(title: 'Old group', archived: true),
        'session:8b9248d5': const RefInfo(title: 'Wire chips', archived: true),
      });
      await tester.pumpWidget(_host(
        ChatMessageBody(
            client: daemon,
            mine: false,
            body: 'See thread:group:g1 and session:8b9248d5.'),
        resolver: resolver,
        width: 600,
      ));
      await tester.pump();
      expect(find.text('Old group'), findsOneWidget);
      expect(find.text(' · archived'), findsOneWidget);
      expect(find.text('Wire chips'), findsOneWidget);
      expect(find.text(' · ended'), findsOneWidget);
      expect(find.text(' · unavailable'), findsNothing);
      expect(
          find.byWidgetPredicate(
              (w) => w is Tooltip && w.message == 'Open group (archived)'),
          findsOneWidget);
    });

    testWidgets('resolver results drive chip titles and unavailability',
        (tester) async {
      ResolvedRef ok(String ref, String kind, String title) =>
          ResolvedRef(ref: ref, kind: kind, status: 'ok', title: title);
      const hidden = 'thread:direct:human:local|agent:x1';
      final refs = {
        'session:8b9248d5': ok('session:8b9248d5', 'session', 'Real title'),
        hidden: const ResolvedRef(
            ref: hidden,
            kind: 'thread',
            status: 'unavailable',
            errorCode: 'not_found'),
      };
      final resolver = _FakeResolver({
        for (final e in refs.entries)
          parseInlineRef(e.key)!.cacheKey:
              RefInfo.fromResolved(parseInlineRef(e.key)!, e.value),
      });
      await tester.pumpWidget(_host(
        ChatMessageBody(
            client: daemon,
            mine: false,
            body: 'Resume session:8b9248d5 from $hidden'),
        resolver: resolver,
        width: 600,
      ));
      await tester.pump();
      expect(find.text('Real title'), findsOneWidget);
      expect(find.text('Chat'), findsOneWidget);
      expect(find.text(' · unavailable'), findsOneWidget);
      expect(find.textContaining('agent:x1'), findsNothing);
    });

    testWidgets('unknown session chips stay tappable', (tester) async {
      resetToastsForTest();
      await tester.pumpWidget(_host(
        ChatMessageBody(
            client: daemon,
            mine: false,
            body:
                'See [the lane](session:x1/conversations/c1/lanes/lane-ab12)'),
        width: 600,
      ));
      await tester.pump();
      expect(find.text(' · unavailable'), findsNothing);
      await tester.tap(find.byType(InlineRefChip));
      await tester.pump();
      expect(find.textContaining('no longer available'), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      resetToastsForTest();
    });

    testWidgets('unresolved bare refs keep a short readable label',
        (tester) async {
      await tester.pumpWidget(_host(
        ChatMessageBody(
            client: daemon, mine: true, body: 'Resume session:8b9248d5 later'),
        width: 600,
      ));
      await tester.pump();
      expect(find.text('Session 8b9248d5'), findsOneWidget);
    });

    testWidgets('transcript bubbles and selectable task-room text render chips',
        (tester) async {
      await tester.pumpWidget(_host(
        Column(mainAxisSize: MainAxisSize.min, children: [
          Bubble(
              mine: true, text: 'Check thread:group:g1 please', client: daemon),
          MarkdownBody(
            data: 'Handed to agent:acra',
            selectable: true,
            inlineSyntaxes: refInlineSyntaxes,
            builders: refBuilders,
          ),
        ]),
        width: 600,
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Group chat'), findsOneWidget);
      expect(find.byType(InlineRefChip), findsNWidgets(2));
    });

    for (final phone in [false, true]) {
      testWidgets(
          'long titles stay compact at ${phone ? 'phone' : 'desktop'} width',
          (tester) async {
        if (phone) debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize =
            phone ? const Size(390, 844) : const Size(1200, 800);
        addTearDown(tester.view.reset);
        final resolver = _FakeResolver({
          'task:$_task': RefInfo(title: 'A very long task title ' * 6),
          'canvas:gone': const RefInfo.missing(),
        });
        await tester.pumpWidget(RepaintBoundary(
          key: const ValueKey('inline-refs-shot'),
          child: _host(
            Padding(
              padding: const EdgeInsets.all(16),
              child: ChatMessageBody(
                client: daemon,
                mine: false,
                body:
                    'Done: task:$_task is merged, [the old board](canvas:gone) '
                    'is archived, and agent:acra will follow up in '
                    '[the session](session:8b9248d5).',
              ),
            ),
            resolver: resolver,
            width: phone ? 390 : 720,
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byType(InlineRefChip), findsNWidgets(4));
        for (final e in find.byType(InlineRefChip).evaluate()) {
          final size = tester.getSize(find.byWidget(e.widget));
          expect(size.width, lessThanOrEqualTo(282));
          expect(size.height, lessThan(26));
        }
        await _shot(tester, 'inline-refs-${phone ? 'phone' : 'desktop'}');
        debugDefaultTargetPlatformOverride = null;
      });
    }
  });
}
