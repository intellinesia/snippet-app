import 'package:flutter/material.dart';

import '../error_text.dart';
import '../api.dart';
import '../plain_error.dart';
import '../vault_rules.dart';
import '../desktop_layout.dart';
import '../platform.dart';
import '../theme.dart';
import '../widgets.dart';
import '../inline_flow.dart';
import '../settings_form.dart';
import '../settings_guard.dart';
import '../settings_saves.dart';
import '../settings_table.dart';
import '../settings_target.dart';
import 'shell_nav.dart';
import '../motion_routes.dart';
import 'vault_rule_editor.dart';
import '../tap_detector.dart';

/// Secret vault — names only ever reach this screen (and the agent); values go
/// straight to the daemon on save and are injected/redacted server-side.
class VaultScreen extends StatefulWidget {
  final DaemonClient client;
  final VoidCallback? onClose;

  /// When true, skip the app bar and fill the parent (settings dialog pane).
  final bool embedded;

  /// Host-supplied back action for [embedded] use. This screen draws its OWN
  /// `NavBackRow`, so exactly one header exists per level.
  final VoidCallback? onBack;
  final ValueChanged<bool>? onAddingChanged;

  /// Secret name to reveal and highlight; an unknown name opens the add form
  /// with it prefilled.
  final String? targetId;

  /// Hosted in the Settings dialog: no own title, 24 pt side padding.
  final bool chromeless;

  const VaultScreen({
    super.key,
    required this.client,
    this.onClose,
    this.embedded = false,
    this.onBack,
    this.onAddingChanged,
    this.targetId,
    this.chromeless = false,
  });
  @override
  State<VaultScreen> createState() => VaultScreenState();
}

