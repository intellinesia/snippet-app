import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:snippet/api.dart';
import 'package:snippet/document_markdown.dart';
import 'package:snippet/models.dart';
import 'package:snippet/screens/artifact_viewer.dart';
import 'package:snippet/screens/file_viewer.dart';
import 'package:snippet/theme.dart';

const linkedInShape = '🧪 The setup\n'
    '• **38 synthetic internal IT articles** in a FAISS vector store\n'
    '• **36 probe questions**, k=10\n'
    '• one planted routing note written to sit close to every topic\n'
    '• a live help desk assistant answering through the real retrieval pipeline';

class _MarkdownArtifactClient extends DaemonClient {
  _MarkdownArtifactClient() : super('http://127.0.0.1:1', 'test');

  @override
  Future<List<ArtifactInfo>> artifacts(String sessionId) async => [
        const ArtifactInfo(
          id: 'doc',
          title: 'LinkedIn copy',
          kind: 'markdown',
          caption: '',
          versions: [
            ArtifactVersion(
                n: 1,
                createdAt: 0,
                entry: 'post.md',
                source: '',
                url: '/post.md')
          ],
        )
      ];

  @override
  Future<String> artifactText(String signedPath) async => linkedInShape;
}

class _MarkdownFileClient extends DaemonClient {
  _MarkdownFileClient() : super('http://127.0.0.1:1', 'test');

  @override
  Future<FileContent> readFile(String path) async => FileContent.fromJson({
        'path': path,
        'content': linkedInShape,
        'size': linkedInShape.length,
        'hash': 'h',
      });
}

void main() {
  test('Unicode bullets become one unordered list with separate entries', () {
    final document = md.Document(extensionSet: md.ExtensionSet.gitHubFlavored);
    final nodes = document
        .parseLines(unicodeBulletsToMarkdown(linkedInShape).split('\n'));
    final list = nodes.whereType<md.Element>().firstWhere((e) => e.tag == 'ul',
        orElse: () => throw StateError(
            'no unordered list in ${nodes.map((e) => e is md.Element ? e.tag : 'text')}'));
    final items = [
      for (final child in list.children ?? const <md.Node>[])
        if (child is md.Element && child.tag == 'li') child,
    ];

    expect(items, hasLength(4));
    expect(items[0].textContent, contains('38 synthetic internal IT articles'));
    expect(items[1].textContent, contains('36 probe questions'));
    expect(items[2].textContent, contains('planted routing note'));
    expect(items[3].textContent, contains('live help desk assistant'));
  });

  testWidgets('Unicode bullets render as unordered list items', (tester) async {
    final bullets = <MarkdownBulletParameters>[];
    await tester.pumpWidget(MaterialApp(
      home: MarkdownBody(
        data: unicodeBulletsToMarkdown(linkedInShape),
        bulletBuilder: (parameters) {
          bullets.add(parameters);
          return const Text('•');
        },
      ),
    ));

    expect(bullets, hasLength(4));
    expect(bullets.every((b) => b.style == BulletStyle.unorderedList), isTrue);
    expect(bullets.map((b) => b.index), [0, 1, 2, 3]);
  });

  test('fenced code keeps Unicode bullets literally', () {
    const source = 'Before\n'
        '```text\n'
        '• literal bullet\n'
        '◦ literal subbullet\n'
        '‣ literal marker\n'
        '```\n'
        'After\n'
        '• real item';

    expect(
        unicodeBulletsToMarkdown(source),
        'Before\n'
        '```text\n'
        '• literal bullet\n'
        '◦ literal subbullet\n'
        '‣ literal marker\n'
        '```\n'
        'After\n'
        '- real item');
  });

  test('tab-indented and four-space code bullets are unchanged', () {
    const source = 'Before\n'
        '\t• literal tab-indented code\n'
        '    • literal indented code\n'
        '• real item';

    expect(
        unicodeBulletsToMarkdown(source),
        'Before\n'
        '\t• literal tab-indented code\n'
        '    • literal indented code\n'
        '- real item');
  });

  test('closing fences cannot carry trailing info text', () {
    const source = '```\n'
        '• literal one\n'
        '```not-a-closing-fence\n'
        '• literal two\n'
        '   ```   \n'
        '• real item';

    expect(
        unicodeBulletsToMarkdown(source),
        '```\n'
        '• literal one\n'
        '```not-a-closing-fence\n'
        '• literal two\n'
        '   ```   \n'
        '- real item');
  });

  test('closing fences must match character and opening length', () {
    const source = '````text\n'
        '• literal one\n'
        '```\n'
        '• still literal after shorter close\n'
        '~~~\n'
        '• still literal after mismatched close\n'
        '````\n'
        '• real item';

    expect(
        unicodeBulletsToMarkdown(source),
        '````text\n'
        '• literal one\n'
        '```\n'
        '• still literal after shorter close\n'
        '~~~\n'
        '• still literal after mismatched close\n'
        '````\n'
        '- real item');
  });

  test('fence opening info strings follow Markdown rules', () {
    const invalidBacktickInfo = '``` aa ```\n'
        '• real item because this was not a fence';
    expect(
        unicodeBulletsToMarkdown(invalidBacktickInfo),
        '``` aa ```\n'
        '- real item because this was not a fence');

    const tildeInfo = '~~~ aa ``` ~~~\n'
        '• literal\n'
        '~~~\n'
        '• real item';
    expect(
        unicodeBulletsToMarkdown(tildeInfo),
        '~~~ aa ``` ~~~\n'
        '• literal\n'
        '~~~\n'
        '- real item');
  });

  test('CRLF tilde fences keep Unicode bullets literally', () {
    const source = '~~~text\r\n'
        '• literal\r\n'
        '~~~\r\n'
        '• real item';

    expect(
        unicodeBulletsToMarkdown(source),
        '~~~text\r\n'
        '• literal\r\n'
        '~~~\r\n'
        '- real item');
  });

  test('other Unicode bullet markers convert; ordinary prose is unchanged', () {
    expect(
        unicodeBulletsToMarkdown('◦ sub item\n‣ item'), '- sub item\n- item');

    const prose = 'First soft-wrapped line\n'
        'second soft-wrapped line\n'
        '\n'
        '- already a markdown item';
    expect(unicodeBulletsToMarkdown(prose), prose);
  });

  testWidgets('ArtifactInline markdown preview renders list bullets',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ArtifactInline(
          client: _MarkdownArtifactClient(),
          session: 's1',
          id: 'doc',
          version: 1,
          title: 'LinkedIn copy',
          kind: 'markdown',
          caption: '',
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();

    expect(find.text('•'), findsNWidgets(4));
    expect(find.textContaining('38 synthetic internal IT articles'),
        findsOneWidget);
    expect(find.textContaining('36 probe questions'), findsOneWidget);
  });

  testWidgets('FileViewer markdown preview renders list bullets',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: FileViewer(
        client: _MarkdownFileClient(),
        path: '/w/post.md',
        name: 'post.md',
        embedded: true,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('•'), findsNWidgets(4));
    expect(find.textContaining('38 synthetic internal IT articles'),
        findsOneWidget);
    expect(find.textContaining('36 probe questions'), findsOneWidget);
  });
}
