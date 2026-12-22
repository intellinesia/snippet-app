import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' show Terminal;

import '../../api.dart';
import '../../app_activity.dart';
import '../../desk_tokens.dart';
import '../../motion.dart' show TabEnter;
import '../../platform.dart';
import '../../screens/session.dart' show TerminalHost;
import '../../shells.dart';
import '../../term.dart';
import '../../text_size.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_list.dart' show DeskFilterChip, DeskNew;
import '../desk_list_model.dart' show DeskItem;
import '../desk_rail.dart' show deskFocusRing;
import '../desk_rows.dart';
import '../desk_seam.dart';
import '../reader/reader_header.dart';
import 'session_shell_link.dart';
import 'terminals_model.dart';

/// A session tab's terminals. Its screen is [mounted] while it shows; after
/// that [host] is only what it last knew.
typedef DeskTermSession = ({
  String id,
  String title,
  TerminalHost host,
  bool mounted
});

/// What this screen learnt about a session's terminal after its own screen
/// went away.
class _Note {
  String? title;
  bool? ended;
  bool closed = false;
  bool typed = false;
  DateTime? activeAt;
}

final _notes = Expando<_Note>();
_Note _noteOf(Terminal t) => _notes[t] ??= _Note();

/// Desktop Terminal. The page is the reader; its list goes to the shell
/// through [DeskSeam.toolList]. Opening it starts nothing, and leaving it stops
/// nothing.
class DeskTerminalsPage extends StatefulWidget {
  const DeskTerminalsPage({
    super.key,
    required this.client,
    required this.shells,
    required this.sessions,
    this.onPicked,
  });

  final DaemonClient client;
  final ShellsController shells;
  final List<DeskTermSession> Function() sessions;

  /// A row was picked: closes a list that lies over the reader.
  final VoidCallback? onPicked;

  @override
  State<DeskTerminalsPage> createState() => _DeskTerminalsPageState();
}

