import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:snippet/api.dart';
import 'package:snippet/desk/reader/artifact_stack.dart';
import 'package:snippet/desk/reader/picture_stack.dart' show kStackCardWidth;
import 'package:snippet/desk/reader/preview_fit.dart';
import 'package:snippet/desk/reader/preview_media.dart';
import 'package:snippet/markdown_preview.dart';
import 'package:snippet/markdown_widgets.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';

const _doc = '''# Demo script

Run time 1:23, read this over it.

| Time | Click | Say |
|---|---|---|
| 0:00 | Start on this title | This is a demo of a cleaner way to carry detail. |
| 0:09 | Point to the dotted words | The answer is one short line. |

- **Dotted words** open a note
- [The design doc](https://example.com)
''';

class _Client extends DaemonClient {
  _Client(this.files) : super('http://t', 't');
  final Map<String, ({String kind, String entry, String text})> files;
  @override
  Future<List<ArtifactInfo>> artifacts(String session) async => [
        for (final e in files.entries)
          ArtifactInfo.fromJson({
            'id': e.key,
            'title': e.key,
            'kind': e.value.kind,
            'versions': [
              {
                'n': 1,
                'entry': e.value.entry,
                'url': '/a/${e.key}/${e.value.entry}'
              }
            ],
          }),
      ];
  @override
  Future<String> artifactText(String signedPath) async =>
      files[signedPath.split('/')[2]]!.text;
}

StackArtifact _a(String id, String kind) =>
    (session: 's', id: id, version: 1, title: id, kind: kind, caption: '');

