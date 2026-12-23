import 'dart:async';

import 'package:flutter/material.dart';

import '../../api.dart';
import '../../plain_error.dart';
import '../../wake_models.dart';
import '../../widgets.dart';
import '../desk_list.dart' show DeskRetry;
import '../desk_note.dart';
import '../desk_seam.dart';
import '../reader/reader_header.dart';
import 'wake_editor.dart';
import 'wake_reader.dart';
import 'wakes_list.dart';
import 'wakes_model.dart';

/// Desktop Wakes: its list takes the inbox's place, this is the reader.
class DesktopWakes extends StatefulWidget {
  const DesktopWakes({super.key, required this.client});
  final DaemonClient client;

  @override
  State<DesktopWakes> createState() => _DesktopWakesState();
}

/// The owner's own wake page, open in the reader in place of a wake.
typedef _Editing = ({String owner, String? wake, WakeEditMode mode});

class _DesktopWakesState extends State<DesktopWakes> {
  late final _model = WakesModel(widget.client);
  late final ({String place, WidgetBuilder list}) _tool = (
    place: 'wakes',
    list: (_) => WakesList(
          model: _model,
          onOpen: _open,
          onNew: _new,
          onMenu: (context, e, point) => _menu(context, e, point: point),
        ),
  );
  _Editing? _editing;

  @override
  void initState() {
    super.initState();
    _claim();
    DeskSeam.instance.wake.addListener(_showAsked);
    _model.addListener(_showAsked);
  }

  @override
  void didUpdateWidget(DesktopWakes old) {
    super.didUpdateWidget(old);
    _claim();
  }

