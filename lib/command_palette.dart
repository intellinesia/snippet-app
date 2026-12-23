import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desk/desk_palette.dart';
import 'desk_tokens.dart';
import 'platform.dart';
import 'theme.dart';
import 'widgets.dart';
import 'tap_detector.dart';

enum PaletteKind {
  recent('Recent'),
  session('This chat'),
  command('Go to'),
  tab('Open tabs'),
  chat('Chats'),
  file('Files'),
  pr('Pull requests'),
  task('Tasks'),
  agent('Agents'),
  artifact('Artifacts'),
  terminal('Terminals'),
  setting('Settings');

  const PaletteKind(this.label);
  final String label;
}

class PaletteItem {
  final String id;
  final PaletteKind kind;
  final String icon;
  final String title;
  final String subtitle;
  final String shortcut;
  final List<String> keywords;
  final VoidCallback run;

  /// Stops or changes the agent's work. Never picked by default, nor recent.
  final bool risky;

  /// Desktop: its place among the main actions; null leaves it to a search.
  final int? action;

  /// Desktop: offered before anything is typed.
  final bool starter;

  /// Desktop: replaces [subtitle] among the recent rows.
  final String? recentDetail;

  const PaletteItem({
    required this.id,
    required this.kind,
    required this.icon,
    required this.title,
    required this.run,
    this.subtitle = '',
    this.shortcut = '',
    this.keywords = const [],
    this.risky = false,
    this.action,
    this.starter = false,
    this.recentDetail,
  });
}

class PaletteSource {
  final PaletteKind kind;
  final Future<List<PaletteItem>> Function() load;
  const PaletteSource(this.kind, this.load);
}

const _prefixes = <String, Set<PaletteKind>>{
  '>': {PaletteKind.session, PaletteKind.command, PaletteKind.setting},
  '@': {PaletteKind.agent},
  '#': {PaletteKind.pr},
  '/': {PaletteKind.file},
};

const _recentKey = 'palette.recent';
const _recentMax = 8;

Future<void> showCommandPalette(
  BuildContext context, {
  required List<PaletteItem> items,
  List<PaletteSource> sources = const [],
  String initialQuery = '',
}) {
  if (!kMobile) {
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close search',
      barrierColor: Desk.paletteScrim,
      transitionDuration: Motion.quick,
      pageBuilder: (_, __, ___) => DeskPaletteFrame(
          child: DeskPalette(
              items: items, sources: sources, initialQuery: initialQuery)),
      transitionBuilder: (_, anim, __, child) => FadeTransition(
          opacity: CurvedAnimation(
              parent: anim, curve: Motion.enter, reverseCurve: Motion.reverse),
          child: child),
    );
  }
  Widget body() =>
      _Palette(items: items, sources: sources, initialQuery: initialQuery);
  final view = View.of(context);
  final desktop =
      view.physicalSize.width / view.devicePixelRatio >= kDesktopBreakpoint;
  if (desktop) {
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'palette',
      barrierColor: Colors.transparent,
      transitionDuration: Motion.quick,
      pageBuilder: (ctx, _, __) => Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(S.s24, 96, S.s24, S.s24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640, maxHeight: 650),
            child: _solidFrame(body()),
          ),
        ),
      ),
      transitionBuilder: (ctx, anim, _, child) {
        final c = CurvedAnimation(parent: anim, curve: Motion.enter, reverseCurve: Motion.reverse);
        return FadeTransition(
            opacity: c,
            child: ScaleTransition(
                scale: Tween(begin: 0.98, end: 1.0).animate(c), child: child));
      },
    );
  }
  return showModalBottomSheet(
    sheetAnimationStyle: sheetMotion,
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) {
      final mq = MediaQuery.of(context);
      final available = mq.size.height - mq.viewInsets.bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: available * 0.85),
          child: AppSheetSurface(child: body()),
        ),
      );
    },
  );
}


Widget _solidFrame(Widget child) {
  final radius = BorderRadius.all(Radius.circular(R.lg));
  return DecoratedBox(
    decoration: BoxDecoration(
      color: AppColors.surface1,
      borderRadius: radius,
      border: Border.all(color: AppColors.lineStrong),
      boxShadow: overlayShadow,
    ),
    child: ClipRRect(
      borderRadius: radius,
      child: Material(type: MaterialType.transparency, child: child),
    ),
  );
}