Future<void> _pump(WidgetTester t, Widget child,
    {TargetPlatform platform = TargetPlatform.macOS}) async {
  debugDefaultTargetPlatformOverride = platform;
  SharedPreferences.setMockInitialValues({});
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(800, 600);
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home:
          Material(child: Align(alignment: Alignment.topLeft, child: child))));
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _done(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  setUp(() {
    resetPdfPages();
    resetVideoStills();
    videoStill = (_, __) async => null;
  });

  test('a preview cut partway closes its code block and drops a half line', () {
    expect(
        previewMarkdown('a\n```\ncode', cutShort: false), 'a\n```\ncode\n```');
    // The cut runs through **bold: the line goes.
    expect(previewMarkdown('one\n**two is bo\nzz', cutShort: true), 'one');
    // A cut file ends at its last whole line.
    expect(previewMarkdown('one\ntwo\nthr', cutShort: true), 'one\ntwo');
  });

  test('one-line snippets read a table as words', () {
    final t = flattenMarkdown('| Time | Say |\n|---|---|\n| 0:00 | Hello |');
    expect(t, isNot(contains('|')));
    expect(t, isNot(contains('---')));
    expect(t, contains('0:00 · Hello'));
    expect(MarkdownPreview.plain('| A | B |\n|:--|--:|\n| 1 | 2 |'),
        isNot(contains('|')));
  });

  testWidgets(
      'a document preview draws a real table, lists and bold, as a '
      'page that runs past the foot', (t) async {
    await _pump(
        t,
        const SizedBox(
            width: 300,
            height: 170,
            child: ArtifactTextPreview(kind: 'markdown', text: _doc)));
    expect(find.byType(Table), findsOneWidget);
    expect(find.textContaining('|', findRichText: true), findsNothing);
    expect(find.textContaining('**', findRichText: true), findsNothing);
    // Drawn as a page that runs on past the foot, not stopped short.
    final card = t.getRect(find.byKey(const ValueKey('preview-markdown')));
    final last = t.getRect(find.text('The design doc', findRichText: true));
    expect(last.bottom, greaterThan(card.bottom - 20));
    await _done(t);
  });

  testWidgets(
      'a single preview on desktop sits in the middle of the column, with a '
      'thin outline, no print border and no name under it', (t) async {
    final c = _Client({'doc': (kind: 'markdown', entry: 'd.md', text: _doc)});
    final a = _a('doc', 'markdown');
    final item = stackItemOf(a);
    await _pump(
        t,
        SizedBox(
          width: 700,
          child: ArtifactStack(
              client: c,
              items: [item],
              artifacts: {item.path: a},
              onOpenFile: (_) {}),
        ));
    final card = find.byKey(const ValueKey('preview-markdown'));
    expect(card, findsOneWidget);
    expect(t.getCenter(card).dx, closeTo(350, 2), reason: 'centred');
    expect(find.byKey(const ValueKey('stack-name')), findsNothing);
    // No light frame padding the preview in.
    final outer = find.ancestor(of: card, matching: find.byType(Padding)).first;
    expect((t.widget<Padding>(outer).padding as EdgeInsets).left, isNot(5));
    await _done(t);
  });

  testWidgets('a phone reads a video\'s first frame and its length once, '
      'and keeps the play tile when it can\'t', (t) async {
    var asked = 0;
    late ui.Image frame;
    await t.runAsync(() async {
      final r = ui.PictureRecorder();
      Canvas(r).drawRect(const Rect.fromLTWH(0, 0, 32, 18),
          Paint()..color = const Color(0xFF3366FF));
      frame = await r.endRecording().toImage(32, 18);
    });
    final png = (await t.runAsync(
            () => frame.toByteData(format: ui.ImageByteFormat.png)))!
        .buffer
        .asUint8List();
    videoStill = (_, __) async {
      asked++;
      return (jpeg: png, length: const Duration(seconds: 83));
    };
    addTearDown(() {
      resetVideoStills();
      videoStill = (_, __) async => null;
    });
    final c = _Client({'v': (kind: 'file', entry: 'demo.mp4', text: '')});
    final a = _a('v', 'file');
    final item = stackItemOf(a);
    Widget row() => SizedBox(
        width: 380,
        child: PhoneArtifactRow(
            client: c,
            items: [item],
            artifacts: {item.path: a},
            onOpenFile: (_) {}));
    await _pump(t, row(), platform: TargetPlatform.android);
    expect(find.byKey(const ValueKey('video-still')), findsOneWidget);
    expect(find.text('1:23'), findsOneWidget);
    await _done(t);
    await _pump(t, row(), platform: TargetPlatform.android);
    expect(asked, 1, reason: 'read once, then kept');
    await _done(t);

    resetVideoStills();
    videoStill = (_, __) async => null;
    await _pump(t, row(), platform: TargetPlatform.android);
    expect(find.byKey(const ValueKey('video-still')), findsNothing);
    expect(find.byKey(const ValueKey('video-play')), findsOneWidget);
    await _done(t);
  });

  testWidgets(
      'a PDF shows its first page; one that will not open keeps its '
      'icon card', (t) async {
    late ui.Image page;
    await t.runAsync(() async {
      final r = ui.PictureRecorder();
      Canvas(r).drawRect(const Rect.fromLTWH(0, 0, 60, 84),
          Paint()..color = const Color(0xFFFFFFFF));
      page = await r.endRecording().toImage(60, 84);
    });
    pdfFirstPage = (_, __) async => page;
    final c = _Client({'p': (kind: 'pdf', entry: 'sheet.pdf', text: '')});
    final a = _a('p', 'pdf');
    final item = stackItemOf(a);
    Widget stack() => SizedBox(
        width: 700,
        child: ArtifactStack(
            client: c,
            items: [item],
            artifacts: {item.path: a},
            onOpenFile: (_) {}));
    await _pump(t, stack());
    expect(find.byKey(const ValueKey('pdf-first-page')), findsOneWidget);
    await _done(t);

    resetPdfPages();
    pdfFirstPage = (_, __) async => null;
    final b = _a('q', 'pdf');
    final c2 = _Client({'q': (kind: 'pdf', entry: 'locked.pdf', text: '')});
    final item2 = stackItemOf(b);
    await _pump(
        t,
        SizedBox(
            width: 700,
            child: ArtifactStack(
                client: c2,
                items: [item2],
                artifacts: {item2.path: b},
                onOpenFile: (_) {})));
    expect(find.byKey(const ValueKey('pdf-first-page')), findsNothing);
    expect(find.byKey(const ValueKey('plain-name')), findsOneWidget);
    await _done(t);
  });

  for (final phone in [false, true]) {
    testWidgets(
        'a video stored as a plain file shows as a video, with a play button '
        '(${phone ? 'phone' : 'desktop'})', (t) async {
      final c = _Client({'v': (kind: 'file', entry: 'demo.mp4', text: '')});
      final a = _a('v', 'file');
      final item = stackItemOf(a);
      await _pump(
          t,
          SizedBox(
            width: 380,
            child: phone
                ? PhoneArtifactRow(
                    client: c,
                    items: [item],
                    artifacts: {item.path: a},
                    onOpenFile: (_) {})
                : ArtifactStack(
                    client: c,
                    items: [item],
                    artifacts: {item.path: a},
                    onOpenFile: (_) {}),
          ),
          platform: phone ? TargetPlatform.android : TargetPlatform.linux);
      expect(find.byKey(const ValueKey('video-play')), findsOneWidget);
      expect(find.text('File'), findsNothing);
      // A tile showing its content carries no name.
      expect(find.byKey(const ValueKey('phone-tile-name')), findsNothing);
      expect(find.byKey(const ValueKey('stack-name')), findsNothing);
      await _done(t);
    });
  }

  testWidgets(
      'several previews: one card size, the front one centred, the controls '
      'centred under it and no name line',
      (t) async {
    final c = _Client({
      'a': (kind: 'markdown', entry: 'a.md', text: _doc),
      'b': (kind: 'markdown', entry: 'b.md', text: _doc),
    });
    final a = _a('a', 'markdown'), b = _a('b', 'markdown');
    final ia = stackItemOf(a), ib = stackItemOf(b);
    await _pump(
        t,
        SizedBox(
          width: 700,
          child: ArtifactStack(
              client: c,
              items: [ia, ib],
              artifacts: {ia.path: a, ib.path: b},
              onOpenFile: (_) {}),
        ));
    final cards = find.byKey(const ValueKey('preview-markdown'));
    expect(cards, findsNWidgets(2));
    final rects = [for (final e in cards.evaluate()) t.getRect(find.byWidget(e.widget))];
    final front = rects.reduce((a, b) => a.width >= b.width ? a : b);
    expect(front.width, closeTo(kStackCardWidth, 1));
    expect(front.center.dx, closeTo(350, 2));
    expect(find.byKey(const ValueKey('stack-name')), findsNothing);
    final count = t.getCenter(find.text('1 of 2'));
    expect(count.dx, closeTo(front.center.dx, 30));
    await _done(t);
  });
}
