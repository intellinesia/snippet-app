import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../api.dart';
import '../../app_activity.dart' show ActivityPoll;
import '../../chat/mc_panel_sections.dart' show mcOpenSession;
import '../../desktop_layout.dart'
    show SettingsChromeScope, SettingsReadingColumn;
import '../../plain_error.dart';
import '../../screens/agent_wake_panel.dart' show AgentWakePanel;
import '../../wake_models.dart';
import '../../widgets.dart';
import '../desk_note.dart' show DeskNote;
import '../desk_confirm.dart';
import '../desk_lines.dart';
import '../desk_seam.dart';
import '../reader/reader_header.dart';
import 'wake_editor.dart';
import 'wake_history.dart';
import 'wake_reader.dart';
import 'wakes_list.dart';
import 'wakes_model.dart';

/// Desktop: makes a wake in the same dialog the Wakes page uses, from
/// anywhere, such as an agent's page. [owner] starts it for that agent.
Future<WakeSchedule?> showWakeDialog(BuildContext context, DaemonClient client,
    {String? owner}) async {
  final model = WakesModel(client);
  try {
    await model.refresh();
    if (!context.mounted) return null;
    return await showDeskDialog<WakeSchedule?>(context,
        label: 'New wake',
        builder: (dialog) => WakeEditor(
            model: model,
            owner: owner,
            dialog: true,
            onDone: (w) => Navigator.of(dialog).pop(w)));
  } finally {
    model.dispose();
  }
}

/// Desktop Wakes: its list takes the inbox's place, this is the reader.
class DesktopWakes extends StatefulWidget {
  const DesktopWakes({super.key, required this.client});
  final DaemonClient client;

  @override
  State<DesktopWakes> createState() => DesktopWakesState();
}

/// What the reader shows in place of a wake.
enum _Page { create, edit, reports, runs }

class DesktopWakesState extends State<DesktopWakes> {
  /// Starts a new wake, as the list's plus does.
  void newWake() => _new();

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
  final _firstAction = FocusNode(debugLabel: 'wake action');
  late final Timer _tick;

  /// The page over the wake it belongs to, which is null for a new one.
  (_Page, WakeEntry?)? _page;

  /// The last change that failed, shown on the wake it was for.
  ({String key, String text, VoidCallback retry})? _refused;