class _DeskTerminalsPageState extends State<DeskTerminalsPage> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'terminals-search');
  final _nodes = <String, FocusNode>{};
  final _listTick = ValueNotifier(0);
  late final _tool = (place: 'terminal', list: _buildList);
  late final Timer _ages;

  DeskTermFilter _filter = DeskTermFilter.all;
  String? _selected;
  String _shape = '';
  SessionShellLink? _link;

  @override
  void initState() {
    super.initState();
    widget.shells.addListener(_sync);
    final focused = widget.shells.focusId;
    if (focused != null) _selected = 'shell:$focused';
    _ages = ActivityPoll(const Duration(seconds: 30), (_) => _sync());
    _settle();
    _publish();
  }

  @override
  void didUpdateWidget(DeskTerminalsPage old) {
    super.didUpdateWidget(old);
    if (old.shells != widget.shells) {
      old.shells.removeListener(_sync);
      widget.shells.addListener(_sync);
    }
    _settle();
    _publish();
  }

  @override
  void dispose() {
    widget.shells.removeListener(_sync);
    final tool = _tool;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final seam = DeskSeam.instance;
      if (seam.toolList.value == tool) seam.toolList.value = null;
    });
    _link?.dispose();
    _ages.cancel();
    _search.dispose();
    _searchFocus.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    _listTick.dispose();
    super.dispose();
  }

  void _publish() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tab = context.findAncestorWidgetOfExactType<TabEnter>();
      if (tab != null && !tab.active) return;
      DeskSeam.instance.toolList.value = _tool;
      _listTick.value++;
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _set(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _listTick.value++;
  }

  /// Shells announce every piece of output; only what a row shows matters here.
  void _sync() {
    final shape = [
      widget.shells.ready,
      widget.shells.unreachable,
      for (final t in _terms)
        '${t.key}|${t.title}|${t.running}|${t.folder}|${_age(t)}',
    ].join('\n');
    if (shape == _shape) return;
    _shape = shape;
    _set(_settle);
  }

  // Terminals ------------------------------------------------------------

  List<DeskTerm> get _terms => [
        for (final s in widget.shells.shells)
          DeskTerm(
            key: 'shell:${s.id}',
            title: s.title,
            terminal: s.terminal,
            running: !s.ended,
            folder: s.folder,
            activeAt: s.activeAt,
          ),
        for (final s in widget.sessions())
          for (final info in s.host.terms)
            if (s.host.buildView(info.id, mobileKeys: false)
                case final SessionTermView view
                when !_noteOf(view.terminal).closed)
              DeskTerm(
                key: 'session:${s.id}:${info.id}',
                title: _noteOf(view.terminal).title ?? info.title,
                terminal: view.terminal,
                running: !(s.mounted
                    ? view.ended
                    : _noteOf(view.terminal).ended ?? view.ended),
                folder: view.cwd ?? '',
                activeAt: _noteOf(view.terminal).activeAt,
                sessionId: s.id,
                sessionTitle: s.title,
              ),
      ];

  List<DeskTermSection> get _sections =>
      deskTermSections(_terms, filter: _filter, query: _search.text);

  List<DeskTerm> get _shown => [for (final s in _sections) ...s.terms];

  DeskTerm? get _current => _terms.where((t) => t.key == _selected).firstOrNull;

  DeskTermSession? _sessionOf(DeskTerm t) =>
      widget.sessions().where((s) => s.id == t.sessionId).firstOrNull;

  static String _id(DeskTerm t) => t.key.substring(t.key.lastIndexOf(':') + 1);

  static String _age(DeskTerm t) => t.activeAt == null
      ? ''
      : relativeTime(t.activeAt!.millisecondsSinceEpoch ~/ 1000);

  String? _attached;

  /// Keeps a terminal selected, and attaches to it once. Only the user picks a
  /// session's terminal: attaching to one brings its session live.
  void _settle() {
    final t = _current ?? _terms.where((t) => !t.inSession).firstOrNull;
    _selected = t?.key ?? _selected;
    if (t == null || t.key == _attached) return;
    _attached = t.key;
    _link?.dispose();
    _link = null;
    if (!t.inSession) {
      // After the view is laid out, so the shell opens at its real size.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selected == t.key) widget.shells.focus(_id(t));
      });
    } else if (!(_sessionOf(t)?.mounted ?? true)) {
      _link = SessionShellLink(widget.client, t.sessionId!,
          onOut: (id, bytes, alive) => _onOut(t.sessionId!, id, bytes, alive));
    }
  }

  void _onOut(String session, String id, Uint8List bytes, bool alive) {
    final t = _terms.where((t) => t.key == 'session:$session:$id').firstOrNull;
    if (t == null) return;
    final note = _noteOf(t.terminal);
    if (bytes.isNotEmpty) {
      t.terminal.write(utf8.decode(bytes, allowMalformed: true));
      note.activeAt = DateTime.now();
    }
    note.ended = !alive;
    _sync();
  }

  void _select(DeskTerm t) {
    _set(() {
      _selected = t.key;
      _settle();
    });
    widget.onPicked?.call();
  }

  void _create() {
    final s = widget.shells.create();
    _set(() {
      _filter = DeskTermFilter.all;
      _search.clear();
      _selected = 'shell:${s.id}';
      // Already open: creating it said so.
      _attached = _selected;
      _link?.dispose();
      _link = null;
    });
    widget.onPicked?.call();
  }

  Future<void> _rename(DeskTerm t) async {
    final name = await promptText(context,
        title: 'Rename terminal',
        initial: t.title,
        hint: 'Terminal name',
        saveLabel: 'Rename');
    if (name == null || name.trim().isEmpty || !mounted) return;
    if (t.inSession) {
      _set(() => _noteOf(t.terminal).title = name.trim());
    } else {
      widget.shells.rename(_id(t), name);
    }
  }

  Future<void> _copy(DeskTerm t) async {
    await Clipboard.setData(ClipboardData(text: deskTermOutput(t.terminal)));
    if (mounted) toast(context, 'Copied');
  }

  Future<void> _close(DeskTerm t) async {
    if (t.running &&
        !await confirmAction(context,
            title: 'Close terminal?',
            body: '${t.title} is still running. Closing it stops what it is '
                'doing.',
            confirmLabel: 'Close terminal')) {
      return;
    }
    if (!mounted) return;
    final shown = [
      for (final x in _shown)
        if (!x.inSession || x.key == t.key) x
    ];
    final at = shown.indexWhere((x) => x.key == t.key);
    final next = at < 0
        ? null
        : at + 1 < shown.length
            ? shown[at + 1]
            : at > 0
                ? shown[at - 1]
                : null;
    if (t.key == _selected) _selected = next?.key;
    if (!t.inSession) {
      widget.shells.close(_id(t));
    } else {
      final s = _sessionOf(t);
      if (s != null && s.mounted) {
        s.host.closeTerm(_id(t));
      } else {
        SessionShellLink.closeShell(widget.client, t.sessionId!, _id(t));
      }
      _noteOf(t.terminal).closed = true;
    }
    _set(_settle);
  }

  Future<void> _menu(DeskTerm t, {BuildContext? anchor, Offset? point}) async {
    final pick = await showAppMenu<String>(context,
        anchor: anchor,
        point: point,
        below: true,
        alignEnd: anchor != null,
        minWidth: 190,
        maxWidth: 240,
        items: [
          appMenuItem(value: 'rename', label: 'Rename', icon: 'edit'),
          appMenuItem(value: 'copy', label: 'Copy output', icon: 'copy'),
          if (point != null)
            appMenuItem(value: 'close', label: 'Close terminal', icon: 'x'),
        ]);
    if (!mounted) return;
    switch (pick) {
      case 'rename':
        await _rename(t);
      case 'copy':
        await _copy(t);
      case 'close':
        await _close(t);
    }
  }

  // List -----------------------------------------------------------------

  void _step(int by) {
    final order = _shown;
    if (order.isEmpty) return;
    final at = order.indexWhere((t) => _nodes[t.key]?.hasFocus ?? false);
    final node =
        _nodes[order[at < 0 ? 0 : (at + by).clamp(0, order.length - 1)].key];
    final target = node?.context;
    if (target == null) return;
    node!.requestFocus();
    Scrollable.ensureVisible(target,
        alignmentPolicy: by > 0
            ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
            : ScrollPositionAlignmentPolicy.keepVisibleAtStart);
  }

  Widget _buildList(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: _listTick,
        builder: (context, _, __) {
          Theme.of(context);
          final all = _terms;
          int? count(DeskTermFilter f) {
            final n = all.where(f.matches).length;
            return f == DeskTermFilter.stopped || n == 0 ? null : n;
          }

          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                  _step(1),
              const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                  _step(-1),
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(height: kMacOS ? kMacTitlebar : 0),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 10, 0),
                  child: Row(children: [
                    Expanded(
                      child: _Search(
                          text: _search,
                          focus: _searchFocus,
                          onChanged: () => _set(() {})),
                    ),
                    const SizedBox(width: 4),
                    DeskNew(label: 'New terminal', onTap: (_) => _create()),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 10, 0),
                  child: Wrap(spacing: 2, runSpacing: 2, children: [
                    for (final f in DeskTermFilter.values)
                      DeskFilterChip(
                        key: ValueKey('terminals-filter-${f.name}'),
                        label: f.label,
                        count: count(f),
                        selected: f == _filter,
                        onTap: () => _set(() => _filter = f),
                      ),
                  ]),
                ),
                Expanded(child: _rows(all.isEmpty)),
              ],
            ),
          );
        },
      );

  Widget _rows(bool none) {
    final sections = _sections;
    // With no terminal at all the reader says so.
    if (none) return const SizedBox();
    if (sections.isEmpty) {
      return _search.text.trim().isNotEmpty
          ? const _Said('Nothing matches', 'Try a name or a folder.')
          : _Said('No ${_filter.label.toLowerCase()} terminals',
              'The others are under All.');
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
      children: [
        for (final s in sections) ...[
          DeskSectionLabel(s.label),
          for (final t in s.terms) _row(t),
        ],
      ],
    );
  }

  Widget _row(DeskTerm t) {
    final selected = t.key == _selected;
    final folder = deskTermFolder(t);
    final age = _age(t);
    return Padding(
      key: ValueKey('terminal-${t.key}'),
      padding: const EdgeInsets.only(bottom: 1),
      child: DeskListRow(
        item: DeskItem(key: t.key, title: t.title),
        selected: selected,
        strong: selected || t.running,
        focusNode: _nodes.putIfAbsent(t.key, FocusNode.new),
        spoken: [
          t.title,
          t.state,
          if (t.inSession) t.sessionTitle,
          folder,
          age,
        ].where((s) => s.isNotEmpty).join(', '),
        face: SizedBox(
          width: scaledChrome(context, 24),
          child: Center(
            child: AppIcon('terminal',
                size: 20, color: selected ? Desk.onSelected : Desk.listTitle),
          ),
        ),
        second: (context, color, lit) {
          final style = deskRowSecond(color);
          return Row(children: [
            Text(t.state, style: style),
            const SizedBox(width: 8),
            Expanded(
              child: Text(folder,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: style),
            ),
            if (!lit && age.isNotEmpty) ...[
              const SizedBox(width: 16),
              Text(age, style: style),
            ],
          ]);
        },
        buttons: [
          DeskRowButton('x', 'Close terminal', () => unawaited(_close(t))),
        ],
        onOpen: () => _select(t),
        onMenu: (point) => unawaited(_menu(t, point: point)),
      ),
    );
  }

  // Reader ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    final t = _current;
    if (t == null) {
      return Column(children: [
        const ReaderHeader(title: 'Terminal'),
        Expanded(child: _nothing()),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ReaderHeader(
        title: t.title,
        detail: deskTermPath(t.folder),
        actions: [
          _Button('Close terminal', onTap: () => unawaited(_close(t))),
          Builder(
            builder: (anchor) => ReaderIconButton('more-horizontal',
                key: const ValueKey('terminal-more'),
                tooltip: 'More',
                onTap: () => unawaited(_menu(t, anchor: anchor))),
          ),
        ],
      ),
      Expanded(child: _view(t)),
    ]);
  }

  Widget _view(DeskTerm t) {
    final key = ValueKey('terminal-view-${t.key}');
    if (!t.inSession) {
      final s = widget.shells.byId(_id(t))!;
      return SessionTermView(
        key: key,
        page: true,
        alive: s.alive,
        ended: s.ended,
        title: s.title,
        terminal: s.terminal,
        onInput: (bytes) => widget.shells.write(s.id, bytes),
        onResize: (cols, rows) => widget.shells.resize(s.id, cols, rows),
        onClose: () => unawaited(_close(t)),
      );
    }
    final s = _sessionOf(t)!;
    if (s.mounted) {
      final v = s.host.buildView(_id(t), mobileKeys: false) as SessionTermView;
      return SessionTermView(
        key: key,
        page: true,
        alive: v.alive,
        ended: v.ended,
        title: t.title,
        onRestart: v.onRestart,
        terminal: v.terminal,
        onInput: v.onInput,
        onResize: v.onResize,
        onClose: () => unawaited(_close(t)),
      );
    }
    final note = _noteOf(t.terminal);
    Map<String, Object?> size() =>
        {'cols': t.terminal.viewWidth, 'rows': t.terminal.viewHeight};
    return SessionTermView(
      key: key,
      page: true,
      alive: t.running,
      ended: !t.running,
      title: t.title,
      terminal: t.terminal,
      onInput: (bytes) {
        note.typed = true;
        note.activeAt = DateTime.now();
        _link?.send('in', _id(t), {'data': base64Encode(bytes), ...size()});
      },
      // Until something is typed the shell may have exited unseen.
      onResize: (cols, rows) {
        if (!note.typed || (note.ended ?? false)) return;
        _link?.send('resize', _id(t), {'cols': cols, 'rows': rows});
      },
      onClose: () => unawaited(_close(t)),
    );
  }

  Widget _nothing() {
    final shells = widget.shells;
    if (shells.unreachable) {
      return const _Said("Can't reach this machine",
          'Your terminals keep running. Trying again.',
          top: 260);
    }
    if (!shells.ready) return const Center(child: DelayedSpinner(size: 18));
    if (_terms.isNotEmpty) {
      return const _Said('No terminal selected', 'Pick one from the list.',
          top: 260);
    }
    return _Said('No terminals open', 'They keep running until you close them.',
        top: 260, action: _Button('New terminal', onTap: _create));
  }
}

