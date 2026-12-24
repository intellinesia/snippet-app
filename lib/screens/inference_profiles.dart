import 'package:flutter/material.dart';

import '../api.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../motion_routes.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../text_size.dart' show desktopTextScale;
import '../theme.dart';
import '../settings_form.dart';
import '../settings_saves.dart';
import '../mobile_kit.dart' show MkPill, MkPillTone, kAndroidLook;
import '../settings_target.dart';
import '../widgets.dart';
import 'inference_profile_editor.dart';
import 'shell_nav.dart';

class InferenceProfilesScreen extends StatefulWidget {
  final DaemonClient client;
  final VoidCallback? onClose;

  /// When true, skip the app bar and fill the parent (settings dialog pane).
  final bool embedded;

  /// Host-supplied back action for [embedded] use. The screen draws its OWN
  /// `NavBackRow`, so exactly one header exists per level — the host drawing it
  /// instead is what produced two stacked back rows in the model editor.
  final VoidCallback? onBack;
  final ValueChanged<bool>? onEditingChanged;

  /// Profile name to scroll to and highlight; unknown names are ignored.
  final String? targetId;

  /// Hosted in the Settings dialog: no own title, 24 pt side padding.
  final bool chromeless;

  const InferenceProfilesScreen({
    super.key,
    required this.client,
    this.onClose,
    this.embedded = false,
    this.onBack,
    this.onEditingChanged,
    this.targetId,
    this.chromeless = false,
  });
  @override
  State<InferenceProfilesScreen> createState() =>
      InferenceProfilesScreenState();
}

