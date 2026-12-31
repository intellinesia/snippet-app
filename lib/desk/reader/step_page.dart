import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme.dart';
import '../../tool_activity.dart';
import '../../tool_views.dart';
import '../../widgets.dart';
import '../desk_search_field.dart';
import 'reader_header.dart' show ReaderIconButton;
import 'work_log.dart'
    show RunningClock, WorkState, isFailureLine, stepOutput, stepTook, workState;

/// A step as the transcript last saw it. [live] is false once nothing can
/// still finish it. [attached] drops when its row is gone, and with it any
/// further news of a running call.
typedef LiveStep = ({ToolStep step, bool live, bool attached});

/// One step of the work log in full: its command, output and error.
class StepPage extends StatefulWidget {
  const StepPage(
      {super.key, required this.live, required this.command, this.onClose});
  final ValueListenable<LiveStep> live;

  /// Shows the command and its output, line by line.
  final bool command;
  final VoidCallback? onClose;

  @override
  State<StepPage> createState() => _StepPageState();
}

class _StepPageState extends State<StepPage> {
  static const _short = 60;
  static const _widest = 2000;
  final _scroll = ScrollController();
  final _across = ScrollController();
  final _middle = GlobalKey();
  late ToolStep _step = widget.live.value.step;

  /// Output then error, each under its heading.
  late List<({String text, bool heading, bool error})> _lines = _read();
  late int _from = _opensAt();
  late int _longest = _longestLine();
  String _find = '';

  List<({String text, bool heading, bool error})> _read() {
    if (!widget.command) return const [];
    final out = shownLines(_step.stdout);
    var err = shownLines(_step.data?['stderr']);
    if (_step.skipped) {
      err = shownLines(_step.skippedMessage);
    } else if (out.isEmpty && err.isEmpty) {
      final r = _step.result;
      final e = r is Map ? r['error'] : null;
      err = shownLines(e is Map ? e['message'] : e);
    }
    // No headings: what came back, then the error output in red.
    // The first error line carries the error output's Copy (heading true).
    return [
      for (final l in out) (text: l, heading: false, error: false),
      for (final (i, l) in err.indexed)
        (text: l, heading: i == 0 && out.isNotEmpty, error: true),
    ];
  }

  /// The line a long output opens at: its first error, else near its end.
  int _opensAt() {
    if (_lines.length <= _short) return 0;
    final error = _step.failed || verifyOutputFailed(_step)
        ? _lines.indexWhere((l) => isFailureLine(l.text))
        : -1;
    return error >= 0 ? error : _lines.length - _short;
  }

