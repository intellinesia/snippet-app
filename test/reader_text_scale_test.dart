import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snippet/api.dart';
import 'package:snippet/chat/desktop_rich_cards.dart';
import 'package:snippet/chat/ledger_line.dart';
import 'package:snippet/composer/desktop_composer.dart';
import 'package:snippet/desk/reader/reader_header.dart';
import 'package:snippet/desk/reader/reader_bubble.dart';
import 'package:snippet/desk/reader/reader_post.dart';
import 'package:snippet/desk/reader/reader_search.dart';
import 'package:snippet/desk/reader/session_report.dart';
import 'package:snippet/models.dart';
import 'package:snippet/theme.dart';
import 'package:snippet/tool_activity.dart';
import 'package:snippet/transcript.dart';

void _noop() {}

DeskQueueEntry _queued(String label) => DeskQueueEntry(
    label: label, onSendNow: _noop, onEdit: _noop, onRemove: _noop);

/// Every text surface the reader owns, by name.
Map<String, Widget Function()> _surfaces() => {
      'chat header': () => ReaderHeader(
            title: 'Harness Improvements',
            detail: 'Acra, Duke and Sashy',
            status: const ReaderNeedsYou(),
            actions: [
              ReaderIconButton('search', tooltip: 'Search', onTap: _noop),
              const ReaderPanelButton(),
            ],
          ),
      'session header': () =>
          const SessionReaderHeader(itemKey: 'session:a', onOpenSession: _noop),
      'search bar': () => ReaderHeader(
          child: ReaderSearchBar(
              search: ReaderSearch(rows: () => const [], onShow: (_) {}),
              partial: true)),
      'agent message': () => const ReaderBubble(
          mine: false,
          speakerId: 'acra',
          name: 'Acra',
          time: '1:01 am',
          quote: ReaderQuote(text: 'Can you also get me the apk'),
          child: Text('On it')),
      'your message': () => const ReaderBubble(
          mine: true,
          name: 'You', time: '1:17 am', note: 'Sending', child: Text('Go')),
      'report': () => SizedBox(
            height: 600,
            child: SessionReportView(
              client: DaemonClient('https://daemon.invalid', 't'),
              agentId: 'acra',
              agentName: 'An agent with a rather long display name',
              title: 'Fix false group outage failover profile check',
              report: 'All tests passed.\n\n- One\n- Two',
              finishedAt: DateTime(2026, 12, 20, 19, 56),
              session: SessionInfo.fromJson({
                'id': 'a',
                'branch': 'snippet/2df582f5-with-a-long-name',
                'total_changes': {'files': 3, 'added': 6100, 'removed': 1500},
                'pr': {'number': 356, 'state': 'merged'},
              }),
            ),
          ),
      'composer': () => DeskComposerCard(
            field: TextField(
                style: DeskComposerCard.fieldStyle,
                decoration: DeskComposerCard.decoration('Message Acra')),
            attach: ReaderIconButton('plus', tooltip: 'Attach', onTap: _noop),
            action: const DeskSendButton(onTap: _noop),
          ),
      'queue': () => DeskQueueCard(
          entries: [_queued('First message'), _queued('Second message')],
          onClear: _noop,
          onSendAll: _noop),
      'pinned question': () => DeskPinCard(
              icon: 'hand',
              iconColor: AppColors.run,
              eyebrow: 'Needs your approval',
              children: [
                DeskOption(
                    keyLabel: '1',
                    label: 'Ship it',
                    detail: 'Merge and deploy',
                    selected: true,
                    onTap: _noop),
              ]),
      'running line': () => const DeskComposerRunningLine(queued: 2),
      'file': () => const DesktopFileChip(
          icon: 'file-text', name: 'report.pdf', sizeLabel: '1.2 MB'),
      'button': () => const DesktopRichButton('Open', onTap: _noop),
      for (final s in DesktopAttachmentState.values)
        'attachment ${s.name}': () => DesktopSentAttachmentRow(
            icon: 'file-text', name: 'report.pdf', state: s),
      'pasted text': () => const DesktopPastedTextCard(text: 'one\ntwo\nthree'),
      'link': () => const DesktopLinkPreviewCard(
          url: 'https://example.com',
          title: 'A page title',
          host: 'example.com',
          snippet: 'What the page is about'),
      'diff': () => const DesktopMarkdownDiffCard(
          diff: '-old\n+new', file: 'lib/a.dart', initiallyExpanded: true),
      'pull request': () => const DesktopPullRequestCard(
          number: 42,
          title: 'Tighten desktop cards',
          state: DesktopPullRequestState.checksFailing,
          checksPassed: 2,
          checksTotal: 4),
      'commit': () => const DesktopCommitCard(
          hash: 'abc1234', message: 'Align desktop rich cards'),
      'transcript': () =>
          const DesktopVoiceTranscriptCard(lines: ['first', 'second']),
      'finished steps': () => _finishedSteps(),
      'running step': () => LedgerLiveScope(
          startedAt: null,
          onStop: _noop,
          child: LedgerStrip(rows: const [], steps: [
            ToolStep(
                tool: 'bash',
                args: const {'command': 'cargo test'},
                startMs: DateTime.now().millisecondsSinceEpoch)
          ])),
    };

Widget _finishedSteps() {
  final step = ToolStep(
      tool: 'bash',
      args: const {'command': 'cargo test'},
      result: const {'exit_code': 0});
  return LedgerLine(
      rows: [DenseToolRow(step)], steps: [step], open: false, onTap: _noop);
}

void main() {
  for (final MapEntry(key: name, value: build) in _surfaces().entries) {
    testWidgets('at 200% text nothing in the $name is cut', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(704, 900);
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        home: Builder(
          builder: (c) => MediaQuery(
            data: MediaQuery.of(c)
                .copyWith(textScaler: const TextScaler.linear(2)),
            child: Scaffold(
              body: Align(alignment: Alignment.topLeft, child: build()),
            ),
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 50));
      final overflow = t.takeException();
      // A fixed height squeezes text without any overflow error, so compare
      // each paragraph with the height it wants at the width it got.
      final cut = [
        for (final p in t.renderObjectList<RenderParagraph>(
            find.byType(RichText, skipOffstage: false)))
          // Icons are private-use glyphs in a square of their own.
          if (!RegExp(r'^[\uE000-\uF8FF\u{F0000}-\u{10FFFF}]$', unicode: true)
                  .hasMatch(p.text.toPlainText()) &&
              p.getMaxIntrinsicHeight(p.size.width) > p.size.height + 0.5)
            '"${p.text.toPlainText()}" ${p.size.height} of '
                '${p.getMaxIntrinsicHeight(p.size.width)}'
      ];
      await t.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      expect(overflow, isNull);
      expect(cut, isEmpty);
    });
  }

  testWidgets('finished steps grow with the text once, not twice', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    await t.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: Scaffold(
                body: Align(
                    alignment: Alignment.topLeft, child: _finishedSteps())))));
    final height = t.getRect(find.textContaining('Ran')).height;
    await t.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
    expect(height, lessThan(40));
  });
}
