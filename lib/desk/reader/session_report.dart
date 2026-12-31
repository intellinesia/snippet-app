import 'package:flutter/material.dart';

import '../../api.dart';
import '../../chat/chat_style.dart';
import '../../chat/message_body.dart';
import '../../chat/model/classify_session.dart';
import '../../clock.dart';
import '../../desk_prefs.dart' show ChatMeasure;
import '../../desk_tokens.dart';
import '../../diff_counts.dart';
import '../../mochi.dart';
import '../../models.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_seam.dart';
import 'reader_header.dart';
import 'reader_markdown.dart' show readerStrong;

/// What the agent said last in its latest turn, and when. Null when it said
/// nothing: a report is never made up.
({String text, DateTime? at})? sessionReport(
    List<Map<String, dynamic>> events) {
  for (var i = events.length - 1; i >= 0; i--) {
    final e = events[i];
    switch (e['kind']) {
      case 'user_input' || 'steer' || 'model_error':
        return null;
      case 'assistant_text':
        final text = (e['text']?.toString() ?? '').trim();
        if (text.isEmpty || isProviderLimitLine(text)) continue;
        return (text: text, at: eventTime(e));
    }
  }
  return null;
}

/// "today, 7:56 pm", "Sunday, 7:56 pm" within the week, then the date.
String finishedWhen(DateTime at, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final days = DateTime(n.year, n.month, n.day)
      .difference(DateTime(at.year, at.month, at.day))
      .inDays;
  final label = chatDayLabel(at, now: n);
  final day = switch (days) {
    0 => 'today',
    1 => 'yesterday',
    > 1 && < 7 when at.year == n.year => label.split(',').first,
    _ => at.year == n.year ? label.split(', ').last : label,
  };
  return '$day, ${wallClock(at)}';
}

/// The header of a session: steps through the visible list on the left, the
/// way between report and transcript on the right.
class SessionReaderHeader extends StatelessWidget {
  const SessionReaderHeader({
    super.key,
    required this.itemKey,
    this.title,
    this.detail,
    this.status,
    this.onOpenSession,
    this.onOpenReport,
    this.extra = const [],
  });

  /// This session's key in the list; null for one the list never shows.
  final String? itemKey;
  final String? title;
  final String? detail;
  final Widget? status;
  final VoidCallback? onOpenSession;
  final VoidCallback? onOpenReport;
  final List<Widget> extra;

  Widget _step(String key, int delta) {
    final to = DeskSeam.instance.neighbour(key, delta);
    return ReaderIconButton(
      delta < 0 ? 'chevron-up' : 'chevron-down',
      key: ValueKey(delta < 0 ? 'reader-previous' : 'reader-next'),
      tooltip: delta < 0 ? 'Previous' : 'Next',
      onTap: to == null ? null : () => DeskSeam.instance.open?.call(to),
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: DeskSeam.instance.order,
        builder: (_, __, ___) => ReaderHeader(
          leading: [
            if (itemKey case final key?) ...[_step(key, -1), _step(key, 1)],
          ],
          title: title,
          detail: detail,
          status: status,
          actions: [
            ...extra,
            if (onOpenSession != null)
              // A quiet button: in the tab row a white one outweighed the page.
              ReaderTextButton('Open session',
                  icon: 'open-out', onTap: onOpenSession!),
            if (onOpenReport != null)
              ReaderTextButton('Open report',
                  icon: 'file-text', onTap: onOpenReport!),
            const ReaderPanelButton(),
          ],
        ),
      );
}

/// A finished session as a page: who, what, the facts, then the report.
class SessionReportView extends StatelessWidget {
  const SessionReportView({
    super.key,
    required this.client,
    required this.agentId,
    required this.agentName,
    required this.title,
    required this.report,
    this.finishedAt,
    this.session,
    this.onPullRequest,
  });

  final DaemonClient client;
  final String agentId;
  final String agentName;
  final String title;
  final String report;
  final DateTime? finishedAt;

  /// Source of the facts; each is left out when the session has none.
  final SessionInfo? session;
  final void Function(SessionPr pr)? onPullRequest;

