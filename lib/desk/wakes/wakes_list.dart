import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../clock.dart';
import '../../desk_tokens.dart';
import '../../mochi.dart' show AgentMochi;
import '../../text_size.dart';
import '../../theme.dart';
import '../../wake_models.dart';
import '../../widgets.dart';
import '../desk_layout.dart' show kDeskTopInset;
import '../desk_list.dart' show DeskFilterChip, DeskNew, DeskRetry;
import '../desk_list_model.dart' show DeskItem;
import '../desk_rows.dart';
import '../desk_search_field.dart';
import 'wakes_model.dart';

/// Who a wake wakes: an agent's face, or a chat for a session.
class WakeFace extends StatelessWidget {
  const WakeFace(this.entry, {super.key, required this.size});
  final WakeEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) =>
      entry.ownerKind == 'agent' || entry.owner == 'lead'
          ? AgentMochi(entry.owner, size: size, tile: false)
          : SizedBox.square(
              dimension: size,
              child: Center(
                  child: AppIcon('chat',
                      // An icon grows with the text by itself.
                      size: size * 20 / 24 / desktopTextScale(context),
                      color: Desk.listTitle)));
}

/// The Wakes list: search, New wake, filters, then a section for each day.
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
  final void Function(BuildContext anchor) onNew;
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

  void _step(int by) {
    final order = widget.model.order;
    if (order.isEmpty) return;
    final at = order.indexWhere((e) => _nodes[wakeKey(e)]?.hasFocus ?? false);
    final to = order[at < 0 ? 0 : (at + by).clamp(0, order.length - 1)];
    final node = _nodes[wakeKey(to)];
    if (node?.context == null) return;
    node!.requestFocus();
    Scrollable.ensureVisible(node.context!,
        alignmentPolicy: by > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final m = widget.model;
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) => CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => _step(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => _step(-1),
        },
        child: Column(
          key: const Key('wakes-list'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, kDeskTopInset, 10, 0),
              child: Row(children: [
                Expanded(
                    child: DeskSearchField(
                        fieldKey: const Key('wakes-search'),
                        hint: 'Search wakes',
                        text: m.query,
                        onChanged: m.search)),
                const SizedBox(width: 4),
                KeyedSubtree(
                    key: const Key('wake-new'),
                    child: DeskNew(label: 'New wake', onTap: widget.onNew)),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 10, 0),
              child: Wrap(spacing: 2, runSpacing: 2, children: [
                for (final (type, label) in wakeFilters)
                  DeskFilterChip(
                    key: ValueKey('wakes-filter-${type?.name ?? 'all'}'),
                    label: label,
                    count: type == null && m.entries.isNotEmpty
                        ? m.entries.length
                        : null,
                    selected: m.filter == type,
                    onTap: () => m.pick(type),
                  ),
              ]),
            ),
            Expanded(child: _body(m)),
          ],
        ),
      ),
    );
  }

  Widget _body(WakesModel m) {
    if (m.book == null) {
      return m.error == null
          ? const Center(child: DelayedSpinner(size: 18))
          : _note("Couldn't load wakes", 'Check the connection and try again.',
              DeskRetry(onTap: m.refresh));
    }
    final sections = m.sections;
    if (sections.isEmpty) {
      if (m.entries.isEmpty) {
        return _note('No wakes', 'Agents wake on their own when you set one.');
      }
      if (m.query.trim().isNotEmpty) {
        return _note('Nothing matches', 'Try a title or an agent.');
      }
      return _note(
          switch (m.filter) {
            WakeType.once => 'No one-off wakes',
            WakeType.every => 'No repeating wakes',
            _ => 'Nothing is watched',
          },
          'Choose All to see the others.');
    }
    final now = wakeClock();
    final rows = <Widget>[
      for (final s in sections) ...[
        DeskSectionLabel(s.label),
        for (final e in s.wakes) _row(m, e, now),
      ],
    ];
    return ListView.builder(
      key: ValueKey('wakes-list-${m.filter?.name}'),
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i],
    );
  }

  Widget _note(String title, String body, [Widget? action]) =>
      SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(26, 212, 20, 24),
        child: Column(children: [
          Text(title,
              textAlign: TextAlign.center,
              style: sans(15.5, height: 22 / 15.5, color: Desk.listText)
                  .copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(body,
              textAlign: TextAlign.center,
              style: sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
          if (action != null) ...[const SizedBox(height: 16), action],
        ]),
      );

  Widget _row(WakesModel m, WakeEntry e, DateTime now) {
    final key = wakeKey(e);
    final owner = m.ownerName(e.owner);
    final title = wakeTitle(e, owner);
    final picked = m.selected;
    final next = e.nextAt;
    final kind = switch (e.type) {
      WakeType.once => 'Once',
      WakeType.every => 'Repeats',
      WakeType.watch => 'Watching',
    };
    final time = next == null || !e.status.live
        ? ''
        : e.status == WakeStatus.overdue
            ? wakeTime(next, now)
            : wallClock(DateTime.fromMillisecondsSinceEpoch(next * 1000));
    final failed = e.status == WakeStatus.failed;
    final left = failed
        ? e.error ?? 'Failed'
        : e.status.live || e.status == WakeStatus.paused
            ? kind
            : e.status.label;
    return Padding(
      key: ValueKey('wake-row-$key'),
      padding: const EdgeInsets.only(bottom: 1),
      child: DeskListRow(
        item: DeskItem(key: 'wake:$key', title: title, faces: [e.owner]),
        selected: picked != null && wakeKey(picked) == key,
        focusNode: _nodes.putIfAbsent(key, () => FocusNode()),
        spoken: [title, owner, if (failed) 'Failed', left, time]
            .where((s) => s.isNotEmpty)
            .join(', '),
        face: SizedBox(
            width: deskRowFace(context),
            child: Center(child: WakeFace(e, size: deskRowFace(context)))),
        second: (context, color, lit) {
          final style = deskRowSecond(failed ? AppColors.danger : color);
          final said = Row(children: [
            if (failed) ...[
              AppIcon('alert-triangle', size: 13, color: AppColors.danger),
              const SizedBox(width: 5),
            ],
            Expanded(child: DeskSecondStatus(left, style: style)),
          ]);
          return DeskSecondLine(said: said, facts: [
            if (time.isNotEmpty) Text(time, style: deskRowSecond(color)),
          ]);
        },
        buttons: const [],
        onMenu: (point) => widget.onMenu(context, e, point),
        onOpen: () => widget.onOpen(e),
      ),
    );
  }
}