/// A 32px labelled button in the secondary fill.
class _Button extends StatelessWidget {
  const _Button(this.label, {required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ReaderPressable(
        label: label,
        onTap: onTap,
        radius: 9,
        fill: Desk.secondaryFill,
        hoverFill: Desk.secondaryFill.withValues(alpha: 0.86),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 32),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Text(label,
                maxLines: 1,
                softWrap: false,
                style: sans(13.5,
                    height: 20 / 13.5, weight: W.label, color: AppColors.fg1)),
          ),
        ),
      );
}

class _Said extends StatelessWidget {
  const _Said(this.title, this.body, {this.action, this.top = 212});
  final String title;
  final String body;
  final Widget? action;
  final double top;

  @override
  Widget build(BuildContext context) => Center(
        heightFactor: 1,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(26, top, 20, 24),
          child: Semantics(
            liveRegion: true,
            child: Column(children: [
              Text(title,
                  textAlign: TextAlign.center,
                  style: sans(15.5, height: 22 / 15.5, color: Desk.listText)
                      .copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 3),
              Text(body,
                  textAlign: TextAlign.center,
                  style: sans(13.5, height: 20 / 13.5, color: Desk.secondText)),
              if (action != null) ...[const SizedBox(height: 16), action!],
            ]),
          ),
        ),
      );
}

/// The list's search, typed into in place.
class _Search extends StatelessWidget {
  const _Search(
      {required this.text, required this.focus, required this.onChanged});
  final TextEditingController text;
  final FocusNode focus;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: focus,
        builder: (context, field) => Container(
          constraints: BoxConstraints(minHeight: scaledChrome(context, 36)),
          padding: const EdgeInsets.symmetric(horizontal: 11),
          decoration: BoxDecoration(
              color: Desk.searchFill, borderRadius: BorderRadius.circular(10)),
          foregroundDecoration: deskFocusRing(focus.hasFocus, 10),
          child: Row(children: [
            AppIcon('search', size: 16, color: Desk.railText),
            const SizedBox(width: 9),
            Expanded(child: field!),
          ]),
        ),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () {
              text.clear();
              onChanged();
              focus.unfocus();
            },
          },
          child: TextField(
            key: const ValueKey('terminals-search'),
            controller: text,
            focusNode: focus,
            onChanged: (_) => onChanged(),
            style: sans(14, color: Desk.listText),
            cursorWidth: 1.5,
            cursorColor: Desk.listText,
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: 'Search terminals',
              hintStyle: sans(14, color: Desk.railText),
            ),
          ),
        ),
      );
}
