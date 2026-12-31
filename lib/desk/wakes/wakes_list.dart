import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desk_tokens.dart';
import '../../keyboard_moves.dart';
import '../../wake_models.dart';
import '../../widgets.dart';
import '../desk_note.dart' show DeskNote;
import '../desk_lines.dart';
import '../desk_list.dart' show DeskListHeader, DeskNew;
import '../desk_list_model.dart' show DeskItem;
import '../desk_rows.dart'
    show DeskListRow, DeskSectionLabel, deskRowSecond;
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
              // Its name and New on top, as the other lists.
              DeskListHeader('Wakes',
                  action: KeyedSubtree(
                      key: const Key('wake-new'),
                      child: DeskNew(
                          label: 'New wake', onTap: (_) => widget.onNew()))),
              const SizedBox(height: 6),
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
          : top(DeskLineNote("Couldn't load wakes",
              action: DeskAct('Retry', autofocus: true, onTap: m.refresh)));
    }
    if (m.entries.isEmpty) {
      return DeskNote.list('No wakes yet',
          'A wake runs an agent on a schedule, or when something happens.',
          icon: 'scheduled',
          action: DeskAct('New wake', onTap: widget.onNew));
    }
    final now = wakeClock();
    final picked = m.selected;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final s in m.sections) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: DeskSectionLabel(s.label),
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
    // The same row as Sessions and Tasks: the name and the time on top,
    // who and how often under it.
    return KeyedSubtree(
      key: ValueKey('wake-row-$key'),
      child: DeskListRow(
        // Who it wakes, as the small face before the words under the name.
        item: DeskItem(
            key: 'wake:$key',
            title: title,
            preview: wakeRhythm(e, m.watch(e)),
            faces: [e.owner]),
        mark: const SizedBox.shrink(),
        selected: selected,
        strong: false,
        spoken: [
          title,
          sub.replaceAll(' \u00b7 ', ', '),
          if (failed) 'Failed',
          time
        ].where((t) => t.isNotEmpty).join(', '),
        focusNode: _nodes.putIfAbsent(key, () => FocusNode()),
        onMenu: (point) => widget.onMenu(context, e, point),
        onOpen: () {
          widget.onOpen(e);
          // A pointer picks the row up for the arrow keys too.
          if (!movingByKeyboard.value) _nodes[key]?.requestFocus();
        },
        lead: failed
            ? AppIcon('alert-circle', size: 14, color: Desk.secondText)
            : null,
        titleEnd: time.isEmpty
            ? null
            : Text(time,
                maxLines: 1,
                style: deskRowSecond(
                    selected ? Desk.rowSelectedSecond : Desk.secondText)),
      ),
    );
  }
}
