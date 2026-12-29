import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../desk_tokens.dart';
import '../../desktop_layout.dart'
    show SettingsBreadcrumbController, SettingsFit, SettingsReadingColumn;
import '../../keyboard_moves.dart';
import '../../motion.dart' show Swap;
import '../../platform.dart' show kMacOS;
import '../../screens/settings_overlay.dart' show SettingsHost;
import '../../screens/settings_pages.dart';
import '../../screens/settings_panel.dart' show SettingsPage;
import '../../settings_landing.dart';
import '../../theme.dart';
import '../../widgets.dart' show AppIcon, HeaderAction;
import '../desk_button.dart';
import '../desk_layout.dart' show kDeskTopInset;
import '../desk_lights.dart' show deskTopClear;
import '../desk_press.dart';
import '../desk_rail.dart' show deskFocusRing;
import '../desk_rows.dart';
import '../desk_search_field.dart';
import '../desk_seam.dart';
import 'settings_search.dart';
import '../reader/reader_header.dart';

const _icons = {
  SettingsPage.general: 'machine',
  SettingsPage.models: 'profiles',
  SettingsPage.routing: 'routing',
  SettingsPage.accounts: 'accounts',
  SettingsPage.usage: 'usage',
  SettingsPage.memory: 'memory',
  SettingsPage.wakes: 'wakes',
  SettingsPage.vault: 'vault',
  SettingsPage.webSearch: 'web',
  SettingsPage.voice: 'mic',
  SettingsPage.appearance: 'palette',
  SettingsPage.about: 'info',
};

/// Desktop Settings while it is open: what its list and its page share.
class DeskSettings extends ChangeNotifier {
  DeskSettings({
    SettingsPage? page,
    this.backLabel,
    this.targetId,
    required this.onClose,
    required this.onWakes,
    this.onSearchAll,
  })  : page = page ?? _last,
        first = page ?? _last {
    _last = this.page;
    if (targetId case final row?) landing.go(row);
  }

  /// A plain reopen lands where the user last was.
  static SettingsPage _last = SettingsPage.general;

  SettingsPage page;

  /// The page it opened on, which [targetId] belongs to.
  final SettingsPage first;
  final String? targetId;

  /// Where a jump from the palette came from.
  final String? backLabel;
  final VoidCallback onClose;
  final VoidCallback onWakes;
  final ValueChanged<String>? onSearchAll;
  final breadcrumb = SettingsBreadcrumbController();
  final landing = SettingsLanding();
  final searchFocus = FocusNode(debugLabel: 'Search settings');
  final _rows = {
    for (final p in _icons.keys) p: FocusNode(debugLabel: 'Settings ${p.name}')
  };
  String query = '';

  /// The pages the list shows, top to bottom.
  static final _pages = [
    for (final (_, rows) in kSettingsGroups)
      for (final r in rows) r.page
  ];

  List<SettingsFound> found = const [];

  /// The result Enter opens.
  int cursor = 0;
  bool get searching => query.trim().isNotEmpty;

  void search(String text) {
    query = text;
    found = findSettings(text);
    cursor = 0;
    notifyListeners();
  }

  void openFound(SettingsFound to) {
    cursor = found.indexOf(to);
    if (to.page == SettingsPage.wakes) return onWakes();
    breadcrumb.guard.leave(() {
      if (to.page == page) breadcrumb.current?.onBack();
      _show(to.page, keepSearch: true);
      if (to.row case final row?) {
        landing.go(row);
      } else {
        focusPage();
      }
    });
  }

  void open(SettingsPage to) {
    // Wakes are a screen of their own.
    if (to == SettingsPage.wakes) return onWakes();
    if (to == page && breadcrumb.current != null) {
      search('');
      return back();
    }
    if (to == page) return _show(to);
    breadcrumb.guard.leave(() => _show(to));
  }

  /// Leaves the sub-page that is open, or Settings.
  void back() => breadcrumb.guard
      .leave(() => (breadcrumb.current?.onBack ?? onClose).call());

  void _show(SettingsPage to, {bool keepSearch = false}) {
    final inList = _rows.values.any((n) => n.hasFocus);
    breadcrumb.clear();
    landing.cancel();
    page = _last = to;
    if (!keepSearch) {
      query = '';
      found = const [];
    }
    if (inList) focusPage();
    notifyListeners();
    DeskSeam.instance.closeListOver?.call();
  }

  void focusPage() => _rows[page]!.requestFocus();

