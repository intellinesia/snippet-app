import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/desk/reader/picture_stack.dart' show kStackPlainHeight;
import 'package:snippet/api.dart';
import 'package:snippet/canvas/artifact_cards.dart';
import 'package:snippet/canvas/artifact_link_card.dart';
import 'package:snippet/canvas/canvas_card_client.dart';
import 'package:snippet/canvas/canvas_models.dart'
    show CanvasFrame, CanvasRevEvent, CanvasSnapshot, canvasCount;
import 'package:snippet/canvas/canvas_screen.dart'
    show CanvasScreen, canvasBarTitle, canvasLoadMessage;
import 'package:snippet/canvas/canvas_link.dart';
import 'package:snippet/canvas/canvas_link_card.dart';
import 'package:snippet/chat/inline_refs.dart' show InlineRefChip;
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/screens/group_messaging.dart'
    show groupMarkdownWithMentions;
import 'package:snippet/theme.dart';

final Uint8List _testPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _TestCanvasCardClient implements CanvasCardClient {
  _TestCanvasCardClient({
    this.metaByRef = const {},
    this.layouts = const {},
    this.unreachable = false,
    this.unavailable = false,
  });

  final Map<String, CanvasLinkMeta> metaByRef;
  final Map<String, CanvasLayout> layouts;
  final bool unreachable;
  final bool unavailable;

  final _revController = StreamController<CanvasRevEvent>.broadcast();
  final Map<String, int> _latestRevs = {};
  int resolveCalls = 0;

  void emitRev(CanvasRevEvent event) {
    for (final id in event.frameIds) {
      _latestRevs[id] = event.rev;
    }
    _revController.add(event);
  }

  void dispose() => _revController.close();

  @override
  Stream<CanvasRevEvent> get revEvents => _revController.stream;

  @override
  Stream<void> get onReconnected => const Stream.empty();

  @override
  Future<CanvasCardActivity?> fetchCardActivity(CanvasRef ref, int rev) async =>
      const CanvasCardActivity(author: 'You', editedAt: null, comments: 2);

  @override
  Future<CanvasLinkMeta> resolveLink(CanvasRef ref) async {
    resolveCalls++;
    if (unreachable) throw const CanvasUnreachableException();
    if (unavailable) throw const CanvasUnavailableException();
    final preset = metaByRef[ref.format()];
    if (preset != null) {
      final key = ref.frameId ?? preset.frameId;
      final liveRev = ref.rev ?? _latestRevs[key] ?? preset.rev;
      return CanvasLinkMeta(
        canvasId: preset.canvasId,
        frameId: preset.frameId,
        elId: preset.elId,
        rev: liveRev,
        title: preset.title,
        thumbUrl: preset.thumbUrl,
        width: preset.width ?? 390,
        height: preset.height ?? 240,
      );
    }
    final resolvedFrame = ref.frameId ?? 'first-frame';
    final rev = ref.rev ?? _latestRevs[resolvedFrame] ?? 1;
    return CanvasLinkMeta(
      canvasId: ref.canvasId,
      frameId: resolvedFrame,
      elId: ref.elId,
      rev: rev,
      title: ref.frameId ?? ref.canvasId,
      thumbUrl: '/canvas/frames/$resolvedFrame/thumb.png?rev=$rev',
      width: 390,
      height: 240,
    );
  }

  @override
  Future<CanvasLayout?> fetchCardLayout(
    String frameId, {
    String? canvasId,
    int? rev,
  }) async =>
      layouts[frameId];

  @override
  ImageProvider imageProvider(String thumbUrl, {int? rev}) =>
      MemoryImage(_testPngBytes);
}

