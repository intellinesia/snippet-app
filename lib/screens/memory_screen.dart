import 'package:flutter/material.dart';

import '../mobile_kit/index.dart' show MkIndexSheet, MkSubPageSheet;

import '../api.dart';
import '../mobile_kit.dart' show MkFilter, MkFilterGroup, MkSearchNoResults;
import '../mochi.dart';
import '../models.dart';
import '../motion.dart';
import '../motion_routes.dart';
import '../platform.dart';
import '../pull_refresh.dart';
import '../settings_form.dart';
import '../shell_panel.dart';
import '../chat/signal_row.dart' show agentDisplayName, ensureAgentNames;
import '../theme.dart';
import '../desktop_layout.dart';
import '../widgets.dart';
import 'memory_entries.dart';
import 'shell_nav.dart';

/// What agents remember: one git repo per scope (you, each project, each
/// agent, each session). Read-only here; agents write it and consolidation keeps
/// it tidy on its own.
class MemoryScreen extends StatefulWidget {
  final DaemonClient client;
  final bool embedded;
  final VoidCallback? onBack;

  /// For a host that already names the page, like the agent panel's segments.
  final bool hideBack;

  /// Open straight into one scope (`agent:<id>`, `session:<id>`, …).
  final String? initialKey;

  const MemoryScreen({
    super.key,
    required this.client,
    this.embedded = false,
    this.onBack,
    this.hideBack = false,
    this.initialKey,
  });

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  List<MemoryScope>? _scopes;
  String? _error;
  String? _open;
  bool _allSessions = false;
  DateTime? _shownAt;

  @override
  void initState() {
    super.initState();
    _scopes = widget.client.cachedMemoryScopes();
    _open = widget.initialKey;
    ensureAgentNames(widget.client);
    _load();
  }

