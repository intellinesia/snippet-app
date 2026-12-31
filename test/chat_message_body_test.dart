import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/message_body.dart';
import 'package:snippet/media_views.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/chat/pdf_files.dart';

void main() {
  testWidgets('a sent voice note shows as a player, not its markers',
      (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    const body = '[attached file — read it at this exact path: /tmp/x.m4a]\n\n'
        '[Audio transcript for /tmp/x.m4a]\nThe draft link please.';
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ChatMessageBody(client: client, body: body, mine: true),
      ),
    ));
    expect(find.byType(VoiceNote), findsOneWidget);
    expect(find.textContaining('exact path'), findsNothing);
    expect(find.textContaining('Audio transcript for'), findsNothing);
  });

  testWidgets('incoming sent attachments render instead of disappearing',
      (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    const body = 'Here is the file you asked for.\n\n'
        '[attached image — open or download it: /tmp/incoming.png]\n'
        '[attached file — open or download it: /tmp/notes.pdf]';
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ChatMessageBody(client: client, body: body, mine: false),
      ),
    ));
    expect(find.byType(ImageGallery), findsOneWidget);
    // A PDF shows its first page, as a PDF artifact does.
    expect(find.byType(MessagePdfStack), findsOneWidget);
    expect(find.textContaining('attached image'), findsNothing);
    expect(find.textContaining('attached file'), findsNothing);
    expect(find.text('Here is the file you asked for.'), findsOneWidget);
  });

  testWidgets('legacy literal backslash-n renders as line breaks outside code',
      (tester) async {
    final client = DaemonClient('https://daemon.invalid', 'test');
    const body = r'Cut ready\n\nNotes:\n- grade warmer\n- trim intro'
        '\n'
        r'Run `ffmpeg -i a\n` then:\n```'
        '\n'
        r'echo "x\ny"'
        '\n```';
    await tester.pumpWidget(MaterialApp(
      theme: buildAppTheme(),
      home: Scaffold(
        body: ChatMessageBody(client: client, body: body, mine: false),
      ),
    ));
    final all = [
      for (final e in find.byType(RichText).evaluate())
        (e.widget as RichText).text.toPlainText(),
      for (final e in find.byType(SelectableText).evaluate())
        (e.widget as SelectableText).textSpan?.toPlainText() ?? '',
    ].join('|');
    expect(all, contains('Cut ready'));
    expect(all, contains('grade warmer'));
    expect(all, isNot(contains(r'Cut ready\n')));
    expect(all, isNot(contains(r'\n- ')));
    expect(all, contains(r'ffmpeg -i a\n'));
    expect(all, contains(r'echo "x\ny"'));
    expect(find.text('Notes:'), findsOneWidget);
  });
}