void main() {
  canvasLiteTests();
  canvasPinBodyTests();
  group('canvas: link parser and formatter', () {
    test('parses and formats canvas/frame without el or rev', () {
      final ref = parseCanvasRef('canvas:design-1/hero-frame');
      expect(ref, isNotNull);
      expect(ref!.canvasId, 'design-1');
      expect(ref.frameId, 'hero-frame');
      expect(ref.elId, isNull);
      expect(ref.rev, isNull);
      expect(ref.isLive, isTrue);
      expect(ref.format(), 'canvas:design-1/hero-frame');
    });

    test('parses and formats canvas/frame with rev and no el', () {
      final ref = parseCanvasRef('canvas:design-1/hero-frame@7');
      expect(ref, isNotNull);
      expect(ref!.canvasId, 'design-1');
      expect(ref.frameId, 'hero-frame');
      expect(ref.elId, isNull);
      expect(ref.rev, 7);
      expect(ref.isLive, isFalse);
      expect(ref.format(), 'canvas:design-1/hero-frame@7');
    });

    test('parses and formats canvas/frame/el without rev', () {
      final ref = parseCanvasRef('canvas:design-1/hero-frame/cta-btn');
      expect(ref, isNotNull);
      expect(ref!.canvasId, 'design-1');
      expect(ref.frameId, 'hero-frame');
      expect(ref.elId, 'cta-btn');
      expect(ref.rev, isNull);
      expect(ref.isLive, isTrue);
      expect(ref.format(), 'canvas:design-1/hero-frame/cta-btn');
    });

    test('parses and formats canvas/frame/el with rev', () {
      final ref = parseCanvasRef('canvas:design-1/hero-frame/cta-btn@12');
      expect(ref, isNotNull);
      expect(ref!.canvasId, 'design-1');
      expect(ref.frameId, 'hero-frame');
      expect(ref.elId, 'cta-btn');
      expect(ref.rev, 12);
      expect(ref.isLive, isFalse);
      expect(ref.format(), 'canvas:design-1/hero-frame/cta-btn@12');
      expect(
        formatCanvasRef(
          canvasId: 'design-1',
          frameId: 'hero-frame',
          elId: 'cta-btn',
          rev: 12,
        ),
        'canvas:design-1/hero-frame/cta-btn@12',
      );
    });

    test('parses and formats canvas-only refs with and without rev', () {
      final live = parseCanvasRef('canvas:x');
      expect(live, isNotNull);
      expect(live!.canvasId, 'x');
      expect(live.frameId, isNull);
      expect(live.elId, isNull);
      expect(live.rev, isNull);
      expect(live.isLive, isTrue);
      expect(live.format(), 'canvas:x');

      final pinned = parseCanvasRef('canvas:x@3');
      expect(pinned, isNotNull);
      expect(pinned!.canvasId, 'x');
      expect(pinned.frameId, isNull);
      expect(pinned.elId, isNull);
      expect(pinned.rev, 3);
      expect(pinned.isLive, isFalse);
      expect(pinned.format(), 'canvas:x@3');
      expect(formatCanvasRef(canvasId: 'x', rev: 3), 'canvas:x@3');
    });

    test('rejects malformed canvas refs', () {
      expect(parseCanvasRef(null), isNull);
      expect(parseCanvasRef(''), isNull);
      expect(parseCanvasRef('artifact:a/b'), isNull);
      expect(parseCanvasRef('canvas:'), isNull);
      expect(parseCanvasRef('canvas:@3'), isNull);
      expect(parseCanvasRef('canvas:x/'), isNull);
      expect(parseCanvasRef('canvas:/f'), isNull);
      expect(parseCanvasRef('canvas:c/f/'), isNull);
      expect(parseCanvasRef('canvas:c/f/el/extra'), isNull);
      expect(parseCanvasRef('canvas:c/f@'), isNull);
      expect(parseCanvasRef('canvas:c/f@abc'), isNull);
      expect(parseCanvasRef('canvas:c/f@-1'), isNull);
      expect(parseCanvasRef('canvas:c/f with space'), isNull);
    });
  });

  group('bare canvas: links', () {
    test('standalone line becomes a card; inline stays in the text', () {
      final lone = splitCanvasMarkdown('Look:\ncanvas:app/home@3\nthanks');
      expect(lone.whereType<CanvasCardSegment>().single.ref.rev, 3);
      final inline =
          splitCanvasMarkdown('See canvas:app/home/cta, then reply.');
      expect(inline.whereType<CanvasCardSegment>(), isEmpty);
      expect(inline.single, isA<CanvasTextSegment>());
    });

    test('markdown link is not duplicated and code is skipped', () {
      expect(
        splitCanvasMarkdown('[a](canvas:app/home)')
            .whereType<CanvasCardSegment>()
            .length,
        1,
      );
      expect(
        splitCanvasMarkdown('use `canvas:app/home` literally')
            .whereType<CanvasCardSegment>(),
        isEmpty,
      );
    });
  });

  testWidgets('group thread renders canvas: links in all forms, also capped',
      (tester) async {
    final fake = _TestCanvasCardClient(
      metaByRef: {
        for (final ref in [
          'canvas:app/home',
          'canvas:app/pricing/cta',
          'canvas:app/phone@2'
        ])
          ref: CanvasLinkMeta(
            canvasId: 'app',
            frameId: ref.split('/')[1].split('@').first,
            rev: 2,
            title: 'Frame ${ref.split('/')[1]}',
            thumbUrl: '/canvas/frames/x/thumb.png',
            width: 390,
            height: 240,
          ),
      },
    );
    addTearDown(fake.dispose);
    final daemon = DaemonClient('https://daemon.invalid', 'test');
    const members = {'sashy', 'buddy'};
    Widget host(String body) => MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: CanvasCardClientScope(
                client: fake,
                child: ChatMessageBody(
                  key: ValueKey(body),
                  client: daemon,
                  body: body,
                  mine: false,
                  markdown: (t) => groupMarkdownWithMentions(t, members),
                ),
              ),
            ),
          ),
        );

    // Bare on its own line, inline in a sentence, and markdown, with a mention.
    await tester.pumpWidget(host(
        '@sashy look:\ncanvas:app/home\nAlso canvas:app/pricing/cta, thanks.\n[Phone](canvas:app/phone@2)'));
    await tester.pump();
    await tester.pump();
    // Whole-line links are cards; the one inside a sentence is an inline chip.
    expect(find.byType(CanvasLinkCard), findsNWidgets(2));
    expect(find.byType(InlineRefChip), findsOneWidget);

    // A link at the prose cut must stay a card for the right frame, not swallow
    // the ellipsis.
    await tester.pumpWidget(host('${'word ' * 40}\ncanvas:app/home'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(CanvasLinkCard), findsOneWidget);
    expect(
        splitCanvasMarkdown('canvas:app/home…')
            .whereType<CanvasCardSegment>()
            .single
            .ref
            .frameId,
        'home');
  });

  group('artifact: links', () {
    test('parses ids with slashes and revisions, rejects malformed', () {
      expect(parseArtifactRef('artifact:q4-board-1a2b3c'),
          const ArtifactRef('q4-board-1a2b3c'));
      expect(parseArtifactRef('artifact:s1/conversations/c9/report@3'),
          const ArtifactRef('s1/conversations/c9/report', 3));
      expect(parseArtifactRef('artifact:'), isNull);
      expect(parseArtifactRef('artifact:../x'), isNull);
      expect(parseArtifactRef('artifact:a b'), isNull);
      expect(parseArtifactRef('artifact:a@x'), isNull);
    });

    test('whole-line markdown and bare forms split into cards', () {
      final segs = splitCanvasMarkdown(
          '[Report](artifact:s1/report)\nartifact:q4-board-1a@2\nand artifact:s2/x@2, ok\n`artifact:s/no`');
      final cards = segs.whereType<ArtifactCardSegment>().toList();
      expect(cards.map((c) => c.ref.id), ['s1/report', 'q4-board-1a']);
      expect(cards.first.title, 'Report');
      expect(cards.last.ref.rev, 2);
    });
  });

  testWidgets('artifact card resolves any kind and group chat renders it',
      (tester) async {
    final daemon = DaemonClient('https://daemon.invalid', 'test');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Column(children: [
          ArtifactLinkCard(
            title: 'x',
            artifactRef: const ArtifactRef('s1/report'),
            daemonClient: daemon,
            resolver: (id) async => ArtifactCard(
              id: id,
              kind: 'pdf',
              title: 'Q4 report',
              rev: 2,
              author: 'user',
              updatedAt: DateTime.now(),
            ),
          ),
          ChatMessageBody(
            client: daemon,
            body: '@sashy see:\n[Report](artifact:s1/report)',
            mine: false,
            markdown: (t) => groupMarkdownWithMentions(t, const {'sashy'}),
          ),
        ]),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Q4 report'), findsOneWidget);
    // One quiet line: the type, a later revision, and when.
    expect(find.textContaining('PDF · rev 2 · '), findsOneWidget);
    // The whole card opens it, so there is no separate Open button.
    expect(find.text('Open'), findsNothing);
    expect(find.byKey(const ValueKey('artifact-card-file')), findsOneWidget);
    // In a message the link shows as a preview, like anything else shared.
    expect(find.byType(ArtifactLinkCard), findsOneWidget);
    expect(find.byType(LinkedPreviews), findsOneWidget);
  });

  test('canvasCount pluralises', () {
    expect(canvasCount(1, 'frame'), '1 frame');
    expect(canvasCount(0, 'frame'), '0 frames');
    expect(canvasCount(24, 'frame'), '24 frames');
  });

  testWidgets('narrow card keeps a small type tile and a readable title',
      (tester) async {
    final daemon = DaemonClient('https://daemon.invalid', 'test');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 250,
            child: ArtifactLinkCard(
              title: 'x',
              artifactRef: const ArtifactRef('s1/report'),
              daemonClient: daemon,
              resolver: (id) async =>
                  ArtifactCard(id: id, kind: 'pdf', title: 'Q4 report', rev: 2),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    final title = tester.getRect(find.text('Q4 report'));
    expect(title.left, lessThan(80));
    expect(250 - title.left, greaterThan(150));
    expect(tester.takeException(), isNull);
  });

  testWidgets('canvas: link in chat shows its frame and follows a live link',
      (tester) async {
    final fake = _TestCanvasCardClient(
      metaByRef: {
        'canvas:app/home-screen/cta': const CanvasLinkMeta(
          canvasId: 'app',
          frameId: 'home-screen',
          elId: 'cta',
          rev: 4,
          title: 'Home screen',
          thumbUrl: '/canvas/frames/home-screen/thumb.png',
          width: 390,
          height: 240,
        ),
      },
      layouts: {
        'home-screen': const CanvasLayout(
          frameWidth: 390,
          frameHeight: 240,
          elements: {
            'cta': CanvasElementBox(x: 24, y: 120, w: 140, h: 44),
          },
        ),
      },
    );
    addTearDown(fake.dispose);

    final daemon = DaemonClient('https://daemon.invalid', 'test');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CanvasCardClientScope(
          client: fake,
          child: ChatMessageBody(
            client: daemon,
            body: '[Home screen](canvas:app/home-screen/cta)',
            mine: false,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();

    // The frame itself, with no kind, version or author line; its name is
    // for screen readers.
    expect(find.byType(CanvasLinkCard), findsOneWidget);
    expect(find.byKey(const ValueKey('canvas-cover-image')), findsOneWidget);
    expect(find.bySemanticsLabel('Home screen'), findsOneWidget);
    expect(find.text('Canvas - v4'), findsNothing);

    // A live link loads the frame again when a canvas_rev event arrives.
    final before = fake.resolveCalls;
    fake.emitRev(const CanvasRevEvent(rev: 5, frameIds: ['home-screen']));
    await tester.pump();
    await tester.pump();
    expect(fake.resolveCalls, greaterThan(before));
  });

  testWidgets('pinned @rev card ignores live events and unreachable falls back',
      (tester) async {
    final pinnedClient = _TestCanvasCardClient(
      metaByRef: {
        'canvas:app/home-screen@3': const CanvasLinkMeta(
          canvasId: 'app',
          frameId: 'home-screen',
          rev: 3,
          title: 'Pinned screen',
          thumbUrl: '/canvas/frames/home-screen/thumb.png',
          width: 390,
          height: 240,
        ),
      },
    );
    addTearDown(pinnedClient.dispose);

    final daemon = DaemonClient('https://daemon.invalid', 'test');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CanvasCardClientScope(
          client: pinnedClient,
          child: ChatMessageBody(
            client: daemon,
            body: '[Pinned screen](canvas:app/home-screen@3)',
            mine: false,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('canvas-cover-image')), findsOneWidget);

    final callsBefore = pinnedClient.resolveCalls;
    pinnedClient
        .emitRev(const CanvasRevEvent(rev: 9, frameIds: ['home-screen']));
    await tester.pump();
    expect(pinnedClient.resolveCalls, callsBefore);

    final offlineClient = _TestCanvasCardClient(unreachable: true);
    addTearDown(offlineClient.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CanvasCardClientScope(
          client: offlineClient,
          child: ChatMessageBody(
            client: daemon,
            body: '[Fallback frame](canvas:app/home-screen)',
            mine: false,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    // Unreachable keeps a small card with the icon and the author's title.
    expect(find.byKey(const ValueKey('plain-name')), findsOneWidget);
    expect(find.text('Fallback frame'), findsOneWidget);
    expect(find.byKey(const ValueKey('canvas-cover-image')), findsNothing);

    final missingClient = _TestCanvasCardClient(unavailable: true);
    addTearDown(missingClient.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CanvasCardClientScope(
          client: missingClient,
          child: ChatMessageBody(
            client: daemon,
            body: '[Deleted frame](canvas:app/missing)',
            mine: false,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
    // Missing degrades to the small card with its name, not a large one.
    expect(find.text('Deleted frame'), findsOneWidget);
    expect(find.byKey(const ValueKey('canvas-cover-image')), findsNothing);
    expect(
        tester
            .getSize(find.ancestor(
                of: find.text('Deleted frame'),
                matching: find.byType(GestureDetector)).first)
            .height,
        lessThanOrEqualTo(kStackPlainHeight + 4));
  });

  testWidgets('a card opens its canvas with its own client', (tester) async {
    final fake = _TestCanvasCardClient(metaByRef: {
      'canvas:app/home': const CanvasLinkMeta(
          canvasId: 'app',
          frameId: 'home',
          rev: 1,
          title: 'Home',
          thumbUrl: '/canvas/frames/home/thumb.png'),
    });
    addTearDown(fake.dispose);
    final daemon = DaemonClient('http://127.0.0.1:9', 'tok');
    // No DaemonScope above, as in a phone chat.
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CanvasLinkCard(
            title: 'Home',
            canvasRef: parseCanvasRef('canvas:app/home')!,
            client: fake,
            daemonClient: daemon),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Home').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.widget<CanvasScreen>(find.byType(CanvasScreen)).daemonClient,
        same(daemon));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 11));
  });

  testWidgets('canvas-only links split and render preview cards',
      (tester) async {
    final bare = splitCanvasMarkdown('canvas:x@3');
    final bareCard = bare.whereType<CanvasCardSegment>().single;
    expect(bareCard.ref.canvasId, 'x');
    expect(bareCard.ref.frameId, isNull);
    expect(bareCard.ref.rev, 3);

    final standalone = splitCanvasMarkdown('canvas:x');
    final standaloneCard = standalone.whereType<CanvasCardSegment>().single;
    expect(standaloneCard.ref.canvasId, 'x');
    expect(standaloneCard.ref.frameId, isNull);
    expect(standaloneCard.title, 'x');

    final client = _TestCanvasCardClient(
      metaByRef: {
        'canvas:x': const CanvasLinkMeta(
          canvasId: 'x',
          frameId: 'first-frame',
          rev: 4,
          title: 'Pricing board',
          thumbUrl: '/canvas/frames/first-frame/thumb.png',
          width: 390,
          height: 240,
        ),
      },
    );
    addTearDown(client.dispose);

    final daemon = DaemonClient('https://daemon.invalid', 'test');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CanvasCardClientScope(
          client: client,
          child: ChatMessageBody(
            client: daemon,
            body: '[Pricing board](canvas:x)',
            mine: false,
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();

    expect(find.byType(CanvasLinkCard), findsOneWidget);
    expect(find.bySemanticsLabel('Pricing board'), findsOneWidget);
    expect(find.byKey(const ValueKey('canvas-cover-image')), findsOneWidget);
  });

  testWidgets('canvases one after another are one row to swipe on the phone',
      (tester) async {
    final client = _TestCanvasCardClient();
    addTearDown(client.dispose);
    final daemon = DaemonClient('https://daemon.invalid', 'test');
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: CanvasCardClientScope(
          client: client,
          child: ChatMessageBody(
            client: daemon,
            body: '[Home](canvas:app/home)\n[Pricing](canvas:app/pricing)',
            mine: false,
          ),
        ),
      ),
    ));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    expect(find.byType(LinkedPreviews), findsOneWidget);
    expect(find.byKey(const ValueKey('phone-row')), findsOneWidget);
    expect(find.byType(CanvasLinkCard), findsNWidgets(2));
    // No kind, version or author line under them.
    expect(find.textContaining('Canvas'), findsNothing);
  });
}

void canvasLiteTests() {
  test('lite snapshot without html parses', () {
    final s = CanvasSnapshot.fromJson({
      'canvas_id': 'c',
      'rev': 4,
      'frames': [
        {
          'id': 'a',
          'title': 'Home',
          'x': 0,
          'y': 0,
          'w': 390,
          'h': 800,
          'rev': 1
        }
      ],
    });
    expect(s.frames.single.id, 'a');
    expect(s.rev, 4);
  });

  test('362-frame snapshot decodes, large bodies off the UI thread', () async {
    final frames = [
      for (var i = 0; i < 362; i++)
        {
          'id': 'f$i',
          'title': 'Frame $i',
          'x': i * 400.0,
          'y': 0,
          'w': 390,
          'h': 800,
          'rev': 1,
          'html': 'x' * 18000,
        }
    ];
    final body = jsonEncode({'canvas_id': 'big', 'rev': 9, 'frames': frames});
    expect(body.length, greaterThan(512 * 1024));
    final json = await decodeCanvasBody(body);
    final s = CanvasSnapshot.fromJson(json);
    expect(s.frames.length, 362);
    expect(s.frames.last.id, 'f361');
  });

  test('load failures read as real messages', () {
    expect(canvasLoadMessage(TimeoutException('x')), contains('too long'));
    expect(canvasLoadMessage('boom'), 'boom');
  });
}

void canvasPinBodyTests() {
  test('bar title follows the frame under the viewport centre', () {
    const a = CanvasFrame(
        id: 'a', title: 'CH-01_phone_chat', x: 0, y: 0, w: 400, h: 800, rev: 1);
    const b = CanvasFrame(
        id: 'b', title: 'SE-03', x: 600, y: 0, w: 1200, h: 800, rev: 1);
    const frames = [a, b];
    // Centre inside SE-03 while the phone frame is also partly visible.
    expect(
        canvasBarTitle(frames, const Rect.fromLTWH(300, 0, 1000, 800), 'Board'),
        'SE-03');
    // Several visible, centre in a gap: canvas title.
    expect(
        canvasBarTitle(frames, const Rect.fromLTWH(100, 0, 800, 800), 'Board'),
        'Board');
    // Nothing visible: canvas title.
    expect(
        canvasBarTitle(frames, const Rect.fromLTWH(5000, 0, 100, 100), 'Board'),
        'Board');
  });
}