  Future<void> _load() async {
    try {
      final scopes = await widget.client.memoryScopes();
      if (mounted) {
        setState(() {
          _scopes = scopes;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  /// Phones push the scope as its own screen so the system back button
  /// returns to this list instead of leaving Memory altogether.
  void _openScopeKey(String key) {
    if (!kMobile) {
      setState(() => _open = key);
      return;
    }
    final scope = _scopes?.where((s) => s.key == key).firstOrNull;
    Navigator.of(context)
        .push(AppPageRoute<void>(
          builder: (ctx) => Scaffold(
            backgroundColor: AppColors.paneBg,
            body: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (kMobile)
                    SettingsHeader(
                      title: scopeTitle(scope, key),
                      compact: true,
                      onBack: () => Navigator.of(ctx).maybePop(),
                    )
                  else
                    NavBackRow(
                        title: scopeTitle(scope, key),
                        onBack: () => Navigator.of(ctx).maybePop()),
                  Expanded(
                    child: MkSubPageSheet(
                      child: _ScopeView(
                          client: widget.client, scopeKey: key, scope: scope),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ))
        .then((_) => _load());
  }

  MemoryScope? get _openScope =>
      _scopes?.where((s) => s.key == _open).firstOrNull;

  void _close() {
    if (_open != null && widget.initialKey == null) {
      setState(() => _open = null);
      _load();
    } else {
      (widget.onBack ?? () => Navigator.pop(context))();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!kMobile &&
        widget.embedded &&
        widget.initialKey == null &&
        widget.onBack == null) {
      return _deskDialog();
    }
    final open = _open;
    final scope = _openScope;
    final title = open == null ? 'Memory' : scopeTitle(scope, open);
    final initialScopeRoot =
        widget.initialKey != null && open == widget.initialKey;
    final tabRoot = !kMobile &&
        (open == null || initialScopeRoot) &&
        ShellPanelRoot.isRoot(context);
    final body = Swap(
      stateKey: open ?? 'list',
      fill: true,
      child: open == null
          ? _list()
          : _ScopeView(
              key: ValueKey(open),
              client: widget.client,
              scopeKey: open,
              scope: scope,
              topPad: widget.hideBack && !kMobile && !tabRoot ? 14 : 0,
            ),
    );
    final back = !widget.hideBack &&
        (open != null || widget.onBack != null || !widget.embedded);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tabRoot)
          DeskTabHeader(
              title: 'Memory', subtitle: initialScopeRoot ? title : null)
        else if (back)
          if (kMobile)
            SettingsHeader(title: title, compact: true, onBack: _close)
          else
            NavBackRow(title: title, onBack: _close)
        else if (!widget.embedded)
          const SizedBox.shrink(),
        Expanded(
            child: kMobile && back && !MkIndexSheet.on(context)
                ? MkSubPageSheet(child: body)
                : body),
      ],
    );
    final scoped = kMobile ? CardGroupScope(child: content) : content;
    if (widget.embedded) {
      // Inside a shell pane the pane's own tint shows through, like Files.
      final page = kMobile ||
          (widget.initialKey != null &&
              ShellPanelScope.maybeOf(context) == null);
      return Material(
        color: page && !MkIndexSheet.on(context)
            ? AppColors.paneBg
            : Colors.transparent,
        child: page ? SafeArea(bottom: false, child: scoped) : scoped,
      );
    }
    return Scaffold(body: SafeArea(bottom: false, child: scoped));
  }

  Widget _list() {
    final tabRoot = !kMobile && ShellPanelRoot.isRoot(context);
    final scopes = _scopes;
    if (scopes == null) {
      return Center(
        child: _error == null
            ? const Spinner(size: 20)
            : Padding(
                padding: EdgeInsets.all(S.s24),
                child: Text(_error!,
                    textAlign: TextAlign.center, style: TS.meta()),
              ),
      );
    }
    _shownAt ??= DateTime.now();
    final global = scopes.where((s) => s.kind == 'global').toList();
    final projects = scopes
        .where((s) =>
            s.kind == 'project' &&
            !RegExp(r'^(-tmp|lane-ro-dirty-)').hasMatch(s.label))
        .toList()
      ..sort((a, b) => (b.lastCommitAt ?? 0).compareTo(a.lastCommitAt ?? 0));
    final agents = scopes.where((s) => s.kind == 'agent').toList()
      ..sort((a, b) => a.label.compareTo(b.label));
    final sessions = scopes.where((s) => s.kind == 'session').toList()
      ..sort((a, b) => (b.lastCommitAt ?? 0).compareTo(a.lastCommitAt ?? 0));
    final shownSessions = _allSessions ? sessions : sessions.take(5).toList();
    var index = 0;
    Widget group(String label, List<MemoryScope> items, {Widget? footer}) {
      if (items.isEmpty) return const SizedBox.shrink();
      return Appear(
        index: index++,
        since: _shownAt,
        child: Padding(
          padding: EdgeInsets.only(bottom: kMobile ? 0 : S.of(18)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (label.isNotEmpty)
                kMobile ? SettingsGroupLabel(label) : SectionHeader(label),
              ListGroup(children: [
                for (final s in items)
                  if (kMobile)
                    V5SettingsRow(
                      label: scopeTitle(s, s.key),
                      subtitle: scopeStatus(s),
                      leading: scopeLeading(s, v5: true),
                      onTap: () => _openScopeKey(s.key),
                    )
                  else
                    ListRow(
                      title: scopeTitle(s, s.key),
                      subtitle: scopeStatus(s),
                      leading: scopeLeading(s),
                      trailing: AppIcon('chevron-right',
                          size: 15, color: AppColors.fg3),
                      onTap: () => _openScopeKey(s.key),
                    ),
                if (footer != null) footer,
              ]),
            ],
          ),
        ),
      );
    }

    return PullToRefresh(
      onRefresh: _load,
      child: PageBody(
        maxWidth: tabRoot ? double.infinity : 720,
        children: [
          if (!kMobile)
            Padding(
              padding: EdgeInsets.fromLTRB(
                  kMobile ? 0 : S.s4, 0, kMobile ? 0 : S.s4, S.s16),
              child: Text(
                  'What your agents remember, kept as files in git. Agents write it as they work, and it is consolidated in the background.',
                  style: sans(kMobile ? 15 : 13,
                      height: kMobile ? 20 / 15 : 19 / 13,
                      color: AppColors.fg3)),
            ),
          group('', global),
          group('Projects', projects),
          group('Agents', agents),
          group(
            'Sessions',
            shownSessions,
            footer: sessions.length > 5 && !_allSessions
                ? ListRow(
                    title: 'Show all ${sessions.length} sessions',
                    titleWidget: Text('Show all ${sessions.length} sessions',
                        style: sans(14, color: AppColors.accent)),
                    onTap: () => setState(() => _allSessions = true),
                  )
                : null,
          ),
          if (scopes.isEmpty)
            const EmptyState(
              icon: 'brain',
              title: 'Nothing remembered yet',
              body: 'Memory fills in as agents work.',
            ),
        ],
      ),
    );
  }

  Widget _deskDialog() {
    final open = _open;
    if (open != null) {
      final scope = _openScope;
      final scopeView = _ScopeView(
        key: ValueKey(open),
        client: widget.client,
        scopeKey: open,
        scope: scope,
        hideSubtitle: true,
        topPad: S.s12,
      );
      if (SettingsChromeScope.of(context)) {
        return SettingsBreadcrumbHost(
          parent: 'Memory',
          title: scopeTitle(scope, open),
          onBack: _close,
          child: scopeView,
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(S.s32, S.s24, S.s32, 0),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: SettingsHeader(
                  back: SettingsBack('Memory', onTap: _close),
                  title: scopeTitle(scope, open),
                  subtitle: scope == null ? null : scopeStatus(scope),
                ),
              ),
            ),
          ),
          Expanded(child: scopeView),
        ],
      );
    }
    final scopes = _scopes;
    if (scopes == null) {
      return SettingsColumn(children: [
        const SettingsHeader(
          title: 'Memory',
          subtitle:
              'What your agents remember, kept as files in git and consolidated in the background.',
        ),
        SizedBox(height: S.s8),
        SettingsGroup(children: [
          _error == null
              ? const SettingsRow(label: 'Loading memory…')
              : SettingsRow(
                  label: "Couldn't load memory",
                  sub: _error,
                  danger: true,
                  trailing: Btn('Retry',
                      small: true, variant: BtnVariant.secondary, onTap: _load),
                ),
        ]),
      ]);
    }
    final global = scopes.where((s) => s.kind == 'global').toList();
    final projects = scopes
        .where((s) =>
            s.kind == 'project' &&
            !RegExp(r'^(-tmp|lane-ro-dirty-)').hasMatch(s.label))
        .toList()
      ..sort((a, b) => (b.lastCommitAt ?? 0).compareTo(a.lastCommitAt ?? 0));
    final agents = scopes.where((s) => s.kind == 'agent').toList()
      ..sort((a, b) => a.label.compareTo(b.label));
    final sessions = scopes.where((s) => s.kind == 'session').toList()
      ..sort((a, b) => (b.lastCommitAt ?? 0).compareTo(a.lastCommitAt ?? 0));
    final shownSessions = _allSessions ? sessions : sessions.take(5).toList();
    Widget group(String label, List<MemoryScope> items, {Widget? extra}) {
      if (items.isEmpty) return const SizedBox.shrink();
      return SettingsGroup(
        header: label.isEmpty ? null : label,
        children: [
          for (final s in items)
            SettingsRow(
              label: scopeTitle(s, s.key),
              sub: scopeStatus(s),
              leading: scopeLeading(s),
              chevron: true,
              onTap: () => _openScopeKey(s.key),
            ),
          if (extra != null) extra,
        ],
      );
    }

    return SettingsColumn(children: [
      const SettingsHeader(
        title: 'Memory',
        subtitle:
            'What your agents remember, kept as files in git and consolidated in the background.',
      ),
      SizedBox(height: S.s8),
      if (scopes.isEmpty)
        const SettingsGroup(children: [
          SettingsRow(
              label: 'Nothing remembered yet',
              sub: 'Memory fills in as agents work.'),
        ])
      else ...[
        group('', global),
        group('Projects', projects),
        group('Agents', agents),
        group(
          'Sessions',
          shownSessions,
          extra: sessions.length > 5 && !_allSessions
              ? SettingsRow(
                  label: 'Show all ${sessions.length} sessions',
                  onTap: () => setState(() => _allSessions = true),
                )
              : null,
        ),
      ],
    ]);
  }
}

String scopeTitle(MemoryScope? s, String key) {
  if (s == null) {
    final kind = key.split(':').first;
    return switch (kind) {
      'global' => 'You',
      'session' => 'This session',
      _ => key.split(':').skip(1).join(':'),
    };
  }
  return switch (s.kind) {
    'global' => 'You',
    'session' => sessionScopeTitle(s.label),
    'agent' => agentDisplayName(s.key),
    _ => s.label,
  };
}

String sessionScopeTitle(String id) {
  final workspace =
      id.split('/').first.replaceFirst(RegExp(r'-[0-9a-f]{8,}$'), '');
  return id.contains('/conversations/') ? '$workspace · chat' : workspace;
}

String scopeIcon(String kind) => switch (kind) {
      'global' => 'user',
      'project' => 'folder',
      'agent' => 'agent',
      _ => 'chat-thread',
    };

/// An agent scope shows the agent's character; the rest a kind icon.
Widget scopeLeading(MemoryScope s, {bool v5 = false}) {
  if (s.kind == 'agent' && s.key.startsWith('agent:')) {
    // The icon-well size, so agent rows align with kind rows on both looks.
    final size = v5 ? Grouped.well : 28.0;
    return SizedBox.square(
      dimension: size,
      child: AgentMochi(s.key.substring('agent:'.length), size: size),
    );
  }
  return v5 ? V5IconTile(scopeIcon(s.kind)) : IconTile(scopeIcon(s.kind));
}

/// "2 hours ago" style, as the status lines read in full words.
String memoryAgo(int unixSec) {
  final d = DateTime.now()
      .difference(DateTime.fromMillisecondsSinceEpoch(unixSec * 1000));
  String n(int v, String unit) => '$v $unit${v == 1 ? '' : 's'} ago';
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return n(d.inMinutes, 'minute');
  if (d.inHours < 24) {
    return n(d.inHours, 'hour');
  }
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 30) return n(d.inDays, 'day');
  return n((d.inDays / 30).floor(), 'month');
}