  /// Other tools write the same hook, so it is taken again each time the
  /// shell rebuilds this tab as the one on show.
  void _claim() => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final hidden =
            context.findAncestorWidgetOfExactType<Offstage>()?.offstage ??
                false;
        if (!hidden) DeskSeam.instance.toolList.value = _tool;
      });

  @override
  void dispose() {
    DeskSeam.instance.wake.removeListener(_showAsked);
    _model.removeListener(_showAsked);
    final tool = _tool;
    // The list is still in the tree here, so it goes once the frame is done.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final list = DeskSeam.instance.toolList;
      if (list.value == tool) list.value = null;
      _model.dispose();
    });
    super.dispose();
  }

  /// Shows the wake a session asked for once the list has it: its editor, or
  /// its page for a one-off, which can only be cancelled.
  void _showAsked() {
    final ask = DeskSeam.instance.wake.value;
    if (ask == null || !mounted) return;
    final e = _model.forSession(ask.session, ask.at);
    if (e == null && _model.book == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || DeskSeam.instance.wake.value != ask) return;
      DeskSeam.instance.wake.value = null;
      if (e == null) return;
      _open(e);
      if (WakeCan(_model, e).edit) {
        _edit(e.owner, e.wakeName, WakeEditMode.edit);
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _open(WakeEntry e) {
    _model.select(wakeKey(e));
    if (_editing != null) setState(() => _editing = null);
    DeskSeam.instance.closeListOver?.call();
  }

  void _edit(String owner, String? wake, WakeEditMode mode) {
    setState(() => _editing = (owner: owner, wake: wake, mode: mode));
    DeskSeam.instance.closeListOver?.call();
  }

  /// A wake's name, or when it runs if it has none.
  String? _wakeName(String owner, String? wake) {
    final w = _model.book?.every
        .where((w) => w.owner == owner && w.name == wake)
        .firstOrNull;
    if (w == null) return null;
    if (w.givenName.isNotEmpty) return w.givenName;
    final when = w.scheduleText.isEmpty ? w.schedule : w.scheduleText;
    return when.isEmpty ? null : when;
  }

  void _doneEditing() {
    if (mounted) setState(() => _editing = null);
  }

  Future<void> _run(Future<void> Function() change) async {
    try {
      await change();
    } catch (e) {
      if (mounted) toast(context, thrownText(e), danger: true);
    }
  }

  void _toggle(WakeEntry e) =>
      unawaited(_run(() => _model.setEnabled(e.id, !e.enabled)));

  Future<void> _cancel(WakeEntry e) async {
    // A one-off is spent either way; the others lose their schedule for good.
    if (e.type != WakeType.once) {
      final name = wakeTitle(e, _model.ownerName(e.owner));
      final yes = await confirmAction(context,
          title: 'Cancel $name?',
          body: 'It is deleted and will not wake '
              '${_model.ownerName(e.owner)} again.',
          confirmLabel: 'Cancel wake');
      if (!yes || !mounted) return;
    }
    await _run(() => _model.cancel(e));
  }

  Future<void> _new(BuildContext anchor) async {
    final agents = _model.agents;
    if (agents == null) return;
    final owner = await showAppMenu<String>(anchor, anchor: anchor, items: [
      appMenuHeading<String>('Wake who?'),
      appMenuItem(value: 'lead', label: 'Lead', icon: 'sparkles'),
      for (final a in agents)
        if (a.id != 'lead')
          appMenuItem(value: a.id, label: a.humanName, icon: 'agent'),
    ]);
    if (owner != null && mounted) _edit(owner, null, WakeEditMode.create);
  }

  Future<void> _menu(BuildContext anchor, WakeEntry e, {Offset? point}) async {
    final can = WakeCan(_model, e);
    final items = [
      if (can.edit) appMenuItem(value: 'edit', label: 'Edit', icon: 'edit'),
      if (can.pause)
        appMenuItem(
            value: 'toggle',
            label: e.enabled ? 'Pause' : 'Resume',
            icon: e.enabled ? 'pause' : 'play'),
      if (can.page)
        appMenuItem(
            value: 'page', label: 'Reports and recent runs', icon: 'clock'),
      if (can.cancel)
        appMenuItem(
            value: 'cancel', label: 'Cancel wake', icon: 'x', danger: true),
    ];
    if (items.isEmpty) return;
    final picked = await showAppMenu<String>(anchor,
        anchor: anchor, point: point, alignEnd: true, items: items);
    if (!mounted) return;
    switch (picked) {
      case 'edit':
        _edit(e.owner, e.wakeName, WakeEditMode.edit);
      case 'toggle':
        _toggle(e);
      case 'page':
        _edit(e.owner, e.wakeName, WakeEditMode.page);
      case 'cancel':
        await _cancel(e);
    }
  }

  void _step(int by) {
    final to = _model.neighbour(by);
    if (to != null) _model.select(wakeKey(to));
  }

  Widget _message(String title, String body, {Widget? action}) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ReaderHeader(title: 'Wakes'),
          Expanded(
            child: DeskUnlisted(
              child: DeskNote(title, body, action: action),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return ListenableBuilder(
      listenable: _model,
      builder: (context, _) {
        final editing = _editing;
        if (editing != null) {
          return WakeEditor(
            key: ValueKey(editing),
            client: widget.client,
            owner: editing.owner,
            name: _model.ownerName(editing.owner),
            wake: editing.wake,
            title: _wakeName(editing.owner, editing.wake),
            mode: editing.mode,
            onDone: _doneEditing,
            onChanged: _model.refresh,
          );
        }
        final e = _model.selected;
        if (e == null) {
          if (_model.book == null) {
            return _model.error == null
                ? const Column(children: [
                    ReaderHeader(title: 'Wakes'),
                    Expanded(child: Center(child: DelayedSpinner(size: 18))),
                  ])
                : _message(
                    "Couldn't load wakes", 'Check the connection and try again.',
                    action: DeskRetry(onTap: _model.refresh));
          }
          return _model.entries.isEmpty
              ? _message(
                  'No wakes', 'Agents wake on their own when you set one.')
              : _message('Nothing matches', 'Try another search or filter.');
        }
        final can = WakeCan(_model, e);
        return WakeReader(
          key: ValueKey(wakeKey(e)),
          model: _model,
          entry: e,
          onPrevious: _model.neighbour(-1) == null ? null : () => _step(-1),
          onNext: _model.neighbour(1) == null ? null : () => _step(1),
          onToggle: can.pause ? () => _toggle(e) : null,
          onEdit: can.edit
              ? () => _edit(e.owner, e.wakeName, WakeEditMode.edit)
              : null,
          onMore: can.page || can.cancel
              ? (anchor) => unawaited(_menu(anchor, e))
              : null,
        );
      },
    );
  }
}

/// What a wake allows.
class WakeCan {
  WakeCan(WakesModel model, WakeEntry e)
      : pause = e.type != WakeType.once && e.id.isNotEmpty,
        cancel = e.id.isNotEmpty && (e.type != WakeType.once || e.status.live),
        // Jobs from before wakes had an editor are not on the owner's page.
        edit = model.schedule(e)?.legacy == false,
        page = e.type == WakeType.watch || model.schedule(e)?.legacy == false;

  final bool pause;
  final bool cancel;
  final bool edit;
  final bool page;
}
