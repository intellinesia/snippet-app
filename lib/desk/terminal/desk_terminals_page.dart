import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart' show Terminal;

import '../../api.dart';
import '../../app_activity.dart';
import '../../desk_tokens.dart';
import '../../motion.dart' show TabEnter;
import '../../screens/session.dart' show TerminalHost;
import '../../shells.dart';
import '../../term.dart';
import '../../text_size.dart';
import '../../theme.dart';
import '../../widgets.dart';
import '../desk_list.dart'
    show
        DeskFilterChip,
        DeskHeaderIcon,
        DeskListHeader,
        DeskNew,
        DeskPillsBar,
        DeskRetry;
import '../desk_list_model.dart' show DeskItem;
import '../desk_note.dart';
import '../desk_rows.dart';
import '../desk_search_field.dart';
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
  });

  final DaemonClient client;
  final ShellsController shells;
  final List<DeskTermSession> Function() sessions;

  @override
  State<DeskTerminalsPage> createState() => _DeskTerminalsPageState();
}

class _DeskTerminalsPageState extends State<DeskTerminalsPage> {
  String _query = '';
  bool _searchOpen = false;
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
      deskTermSections(_terms, filter: _filter, query: _query);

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
          onOut: (id, bytes, alive) => _onOut(t.sessionId!, id, bytes, alive),
          onList: (alive) => _onList(t.sessionId!, alive),
          onChange: () => _set(() {}));
    }
  }

  void _onList(String session, Map<String, bool> alive) {
    for (final t in _terms.where((t) => t.sessionId == session)) {
      _noteOf(t.terminal).ended = !(alive[_id(t)] ?? false);
    }
    _sync();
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
    DeskSeam.instance.closeListOver?.call();
  }

  void _create() {
    final s = widget.shells.create();
    _set(() {
      _filter = DeskTermFilter.all;
      _query = '';
      _selected = 'shell:${s.id}';
      // Already open: creating it said so.
      _attached = _selected;
      _link?.dispose();
      _link = null;
    });
    DeskSeam.instance.closeListOver?.call();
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
                // Its name with search, then the pills ending in the plus,
                // as Tasks.
                DeskListHeader('Terminals',
                    search: _searchOpen || _query.isNotEmpty
                        ? DeskSearchField(
                            fieldKey: const ValueKey('terminals-search'),
                            hint: 'Search terminals',
                            text: _query,
                            focusNode: _searchFocus,
                            onClose: () => _set(() {
                                  _searchOpen = false;
                                  _query = '';
                                }),
                            onChanged: (q) => _set(() => _query = q))
                        : null,
                    actions: [
                      DeskHeaderIcon('search',
                          pressKey: const ValueKey('terminals-search-open'),
                          label: 'Search terminals',
                          onTap: (_) {
                            _set(() => _searchOpen = true);
                            WidgetsBinding.instance.addPostFrameCallback(
                                (_) => _searchFocus.requestFocus());
                          }),
                    ]),
                DeskPillsBar(
                  pills: [
                    for (final f in DeskTermFilter.values)
                      DeskFilterChip(
                        key: ValueKey('terminals-filter-${f.name}'),
                        label: f.label,
                        count: count(f),
                        selected: f == _filter,
                        onTap: () => _set(() => _filter = f),
                      ),
                  ],
                  end: DeskNew(label: 'New terminal', onTap: (_) => _create()),
                ),
                const SizedBox(height: 6),
                Expanded(child: _rows(all.isEmpty)),
              ],
            ),
          );
        },
      );

  Widget _rows(bool none) {
    final sections = _sections;
    if (none) return _empty() ?? const SizedBox();
    if (sections.isEmpty) {
      return _query.trim().isNotEmpty
          ? const DeskNote.list('Nothing matches', 'Try a name or a folder.',
              icon: 'search')
          : DeskNote.list('No ${_filter.label.toLowerCase()} terminals',
              'The others are under All.',
              icon: 'terminal');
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
          final said = Row(children: [
            Text(t.state, style: style),
            const SizedBox(width: 8),
            Expanded(child: DeskSecondStatus(folder, style: style)),
          ]);
          return DeskSecondLine(said: said, facts: [
            if (!lit && age.isNotEmpty) Text(age, style: style),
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
        attached: widget.shells.attached(s.id),
        onReconnect: widget.shells.retry,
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
        attached: v.attached,
        onReconnect: v.onReconnect,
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
      attached: _link?.attached ?? false,
      onReconnect: () => _link?.retry(),
      onInput: (bytes) {
        // Anything sent to an exited shell starts a new one.
        if (note.ended ?? false) return;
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

  /// Why there are no terminals to show, or null while that is not known.
  Widget? _empty({bool page = false}) {
    final shells = widget.shells;
    if (!shells.unreachable && !shells.ready) return null;
    final (title, body, action) = shells.unreachable
        ? (
            "Couldn't reach this machine",
            'Check that it is on and connected.',
            DeskRetry(onTap: shells.retry) as Widget
          )
        : (
            'No terminals open',
            'They keep running until you close them.',
            _Button('New terminal', onTap: _create)
          );
    final icon = shells.unreachable ? 'wifi-off' : 'terminal';
    return page
        ? DeskNote(title, body, action: action, icon: icon)
        : DeskNote.list(title, body, action: action, icon: icon);
  }

  Widget _nothing() {
    if (_terms.isNotEmpty) {
      return const DeskNote('No terminal selected', 'Pick one from the list.',
          icon: 'terminal');
    }
    return switch (_empty(page: true)) {
      final note? => DeskUnlisted(child: note),
      null => const DeskListSkeleton(faces: false),
    };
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
        radius: Desk.buttonRadius(32),
        fill: Desk.secondaryFill,
        outlined: true,
        hoverFill: Desk.secondaryFill.fade( 0.86),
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