String scopeStatus(MemoryScope s) {
  final entries = '${s.entries} ${s.entries == 1 ? 'entry' : 'entries'}';
  if (s.consolidating) return '$entries · consolidating now';
  if (s.kind == 'session') {
    return s.lastCommitAt == null
        ? entries
        : '$entries · updated ${memoryAgo(s.lastCommitAt!)}';
  }
  final consolidated = s.lastConsolidated == null
      ? 'not consolidated yet'
      : 'consolidated ${memoryAgo(s.lastConsolidated!)}';
  return '$entries · $consolidated';
}

/// One scope: its MEMORY.md (or a linked topic file), its files, its history.
class _ScopeView extends StatefulWidget {
  final DaemonClient client;
  final String scopeKey;
  final MemoryScope? scope;
  final bool hideSubtitle;
  final double topPad;
  const _ScopeView({
    super.key,
    required this.client,
    required this.scopeKey,
    required this.scope,
    this.hideSubtitle = false,
    this.topPad = 0,
  });

  @override
  State<_ScopeView> createState() => _ScopeViewState();
}

enum _Tab { memory, files, history }

class _ScopeViewState extends State<_ScopeView> {
  _Tab _tab = _Tab.memory;
  final List<String> _trail = ['MEMORY.md'];
  String? _content;
  List<String> _files = const [];
  List<MemoryCommit>? _history;
  String? _error;
  String? _historyError;
  final _search = TextEditingController();