double? fuzzyScore(String query, String text) {
  if (query.isEmpty) return 0;
  if (text.isEmpty) return null;
  final t = text.toLowerCase();
  final at = t.indexOf(query);
  if (at >= 0) {
    final boundary = at == 0 || _isBoundary(t.codeUnitAt(at - 1));
    return 100 +
        (boundary ? 40 : 0) +
        (at == 0 ? 20 : 0) -
        math.min(at, 30) -
        math.min(t.length - query.length, 40) * 0.25;
  }
  var score = 0.0;
  var ti = 0;
  var last = -2;
  for (var qi = 0; qi < query.length; qi++) {
    final c = query.codeUnitAt(qi);
    var found = -1;
    while (ti < t.length) {
      if (t.codeUnitAt(ti) == c) {
        found = ti;
        ti++;
        break;
      }
      ti++;
    }
    if (found < 0) return null;
    if (found == last + 1) {
      score += 6;
    } else if (found == 0 || _isBoundary(t.codeUnitAt(found - 1))) {
      score += 8;
    } else {
      score += 1;
    }
    last = found;
  }
  return score - math.min(t.length, 60) * 0.1;
}

bool _isBoundary(int c) =>
    c == 0x20 || c == 0x2F || c == 0x2D || c == 0x5F || c == 0x2E || c == 0x3A;

double? paletteScore(
    PaletteItem item, List<String> tokens, List<String> recent) {
  var total = 0.0;
  for (final tok in tokens) {
    var best = fuzzyScore(tok, item.title);
    final sub = fuzzyScore(tok, item.subtitle);
    if (sub != null && (best == null || sub * 0.6 > best)) best = sub * 0.6;
    for (final k in item.keywords) {
      final ks = fuzzyScore(tok, k);
      if (ks != null && (best == null || ks * 0.8 > best)) best = ks * 0.8;
    }
    if (best == null) return null;
    total += best;
  }
  if (!item.risky && recent.contains(item.id)) total += 15;
  return total;
}

Future<List<String>> loadPaletteRecent() async {
  try {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_recentKey) ?? const [];
  } catch (_) {
    return const [];
  }
}

Future<void> rememberPaletteItem(String id) async {
  try {
    final p = await SharedPreferences.getInstance();
    final r = [
      id,
      ...(p.getStringList(_recentKey) ?? const <String>[])
          .where((e) => e != id),
    ];
    await p.setStringList(_recentKey, r.take(_recentMax).toList());
  } catch (_) {}
}

class _Scored {
  final PaletteItem item;
  final double score;
  const _Scored(this.item, this.score);
}

class _Palette extends StatefulWidget {
  final List<PaletteItem> items;
  final List<PaletteSource> sources;
  final String initialQuery;
  const _Palette(
      {required this.items, required this.sources, this.initialQuery = ''});
  @override
  State<_Palette> createState() => _PaletteState();
}

class _PaletteState extends State<_Palette> {
  static const _rowHeight = 44.0;
  static const _headerHeight = 30.0;

  late final _ctrl = TextEditingController(text: widget.initialQuery);
  final _scroll = ScrollController();
  final Map<PaletteKind, List<PaletteItem>> _loaded = {};
  final Set<PaletteKind> _loading = {};
  List<String> _recent = const [];

