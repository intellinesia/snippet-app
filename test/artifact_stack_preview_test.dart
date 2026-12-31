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

  @override
  Future<List<ArtifactInfo>> artifacts(String session) async {
    await hold?.future;
    ArtifactInfo a(String id, String kind) => ArtifactInfo.fromJson({
          'id': id,
          'kind': kind,
          'title': id,
          'versions': [
            {'n': 1, 'url': '/artifact-file/$id/1'}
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
    expect(find.text('Release notes'), findsOneWidget);
    expect(find.text('•  Faster sidebar'), findsOneWidget);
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
}