  String get _path => _trail.last;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    _loadFile();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadFile() async {
    final path = _path;
    setState(() {
      _content = null;
      _error = null;
    });
    try {
      final f = await widget.client.memoryFile(widget.scopeKey, path: path);
      if (mounted && path == _path) {
        setState(() {
          _content = f.content;
          _files = f.files;
        });
      }
    } catch (e) {
      if (mounted && path == _path) setState(() => _error = '$e');
    }
  }

  Future<void> _loadHistory() async {
    setState(() => _historyError = null);
    try {
      final h = await widget.client.memoryHistory(widget.scopeKey);
      if (mounted) setState(() => _history = h);
    } catch (e) {
      if (mounted) setState(() => _historyError = '$e');
    }
  }

  void _openFile(String path, {MemoryEntry? topic}) {
    final file = path.contains('.') ? path : '$path.md';
    if (kMobile) {
      _pushLevel(_MemoryFilePage(
          client: widget.client,
          scopeKey: widget.scopeKey,
          path: file,
          topic: topic,
          onChanged: _markLevelChanged));
      return;
    }
    setState(() {
      _tab = _Tab.memory;
      if (_trail.last != file) _trail.add(file);
    });
    _loadFile();
  }

  void _backFile() {
    if (_trail.length < 2) return;
    setState(() => _trail.removeLast());
    _loadFile();
  }