  @override
  void initState() {
    super.initState();
    _claim();
    DeskSeam.instance.wake.addListener(_showAsked);
    DeskSeam.instance.wakePick.addListener(_showPicked);
    _model
      ..addListener(_showAsked)
      ..addListener(_showPicked);
    _tick = ActivityPoll(const Duration(seconds: 30), (_) => _model.tick());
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
    _tick.cancel();
    DeskSeam.instance.wake.removeListener(_showAsked);
    DeskSeam.instance.wakePick.removeListener(_showPicked);
    _model
      ..removeListener(_showAsked)
      ..removeListener(_showPicked);
    _firstAction.dispose();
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
      _show(e);
      if (_canEdit(e)) _go(_Page.edit, e);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _showPicked() {
    final key = DeskSeam.instance.wakePick.value;
    if (key == null || !mounted || _model.book == null) return;
    final e = _model.entries.where((e) => wakeKey(e) == key).firstOrNull;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || DeskSeam.instance.wakePick.value != key) return;
      DeskSeam.instance.wakePick.value = null;
      if (e != null) _show(e);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _show(WakeEntry e) {
    _model.select(wakeKey(e));
    if (_page != null) setState(() => _page = null);
    DeskSeam.instance.closeListOver?.call();
  }

  void _open(WakeEntry e) {
    _show(e);
    // The list is gone in a narrow window, so the keyboard follows.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _listHidden) _firstAction.requestFocus();
    });
  }

  bool get _listHidden =>
      !(DeskSeam.instance.stage.value?.listShown ?? true);

  void _backToList() {
    DeskSeam.instance.showList?.call();
    _model.focusSelected();
  }

  void _go(_Page page, [WakeEntry? e]) {
    // Making or changing a wake opens over the page, which stays as it was.
    if (page == _Page.create || page == _Page.edit) {
      unawaited(_editIn(e));
      return;
    }
    setState(() => _page = (page, e));
    DeskSeam.instance.closeListOver?.call();
  }

  bool _editorOpen = false;

  Future<void> _editIn(WakeEntry? e) async {
    if (_editorOpen) return;
    final wake = e == null ? null : _model.schedule(e);
    if (e != null && wake == null) return;
    _editorOpen = true;
    final saved = await showDeskDialog<WakeSchedule?>(context,
        label: wake == null ? 'New wake' : 'Edit wake',
        builder: (dialog) => WakeEditor(
            key: ValueKey(e == null ? 'new-wake' : 'edit-${wakeKey(e)}'),
            model: _model,
            wake: wake,
            title: wake?.givenName ?? '',
            dialog: true,
            onDone: (w) => Navigator.of(dialog).pop(w)));
    _editorOpen = false;
    if (mounted) _saved(saved);
  }

  void _leavePage() {
    if (!mounted) return;
    setState(() => _page = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _firstAction.context != null) _firstAction.requestFocus();
    });
  }

  Future<void> _run(
      WakeEntry e, String what, Future<void> Function() change) async {
    if (_refused != null) setState(() => _refused = null);
    try {
      await change();
    } catch (error) {
      if (!mounted) return;
      setState(() => _refused = (
            key: wakeKey(e),
            text: "Couldn't $what this wake. ${thrownText(error)}",
            retry: () => unawaited(_run(e, what, change)),
          ));
      // A row's menu can act on a wake that is not on show.
      _model.select(wakeKey(e));
    }
  }

  void _toggle(WakeEntry e) => unawaited(_run(
      e,
      e.enabled ? 'pause' : 'resume',
      () => _model.setEnabled(e.id, !e.enabled)));

  Future<void> _cancel(WakeEntry e) async {
    final yes = await confirmDesk(context,
        title: 'Cancel \u201c${_title(e)}\u201d?',
        keep: 'Keep wake',
        act: 'Cancel wake');
    if (yes && mounted) await _run(e, 'cancel', () => _model.cancel(e));
  }

  String _title(WakeEntry e) => wakeTitle(e, _model.ownerName(e.owner));

  void _new() {
    if (_model.book != null) _go(_Page.create);
  }

  void _openSession(String id) =>
      mcOpenSession(context, widget.client, id, _model.sessionTitle(id));

  bool _canPause(WakeEntry e) => e.type != WakeType.once && e.id.isNotEmpty;

  // Jobs from before wakes had an editor cannot be changed here.
  bool _canEdit(WakeEntry e) => _model.schedule(e)?.legacy == false;

  bool _canCancel(WakeEntry e) =>
      e.id.isNotEmpty && (e.type != WakeType.once || e.status.live);

  /// The header's buttons for the state the wake is in.
  List<({String id, String label, VoidCallback onTap})> _actions(WakeEntry e) {
    final session = _model.session(e);
    final toggle = (
      id: 'toggle',
      label: e.enabled ? 'Pause' : 'Resume',
      onTap: () => _toggle(e)
    );
    final edit = (id: 'edit', label: 'Edit', onTap: () => _go(_Page.edit, e));
    if (_model.running(e) case final run?) {
      return [
        (
          id: 'session',
          label: 'Open session',
          onTap: () => _openSession(run.sessionId)
        )
      ];
    }
    return switch (e.status) {
      WakeStatus.failed => [
          if (_canEdit(e)) edit,
          if (session != null)
            (
              id: 'session',
              label: 'Open last run',
              onTap: () => _openSession(session)
            ),
        ],
      WakeStatus.overdue || WakeStatus.queued => [if (_canEdit(e)) edit],
      WakeStatus.fired => [
          if (session != null)
            (
              id: 'session',
              label: 'Open session',
              onTap: () => _openSession(session)
            ),
        ],
      _ => [if (_canPause(e)) toggle, if (_canEdit(e)) edit],
    };
  }

  /// More, and a row's own menu. [shown] is what the header already offers.
  Future<void> _menu(BuildContext anchor, WakeEntry e,
      {Offset? point, Set<String> shown = const {}}) async {
    final items = [
      if (_canPause(e) && !shown.contains('toggle'))
        appMenuItem(
            value: 'toggle',
            label: e.enabled ? 'Pause' : 'Resume',
            icon: e.enabled ? 'pause' : 'play'),
      if (_canEdit(e) && !shown.contains('edit'))
        appMenuItem(value: 'edit', label: 'Edit', icon: 'edit'),
      if (e.type == WakeType.every)
        appMenuItem(value: 'reports', label: 'Reports', icon: 'filetext'),
      if (e.type != WakeType.once)
        appMenuItem(value: 'runs', label: 'Recent runs', icon: 'history'),
      if (_canCancel(e))
        appMenuItem(value: 'cancel', label: 'Cancel wake', icon: 'trash'),
    ];
    if (items.isEmpty) return;
    final picked = await showAppMenu<String>(anchor,
        anchor: anchor,
        point: point,
        alignEnd: true,
        items: items);
    if (!mounted || picked == null) return;
    if (point != null && picked != 'toggle') _show(e);
    switch (picked) {
      case 'edit':
        _go(_Page.edit, e);
      case 'toggle':
        _toggle(e);
      case 'reports':
        _go(_Page.reports, e);
      case 'runs':
        _go(_Page.runs, e);
      case 'cancel':
        await _cancel(e);
    }
  }

  void _step(int by) {
    final to = _model.neighbour(by);
    if (to != null) _model.select(wakeKey(to));
  }

  /// What the hidden list would say, for a window with no room for it.
  Widget _message(Widget child) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const ReaderHeader(title: 'Wakes'),
          Expanded(
            child: DeskUnlisted(
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
                    child: child),
              ),
            ),
          ),
        ],
      );

  Widget? _over() {
    final (page, e) = _page ?? (null, null);
    switch (page) {
      case null:
        return null;
      case _Page.create || _Page.edit:
        // These open as a dialog; see [_editIn].
        return null;
      case _Page.reports || _Page.runs when e!.type == WakeType.watch:
        return _watchPage(e);
      case _Page.reports || _Page.runs:
        return WakeHistory(
            key: ValueKey('${page.name}-${wakeKey(e!)}'),
            model: _model,
            entry: e,
            reports: page == _Page.reports,
            onBack: _leavePage,
            onOpen: _openSession);
    }
  }

  void _saved(WakeSchedule? wake) {
    if (wake != null) {
      final e = _model.entries
          .where((e) =>
              e.type == WakeType.every &&
              e.owner == wake.owner &&
              e.wakeName == wake.name)
          .firstOrNull;
      if (e != null) _model.select(wakeKey(e));
    }
    _leavePage();
  }

  /// A watch keeps its checks and script on its agent's own page.
  Widget _watchPage(WakeEntry e) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ReaderHeader(
            leading: [
              ReaderIconButton('back',
                  iconSize: 17, tooltip: 'Back to the wake', onTap: _leavePage),
            ],
            title: 'Recent runs',
          ),
          Expanded(
            child: SettingsChromeScope(
              child: SettingsReadingColumn(top: 32, children: [
                AgentWakePanel(
                    client: widget.client,
                    owner: e.owner,
                    name: _model.ownerName(e.owner),
                    onChanged: _model.refresh),
              ]),
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([_model, DeskSeam.instance.stage]),
      builder: (context, _) {
        if (_over() case final page?) return page;
        final e = _model.selected;
        if (e == null) {
          if (_model.book != null) {
            return _message(DeskNote('No wakes yet',
                'A wake runs an agent on a schedule, or when something happens.',
                icon: 'scheduled',
                action: DeskAct('New wake', onTap: _new)));
          }
          return _message(_model.error == null
              ? const DeskLate(child: DeskLineLoading('Loading wakes'))
              : DeskLineNote("Couldn't load wakes",
                  action: DeskAct('Retry', onTap: _model.refresh)));
        }
        final actions = _actions(e);
        final hidden = _listHidden;
        return CallbackShortcuts(
          bindings: {
            if (hidden)
              const SingleActivator(LogicalKeyboardKey.escape): _backToList,
          },
          child: WakeReader(
            key: ValueKey(wakeKey(e)),
            model: _model,
            entry: e,
            refused: _refused?.key == wakeKey(e) ? _refused : null,
            onBack: hidden ? _backToList : null,
            onPrevious: _model.neighbour(-1) == null ? null : () => _step(-1),
            onNext: _model.neighbour(1) == null ? null : () => _step(1),
            actions: actions,
            firstAction: _firstAction,
            onMore: _canCancel(e) || e.type != WakeType.once
                ? (anchor) => unawaited(_menu(anchor, e,
                    shown: {for (final a in actions) a.id}))
                : null,
          ),
        );
      },
    );
  }
}
