import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desk_tokens.dart';
import '../../keyboard_moves.dart';
import '../../theme.dart';
import '../../wake_models.dart';
import '../../widgets.dart';
import '../desk_layout.dart' show kDeskTopInset;
import '../desk_lines.dart';
import '../desk_press.dart';
import '../desk_rows.dart' show DeskRaised;
import '../reader/reader_header.dart' show ReaderIconButton;
import 'wake_words.dart';
import 'wakes_model.dart';

/// The Wakes list: its name, New wake, then a section for each kind of when.
class WakesList extends StatefulWidget {
  const WakesList({
    super.key,
    required this.model,
    required this.onOpen,
    required this.onNew,
    required this.onMenu,
  });
  final WakesModel model;
  final void Function(WakeEntry e) onOpen;
  final VoidCallback onNew;
  final void Function(BuildContext context, WakeEntry e, Offset point) onMenu;

  @override
  State<WakesList> createState() => _WakesListState();
}

class _WakesListState extends State<WakesList> {
  final _nodes = <String, FocusNode>{};

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _focus(WakeEntry e, {bool down = true}) {
    final node = _nodes[wakeKey(e)];
    if (node?.context == null) return;
    node!.requestFocus();
    Scrollable.ensureVisible(node.context!,
        alignmentPolicy: down
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  void _step(int by) {
    final order = widget.model.order;
    if (order.isEmpty) return;
    final at = order.indexWhere((e) => _nodes[wakeKey(e)]?.hasFocus ?? false);
    _focus(order[at < 0 ? 0 : (at + by).clamp(0, order.length - 1)],
        down: by > 0);
  }

  /// A list that was hidden takes a frame to accept focus.
  void _takeFocus(WakesModel m) {
    m.focusRow = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final e = m.selected;
        if (mounted && e != null) _focus(e);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    });
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final m = widget.model;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        if (m.focusRow) _takeFocus(m);
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
          },
          child: Column(
            key: const Key('wakes-list'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(26, kDeskTopInset + 4, 12, 10),
                child: Row(children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text('Wakes', style: wakeTitleStyle()),
                    ),
                  ),
                  ReaderIconButton('plus',
                      key: const Key('wake-new'),
                      tooltip: 'New wake',
                      onTap: widget.onNew),
                ]),
              ),
              Expanded(child: _body(m)),
            ],
          ),
        );
      },
    );
  }

  Widget _body(WakesModel m) {
    Widget top(Widget child) => Align(
        alignment: Alignment.topCenter,
        child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 0), child: child));
    if (m.book == null) {
      return m.error == null
          ? top(const DeskLate(child: DeskLineLoading('Loading wakes')))
          : top(DeskLineNote('Could not load wakes',
              action: DeskAct('Retry', autofocus: true, onTap: m.refresh)));
    }
    if (m.entries.isEmpty) {
      return top(DeskLineNote('No wakes yet.',
          action: DeskAct('New wake', onTap: widget.onNew)));
    }
    final now = wakeClock();
    final picked = m.selected;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in m.sections) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 28),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                child: Semantics(
                  header: true,
                  child: Text(s.label,
                      style: deskLineText(size: 12, color: AppColors.fg3)),
                ),
              ),
            ),
            for (final e in s.wakes)
              _row(m, e, now,
                  selected: picked != null && wakeKey(picked) == wakeKey(e)),
          ],
        ],
      ),
    );
  }

  Widget _row(WakesModel m, WakeEntry e, DateTime now,
      {required bool selected}) {
    final key = wakeKey(e);
    final owner = m.ownerName(e.owner);
    final title = wakeTitle(e, owner);
    final failed = e.status == WakeStatus.failed;
    final sub = '$owner \u00b7 ${wakeRhythm(e, m.watch(e))}';
    final time = wakeRowTime(m, e, now);
    final quiet = selected ? Desk.rowSelectedSecond : Desk.secondText;
    return DeskPress(
      key: ValueKey('wake-row-$key'),
      label: [title, sub.replaceAll(' \u00b7 ', ', '), if (failed) 'Failed', time]
          .where((t) => t.isNotEmpty)
          .join(', '),
      selected: selected,
      focusNode: _nodes.putIfAbsent(key, () => FocusNode()),
      onMenu: (point) => widget.onMenu(context, e, point),
      onTap: () {
        widget.onOpen(e);
        // A pointer picks the row up for the arrow keys too.
        if (!movingByKeyboard.value) _nodes[key]?.requestFocus();
      },
      builder: (context, state) => Stack(children: [
        Positioned.fill(
          child: DeskRaised(
            radius: 10,
            fill: selected
                ? Desk.rowSelected
                : Desk.hoverFill.withValues(alpha: state.hover ? 1 : 0),
            shadow: selected ? Desk.rowSelectedShadow : const [],
            focus: state.focus,
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(children: [
              if (failed) ...[
                AppIcon('alert-circle', size: 16, color: quiet),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: sans(14.5,
                            height: 21 / 14.5,
                            weight: selected ? W.label : null,
                            color:
                                selected ? Desk.onSelected : Desk.listTitle)),
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: deskLineText(color: quiet)),
                  ],
                ),
              ),
              if (time.isNotEmpty) ...[
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: Text(time,
                      maxLines: 2,
                      textAlign: TextAlign.end,
                      overflow: TextOverflow.ellipsis,
                      style: deskLineText(size: 12, color: quiet)),
                ),
              ],
            ]),
          ),
        ),
      ]),
    );
  }
}