  /// Phones push each level below the index as its own page, so the edge
  /// swipe and system back step back one level at a time.
  Future<void> _pushLevel(Widget body) async {
    _levelChanged = false;
    await Navigator.of(context).push<bool>(AppPageRoute(
        builder: (_) => _MemoryLevelPage(
            title: scopeTitle(widget.scope, widget.scopeKey), child: body)));
    if (_levelChanged && mounted) _loadFile();
  }

  // An edit or forget on any pushed level, however deep.
  bool _levelChanged = false;
  void _markLevelChanged() => _levelChanged = true;

  @override
  Widget build(BuildContext context) {
    final s = widget.scope;
    final side = kMobile ? M.gutter : 24.0;
    final page = PopScope(
      canPop: _trail.length < 2,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _backFile();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Phone: the tabs lead; the entry count adds nothing to act on.
          if (s != null && !widget.hideSubtitle && !kMobile)
            Padding(
              padding:
                  EdgeInsets.fromLTRB(side + S.s4, widget.topPad, side, S.s8),
              child: Text(scopeStatus(s),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sans(13, color: AppColors.fg3)),
            )
          else if (widget.topPad > 0)
            SizedBox(height: widget.topPad)
          else if (kMobile)
            const SizedBox(height: 12),
          if (kMobile)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: MkFilterGroup<_Tab>(
                padding: EdgeInsets.fromLTRB(side, 0, side, 0),
                options: const [
                  MkFilter(_Tab.memory, 'Memory'),
                  MkFilter(_Tab.files, 'Files'),
                  MkFilter(_Tab.history, 'History'),
                ],
                selected: _tab,
                onSelect: (t) {
                  setState(() => _tab = t);
                  if (t == _Tab.history && _history == null) _loadHistory();
                },
              ),
            )
          else
            Padding(
              key: const ValueKey('memory-scope-tabs'),
              padding: EdgeInsets.fromLTRB(side, 0, side, S.of(10)),
              child: Row(children: [
                Pills<_Tab>(
                  items: const [
                    (_Tab.memory, 'Memory'),
                    (_Tab.files, 'Files'),
                    (_Tab.history, 'History'),
                  ],
                  selected: _tab,
                  onSelect: (t) {
                    setState(() => _tab = t);
                    if (t == _Tab.history && _history == null) _loadHistory();
                  },
                ),
              ]),
            ),
          Expanded(
            child: Swap(
              stateKey: '$_tab:$_path:${_content != null}',
              fill: true,
              child: switch (_tab) {
                _Tab.memory => _memory(side),
                _Tab.files => _fileList(side),
                _Tab.history => _historyList(side),
              },
            ),
          ),
        ],
      ),
    );
    if (kMobile) return page;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680 + 48),
        child: page,
      ),
    );
  }

  String _emptyBody() {
    final key = widget.scopeKey;
    if (key.startsWith('agent:')) {
      final name = widget.scope?.label ?? key.substring('agent:'.length);
      return 'Filled by sessions and tasks run as $name. Lessons from your other sessions go to global and project memory.';
    }
    if (key.startsWith('project:')) {
      return 'Filled by sessions working in this project.';
    }
    return 'Entries appear here as agents save what they learn.';
  }

  Widget _memory(double side) {
    final content = _content;
    if (content == null) {
      final error = _error;
      if (error == null) return const Center(child: Spinner(size: 20));
      return Center(
        child: Padding(
          padding: EdgeInsets.all(S.s24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(error,
                textAlign: TextAlign.center,
                style: sans(13, height: 1.4, color: AppColors.danger)),
            SizedBox(height: S.s12),
            Btn('Retry', small: true, onTap: _loadFile),
          ]),
        ),
      );
    }
    final hasEntries = content
        .split('\n')
        .any((l) => l.trim().startsWith('- ') || l.contains('[['));
    if (!hasEntries && _trail.length < 2) {
      return Center(
        child: EmptyState(
          icon: 'brain',
          title: 'Nothing remembered yet',
          body: _emptyBody(),
        ),
      );
    }
    if (kMobile && _trail.length < 2) {
      return _index(side, content);
    }
    return SelectionArea(
      child: ListView(
        padding: EdgeInsets.fromLTRB(side, S.s4, side, S.s40),
        children: [
          if (_trail.length > 1)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _backFile,
                style: TextButton.styleFrom(
                  foregroundColor: AppColors.fg3,
                  minimumSize: kMobile ? const Size(0, 30) : const Size(0, 28),
                  padding:
                      EdgeInsets.symmetric(horizontal: kMobile ? S.s6 : S.s8),
                  tapTargetSize:
                      kMobile ? null : MaterialTapTargetSize.shrinkWrap,
                ),
                icon: AppIcon('chevron-left', size: 14, color: AppColors.fg3),
                label: Text(_trail[_trail.length - 2],
                    style: sans(13, color: AppColors.fg3)),
              ),
            ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: SizedBox(
                width: double.infinity,
                child: MarkdownBody(
                  data: memoryMarkdown(content),
                  selectable: false,
                  styleSheet: documentMarkdownStyle(context)
                      .copyWith(em: sans(12, color: AppColors.fg3)),
                  builders: {'pre': PreBlockBuilder()},
                  onTapLink: (_, href, __) {
                    if (href != null && href.startsWith('memory:')) {
                      _openFile(href.substring('memory:'.length));
                    } else {
                      openMarkdownLink(href, context);
                    }
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  void _openEntry(MemoryEntry e) {
    final f = e.file;
    if (f == null) {
      _pushLevel(_MemoryNotePage(
          client: widget.client,
          scopeKey: widget.scopeKey,
          entry: e,
          onChanged: _markLevelChanged));
    } else {
      _openFile(f, topic: e);
    }
  }

  /// Phone: the scope's index with search; topics first, then notes grouped
  /// by the day they were saved. A topic or note opens in full.
  Widget _index(double side, String content) {
    final all = parseMemoryEntries(content);
    final shown = [
      for (final e in all)
        if (memoryEntryMatches(e, _search.text)) e
    ];
    final q = _search.text.trim();
    final topics = [
      for (final e in shown)
        if (e.file != null) e
    ];
    final days = <String, List<MemoryEntry>>{};
    for (final e in shown) {
      if (e.file != null) continue;
      final d = memoryDay(e.added);
      days.putIfAbsent(d.isEmpty ? 'Earlier' : _capFirst(d), () => []).add(e);
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(side, S.s2, side, S.s40),
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: MemorySearchField(controller: _search),
        ),
        if (shown.isEmpty)
          q.isEmpty
              ? EmptyRow(_emptyBody(), mood: EmptyMood.fresh)
              : MkSearchNoResults(q,
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 14)),
        if (topics.isNotEmpty)
          SettingsGroup(header: 'Topics', children: [
            for (final e in topics)
              MemoryEntryRow(entry: e, onTap: () => _openEntry(e)),
          ]),
        for (final d in days.entries)
          SettingsGroup(header: d.key, children: [
            for (final e in d.value)
              MemoryEntryRow(entry: e, onTap: () => _openEntry(e)),
          ]),
        if (shown.isNotEmpty && !kMobile)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Saved by agents while they work.',
                textAlign: TextAlign.center,
                style: sans(13, color: AppColors.fg3)),
          ),
      ],
    );
  }

  Widget _fileList(double side) => PageBody(
        topPadding: 4,
        children: [
          ListGroup(children: [
            for (final f in _files)
              ListRow(
                title: f,
                titleWidget: Text(f,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: mono(13, color: AppColors.fg1)),
                leading: IconTile(f == 'MEMORY.md' ? 'brain' : 'file-text'),
                onTap: () {
                  if (kMobile) {
                    // The index is MEMORY.md itself; other files push.
                    if (f == 'MEMORY.md') {
                      setState(() => _tab = _Tab.memory);
                    } else {
                      _openFile(f);
                    }
                    return;
                  }
                  setState(() {
                    _trail
                      ..clear()
                      ..add('MEMORY.md');
                  });
                  _openFile(f);
                },
              ),
          ]),
        ],
      );

  Widget _historyList(double side) {
    final history = _history;
    if (history == null) {
      final error = _historyError;
      if (error == null) return const Center(child: Spinner(size: 20));
      return Center(
        child: Padding(
          padding: EdgeInsets.all(S.s24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(error,
                textAlign: TextAlign.center,
                style: sans(13, height: 1.4, color: AppColors.danger)),
            SizedBox(height: S.s12),
            Btn('Retry', small: true, onTap: _loadHistory),
          ]),
        ),
      );
    }
    return PageBody(
      topPadding: 4,
      children: [
        for (final c in history)
          Padding(
            padding: EdgeInsets.symmetric(vertical: S.s8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: EdgeInsets.only(top: S.s2),
                child: AppIcon(c.isConsolidation ? 'layers' : 'git-commit',
                    size: 15,
                    color:
                        c.isConsolidation ? AppColors.accent : AppColors.fg3),
              ),
              SizedBox(width: S.of(10)),
              Expanded(
                child: Text(
                    c.isConsolidation
                        ? c.subject.substring('Consolidate:'.length).trim()
                        : c.subject,
                    style: sans(14, height: 19 / 14, color: AppColors.fg1)),
              ),
              SizedBox(width: S.of(10)),
              Text(relativeTime(c.date),
                  style: sans(12, color: AppColors.fg3, tabular: true)),
            ]),
          ),
      ],
    );
  }
}