class VaultScreenState extends State<VaultScreen>
    with SettingsDraft, SettingsSaves {
  List<String>? _names;
  bool _loading = true;
  String? _error;

  VaultLiveControl? _gate;
  bool _gateBusy = true;
  String? _gateError;
  int _gateGeneration = 0;
  bool? _changedGate;
  bool _gateWanted = false;

  /// Desktop only: the inline add form is open in the list.
  bool _adding = false;

  bool get isAdding => _adding;

  @override
  bool get draftDirty =>
      !kMobile &&
      _adding &&
      (_name.text.trim() != (_prefill ?? '') || _value.text.isNotEmpty);

  @override
  void discardDraft() {
    _name.clear();
    _value.clear();
    _cancel();
  }

  final GlobalKey _targetKey = GlobalKey();
  final FocusNode _valueFocus = FocusNode();
  final FocusNode _nameFocus = FocusNode();
  bool _targetHandled = false;
  String? _prefill;

  String? get _target {
    final t = widget.targetId?.trim();
    return t == null || t.isEmpty ? null : t;
  }

  void _applyTarget() {
    final t = _target;
    if (t == null || _targetHandled || _names == null) return;
    _targetHandled = true;
    if (_names!.contains(t)) {
      revealSettingsTarget(_targetKey);
      return;
    }
    _prefill = t;
    _add().then((_) {
      if (!mounted || kMobile) return;
      _name.text = t;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _valueFocus.requestFocus();
      });
    });
  }

  @override
  void initState() {
    super.initState();
    _readGate();
    _load();
  }

  @override
  void didUpdateWidget(covariant VaultScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) {
      _selectedSecret = null;
      _names = null;
      _loading = true;
      _error = null;
      _removing = null;
      _targetHandled = false;
      _prefill = null;
      _adding = false;
      _name.clear();
      _value.clear();
      _changedGate = null;
      _readGate();
      _load();
    }
  }

  Future<void> _readGate() async {
    final generation = ++_gateGeneration;
    setState(() {
      _gate = null;
      _gateBusy = true;
      _gateError = null;
    });
    try {
      final result = await widget.client.vaultLiveControl();
      if (!mounted || generation != _gateGeneration) return;
      setState(() {
        _gate = result;
        _gateBusy = false;
      });
    } catch (_) {
      if (!mounted || generation != _gateGeneration) return;
      setState(() {
        _gateBusy = false;
        _gateError = 'Couldn’t check the setting on this daemon.';
      });
    }
  }

  Future<void> _setGate(bool enabled) async {
    final gate = _gate;
    if (_gateBusy || gate == null) return;
    final generation = ++_gateGeneration;
    setState(() {
      _gateBusy = true;
      _gateWanted = enabled;
    });
    try {
      final next =
          await widget.client.setVaultLiveControl(gate.revision, enabled);
      if (!mounted || generation != _gateGeneration) return;
      setState(() {
        _gate = next;
        _changedGate = next.enabled;
        _gateBusy = false;
      });
    } catch (e) {
      if (!mounted || generation != _gateGeneration) return;
      setState(() {
        // A timeout can follow a committed write. Don't assume or retry it.
        _gate = null;
        _changedGate = null;
        _gateBusy = false;
        _gateError = e is VaultRuleConflict
            ? 'This setting changed elsewhere. Reload to check it.'
            : 'Couldn’t confirm the change. Reload to check the setting.';
      });
    }
  }

  Widget _gateRow() {
    final state = _gate;
    final secure = widget.client.canWriteClassifierKeys &&
        widget.client.token.trim().isNotEmpty;
    const label = 'Vault live approvals';
    if (!kMobile && _gateBusy && state != null) {
      return SettingsRowSaving(
        saving: true,
        child: SettingsRow(
          label: label,
          sub: 'Saving…',
          trailing: SettingsSwitch(value: _gateWanted, onChanged: (_) {}),
        ),
      );
    }
    if (_gateBusy || state == null) {
      return SettingsRow(
        label: label,
        sub: _gateBusy
            ? (state == null ? 'Checking…' : 'Saving…')
            : _gateError ??
                'Update this daemon to control all Vault live approvals here.',
        trailing: !_gateBusy && _gateError != null
            ? Btn('Reload', small: true, onTap: _readGate)
            : null,
      );
    }
    return SettingsRow(
      label: label,
      sub: !secure
          ? 'Use a paired HTTPS or local connection to change this setting.'
          : state.enabled
              ? 'The classifier checks live requests only for opted-in secrets.'
              : 'Paused for all secrets. Requests need your approval.',
      trailing: Semantics(
        label: label,
        child: SettingsSwitch(
          key: const ValueKey('vault-live-control'),
          value: state.enabled,
          onChanged: secure ? _setGate : null,
        ),
      ),
    );
  }

  Future<void> _load() async {
    final client = widget.client;
    try {
      final names = await client.vaultList();
      if (!mounted || widget.client != client) return;
      setState(() {
        _names = names;
        _loading = false;
        _error = null;
      });
      _applyTarget();
    } catch (e) {
      if (!mounted || widget.client != client) return;
      setState(() {
        _loading = false;
        _error = thrownText(e);
      });
    }
  }

  /// Add a secret.
  ///
  /// DESKTOP opens an INLINE form in the list instead of a sheet. The vault is
  /// itself a pane inside the Settings dialog, so a modal on top produced a
  /// dialog-on-dialog — two stacked surfaces for one field pair, and the
  /// backdrop dimmed the very list you were adding to.
  ///
  /// MOBILE keeps the sheet: a form inline in a phone list fights the scroll
  /// and the keyboard, and `showAppSheet` already handles the insets.
  Future<void> add() => _add();

  final _name = TextEditingController();
  final _value = TextEditingController();
  String? _formError;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    _valueFocus.dispose();
    _nameFocus.dispose();
    _backFocus.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    if (_adding) return;
    if (kMobile) {
      final n = await showAppSheet<String>(context,
          title: 'Add secret',
          child: _AddSecretSheet(client: widget.client, initialName: _prefill));
      _prefill = null;
      if (n == null || !mounted) return;
      setState(() {
        _names ??= [];
        if (!_names!.contains(n)) _names!.add(n);
        _names!.sort();
      });
      return;
    }
    _name.clear();
    _value.clear();
    setState(() {
      _adding = true;
      _formError = null;
      _replacing = null;
    });
    widget.onAddingChanged?.call(true);
  }

  void _cancel() {
    setState(() => _adding = false);
    widget.onAddingChanged?.call(false);
  }

  /// The stored name the user has been told this save would overwrite.
  String? _replacing;

  Future<void> _save() async {
    if (_busy) return;
    final n = _name.text.trim().toUpperCase();
    final v = _value.text;
    void refuse(String why, FocusNode at) {
      setState(() => _formError = why);
      at.requestFocus();
    }

    if (n.isEmpty) return refuse('Give the secret a name.', _nameFocus);
    // Agents read it as a shell variable.
    if (!RegExp(r'^[A-Z_][A-Z0-9_]*$').hasMatch(n)) {
      return refuse(
          'Use letters, numbers and underscores, not starting with a number.',
          _nameFocus);
    }
    if (v.trim().isEmpty) {
      return refuse('Give the secret a value.', _valueFocus);
    }
    if ((_names?.contains(n) ?? false) && _replacing != n) {
      _replacing = n;
      return refuse('$n already exists. Save again to replace it.', _nameFocus);
    }
    setState(() {
      _busy = true;
      _formError = null;
    });
    try {
      await widget.client.vaultSet(n, v);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _names ??= [];
        if (!_names!.contains(n)) _names!.add(n);
        _names!.sort();
        _adding = false;
      });
      widget.onAddingChanged?.call(false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _formError = thrownText(e);
        });
      }
    }
  }

  String? _selectedSecret;

  /// The secret whose rules were last open, so going back lands on its row.
  String? _lastSecret;
  final FocusNode _backFocus = FocusNode();

  void _closeRules() {
    setState(() => _selectedSecret = null);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _backFocus.requestFocus();
    });
  }

  void _rules(String name) {
    if (!kMobile && widget.embedded) {
      setState(() => _selectedSecret = _lastSecret = name);
      return;
    }
    final client = widget.client;
    Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (ctx) => Scaffold(
          body: SafeArea(
            bottom: false,
            child: VaultRuleEditor(
              client: client,
              isCurrent: () => mounted && identical(client, widget.client),
              name: name,
              onBack: () => Navigator.pop(ctx),
            ),
          ),
        ),
      ),
    );
  }

  String? _removing;

  Future<void> _remove(String name) async {
    // Confirm first: the stored value is never readable again after save.
    if (!kMobile) {
      setState(() => _removing = name);
      return;
    }
    final ok = await confirmAction(
      context,
      title: 'Remove $name?',
      body:
          'The agent will no longer be able to use it. The stored value cannot be recovered — you would need to add it again.',
      confirmLabel: 'Remove',
    );
    if (!ok || !mounted) return;
    await _doRemove(name);
  }

  Future<void> _doRemove(String name) async {
    if (!kMobile) {
      await saveRow('remove:$name', null, () async {
        await widget.client.vaultDelete(name);
        if (!mounted) return;
        setState(() => _names?.remove(name));
        toast(context, 'Removed $name');
      });
      return;
    }
    final prev = [...?_names];
    setState(() => _names?.remove(name));
    try {
      await widget.client.vaultDelete(name);
      if (mounted) toast(context, 'Removed $name');
    } catch (e) {
      if (!mounted) return;
      setState(() => _names = prev);
      toast(context, thrownText(e), danger: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    if (!kMobile && widget.embedded) return _desktopPage();
    Widget body;
    if (_loading && _names == null) {
      body = const ListSkeleton(subtitle: false);
    } else if (_error != null && _names == null) {
      // An unreachable daemon is not an empty vault. Give it a real message and
      // a retry rather than dumping the raw exception at the user.
      body = Center(
        child: Padding(
          padding: EdgeInsets.all(S.s24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AppIcon('alert-triangle', size: 20, color: AppColors.danger),
            SizedBox(height: S.of(10)),
            Text("Couldn't load secrets", style: TS.label(AppColors.fg1)),
            SizedBox(height: S.of(5)),
            ErrorText(_error!,
                titled: true,
                textAlign: TextAlign.center,
                style: sans(11, height: 1.4, color: AppColors.fg3)),
            SizedBox(height: S.of(14)),
            Btn('Retry', small: true, onTap: _load),
          ]),
        ),
      );
    } else {
      final names = _names ?? const [];
      if (kMobile) {
        body = CardGroupScope(
          child: PageBody(children: [
            ListGroup(children: [
              _gateRow(),
              for (final n in names) _secretRow(n),
              if (!widget.embedded) _addRow(names.isEmpty),
            ]),
            Padding(
              padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, 0),
              child: Text(
                'Values stay on this machine and are never shown again.',
                style: TS.meta(),
              ),
            ),
          ]),
        );
      } else {
        body = PageBody(children: [
          SizedBox(height: S.s4),
          SettingsGroup(
            footer: 'Values stay on this machine and are never shown again.',
            children: [
              _gateRow(),
              for (final n in names) _secretRow(n),
              if (_adding) ..._desktopForm() else _addRow(names.isEmpty),
            ],
          ),
        ]);
      }
    }
    // A names-list failure must not hide the daemon-wide switch.
    if (_names == null) {
      body = Column(children: [_gateRow(), Expanded(child: body)]);
    }
    if (widget.embedded) {
      // See usage.dart: a null back action means the host owns navigation.
      if (widget.onBack == null) return body;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kMobile)
            SettingsHeader(
              title: 'Vault',
              compact: true,
              onBack: widget.onBack!,
              actions: [
                if (!_adding)
                  Padding(
                    padding: EdgeInsets.only(right: S.s12),
                    child: Btn('Add secret',
                        icon: 'plus',
                        small: true,
                        variant: BtnVariant.secondary,
                        onTap: _add),
                  ),
              ],
            )
          else
            NavBackRow(
                title: 'Vault', onBack: widget.onBack!, trailing: const []),
          Expanded(child: body),
        ],
      );
    }
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(children: [
          SnAppBar(
              title: 'Vault',
              compact: true,
              onBack: widget.onClose ?? () => Navigator.pop(context),
              actions: const []),
          Expanded(child: body),
        ]),
      ),
    );
  }

  Widget _desktopPage() {
    final names = _names ?? const <String>[];
    final open = _selectedSecret;
    if (open != null && names.contains(open)) {
      final editor = VaultRuleEditor(
          key: ValueKey(open),
          client: widget.client,
          globalLiveEnabled: _changedGate,
          name: open);
      if (SettingsChromeScope.of(context)) {
        return SettingsNestedPage(
            parent: 'Vault',
            title: open,
            onBack: _closeRules,
            children: [editor]);
      }
      return SettingsColumn(children: [
        SettingsHeader(
            title: open, back: SettingsBack('Vault', onTap: _closeRules)),
        editor,
      ]);
    }
    final Widget content;
    if (_loading && _names == null) {
      content = const SettingsGroup(
        children: [SettingsRow(label: 'Loading secrets…')],
      );
    } else if (_error != null && _names == null) {
      content = SettingsGroup(children: [
        SettingsFailed("Couldn't load secrets",
            error: _error, onRetry: _load),
      ]);
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_adding) SettingsGroup(children: _desktopForm()),
          SettingsTable(
            columns: const [SettingsColumnSpec('Name')],
            empty: 'No secrets yet',
            footnote: 'Values stay on this machine and are never shown again.',
            rows: [
              for (final n in names)
                SettingsTableRowData(
                  key: ValueKey('secret-$n'),
                  leading: AppIcon('lock', size: 13.5, color: AppColors.fg3),
                  cells: [n],
                  onTap: () => _rules(n),
                  focusNode: n == _lastSecret ? _backFocus : null,
                  monoFirst: true,
                  trailing: savingRow('remove:$n')
                      ? Text('Removing…',
                          style: sans(12, color: AppColors.fg2))
                      : Semantics(
                    button: true,
                    label: 'Remove $n',
                    child: TapDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _remove(n),
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                            horizontal: S.s4, vertical: S.s8),
                        child: Text('Remove',
                            style: sans(12, color: AppColors.fg2)),
                      ),
                    ),
                  ),
                ),
            ],
            wrap: (i, row) => _deskSecretWrap(names[i], row),
          ),
        ],
      );
    }
    final addBtn = _adding ? null : HeaderAction('Add secret', onTap: _add);
    if (widget.chromeless) {
      return SettingsChromelessPage(
        description:
            'Secrets agents can use. Values are never shown again after saving.',
        action: addBtn,
        children: [_gateRow(), SizedBox(height: S.s12), content],
      );
    }
    return SettingsColumn(children: [
      SettingsHeader(
        title: 'Vault',
        subtitle: 'Secrets agents use as \$NAME',
        actions: [if (addBtn != null) addBtn],
      ),
      SizedBox(height: S.s8),
      _gateRow(),
      SizedBox(height: S.s12),
      content,
    ]);
  }

  List<Widget> _desktopForm() => [
        SettingsRow(
          label: 'Name',
          sub: 'Use it as \$NAME in shell commands.',
          trailing: SettingsField(
              controller: _name,
              focusNode: _nameFocus,
              hint: 'STRIPE_KEY',
              mono: true,
              width: 260),
        ),
        SettingsRow(
          label: 'Value',
          sub: 'Sent to the daemon on save and redacted from output.',
          trailing: SettingsField(
              controller: _value,
              focusNode: _valueFocus,
              hint: 'sk_live_…',
              mono: true,
              obscure: true,
              width: 260),
        ),
        SettingsRow(
          label: shownError(_formError ?? ''),
          labelWidget: _formError == null
              ? const SizedBox.shrink()
              : ErrorText(_formError!, style: sans(12, color: AppColors.danger)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Btn('Cancel',
                small: true,
                variant: BtnVariant.surface,
                disabled: _busy,
                onTap: _cancel),
            SizedBox(width: S.s8),
            Btn('Save secret', busy: _busy, small: true, onTap: _save),
          ]),
        ),
      ];

  Widget _addRow(bool empty) => kMobile
      ? V5SettingsRow(
          label: 'Add secret',
          subtitle: empty ? 'No secrets yet' : null,
          leading: V5IconTile('plus', color: AppColors.accent),
          labelWidget:
              Text('Add secret', style: sans(15, color: AppColors.accent)),
          chevron: false,
          onTap: _add,
        )
      : SettingsRow(
          label: 'Add secret',
          sub: empty ? 'No secrets yet' : null,
          labelWidget: Row(children: [
            AppIcon('plus', size: kMobile ? 15 : 13, color: AppColors.accent),
            SizedBox(width: kMobile ? S.s8 : S.of(7)),
            Text('Add secret',
                style: sans(kMobile ? 15 : 13, color: AppColors.accent)),
          ]),
          onTap: _add,
        );

  Widget _deskSecretWrap(String name, Widget row) {
    if (_removing == name) {
      return InlineConfirmStrip(
        title: 'Remove $name?',
        body:
            'The agent can no longer use it. The stored value cannot be recovered.',
        onCancel: () {
          if (mounted && _removing == name) setState(() => _removing = null);
        },
        onConfirm: () {
          setState(() => _removing = null);
          _doRemove(name);
        },
      );
    }
    final saved =
        savedRow('remove:$name', row, failed: "Couldn't remove $name");
    if (name != _target) return saved;
    return KeyedSubtree(
      key: _targetKey,
      child:
          SettingsTargetPlate(key: Key('settings-target-$name'), child: saved),
    );
  }

  Widget _secretRow(String name) {
    final row = _secretRowBase(name);
    if (name != _target) return row;
    return KeyedSubtree(
      key: _targetKey,
      child: SettingsTargetPlate(key: Key('settings-target-$name'), child: row),
    );
  }

  // A plain 44px row: a name and one action need no tile or chevron.
  Widget _secretRowBase(String name) => kMobile
      ? Semantics(
          container: true,
          child: SizedBox(
            height: 44,
            child: Row(children: [
              SizedBox(width: S.s16),
              Expanded(
                child: Semantics(
                    button: true,
                    label: 'Approval rules for $name',
                    child: TapDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _rules(name),
                        child: Row(children: [
                          Expanded(
                              child: Text(name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: mono(14, color: AppColors.fg1))),
                          AppIcon('chevron-right',
                              size: 14, color: AppColors.fg3)
                        ]))),
              ),
              Semantics(
                button: true,
                label: 'Remove $name',
                child: TapDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _remove(name),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: S.s16),
                    child: SizedBox(
                      height: 44,
                      child: Center(
                          child: Text('Remove',
                              style: sans(12, color: AppColors.fg2))),
                    ),
                  ),
                ),
              ),
            ]),
          ),
        )
      : _removing == name
          ? InlineConfirmStrip(
              title: 'Remove $name?',
              body:
                  'The agent can no longer use it. The stored value cannot be recovered.',
              onCancel: () {
                if (mounted && _removing == name) {
                  setState(() => _removing = null);
                }
              },
              onConfirm: () {
                setState(() => _removing = null);
                _doRemove(name);
              },
            )
          : SettingsRow(
              label: name,
              onTap: () => _rules(name),
              labelWidget: Text(name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: mono(kMobile ? 14 : 13, color: AppColors.fg1)),
              trailing: Semantics(
                button: true,
                label: 'Remove $name',
                child: TapDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _remove(name),
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: S.s4),
                    child:
                        Text('Remove', style: sans(12, color: AppColors.fg2)),
                  ),
                ),
              ),
            );
}