  List<Widget> _facts() {
    final value = sans(14.5,
        height: 22 / 14.5, weight: FontWeight.w500, color: AppColors.fg1);
    final pr = session?.pr;
    final branch = (session?.branch ?? '').trim();
    final diff = session?.shownChanges;
    return [
      if (pr != null && pr.number > 0)
        ReaderFact(
          'Pull request',
          onTap: onPullRequest == null ? null : () => onPullRequest!(pr),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            AppIcon('git-pull-request-arrow', size: 16, color: AppColors.fg1),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                  ['#${pr.number}', if (pr.state.isNotEmpty) pr.state]
                      .join(' '),
                  style: value),
            ),
          ]),
        ),
      if (branch.isNotEmpty)
        ReaderFact('Branch',
            child: Tooltip(
              message: branch,
              child: Text(branch,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mono(14.5 * 0.92,
                      height: 22 / (14.5 * 0.92),
                      weight: FontWeight.w500,
                      color: AppColors.fg1)),
            )),
      if (diff != null && (diff.files > 0 || diff.added + diff.removed > 0))
        ReaderFact('Changes',
            child: Text.rich(TextSpan(style: value, children: [
              TextSpan(
                  text: '+${compactCount(diff.added)}',
                  style: TextStyle(color: Desk.linesAdded)),
              TextSpan(
                  text: ' \u2212${compactCount(diff.removed)}',
                  style: TextStyle(color: Desk.linesRemoved)),
              if (diff.files > 0)
                TextSpan(
                    text: ' in ${diff.files} '
                        '${diff.files == 1 ? 'file' : 'files'}'),
            ]))),
    ];
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final at = finishedAt;
    final facts = _facts();
    return SingleChildScrollView(
      key: const ValueKey('session-report'),
      padding: const EdgeInsets.fromLTRB(24, 48, 24, 22),
      child: ChatMeasure(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              AgentMochi(agentId, size: 28, tile: false),
              const SizedBox(width: 10),
              Flexible(
                child: Text(agentName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: readerStrong(14, height: 20 / 14)),
              ),
              const SizedBox(width: 10),
              Text(at == null ? 'Finished' : 'Finished ${finishedWhen(at)}',
                  style: sans(13, height: 20 / 13, color: Desk.time)),
            ]),
            const SizedBox(height: 12),
            Semantics(
              header: true,
              child: Text(title,
                  style:
                      readerStrong(24, height: 31 / 24, spacing: -0.024 * 24)),
            ),
            const SizedBox(height: 22),
            if (facts.isNotEmpty) ...[
              ReaderFacts(facts),
              const SizedBox(height: 26),
            ],
            ChatMessageBody(client: client, body: report, mine: false),
          ],
        ),
      ),
    );
  }
}

/// Three equal columns between two lines, four when there are more facts, on
/// as many rows as they need. Large text and narrow readers stack them.
class ReaderFacts extends StatelessWidget {
  const ReaderFacts(this.facts,
      {super.key, this.padding = const EdgeInsets.only(top: 12, bottom: 15)});
  final List<Widget> facts;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(color: Desk.factsLine);
    final scale = MediaQuery.textScalerOf(context).scale(100) / 100;
    final columns = facts.length > 3 ? 4 : 3;
    return Container(
      key: const ValueKey('session-facts'),
      padding: padding,
      decoration: BoxDecoration(border: Border(top: line, bottom: line)),
      child: LayoutBuilder(builder: (context, box) {
        final stacked = scale > 1.5 || box.maxWidth < columns * 110;
        // A narrow page with fewer facts than columns gives each fact the
        // room, so a name like "Rust PR Reviewer" keeps to one line.
        final tight = box.maxWidth < columns * 160 && facts.length < columns;
        final perRow = stacked ? 1 : (tight ? facts.length : columns);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var row = 0; row < facts.length; row += perRow) ...[
              if (row > 0) const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // A missing fact leaves its column free, so widths never move.
                  for (var i = row; i < row + perRow; i++) ...[
                    if (i > row) const SizedBox(width: 28),
                    Expanded(
                        child: i < facts.length ? facts[i] : const SizedBox()),
                  ],
                ],
              ),
            ],
          ],
        );
      }),
    );
  }
}

/// One labelled value in [ReaderFacts].
class ReaderFact extends StatelessWidget {
  const ReaderFact(this.label, {super.key, required this.child, this.onTap});
  final String label;
  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: sans(13, height: 18 / 13, color: Desk.time)),
        child,
      ],
    );
    return onTap == null
        ? body
        : Align(
            alignment: Alignment.centerLeft,
            heightFactor: 1,
            child: ReaderPressable(onTap: onTap, radius: 6, child: body));
  }
}