  void step(int by) {
    if (searching) {
      if (found.isEmpty) return;
      cursor = (cursor + by).clamp(0, found.length - 1);
      return notifyListeners();
    }
    final all = _pages;
    final at = all.indexWhere((p) => _rows[p]!.hasFocus);
    final next = at < 0 ? (by > 0 ? 0 : all.length - 1) : at + by;
    _rows[all[next.clamp(0, all.length - 1)]]!.requestFocus();
  }

  /// Keys nothing inside took: Escape goes back one step, "/" searches.
  KeyEventResult onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      escape();
      return KeyEventResult.handled;
    }
    final typing = FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() !=
        null;
    final keys = HardwareKeyboard.instance;
    final find = e.logicalKey == LogicalKeyboardKey.keyF &&
        (kMacOS ? keys.isMetaPressed : keys.isControlPressed) &&
        !keys.isShiftPressed &&
        !keys.isAltPressed;
    if (find || (e.logicalKey == LogicalKeyboardKey.slash && !typing)) {
      searchFocus.requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void escape() {
    query.isNotEmpty ? search('') : back();
  }

  @override
  void dispose() {
    breadcrumb.dispose();
    landing.dispose();
    searchFocus.dispose();
    for (final n in _rows.values) {
      n.dispose();
    }
    super.dispose();
  }
}