/// A phone memory level as its own page: the scope's header with back, then
/// the level. Popping with `true` tells the index to reload.
class _MemoryLevelPage extends StatelessWidget {
  const _MemoryLevelPage({required this.title, required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.paneBg,
        body: SafeArea(
          bottom: false,
          child: CardGroupScope(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SettingsHeader(
                    title: title,
                    compact: true,
                    onBack: () => Navigator.of(context).maybePop()),
                Expanded(child: MkSubPageSheet(child: child)),
              ],
            ),
          ),
        ),
      );
}

/// Phone: one note in full with Edit and Forget.
class _MemoryNotePage extends StatelessWidget {
  const _MemoryNotePage(
      {required this.client,
      required this.scopeKey,
      required this.entry,
      required this.onChanged});
  final DaemonClient client;
  final String scopeKey;
  final MemoryEntry entry;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final when = memoryDay(entry.added);
    final nav = Navigator.of(context);
    return SelectionArea(
      child: ListView(
        padding: EdgeInsets.fromLTRB(M.gutter, S.s4, M.gutter, S.s40),
        children: [
          Row(children: [
            Expanded(
              child: Text(when.isEmpty ? 'Note' : 'Added $when',
                  style: sans(12, color: AppColors.fg3)),
            ),
            MemoryAction('Edit', () async {
              final text =
                  await editMemoryNote(context, client, scopeKey, entry);
              if (text == null) return;
              onChanged();
              nav.pop(true);
            }),
            MemoryAction('Forget', () async {
              if (await forgetMemoryEntry(context, client, scopeKey, entry)) {
                onChanged();
                nav.pop(true);
              }
            }, danger: true),
          ]),
          SizedBox(height: S.s8),
          Text(entry.text, style: sans(14, height: 1.55, color: AppColors.fg2)),
        ],
      ),
    );
  }
}