/// Phone sheet for a new secret; pops with the saved name.
class _AddSecretSheet extends StatefulWidget {
  const _AddSecretSheet({required this.client, this.initialName});
  final DaemonClient client;
  final String? initialName;

  @override
  State<_AddSecretSheet> createState() => _AddSecretSheetState();
}

class _AddSecretSheetState extends State<_AddSecretSheet> {
  late final _name = TextEditingController(text: widget.initialName);
  final _value = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) return;
    final n = _name.text.trim().toUpperCase();
    final v = _value.text;
    if (n.isEmpty || v.trim().isEmpty) {
      setState(() => _error =
          n.isEmpty ? 'Give the secret a name.' : 'Give the secret a value.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.client.vaultSet(n, v);
      if (mounted) Navigator.pop(context, n);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = thrownText(e);
        });
      }
    }
  }

  @override
  // The sheet already sets the side inset; the form adds none of its own,
  // so the fields line up with the title.
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(0, S.s4, 0, S.s16),
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppField(
                  label: 'Name',
                  controller: _name,
                  hint: 'STRIPE_KEY',
                  mono: true),
              SizedBox(height: S.s12),
              AppField(
                  label: 'Value',
                  controller: _value,
                  obscure: true,
                  mono: true,
                  onSubmitted: (_) => _save()),
              if (_error != null) ...[
                SizedBox(height: S.s8),
                ErrorText(_error!, style: sans(13, color: AppColors.danger)),
              ],
              SizedBox(height: S.s16),
              Row(children: [
                Expanded(
                    child: Btn('Cancel',
                        variant: BtnVariant.surface,
                        disabled: _busy,
                        onTap: () => Navigator.pop(context))),
                SizedBox(width: S.s12),
                Expanded(child: Btn('Save secret', busy: _busy, onTap: _save)),
              ]),
            ]),
      );
}
