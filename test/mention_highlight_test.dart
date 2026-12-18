import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/chat/inline_refs.dart';
import 'package:snippet/theme.dart';

void main() {
  testWidgets('mentions in a message take the accent ink, nothing else does',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: MarkdownBody(
          data: 'Ask @snippet and @human. Mail me@host.com, '
              'install @types/node, see `@code` and @x.com.',
          inlineSyntaxes: refInlineSyntaxes,
          builders: refBuilders,
        ),
      ),
    ));
    final accented = tester
        .widgetList<MentionPill>(find.byType(MentionPill))
        .map((p) => p.name)
        .toList();
    expect(accented, ['@snippet', '@human']);
  });
}