/// Phone: one memory file (a topic or any file in the scope). `[[links]]`
/// push the next file; Forget on a topic returns to the index.
class _MemoryFilePage extends StatefulWidget {
  const _MemoryFilePage(
      {required this.client,
      required this.scopeKey,
      required this.path,
      required this.onChanged,
      this.topic});
  final DaemonClient client;
  final String scopeKey;
  final String path;
  final MemoryEntry? topic;
  final VoidCallback onChanged;

  @override
  State<_MemoryFilePage> createState() => _MemoryFilePageState();
}

class _MemoryFilePageState extends State<_MemoryFilePage> {
  String? _content;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _content = null;
      _error = null;
    });
    try {
      final f =
          await widget.client.memoryFile(widget.scopeKey, path: widget.path);
      if (mounted) setState(() => _content = f.content);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _open(String path) async {
    final file = path.contains('.') ? path : '$path.md';
    final changed = await Navigator.of(context).push<bool>(AppPageRoute(
        builder: (_) => _MemoryLevelPage(
            title: _levelTitle(context),
            child: _MemoryFilePage(
                client: widget.client,
                scopeKey: widget.scopeKey,
                path: file,
                onChanged: widget.onChanged))));
    if (changed == true && mounted) _load();
  }

  String _levelTitle(BuildContext context) =>
      context.findAncestorWidgetOfExactType<_MemoryLevelPage>()?.title ??
      'Memory';

  Future<void> _forget(MemoryEntry e) async {
    final nav = Navigator.of(context);
    if (await forgetMemoryEntry(context, widget.client, widget.scopeKey, e)) {
      widget.onChanged();
      nav.pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = _content;
    final topic = widget.topic;
    final Widget body;
    if (content == null) {
      final error = _error;
      body = error == null
          ? const Center(child: Spinner(size: 20))
          : Center(
              child: Padding(
                padding: EdgeInsets.all(S.s24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(error,
                      textAlign: TextAlign.center,
                      style: sans(13, height: 1.4, color: AppColors.danger)),
                  SizedBox(height: S.s12),
                  Btn('Retry', small: true, onTap: _load),
                ]),
              ),
            );
    } else {
      body = SelectionArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(M.gutter, S.s4, M.gutter, S.s40),
          children: [
            Padding(
              padding: EdgeInsets.only(left: S.s4, bottom: S.s8),
              child: Row(children: [
                Expanded(
                  child: Text(topic == null ? widget.path : '${topic.file}.md',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: mono(14, color: AppColors.fg1)),
                ),
                if (topic != null)
                  MemoryAction('Forget', () => _forget(topic), danger: true),
              ]),
            ),
            MarkdownBody(
              data: memoryMarkdown(content),
              selectable: false,
              styleSheet: documentMarkdownStyle(context)
                  .copyWith(em: sans(12, color: AppColors.fg3)),
              builders: {'pre': PreBlockBuilder()},
              onTapLink: (_, href, __) {
                if (href != null && href.startsWith('memory:')) {
                  _open(href.substring('memory:'.length));
                } else {
                  openMarkdownLink(href, context);
                }
              },
            ),
          ],
        ),
      );
    }
    return body;
  }
}

/// MEMORY.md as readable markdown: `[[links]]` become tappable, and the
/// `[source: …; added: …]` metadata shrinks to a quiet date.
String memoryMarkdown(String text) {
  var out = text.replaceAllMapped(
      RegExp(r'\[\[([^\]]+)\]\]'), (m) => '[${m[1]}](memory:${m[1]})');
  out = out.replaceAllMapped(
      RegExp(r'[ \t]*\[(?:source|added)[^\]\n]*\]', multiLine: true), (m) {
    final added = RegExp(r'added: (\d{4}-\d{2}-\d{2})').firstMatch(m[0]!);
    return added == null ? '' : '  *${added[1]}*';
  });
  return out;
}

String _capFirst(String s) =>
    s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';