class InferenceProfilesScreenState extends State<InferenceProfilesScreen>
    with AutomaticKeepAliveClientMixin, SettingsSaves {
  late Future<ServerConfig> _future;
  bool _inEditor = false;
  InferenceProfile? _editProfile;
  bool? _keepTaskProfile;
  // Desktop split view: which profile the editor pane shows.
  String? _deskSel;
  bool _deskAdding = false;
  bool get _desk => !kMobile && widget.embedded && widget.onBack == null;

  Future<void> _setKeepTaskProfile(bool on) async {
    if (!kMobile) {
      await saveRow('keep', on, () async {
        await widget.client.setKeepTaskProfile(on);
        if (mounted) setState(() => _keepTaskProfile = on);
      });
      return;
    }
    setState(() => _keepTaskProfile = on);
    try {
      await widget.client.setKeepTaskProfile(on);
    } catch (e) {
      if (!mounted) return;
      setState(() => _keepTaskProfile = !on);
      toast(context, "Couldn't change it: ${thrownText(e)}", danger: true);
    }
  }

  final Map<String, InferenceProfile> _saving = {};
  final Set<String> _deletingProfiles = {};

  void addProfile() => _edit(null);

  final GlobalKey _targetKey = GlobalKey();
  bool _targetRevealed = false;

  bool _isTarget(InferenceProfile p) {
    final t = widget.targetId?.trim().toLowerCase();
    return t != null && t.isNotEmpty && p.name.toLowerCase() == t;
  }

  Widget _mark(InferenceProfile p, Widget row) {
    if (!_isTarget(p)) return row;
    if (!_targetRevealed) {
      _targetRevealed = true;
      revealSettingsTarget(_targetKey);
    }
    return KeyedSubtree(
      key: _targetKey,
      child: SettingsTargetPlate(
          key: Key('settings-target-${widget.targetId!.trim()}'), child: row),
    );
  }

  void _submitted(InferenceProfile draft, Future<void> save) {
    setState(() {
      _saving[draft.name] = draft;
      _deskSel = draft.name;
    });
    save.then((_) {
      if (!mounted) return;
      widget.client.invalidateConfig();
      setState(() {
        _saving.remove(draft.name);
        _load(force: true);
      });
    }, onError: (Object e) {
      if (!mounted) return;
      setState(() => _saving.remove(draft.name));
      // The open form says it itself.
      if (_desk && (_deskAdding || _deskSel == draft.name)) return;
      toast(context, "Couldn't save ${draft.name}: ${thrownText(e)}", danger: true);
    });
  }

  List<InferenceProfile> _withSaving(List<InferenceProfile> all) {
    final profiles = _deletingProfiles.isEmpty
        ? all
        : [
            for (final p in all)
              if (!_deletingProfiles.contains(p.name)) p
          ];
    if (_saving.isEmpty) return profiles;
    final activating = _saving.values.any((p) => p.active);
    final out = [
      for (final p in profiles)
        _saving[p.name] ?? (activating && p.active ? p.withActive(false) : p),
    ];
    for (final d in _saving.values) {
      if (!out.any((p) => p.name == d.name)) out.add(d);
    }
    return out;
  }

  bool get inEditor => _inEditor;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    modelsRevision.addListener(_onModelsChanged);
    _load();
  }

  void _load({bool force = false}) {
    _future = widget.client.getConfig(force: force);
  }

  void _onModelsChanged() {
    if (!mounted || _inEditor) return;
    setState(() {
      _load(force: true);
    });
  }

  @override
  void didUpdateWidget(covariant InferenceProfilesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _load();
    }
  }

  @override
  void dispose() {
    modelsRevision.removeListener(_onModelsChanged);
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {
      _load();
    });
  }

  Future<void> _edit(InferenceProfile? p) async {
    if (kMobile && widget.embedded) {
      final saved = await Navigator.of(context).push<bool>(
        AppPageRoute<bool>(
          builder: (ctx) => InferenceProfileEditor(
            client: widget.client,
            existing: p,
            onDelete: p == null
                ? null
                : () async {
                    if (await _confirmDelete(p) && ctx.mounted) {
                      Navigator.pop(ctx);
                    }
                  },
            onClose: () => Navigator.pop(context),
            onSaved: () => Navigator.pop(context, true),
            onSubmit: _submitted,
          ),
        ),
      );
      if (saved == true && mounted) _refresh();
      return;
    }
    if (_desk) {
      setState(() {
        _deskSel = p?.name;
        _deskAdding = p == null;
      });
      return;
    }
    setState(() {
      _inEditor = true;
      _editProfile = p;
    });
    widget.onEditingChanged?.call(true);
  }

  void _closeEditor({bool saved = false}) {
    if (!mounted) return;
    setState(() {
      _inEditor = false;
      _editProfile = null;
    });
    widget.onEditingChanged?.call(false);
    if (saved) _refresh();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    Theme.of(context); // Rebuild on theme change
    if (_desk) return _deskView();
    if (_inEditor) {
      final editing = _editProfile;
      final editor = InferenceProfileEditor(
        client: widget.client,
        existing: _editProfile,
        onDelete: editing == null
            ? null
            : () async {
                if (await _confirmDelete(editing)) _closeEditor();
              },
        embedded: widget.embedded,
        onClose: () => _closeEditor(),
        onSaved: () => _closeEditor(saved: true),
        onSubmit: _submitted,
      );
      if (!widget.embedded) return editor;
      // The editor brings NO header of its own when embedded — THIS level owns
      // it, on both platforms:
      //   phone   → the host draws no header, so this is the only row;
      //   desktop → the chip strip names the SECTION but offers no way back to
      //             the profiles list, so this row is what returns there.
      // Drawing a second row is what produced the stacked-header bug: the host
      // drew one for "Inference profiles" AND the editor drew its own for
      // "Edit profile".
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kMobile)
            SettingsHeader(
              title: _editProfile == null ? 'Add profile' : 'Edit profile',
              compact: true,
              onBack: _closeEditor,
            )
          else
            Padding(
              padding: EdgeInsets.fromLTRB(
                  widget.embedded ? S.of(18) : S.s4, S.s6, S.s24, S.s6),
              child: NavBackRow(
                title: _editProfile == null ? 'Add profile' : 'Edit profile',
                onBack: _closeEditor,
              ),
            ),
          Expanded(child: editor),
        ],
      );
    }
    final body = FutureBuilder<ServerConfig>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          return const ListSkeleton();
        }
        if (snap.hasError && !snap.hasData) {
          return EmptyState(
            icon: 'alert-triangle',
            title: "Couldn't load profiles",
            body: thrownText(snap.error!),
            action: Btn('Retry',
                small: true, onTap: () => setState(() => _load(force: true))),
          );
        }
        final cfg = snap.data;
        final profiles = _withSaving(cfg?.profiles ?? const []);
        return PageBody(children: [
          if (profiles.isEmpty)
            EmptyState(
              icon: 'ai-chip',
              title: 'No inference profiles',
              body:
                  'Add an API key or a local model provider to start sessions.',
              action: kMobile
                  ? MkPill('Add profile',
                      icon: 'plus',
                      tone: MkPillTone.primary,
                      onTap: () => _edit(null))
                  : Btn('Add profile',
                      icon: 'plus', small: true, onTap: () => _edit(null)),
            )
          else if (kMobile) ...[
            // The header's plus adds a profile.
            ListGroup(children: [
              for (final p in profiles)
                _mark(
                    p,
                    SettingsRow(
                      label: p.name,
                      sub: '${p.provider} · ${p.model}',
                      leading: Container(
                        width: Grouped.well,
                        height: Grouped.well,
                        decoration: BoxDecoration(
                          color: AppColors.surface3,
                          shape: kAndroidLook
                              ? BoxShape.circle
                              : BoxShape.rectangle,
                          borderRadius:
                              kAndroidLook ? null : BorderRadius.circular(9),
                        ),
                        child: Center(
                            child: ProviderLogo(p.provider,
                                size: kAndroidLook ? 19 : 17)),
                      ),
                      onTap: () => _edit(p),
                      chevron: true,
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (!p.usable) const WarnChip(),
                        if (p.active)
                          Text('Active', style: sans(14, color: AppColors.fg3)),
                      ]),
                    )),
            ]),
            Padding(
              padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, 0),
              child: Text(
                'New chats use the active profile. Lanes and background work follow Routing.',
                style: TS.meta(),
              ),
            ),
            SizedBox(height: S.s16),
            ListGroup(children: [
              SettingsRow(
                label: "Keep a task's model",
                sub: 'Chats stay on the model a task used.',
                trailing: SettingsSwitch(
                  value: _keepTaskProfile ?? cfg?.keepTaskProfile ?? true,
                  onChanged: _setKeepTaskProfile,
                ),
              ),
            ]),
          ] else ...[
            SettingsGroup(
              footer:
                  'New chats use the active profile. Lanes and background work follow Routing.',
              children: [
                for (final p in profiles)
                  _mark(
                      p,
                      SettingsRow(
                        label: p.name,
                        sub: '${p.provider} · ${p.model}',
                        leading: ProviderLogo(p.provider, size: 16),
                        onTap: () => _edit(p),
                        chevron: true,
                        trailing:
                            Row(mainAxisSize: MainAxisSize.min, children: [
                          if (!p.usable) const WarnChip(),
                          if (p.active)
                            const Tag('Active', tone: Tone.ok, dot: true),
                        ]),
                      )),
              ],
            ),
            SettingsGroup(children: [
              SettingsRow(
                label: "Keep a task's model",
                sub: 'Chats stay on the model a task used.',
                trailing: SettingsSwitch(
                  value: _keepTaskProfile ?? cfg?.keepTaskProfile ?? true,
                  onChanged: _setKeepTaskProfile,
                ),
              ),
            ]),
          ],
        ]);
      },
    );
    final scoped = kMobile ? CardGroupScope(child: body) : body;
    if (widget.embedded) {
      // Desktop dialog pane: host owns navigation (chip strip), so no back row.
      if (widget.onBack == null) return scoped;
      // Phone drill-down: this level owns the header (see the editor branch).
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kMobile)
            SettingsHeader(
              title: 'Profiles',
              compact: true,
              onBack: widget.onBack!,
              actions: [
                IconBtn('plus',
                    size: 40,
                    iconSize: 18,
                    tooltip: 'Add profile',
                    onTap: () => _edit(null)),
              ],
            )
          else
            NavBackRow(title: 'Profiles', onBack: widget.onBack!, trailing: [
              HeaderAction('Add profile', onTap: () => _edit(null)),
            ]),
          Expanded(child: scoped),
        ],
      );
    }
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          SnAppBar(
              title: 'Inference profiles',
              compact: true,
              onBack: widget.onClose ?? () => Navigator.pop(context),
              actions: [
                HeaderAction('Add profile', onTap: () => _edit(null)),
              ]),
          Expanded(child: body),
        ]),
      ),
    );
  }

  Widget _deskView() {
    return FutureBuilder<ServerConfig>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting && !snap.hasData) {
          const loading = SettingsGroup(
              children: [SettingsRow(label: 'Loading profiles…')]);
          if (widget.chromeless) {
            return const SettingsChromelessPage(children: [loading]);
          }
          return SettingsColumn(children: [
            SettingsHeader(
              title: 'Profiles',
              subtitle: 'Models and credentials for chats and background work.',
            ),
            SizedBox(height: S.s8),
            loading,
          ]);
        }
        if (snap.hasError && !snap.hasData) {
          final failed = <Widget>[
            SettingsGroup(children: [
              SettingsFailed("Couldn't load profiles",
                  error: snap.error,
                  onRetry: () => setState(() => _load(force: true))),
            ]),
          ];
          if (widget.chromeless) {
            return SettingsChromelessPage(children: failed);
          }
          return SettingsColumn(children: [
            const SettingsHeader(
              title: 'Profiles',
              subtitle: 'Models and credentials for chats and background work.',
            ),
            SizedBox(height: S.s8),
            ...failed,
          ]);
        }
        final cfg = snap.data;
        final profiles = _withSaving(cfg?.profiles ?? const []);
        final keep = _keepTaskProfile ?? cfg?.keepTaskProfile ?? true;
        void back() {
          clearSave('delete');
          setState(() {
            _deskSel = null;
            _deskAdding = false;
          });
        }
        final selected = _deskAdding
            ? null
            : profiles.where((p) => p.name == _deskSel).firstOrNull;
        if (_deskAdding || selected != null) {
          return InferenceProfileEditor(
            key: ValueKey(_deskAdding ? '+new' : selected!.name),
            client: widget.client,
            existing: selected,
            embedded: true,
            // Saving an existing profile keeps you on it; a new one returns.
            detail: selected != null,
            notice: selected == null
                ? null
                : rowFailure('delete', "Couldn't delete ${selected.name}"),
            onDelete: selected == null
                ? null
                : () async {
                    if (await _confirmDelete(selected)) back();
                  },
            onClose: back,
            onSaved: () {
              back();
              _refresh();
            },
            onSubmit: _submitted,
          );
        }
        final listBody = <Widget>[
          if (profiles.isEmpty)
            const SettingsRow(label: 'No inference profiles yet'),
          for (final p in profiles) _mark(p, _deskRow(p)),
          SettingsGroup(header: 'Behaviour', children: [
            savedRow(
              'keep',
              SettingsRow(
                label: "Keep a task's model",
                sub: 'Chats stay on the model a task used.',
                trailing: SettingsSwitch(
                    value: shownValue('keep', keep),
                    onChanged: _setKeepTaskProfile),
              ),
            ),
          ]),
        ];
        final add = HeaderAction('Add profile', onTap: () => _edit(null));
        const desc =
            'New chats use the active profile. Lanes and background work follow Routing.';
        if (widget.chromeless) {
          return SettingsChromelessPage(
              description: desc, action: add, children: listBody);
        }
        return SettingsColumn(children: [
          SettingsHeader(title: 'Profiles', subtitle: desc, actions: [add]),
          SizedBox(height: S.s8),
          ...listBody,
        ]);
      },
    );
  }

  Widget _deskRow(InferenceProfile p) {
    final name = Text(p.name,
        style: sans(14.5,
            height: 20 / 14.5, weight: W.label, color: AppColors.fg1));
    final model =
        Text(p.model, style: sans(14, height: 20 / 14, color: AppColors.fg3));
    final status = [
      if (!p.usable)
        Text('No key',
            style: sans(13.5, height: 20 / 13.5, color: AppColors.danger)),
      if (p.active)
        Row(mainAxisSize: MainAxisSize.min, children: [
          AppIcon('check', size: 15, color: AppColors.fg1),
          const SizedBox(width: 5),
          Text('Active',
              style: sans(13.5, height: 20 / 13.5, color: AppColors.fg1)),
        ]),
    ];
    final chevron = AppIcon('chevron-right', size: 14, color: AppColors.fg1);
    return SettingsFlatTap(
      key: ValueKey('profile-row-${p.name}'),
      onTap: () => _edit(p),
      child: Container(
        constraints: const BoxConstraints(minHeight: 52),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: AppColors.border))),
        // Side by side, large text breaks names and model IDs inside a word.
        child: desktopTextScale(context) > 1.3
            ? Row(children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      name,
                      model,
                      if (status.isNotEmpty)
                        Wrap(spacing: 12, children: status),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                chevron,
              ])
            : Row(children: [
                Expanded(flex: 220, child: name),
                const SizedBox(width: 12),
                Expanded(
                  flex: 472,
                  child: Row(children: [
                    Expanded(child: model),
                    for (final s in status) ...[const SizedBox(width: 12), s],
                    const SizedBox(width: 12),
                    chevron,
                  ]),
                ),
              ]),
      ),
    );
  }

  Future<void> _delete(InferenceProfile p) async {
    await widget.client.deleteProfile(p.name);
    if (!mounted) return;
    widget.client.invalidateConfig();
    setState(() {
      if (_deskSel == p.name) _deskSel = null;
      _load(force: true);
    });
  }

  Future<bool> _confirmDelete(InferenceProfile p) async {
    final ok = await confirmAction(context,
        title: 'Delete ${p.name}?',
        body: p.active
            ? 'This is the active profile. New chats will need another one.'
            : 'Chats already using it keep their history.');
    if (!ok || !mounted) return false;
    if (!kMobile) return saveRow('delete', null, () => _delete(p));
    setState(() => _deletingProfiles.add(p.name));
    try {
      await widget.client.deleteProfile(p.name);
      if (!mounted) return true;
      widget.client.invalidateConfig();
      setState(() {
        _deletingProfiles.remove(p.name);
        _load(force: true);
      });
      return true;
    } catch (e) {
      if (!mounted) return false;
      setState(() => _deletingProfiles.remove(p.name));
      toast(context, "Couldn't delete ${p.name}: ${thrownText(e)}", danger: true);
      return false;
    }
  }
}