/// Settings' own list: search, then every page in its group.
class DeskSettingsList extends StatelessWidget {
  const DeskSettingsList({super.key, required this.model});
  final DeskSettings model;

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            model.step(1),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => model.step(-1),
        const SingleActivator(LogicalKeyboardKey.home): () => model.step(-99),
        const SingleActivator(LogicalKeyboardKey.end): () => model.step(99),
      },
      child: ListenableBuilder(
        listenable: model,
        builder: (context, _) {
          final found = model.found;
          return Column(
            key: const Key('settings-list'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16 + deskTopClear(context), kDeskTopInset, 10, 0),
                child: DeskSearchField(
                  fieldKey: const Key('settings-search'),
                  hint: 'Search settings',
                  text: model.query,
                  focusNode: model.searchFocus,
                  onChanged: model.search,
                  onSubmitted: () {
                    if (found.isEmpty) return;
                    movingByKeyboard.value = true;
                    model.openFound(found[model.cursor]);
                  },
                ),
              ),
              Expanded(
                child: ListView(
                  key: const Key('settings-list-rows'),
                  padding: const EdgeInsets.fromLTRB(16, 0, 10, 12),
                  children: model.searching
                      ? [
                          const SizedBox(height: 8),
                          if (found.isEmpty) _nothing(),
                          for (final (i, f) in found.indexed)
                            _Found(
                              f,
                              key: ValueKey('settings-found-$i'),
                              picked: i == model.cursor,
                              at: '${i + 1} of ${found.length}',
                              onTap: () => model.openFound(f),
                            ),
                        ]
                      : [
                          for (final (group, rows) in kSettingsGroups) ...[
                            _group(group),
                            for (final r in rows) _row(r.page),
                          ],
                        ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _group(String name) => Semantics(
        header: true,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 16, 10, 6),
          child: Text(name,
              style: sans(12.5, height: 16 / 12.5, color: Desk.secondText)),
        ),
      );

  Widget _nothing() => Column(
        key: const Key('settings-no-results'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 4, 0, 0),
            child: Row(children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text('No matches',
                      style:
                          sans(13, height: 19 / 13, color: Desk.secondText)),
                ),
              ),
              DeskButton('Clear search',
                  key: const Key('settings-browse-all'),
                  onTap: () {
                    model.search('');
                    model.searchFocus.requestFocus();
                  }),
            ]),
          ),
          if (model.onSearchAll case final all?)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: DeskButton('Search all of Snippet',
                    key: const Key('settings-search-all'),
                    onTap: () => all(model.query.trim())),
              ),
            ),
        ],
      );

  Widget _row(SettingsPage page) {
    final selected = page == model.page;
    final ink = selected ? Desk.onSelected : Desk.listText;
    return Padding(
      key: ValueKey('settings-row-${page.name}'),
      padding: const EdgeInsets.only(bottom: 1),
      child: DeskPress(
        label: settingsPageLabel(page),
        selected: selected,
        focusNode: model._rows[page],
        onTap: () => model.open(page),
        builder: (context, state) => Stack(children: [
          Positioned.fill(
            child: DeskRaised(
              fill: selected
                  ? Desk.rowSelected
                  : Desk.hoverFill.withValues(alpha: state.hover ? 1 : 0),
              edge: selected ? Desk.rowSelectedEdge : null,
              shadow: selected ? Desk.rowSelectedShadow : const [],
              focus: state.focus,
            ),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 34),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(children: [
                AppIcon(_icons[page]!, size: 17, color: ink),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(settingsPageLabel(page),
                      style: sans(13.5, height: 18 / 13.5, color: ink)),
                ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// A search result. The keyboard stays in the field, so it is read out there.
class _Found extends StatelessWidget {
  const _Found(this.found,
      {super.key, required this.picked, required this.at, required this.onTap});
  final SettingsFound found;
  final bool picked;
  final String at;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (picked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          Scrollable.ensureVisible(context,
              alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        }
      });
    }
    final ink = picked ? Desk.onSelected : Desk.listText;
    return Semantics(
      container: true,
      liveRegion: picked,
      child: DeskPress(
        label: '${found.label}, ${found.where}, $at',
        selected: picked,
        onTap: onTap,
        builder: (context, state) => Stack(children: [
          Positioned.fill(
            child: DeskRaised(
              fill: picked
                  ? Desk.rowSelected
                  : Desk.hoverFill.withValues(alpha: state.hover ? 1 : 0),
              edge: picked ? Desk.rowSelectedEdge : null,
              shadow: picked ? Desk.rowSelectedShadow : const [],
              focus: state.focus,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(found.label,
                    style: sans(14, height: 19 / 14, color: ink)),
                Text(found.where,
                    style: sans(13,
                        height: 19 / 13,
                        color: picked ? ink : Desk.secondText)),
              ],
            ),
          ),
        ]),
      ),
    );
  }
}

/// The open Settings page: its title and main action, then its content.
class DeskSettingsPage extends StatelessWidget {
  const DeskSettingsPage({super.key, required this.model, required this.host});
  final DeskSettings model;
  final SettingsHost host;

  Widget _header() {
    final crumb = model.breadcrumb.current;
    final from = model.backLabel;
    return DeskSettingsHeader(
      leading: [
        if (crumb != null)
          ReaderIconButton('back',
              key: const Key('settings-crumb-back'),
              tooltip: 'Back to ${crumb.parent}',
              onTap: model.back)
        else if (from != null)
          ReaderIconButton('back',
              key: const Key('settings-back-line'),
              tooltip: 'Back to $from',
              onTap: model.back),
      ],
      parent: crumb?.parent,
      onParent: model.back,
      title: crumb?.title ?? settingsPageLabel(model.page),
      actions: [
        for (final a in model.breadcrumb.actions)
          a is HeaderAction
              ? DeskButton(a.label, key: a.key, primary: true, onTap: a.onTap)
              : a,
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Column(
        key: const Key('settings-content'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListenableBuilder(
              listenable: model.breadcrumb, builder: (_, __) => _header()),
          Expanded(
            child: Swap(
              stateKey: model.page,
              fill: true,
              // Another machine's page starts over, with nothing left in it.
              child: KeyedSubtree(
                key: ValueKey(host.client.baseUrl),
                child: SettingsLandingScope(landing: model.landing, child: SettingsFit.wrap(host.body(model.page,
                    onOpenPage: model.open, breadcrumb: model.breadcrumb))),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The page's name in line with its rows, after the page it sits under.
class DeskSettingsHeader extends StatelessWidget {
  const DeskSettingsHeader({
    super.key,
    this.leading = const [],
    this.parent,
    this.onParent,
    required this.title,
    this.actions = const [],
  });
  final List<Widget> leading;
  final String? parent;
  final VoidCallback? onParent;
  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final style = sans(20,
        height: 26 / 20,
        spacing: -0.3,
        weight: FontWeight.w500,
        color: AppColors.fg1);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          SettingsReadingColumn.side, 28, SettingsReadingColumn.side, 0),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
              minHeight: 36, maxWidth: SettingsReadingColumn.maxWidth),
          child: Row(children: [
            for (final w in leading) ...[w, const SizedBox(width: 8)],
            Expanded(
              child: Row(children: [
                if (parent case final up?) ...[
                  Flexible(
                    child: DeskPress(
                      label: 'Back to $up',
                      onTap: onParent ?? () {},
                      builder: (_, state) => Container(
                        foregroundDecoration: deskFocusRing(state.focus, 6),
                        child: Text(up,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style.copyWith(
                                color: state.hover
                                    ? AppColors.fg1
                                    : AppColors.fg3)),
                      ),
                    ),
                  ),
                  ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text('/',
                          style: style.copyWith(color: AppColors.fg3)),
                    ),
                  ),
                ],
                Flexible(
                  child: Semantics(
                    header: true,
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style),
                  ),
                ),
              ]),
            ),
            for (final w in actions) ...[const SizedBox(width: 10), w],
          ]),
        ),
      ),
    );
  }
}
