import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/reader/artifact_stack.dart';
import 'package:snippet/desk/reader/picture_stack.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

// Artifacts an agent showed in a row are one stack. A picture shows itself,
// a document, code or table its first lines or rows, and anything with no
// preview is a small card that names itself once.

final _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAyAAAAGQCAIAAADZR5NjAAAF6klEQVR42u3WMREAMAgAsVKZaEIiYtDAHWMi4aePrH4AANz5EgAAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAAMFgAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAAMFgAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAMFgSAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAGCwAAAwWAAABgsAwGABAGCwAAAMFgCAwQIAwGABABgsAACDBQCAwQIAMFgAAAYLAMBgAQBgsAAADBYAgMECAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAACDBQCAwQIAMFgAAAYLAACDBQBgsAAADBYAAAYLAMBgAQAYLAAAgwUAgMECADBYAAAGCwAAgwUAYLAAAAwWAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAABgsAAIMFAGCwAAAMFgAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAADBYAAAYLAMBgAQAYLAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAGCwAAAwWAIDBAgAwWAAAGCwAAIMFAGCwAAAwWAAABgsAwGABABgsAAAMFgCAwQIAMFgAABgsAACDBQBgsAAAMFgAAAYLAMBgAQBgsAAADBYAgMECADBYAAAYLAAAgwUAYLAAADBYAAAGCwDAYAEAYLAAAAwWAIDBAgDAYAEAGCwAAIMFAGCwAAAwWAAABgsAwGABALAx2oEE4otEZfkAAAAASUVORK5CYII=');

class _Machine extends DaemonClient {
  _Machine(String name) : super('http://$name', 't');
  Completer<void>? hold;
  bool brokenPicture = false;

  /// The server takes stills of web pages; the still is ready after this
  /// many lists (null: never).
  bool stills = false;
  int? stillAfter = 0;
  int lists = 0;

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async {
    await hold?.future;
    lists++;
    final ready = stillAfter != null && lists > stillAfter!;
    ArtifactInfo a(String id, String kind) => ArtifactInfo.fromJson({
          'id': id,
          'kind': kind,
          'title': id,
          'versions': [
            {
              'n': 1,
              'url': '/artifact-file/$id/1',
              if (stills && kind == 'html')
                'still_url': ready ? '/a-still/1/s/$id/v1' : null,
            }
          ],
        });
    return [
      a('shot', 'image'),
      a('notes', 'markdown'),
      a('redact', 'code'),
      a('runs', 'csv'),
      a('page', 'html'),
    ];
  }

  @override
  Future<String> artifactText(String signedPath) async => switch (signedPath) {
        '/artifact-file/notes/1' =>
          '# Release notes\n\n- **Faster** sidebar\n- Plain headings',
        '/artifact-file/redact/1' => 'fn redact(h: &mut Headers) {\n}',
        _ => 'lane,runs,failed\nrust,50,1\ndisk,12,0',
      };

  @override
  ImageProvider artifactImage(String signedPath) => brokenPicture
      ? MemoryImage(Uint8List.fromList([1, 2, 3]))
      : MemoryImage(_png);
}

StackArtifact _a(String id, String kind) => (
      session: 's-${DateTime.now().microsecondsSinceEpoch}',
      id: id,
      version: 1,
      title: id == 'shot' ? 'Transcript C, agent chat' : id,
      kind: kind,
      caption: '',
    );

Widget _app(DaemonClient m, List<StackArtifact> list) {
  final items = [for (final a in list) stackItemOf(a)];
  return MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 700,
          child: ArtifactStack(
            client: m,
            items: items,
            artifacts: {for (final a in list) stackItemOf(a).path: a},
            onOpenFile: (_) {},
          ),
        ),
      ),
    ),
  );
}