  void _toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });

  void _update() {
    final follow = !_scroll.hasClients || _scroll.position.extentAfter < 24;
    setState(() {
      _step = widget.live.value.step;
      _lines = _read();
      _from = _opensAt();
      _longest = _longestLine();
    });
    if (follow) _toEnd();
  }

  @override
  void initState() {
    super.initState();
    widget.live.addListener(_update);
    if (_from > 0 && _from == _lines.length - _short) _toEnd();
  }

  @override
  void dispose() {
    widget.live.removeListener(_update);
    _scroll.dispose();
    _across.dispose();
    super.dispose();
  }

  static TextStyle _mono(Color color) =>
      codeMono(12, height: 18 / 12, color: color);

  /// Columns [text] takes: wide scripts and emoji fill two.
  static int _columns(String text) {
    var n = 0;
    for (final r in text.runes) {
      n += r >= 0x1100 ? 2 : 1;
    }
    return n;
  }

  int _longestLine() =>
      _lines.fold(0, (n, l) => math.max(n, _columns(l.text)));

  void _setFind(String find) {
    setState(() => _find = find);
    // Short lines would sit out of view to the left.
    if (_across.hasClients) _across.jumpTo(0);
  }

  Widget _line(({String text, bool heading, bool error}) l) {
    final text = Text(l.text.isEmpty ? ' ' : l.text,
        softWrap: _columns(l.text) > _widest,
        style: _mono(l.error ? AppColors.fault : AppColors.fg2));
    if (!l.heading) {
      return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16), child: text);
    }
    // The error output's Copy, level with its first line.
    return Padding(
      padding: const EdgeInsets.only(left: 16, right: 8, top: 6),
      child: Row(children: [
        Expanded(child: text),
        // The same button as the header's Copy, on the same right edge, so
        // the two sit on one line.
        SizedBox(
          width: 34,
          height: 18,
          child: OverflowBox(
            minWidth: 34,
            maxWidth: 34,
            minHeight: 34,
            maxHeight: 34,
            child: ReaderIconButton('copy',
                tooltip: 'Copy the error output',
                onTap: () {
                  Clipboard.setData(ClipboardData(
                      text: [for (final e in _lines) if (e.error) e.text]
                          .join('\n')));
                  toast(context, 'Copied');
                }),
          ),
        ),
      ]),
    );
  }

  /// As wide as the longest line, so columns hold and the view scrolls across.
  double _width(BuildContext context) {
    final glyph = TextPainter(
        text: TextSpan(
            text: '0',
            // As [Text] draws it, inherited letter spacing included.
            style: DefaultTextStyle.of(context)
                .style
                .merge(_mono(AppColors.fg2))),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context))
      ..layout();
    final width = glyph.width * (_longest.clamp(0, _widest) + 1) + 32;
    glyph.dispose();
    return width;
  }

  String get _command {
    final args = _step.args;
    return args is Map ? '${args['command'] ?? ''}'.trimRight() : '';
  }

  bool get _commandInTitle =>
      widget.command && _command.isNotEmpty && _titleIsCommand(_command);

  /// The title already gives the whole command: one short line.
  bool _titleIsCommand(String command) {
    final (verb, object) = toolSentenceParts(_step);
    return titleGivesInput('$verb $object', command);
  }

  Widget _header() {
    final live = widget.live.value;
    final state = workState(_step, live: live.live);
    final (verb, object) = toolSentenceParts(_step);
    final code = _step.exitCode;
    final status = switch (state) {
      WorkState.waiting => 'Waiting for approval',
      WorkState.denied => 'Denied',
      WorkState.stopped => 'Stopped',
      WorkState.skipped => 'Skipped',
      WorkState.running => live.attached ? 'Running' : 'Updates stopped',
      WorkState.unknown => 'No result received',
      WorkState.failed =>
        code != null && code != 0 ? 'Failed, exit $code' : 'Failed',
      WorkState.done => 'Done',
    };
    final meta = sans(12, height: 16 / 12, color: AppColors.fg3, tabular: true);
    final took = stepTook(_step);
    return Container(
      height: 48,
      padding: const EdgeInsets.only(left: 16, right: 8),
      child: Row(children: [
        Expanded(
          child: Text(
              // "Running" would contradict a call that never reported back.
              state == WorkState.unknown && object.isNotEmpty
                  ? object
                  : object.isEmpty
                      ? verb
                      : '$verb $object',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: sans(13, weight: W.label, color: AppColors.fg1)),
        ),
        const SizedBox(width: 12),
        Text(status,
            style: state == WorkState.failed
                ? meta.copyWith(color: AppColors.fault)
                : meta),
        if (state == WorkState.running &&
            live.attached &&
            _step.startMs != null) ...[
          const SizedBox(width: 12),
          RunningClock(from: _step.startMs!, style: meta),
        ] else if (took != null) ...[
          const SizedBox(width: 12),
          Text(took, style: meta),
        ],
        const SizedBox(width: 8),
        if (_commandInTitle)
          ReaderIconButton('terminal', tooltip: 'Copy the command', onTap: () {
            Clipboard.setData(ClipboardData(text: _command));
            toast(context, 'Copied');
          }),
        if (_lines.isNotEmpty)
          ReaderIconButton('copy', tooltip: 'Copy what came back', onTap: () {
            Clipboard.setData(
                ClipboardData(text: stepOutput(_step).join('\n')));
            toast(context, 'Copied');
          }),
      ]),
    );
  }

  /// What is missing from the top of an output, said plainly.
  String _missing() {
    final saved = outputSavedPath(_step) ??
        _step.data?['saved_output_path']?.toString();
    final total = _step.data?['total_lines'];
    final have = stepOutput(_step).length;
    return [
      if (total is num && total > have)
        'Showing $have of ${total.toInt()} lines. The rest is not loaded.',
      if (saved != null && saved.isNotEmpty) 'The full log is in $saved',
    ].join(' ');
  }

  Widget _output(BuildContext context) {
    final find = _find.trim().toLowerCase();
    final found = find.isEmpty
        ? _lines
        : _lines
            .where((l) => l.text.toLowerCase().contains(find))
            .toList();
    final from = find.isEmpty ? _from : 0;
    if (found.isEmpty) {
      return Center(
          child: Text(
              _lines.isNotEmpty
                  ? 'No lines match'
                  : _step.running && widget.live.value.live
                      ? 'Output appears when the command finishes'
                      : 'No output',
              style: sans(13, color: AppColors.fg3)));
    }
    return LayoutBuilder(builder: (context, box) {
      final width = math.max(box.maxWidth, _width(context));
      return Scrollbar(
        controller: _scroll,
        notificationPredicate: (n) => n.depth == 1,
        child: SingleChildScrollView(
          controller: _across,
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            width: width,
            height: box.maxHeight,
            child: SelectionArea(
              // Lines before the middle build upwards, so a long output opens
              // at its point without laying out the rest.
              child: ScrollConfiguration(
                behavior:
                    ScrollConfiguration.of(context).copyWith(scrollbars: false),
                child: CustomScrollView(
                  controller: _scroll,
                  center: _middle,
                  slivers: [
                    SliverList.builder(
                        itemCount: from,
                        itemBuilder: (_, i) => _line(found[from - 1 - i])),
                    SliverList.builder(
                        key: _middle,
                        itemCount: found.length - from,
                        itemBuilder: (_, i) => _line(found[from + i])),
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final args = _step.args;
    final command = args is Map ? '${args['command'] ?? ''}'.trimRight() : '';
    final missing = widget.command ? _missing() : '';
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            widget.onClose?.call(),
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: AppColors.paneBg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(),
              Container(height: 1, color: AppColors.line),
              if (!widget.command)
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: SelectionArea(
                      child: safeToolDetailView(context,
                          tool: _step.tool,
                          args: _step.args,
                          result: _step.result),
                    ),
                  ),
                )
              else ...[
                if (command.isNotEmpty && !_titleIsCommand(command))
                  // The command as one quiet line with its icon and Copy,
                  // when the title above can't give it whole.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 8, 2),
                    child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: AppIcon('terminal',
                                size: 13, color: AppColors.fg3),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                  maxHeight:
                                      MediaQuery.sizeOf(context).height / 4),
                              child: SingleChildScrollView(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: SelectableText(command,
                                      style: _mono(AppColors.fg1)),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          ReaderIconButton('copy',
                              tooltip: 'Copy the command', onTap: () {
                            Clipboard.setData(ClipboardData(text: command));
                            toast(context, 'Copied');
                          }),
                        ]),
                  ),
                if (_lines.length > 12)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: DeskSearchField(
                        hint: 'Find in output',
                        text: _find,
                        onChanged: _setFind),
                  ),
                if (missing.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: SelectableText(missing,
                        style: sans(12, height: 16 / 12, color: AppColors.fg3)),
                  ),
                if (_lines.length > 12 || missing.isNotEmpty)
                  const SizedBox(height: 12)
                else
                  const SizedBox(height: 10),
                Expanded(child: _output(context)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