  /// The row the arrows or pointer chose; null leaves the default.
  String? _picked;
  String? _hovered;
  int _selected = -1;
  late String _typed = _ctrl.text;
  List<Object> _rows = const [];

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() {
      if (_ctrl.text == _typed) return;
      setState(() {
        _typed = _ctrl.text;
        _picked = null;
      });
    });
    _loadRecent();
    widget.sources.forEach(_load);
  }

  void _load(PaletteSource s) {
    _loading.add(s.kind);
    s.load().then((items) {
      if (!mounted) return;
      setState(() {
        _loaded[s.kind] = items;
        _loading.remove(s.kind);
      });
    }, onError: (_) {
      if (!mounted) return;
      setState(() => _loading.remove(s.kind));
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    final r = await loadPaletteRecent();
    if (mounted) setState(() => _recent = r);
  }

  Iterable<PaletteItem> get _all sync* {
    yield* widget.items;
    for (final list in _loaded.values) {
      yield* list;
    }
  }

  (Set<PaletteKind>?, String) get _parsed {
    final raw = _ctrl.text.trimLeft();
    if (raw.isNotEmpty) {
      final kinds = _prefixes[raw[0]];
      if (kinds != null) return (kinds, raw.substring(1).trim().toLowerCase());
    }
    return (null, raw.trim().toLowerCase());
  }

  int _capFor(PaletteKind k) => switch (k) {
        PaletteKind.file => 20,
        PaletteKind.chat => 8,
        _ => 10,
      };

  List<Object> _buildRows() {
    final (kinds, q) = _parsed;
    final rows = <Object>[];
    if (q.isEmpty && kinds == null) {
      final byId = {for (final i in _all) i.id: i};
      final recent = [
        for (final id in _recent)
          if (byId[id] case final item? when !item.risky) item,
      ];
      final shown = <String>{};
      void section(PaletteKind label, Iterable<PaletteItem> items, int cap) {
        final list =
            items.where((i) => !shown.contains(i.id)).take(cap).toList();
        if (list.isEmpty) return;
        rows.add(label);
        rows.addAll(list);
        shown.addAll(list.map((e) => e.id));
      }

      Iterable<PaletteItem> of(PaletteKind k) =>
          widget.items.where((i) => i.kind == k);
      section(PaletteKind.recent, recent, _recentMax);
      final chat = of(PaletteKind.session);
      section(
          PaletteKind.session,
          [...chat.where((i) => !i.risky), ...chat.where((i) => i.risky)],
          6);
      section(PaletteKind.tab, of(PaletteKind.tab), 6);
      section(PaletteKind.chat, of(PaletteKind.chat), 5);
      // A taste of each kind, so the empty palette shows what it can reach.
      for (final k in const [
        PaletteKind.pr,
        PaletteKind.task,
        PaletteKind.agent,
        PaletteKind.setting,
      ]) {
        section(k, _all.where((i) => i.kind == k), 2);
      }
      section(PaletteKind.command, of(PaletteKind.command), 20);
      return rows;
    }

    final tokens = q.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    final groups = <PaletteKind, List<_Scored>>{};
    for (final item in _all) {
      if (kinds != null && !kinds.contains(item.kind)) continue;
      final s = tokens.isEmpty ? 0.0 : paletteScore(item, tokens, _recent);
      if (s == null) continue;
      (groups[item.kind] ??= []).add(_Scored(item, s));
    }
    double best(List<_Scored> l) => l.map((e) => e.score).reduce(math.max);
    final ordered = groups.entries.toList()
      ..sort((a, b) => best(b.value).compareTo(best(a.value)));
    for (final g in ordered) {
      if (tokens.isNotEmpty) {
        g.value.sort((a, b) => b.score.compareTo(a.score));
      }
      rows.add(g.key);
      rows.addAll(g.value.take(_capFor(g.key)).map((e) => e.item));
    }
    return rows;
  }

  List<PaletteItem> get _selectable => _rows.whereType<PaletteItem>().toList();

  void _move(int delta) {
    final rows = _selectable;
    if (rows.isEmpty) return;
    final to = _selected < 0 && delta < 0 ? -1 : _selected + delta;
    setState(() => _picked = rows[to % rows.length].id);
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureVisible());
  }

  void _ensureVisible() {
    if (!_scroll.hasClients) return;
    var y = 0.0;
    var idx = -1;
    for (final r in _rows) {
      if (r is PaletteKind) {
        y += _headerHeight;
        continue;
      }
      idx++;
      if (idx == _selected) break;
      y += _rowHeight;
    }
    final view = _scroll.position.viewportDimension;
    final off = _scroll.offset;
    final max = _scroll.position.maxScrollExtent;
    if (y - _headerHeight < off) {
      _scroll.jumpTo(math.max(0, y - _headerHeight).clamp(0, max).toDouble());
    } else if (y + _rowHeight + 6 > off + view) {
      _scroll.jumpTo((y + _rowHeight + 6 - view).clamp(0, max).toDouble());
    }
  }

  /// Rows arrive while the palette is open, so a choice is kept by id. With
  /// nothing typed, Enter must never land on a risky row by itself.
  int _selection(List<PaletteItem> rows) {
    final picked =
        _picked == null ? -1 : rows.indexWhere((i) => i.id == _picked);
    if (picked >= 0) return picked;
    if (_parsed.$2.isEmpty) return rows.indexWhere((i) => !i.risky);
    return rows.isEmpty ? -1 : 0;
  }

  void _run(PaletteItem item) {
    if (!item.risky) rememberPaletteItem(item.id);
    Navigator.pop(context);
    item.run();
  }

  void _runSelected() {
    final list = _selectable;
    if (_selected < 0 || _selected >= list.length) return;
    _run(list[_selected]);
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    _rows = _buildRows();
    final selectable = _selectable;
    _selected = _selection(selectable);
    final (kinds, q) = _parsed;
    final busy = _loading.isNotEmpty && (q.isNotEmpty || kinds != null);
    var index = -1;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => _move(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => _move(-1),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _move(1),
        const SingleActivator(LogicalKeyboardKey.keyP, control: true): () =>
            _move(-1),
        const SingleActivator(LogicalKeyboardKey.enter): _runSelected,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _runSelected,
        // The shell reads the held key and reuses the active tab.
        SingleActivator(LogicalKeyboardKey.enter,
            meta: kMacOS, control: !kMacOS): _runSelected,
        SingleActivator(LogicalKeyboardKey.numpadEnter,
            meta: kMacOS, control: !kMacOS): _runSelected,
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.pop(context),
      },
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        _mobileSearch(busy),
        Flexible(
          child: selectable.isEmpty
              ? Padding(
                  padding: EdgeInsets.fromLTRB(S.s16, S.s20, S.s16, S.s24),
                  child: Center(
                      heightFactor: 1,
                      child: Text(busy ? 'Searching…' : 'No matches',
                          style: TS.meta())),
                )
              : ListView(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: EdgeInsets.fromLTRB(S.s12, 0, S.s12, S.s8),
                  children: [
                    for (final r in _rows)
                      if (r is PaletteKind)
                        _header(r)
                      else
                        _row(r as PaletteItem, ++index),
                  ],
                ),
        ),
      ]),
    );
  }

  Widget _mobileSearch(bool busy) {
    return Container(
      height: 44,
      padding: EdgeInsets.symmetric(horizontal: S.s12),
      margin: EdgeInsets.fromLTRB(S.s16, S.s16, S.s16, S.s8),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(R.of(12)),
        border: Border.all(color: AppColors.border2),
      ),
      child: Row(children: [
        AppIcon('search', size: 16, color: AppColors.fg3),
        SizedBox(width: S.s8),
        Expanded(
          child: TextField(
            controller: _ctrl,
            autofocus: true,
            cursorColor: AppColors.accent,
            style: sans(14, color: AppColors.fg1),
            decoration: InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
              hintText: 'Search or jump to anything',
              hintStyle: sans(14, color: AppColors.fg3),
            ),
          ),
        ),
        if (busy)
          Padding(
            padding: EdgeInsets.only(left: S.s8),
            child: DelayedSpinner(size: 12, inline: true),
          ),
      ]),
    );
  }

  Widget _header(PaletteKind k) => SizedBox(
        height: _headerHeight,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
              S.s4, S.of(10), S.of(10), S.s2),
          child: Text(k.label, style: sans(12, color: AppColors.fg3)),
        ),
      );

  Widget _row(PaletteItem item, int i) {
    final selected = i == _selected;
    return MouseRegion(
      // The pointer lights a risky row but never aims Enter at it.
      onHover: (_) {
        if (_hovered == item.id && (item.risky || selected)) return;
        setState(() {
          _hovered = item.id;
          if (!item.risky) _picked = item.id;
        });
      },
      onExit: (_) {
        if (_hovered == item.id) setState(() => _hovered = null);
      },
      child: TapDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _run(item),
        child: Container(
          height: _rowHeight,
          padding: EdgeInsets.symmetric(horizontal: S.s8),
          decoration: BoxDecoration(
            color: selected || (item.risky && _hovered == item.id)
                ? AppColors.surface3
                : Colors.transparent,
            borderRadius: BorderRadius.circular(R.of(10)),
          ),
          child: Row(children: [
            SizedBox(
              width: 22,
              child: Center(
                child: AppIcon(item.icon, size: 15, color: AppColors.fg3),
              ),
            ),
            SizedBox(width: S.of(10)),
            Expanded(
              child: Row(children: [
                Flexible(
                  child: Text(item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: sans(14, color: AppColors.fg1)),
                ),
                if (item.subtitle.isNotEmpty)
                  Flexible(
                    child: Padding(
                      padding: EdgeInsets.only(left: S.s8),
                      child: Text(item.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(12, color: AppColors.fg3)),
                    ),
                  ),
              ]),
            ),
            if (item.shortcut.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(left: S.s8),
                child:
                    Text(item.shortcut, style: sans(11, color: AppColors.fg3)),
              ),
          ]),
        ),
      ),
    );
  }
}