Future<void> _load(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await t.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  testWidgets('a picture loads into a card of its own shape, with no name under it',
      variant: mac, (t) async {
    final m = _Machine('pic');
    await t.pumpWidget(_app(m, [_a('shot', 'image')]));
    await _load(t);
    expect(find.byKey(const ValueKey('preview-image')), findsOneWidget);
    expect(find.byType(ArtifactPlainCard), findsNothing);
    // No name under a picture; screen readers still hear it.
    expect(find.byKey(const ValueKey('stack-name')), findsNothing);
    expect(find.bySemanticsLabel(RegExp('Transcript C, agent chat')),
        findsWidgets);
    // 800 by 400: twice as wide as tall, inside the frame.
    final card = t.getSize(find.byKey(const ValueKey('preview-image')));
    expect((card.width + 10) / (card.height + 10), closeTo(2, 0.05));
  });

  testWidgets('while it loads the card shows a loading block', variant: mac,
      (t) async {
    final m = _Machine('slow')..hold = Completer();
    await t.pumpWidget(_app(m, [_a('shot', 'image')]));
    await t.pump();
    expect(find.byKey(const ValueKey('preview-loading')), findsOneWidget);
    m.hold!.complete();
    await _load(t);
    expect(find.byKey(const ValueKey('preview-loading')), findsNothing);
  });

  testWidgets('a picture that cannot load becomes the small card', variant: mac,
      (t) async {
    final m = _Machine('broken')..brokenPicture = true;
    await t.pumpWidget(_app(m, [_a('shot', 'image')]));
    await _load(t);
    expect(find.byType(ArtifactPlainCard), findsOneWidget);
    expect(find.byKey(const ValueKey('stack-name')), findsNothing);
    expect(t.getSize(find.byType(ArtifactPlainCard)).height,
        lessThanOrEqualTo(kStackPlainHeight));
  });

  testWidgets('documents, code and tables show their first lines or rows',
      variant: mac, (t) async {
    final m = _Machine('text');
    await t.pumpWidget(_app(m, [
      _a('notes', 'markdown'),
      _a('redact', 'code'),
      _a('runs', 'csv'),
    ]));
    await _load(t);
    expect(find.textContaining('Release notes', findRichText: true),
        findsOneWidget);
    // A real list item, with no mark left in its words.
    expect(find.textContaining('Faster sidebar', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('- Faster', findRichText: true), findsNothing);
    await t.tap(find.byTooltip('Next'));
    await t.pumpAndSettle();
    await _load(t);
    expect(find.textContaining('fn redact'), findsWidgets);
    await t.tap(find.byTooltip('Next'));
    await t.pumpAndSettle();
    await _load(t);
    expect(find.byType(Table), findsWidgets);
    expect(find.text('lane'), findsWidgets);
    expect(find.text('rust'), findsWidgets);
  });

  testWidgets('a web page is a small card with its name and kind, once',
      variant: mac, (t) async {
    final m = _Machine('page');
    await t.pumpWidget(_app(m, [_a('page', 'html')]));
    await _load(t);
    expect(find.byType(ArtifactPlainCard), findsOneWidget);
    expect(find.text('page'), findsOneWidget);
    expect(find.text('Web page \u00b7 v1'), findsOneWidget);
    expect(find.byKey(const ValueKey('stack-name')), findsNothing);
    expect(t.getSize(find.byType(ArtifactPlainCard)).height,
        lessThanOrEqualTo(kStackPlainHeight));
  });

  group('phone', () {
    Widget phone(DaemonClient m, List<StackArtifact> list, {double w = 340}) =>
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: w,
                child: PhoneArtifactRow(
                  client: m,
                  items: [for (final a in list) stackItemOf(a)],
                  artifacts: {for (final a in list) stackItemOf(a).path: a},
                  onOpenFile: (_) {},
                ),
              ),
            ),
          ),
        );

    Future<void> settleImages(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 30));
      }
    }

    testWidgets('one picture fills the width at its own shape, with no name',
        (t) async {
      await t.pumpWidget(phone(_Machine('p1'), [_a('shot', 'image')]));
      await settleImages(t);
      final box = t.getSize(find.byKey(const ValueKey('phone-one')));
      expect(box.width, 340);
      // The picture is 800 by 400.
      expect(box.height, closeTo(170, 1));
      expect(find.text('Transcript C, agent chat'), findsNothing);
      expect(find.byKey(const ValueKey('phone-tile-name')), findsNothing);
      expect(find.bySemanticsLabel('Transcript C, agent chat'), findsOneWidget);
    });

    testWidgets('a document whose preview shows its title has no label',
        (t) async {
      await t.pumpWidget(phone(_Machine('p2'), [_a('notes', 'markdown')]));
      await settleImages(t);
      expect(find.text('Release notes'), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-tile-name')), findsNothing);
    });

    testWidgets('code and tables carry a small name, clear of their text',
        (t) async {
      for (final (name, kind) in const [('redact', 'code'), ('runs', 'csv')]) {
        await t.pumpWidget(phone(_Machine('p2$name'), [_a(name, kind)]));
        await settleImages(t);
        final label = find.byKey(const ValueKey('phone-tile-name'));
        expect(label, findsOneWidget, reason: kind);
        final strip = t.getRect(label);
        expect(strip.height, lessThanOrEqualTo(30));
        // The preview sits wholly above the name.
        final cover = t.getRect(find.byWidgetPredicate(
            (w) => '${w.runtimeType}' == '_ArtifactCover'));
        expect(cover.bottom, lessThanOrEqualTo(strip.top + 0.5), reason: kind);
      }
    });

    testWidgets('a web page with no picture is its icon and name', (t) async {
      await t.pumpWidget(phone(_Machine('p3'), [_a('page', 'html')]));
      await settleImages(t);
      expect(find.byKey(const ValueKey('phone-one-plain')), findsOneWidget);
      expect(find.byKey(const ValueKey('plain-name')), findsOneWidget);
    });

    testWidgets('several are one row you swipe, the next one peeking',
        (t) async {
      await t.pumpWidget(phone(_Machine('p4'), [
        _a('shot', 'image'),
        _a('notes', 'markdown'),
        _a('runs', 'csv'),
        _a('page', 'html'),
      ]));
      await settleImages(t);
      final row = find.byKey(const ValueKey('phone-row'));
      expect(row, findsOneWidget);
      final list = t.widget<ListView>(
          find.descendant(of: row, matching: find.byType(ListView)));
      expect(list.scrollDirection, Axis.horizontal);
      // Two tiles and part of a third fit.
      final first = t.getRect(find.bySemanticsLabel('Transcript C, agent chat'));
      expect(first.width, greaterThan(340 / 2.5));
      expect(first.width, lessThan(340 / 2));
      await t.drag(row, const Offset(-300, 0));
      await t.pumpAndSettle();
      final scroll = t.state<ScrollableState>(find.descendant(
          of: row, matching: find.byType(Scrollable)));
      expect(scroll.position.pixels, greaterThan(100));
    });
  });

  group('web page picture', () {
    setUp(() => kStillWaits = const [Duration(milliseconds: 40)]);

    testWidgets('a web page with a picture shows it, on desktop', variant: mac,
        (t) async {
      final m = _Machine('still1')..stills = true;
      await t.pumpWidget(_app(m, [_a('page', 'html')]));
      await _load(t);
      expect(find.byKey(const ValueKey('preview-image')), findsOneWidget);
      expect(find.byType(ArtifactPlainCard), findsNothing);
    });

    testWidgets('a new web page\'s picture is waited for', variant: mac,
        (t) async {
      final m = _Machine('still2')
        ..stills = true
        ..stillAfter = 1;
      await t.pumpWidget(_app(m, [_a('page', 'html')]));
      await _load(t);
      expect(m.lists, greaterThanOrEqualTo(2));
      expect(find.byKey(const ValueKey('preview-image')), findsOneWidget);
    });

    testWidgets('a picture that never comes leaves the icon and name',
        variant: mac, (t) async {
      final m = _Machine('still3')
        ..stills = true
        ..stillAfter = null;
      await t.pumpWidget(_app(m, [_a('page', 'html')]));
      await _load(t);
      expect(find.byType(ArtifactPlainCard), findsOneWidget);
    });

    testWidgets('on the phone, a web page fills the width with its name',
        (t) async {
      final m = _Machine('still4')..stills = true;
      final page = _a('page', 'html');
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 340,
              child: PhoneArtifactRow(
                client: m,
                items: [stackItemOf(page)],
                artifacts: {stackItemOf(page).path: page},
                onOpenFile: (_) {},
              ),
            ),
          ),
        ),
      ));
      for (var i = 0; i < 8; i++) {
        await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 30));
      }
      expect(find.byKey(const ValueKey('phone-one')), findsOneWidget);
      expect(find.byKey(const ValueKey('phone-tile-name')), findsOneWidget);
    });
  });
}
