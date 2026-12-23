import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme.dart';
import '../../tool_activity.dart';
import '../../tool_views.dart';
import '../../widgets.dart';
import '../desk_search_field.dart';
import 'reader_header.dart' show ReaderIconButton;
import 'work_log.dart' show isFailureLine, stepOutput;

/// Everything one step of the work log said, on its own page.
class StepPage extends StatefulWidget {
  const StepPage({super.key, required this.step, required this.command});
  final ToolStep step;

  /// Shows the command and its output, line by line.
  final bool command;

  @override
  State<StepPage> createState() => _StepPageState();
}

class _StepPageState extends State<StepPage> {
  static const _short = 60;
  final _scroll = ScrollController();
  final _middle = GlobalKey();
  late final _lines =
      widget.command ? stepOutput(widget.step) : const <String>[];
  String _find = '';

  /// The line a long output opens at: its first error, else near its end.
  late final int _from = () {
    if (_lines.length <= _short) return 0;
    final error =
        stepFailedOutput ? _lines.indexWhere(isFailureLine) : -1;
    return error >= 0 ? error : _lines.length - _short;
  }();
  bool get stepFailedOutput =>
      widget.step.failed || verifyOutputFailed(widget.step);

  @override
  void initState() {
    super.initState();
    if (_from == 0 || _lines.indexWhere(isFailureLine) == _from) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _line(String text) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Text(text.isEmpty ? ' ' : text,
            style: codeMono(12, height: 18 / 12, color: AppColors.fg2)),
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final args = widget.step.args;
    final command = args is Map ? '${args['command'] ?? ''}'.trim() : '';
    final saved = outputSavedPath(widget.step) ??
        widget.step.data?['saved_output_path']?.toString();
    final find = _find.trim().toLowerCase();
    final found = find.isEmpty
        ? _lines
        : _lines.where((l) => l.toLowerCase().contains(find)).toList();
    final from = find.isEmpty ? _from : 0;
    return Material(
      color: AppColors.paneBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DeskTabHeader(
            title: widget.command ? 'Output' : toolSentence(widget.step),
            actions: [
              if (_lines.isNotEmpty)
                ReaderIconButton('copy',
                    tooltip: 'Copy output',
                    onTap: () {
                      Clipboard.setData(
                          ClipboardData(text: _lines.join('\n')));
                      toast(context, 'Copied');
                    }),
            ],
          ),
          if (!widget.command)
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: SelectionArea(
                  child: safeToolDetailView(context,
                      tool: widget.step.tool,
                      args: widget.step.args,
                      result: widget.step.result),
                ),
              ),
            )
          else ...[
            if (command.isNotEmpty)
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height / 3),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                  child: SelectableText(command,
                      style: codeMono(12,
                          height: 20 / 12, color: AppColors.fg1)),
                ),
              ),
            if (_lines.length > 12)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: DeskSearchField(
                    hint: 'Find in output',
                    text: _find,
                    onChanged: (v) => setState(() => _find = v)),
              ),
            if (saved != null && saved.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                child: SelectableText(
                    'Part of this output is missing. The full log is in $saved',
                    style: sans(12, height: 16 / 12, color: AppColors.fg3)),
              ),
            Expanded(
              child: found.isEmpty
                  ? Center(
                      child: Text(
                          _lines.isEmpty
                              ? widget.step.running
                                  ? 'No output yet'
                                  : 'No output'
                              : 'No lines match',
                          style: sans(13, color: AppColors.fg3)))
                  : SelectionArea(
                      // Lines before the middle build upwards, so a long
                      // output opens at its point without laying out the rest.
                      child: CustomScrollView(
                        controller: _scroll,
                        center: _middle,
                        slivers: [
                          SliverList.builder(
                              itemCount: from,
                              itemBuilder: (_, i) =>
                                  _line(found[from - 1 - i])),
                          SliverList.builder(
                              key: _middle,
                              itemCount: found.length - from,
                              itemBuilder: (_, i) => _line(found[from + i])),
                          const SliverToBoxAdapter(child: SizedBox(height: 24)),
                        ],
                      ),
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
