import 'package:flutter/material.dart';
import '../mobile_kit.dart' show MkIconButton;
import '../platform.dart';
import '../api.dart';
import '../desktop_layout.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../vault_rules.dart';
import '../widgets.dart';
import 'classifier_settings.dart';

/// One owner entry point on phone and desktop. Preview-only text from older
/// versions is never promoted into runtime authority by reading this screen.
class VaultRuleEditor extends StatefulWidget {
  const VaultRuleEditor({
    super.key,
    required this.client,
    required this.name,
    this.onBack,
    this.isCurrent,
    this.globalLiveEnabled,
  });
  final DaemonClient client;
  final String name;
  final bool? globalLiveEnabled;
  final VoidCallback? onBack;
  final bool Function()? isCurrent;
  @override
  State<VaultRuleEditor> createState() => _VaultRuleEditorState();
}

class _VaultRuleEditorState extends State<VaultRuleEditor> {
  VaultRuleDocument? _doc;
  final _text = TextEditingController();
  bool _loaded = false, _busy = false, _stale = false, _editing = false;
  String? _error, _service, _provider;
  int _generation = 0;
  bool? _newerLocalPause;
  int? _index;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant VaultRuleEditor old) {
    super.didUpdateWidget(old);
    if (old.globalLiveEnabled != widget.globalLiveEnabled) {
      _newerLocalPause = widget.globalLiveEnabled;
    }
    if (!identical(old.client, widget.client) || old.name != widget.name) {
      _load();
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _secure =>
      widget.client.canWriteClassifierKeys &&
      widget.client.token.trim().isNotEmpty;
  bool _rightMachine() {
    if (widget.isCurrent?.call() != false) return true;
    setState(
      () => _error = 'The selected machine changed. Go back and reopen Vault.',
    );
    return false;
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loaded = _busy = _stale = _editing = false;
      _doc = null;
      _error = null;
    });
    try {
      final d = await widget.client.vaultRules(widget.name);
      if (mounted && generation == _generation) {
        setState(() {
          _loaded = true;
          _doc = d;
          _newerLocalPause = null;
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _loaded = true;
          _error = 'Couldn’t load approval rules.';
        });
      }
    }
  }

  void _start({int? index}) {
    final d = _doc;
    if (_busy ||
        !_secure ||
        d == null ||
        !d.runtimeSupported ||
        !_rightMachine()) {
      return;
    }
    if (_stale) {
      _load();
      return;
    }
    final service = d.runtime?.service;
    final provider = d.runtime?.provider ?? d.live?.provider;
    _text.text = index == null ? '' : d.rules[index];
    setState(() {
      _editing = true;
      _index = index;
      _error = null;
      // Do not silently guess a secret's destination from its name.
      _service = d.runtimeServices.contains(service) ? service : null;
      _provider = d.liveProviders.contains(provider)
          ? provider
          : d.liveProviders.length == 1
              ? d.liveProviders.single
              : null;
    });
  }

  void _back() {
    if (_busy) return;
    if (_editing) {
      setState(() {
        _editing = false;
        _error = null;
      });
    } else {
      widget.onBack?.call();
    }
  }

  List<String> _nextRules({bool remove = false}) {
    final rules = [..._doc!.rules];
    final i = _index;
    if (remove) {
      rules.removeAt(i!);
    } else if (i != null) {
      rules[i] = _text.text.trim();
    } else {
      rules.add(_text.text.trim());
    }
    return rules;
  }

  Future<void> _save({bool remove = false, bool manual = false}) async {
    final d = _doc;
    if (_busy || _stale || d == null || !_secure || !_rightMachine()) return;
    final generation = _generation;
    final rules = _editing ? _nextRules(remove: remove) : d.rules;
    if (_editing &&
        !remove &&
        (_text.text.trim().isEmpty || _text.text.trim().runes.length > 320)) {
      setState(() => _error = 'Write a rule between 1 and 320 characters.');
      return;
    }
    // Deleting a restriction may broaden the remaining policy. Return to
    // manual until the owner explicitly applies those remaining rules.
    final binding = manual || rules.isEmpty || remove
        ? null
        : _provider == null || _service == null
            ? null
            : VaultRuntimeBinding(_provider!, _service!);
    final preserveScope = !manual && !remove ? d.live : null;
    if (!manual && !remove && binding == null && preserveScope == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final next = d.runtimeSupported
          ? await widget.client.saveRuntimeVaultRules(
              d.name,
              d.revision,
              rules,
              binding,
              preserveScope: preserveScope,
            )
          : await widget.client.setVaultLiveScope(d.name, d.revision, null);
      if (mounted && generation == _generation && _rightMachine()) {
        setState(() {
          _doc = next;
          _newerLocalPause = null;
          _editing = false;
          _index = null;
        });
      }
    } on VaultRuleConflict {
      if (mounted && generation == _generation) {
        setState(() {
          _stale = true;
          _error = 'These rules changed. Reload before continuing.';
        });
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _stale = true;
          _error = 'Couldn’t confirm the change. Reload before continuing.';
        });
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  Future<void> _keys() async {
    if (!_rightMachine()) return;
    final c = widget.client;
    final generation = _generation;
    await openClassifierApiKeys(
      context,
      c,
      isCurrent: () =>
          mounted &&
          identical(c, widget.client) &&
          widget.isCurrent?.call() != false,
    );
    if (!mounted || _generation != generation || !_rightMachine()) return;
    // Keep typed text. Never attach its consent to a new revision.
    try {
      final updated = await c.vaultRules(widget.name);
      if (!mounted || generation != _generation) return;
      if (updated == null || updated.revision != _doc?.revision) {
        throw const VaultRuleConflict();
      }
      setState(() {
        _doc = updated;
        _newerLocalPause = null;
        if (!updated.liveProviders.contains(_provider)) {
          _provider = updated.liveProviders.length == 1
              ? updated.liveProviders.single
              : null;
        }
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() {
          _stale = true;
          _error = 'Reload before continuing. Your settings may have changed.';
        });
      }
    }
  }

  String get _title => !_editing
      ? 'Approval rules'
      : _index == null
          ? 'Add rule'
          : 'Edit rule';
  @override
  Widget build(BuildContext context) {
    final content = _content();
    if (widget.onBack == null) return content;
    return PopScope<void>(
      canPop: !_busy && !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _editing) _back();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsHeader(
            title: _title,
            compact: true,
            onBack: _back,
            actions: [
              if (kMobile &&
                  !_editing &&
                  _secure &&
                  _doc?.runtimeSupported == true &&
                  _doc!.rules.length < 8)
                MkIconButton(
                  key: const ValueKey('vault-rule-add'),
                  icon: 'plus',
                  label: 'Add rule',
                  onTap: _start,
                ),
            ],
          ),
          Expanded(child: PageBody(children: [content])),
        ],
      ),
    );
  }

  Widget _content() {
    final d = _doc;
    if (!_loaded) return const SettingsNote('Loading approval rules…');
    if (d == null) {
      return SettingsRow(
        label: _error ?? 'Approval rules unavailable',
        sub:
            'This daemon cannot show rules for this secret. Existing approvals are unchanged.',
        trailing:
            _error == null ? null : Btn('Retry', small: true, onTap: _load),
      );
    }
    final paused =
        (_newerLocalPause ?? d.vaultLiveEnabled ?? widget.globalLiveEnabled) ==
            false;
    final runtime = d.runtime, legacy = d.live;
    final legacyInfo = legacy == null
        ? ''
        : 'The existing grant is limited to ${legacy.agent} checking ${legacy.repository}.';
    final status = !d.runtimeSupported
        ? legacy == null
            ? 'Update your daemon to use rules on real requests.'
            : '$legacyInfo Update the daemon to edit these rules here.'
        : runtime != null
            ? '${liveVaultProviders[runtime.provider]} checks these rules for ${vaultRuntimeServices[runtime.service]!.$3}. Other requests need your approval.'
            : legacy != null
                ? legacyInfo
                : d.rules.isEmpty
                    ? 'Without rules, Snippet asks you before using this secret.'
                    : 'Saved rules are not active. Edit a rule to apply them to eligible requests.';
    final editable = d.runtimeSupported && _secure && !_busy && !_stale;
    final error = _error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!_editing) ...[
          SettingsGroup(
            header: d.name,
            footer: status,
            children: [
              for (var i = 0; i < d.rules.length; i++)
                SettingsRow(
                  label: d.rules[i],
                  labelWidget: Text(d.rules[i], style: Grouped.titleStyle()),
                  chevron: editable,
                  onTap: editable ? () => _start(index: i) : null,
                ),
              if (d.rules.isEmpty) const SettingsRow(label: 'No rules yet'),
              if (d.rules.length < 8 && !kMobile && editable)
                SettingsRow(label: 'Add rule', icon: 'plus', onTap: _start),
            ],
          ),
          if (paused && (d.runtimeSupported || d.live != null))
            const SettingsNote(
              'Rule checks are paused for this Vault. Requests need your approval.',
            ),
          if (runtime != null && !d.liveProviders.contains(runtime.provider))
            const SettingsNote(
              'The classifier key is unavailable. Requests need your approval.',
            ),
          if ((legacy != null || runtime != null) && _secure && !_stale)
            SettingsRow(
              label: 'Ask every time',
              sub: 'Stop automatic use without deleting these rules.',
              onTap: _busy ? null : () => _save(manual: true),
            ),
          if (!_secure && d.runtimeSupported)
            const SettingsNote(
              'Use a paired HTTPS or local connection to change rules.',
            ),
        ] else ...[
          if (widget.onBack == null) SettingsSectionLabel(_title),
          AppField(
            label: 'Rule',
            controller: _text,
            minLines: 3,
            maxLines: 6,
            enabled: editable,
            hint: 'Allow checking the status of my latest Apify run.',
            helper:
                'Write what this secret may be used for. Don’t include tokens or private values.',
          ),
          SizedBox(height: S.s12),
          if (legacy == null)
            SettingsGroup(
              children: [
                SettingsPickerRow<String>(
                  label: 'Service',
                  value:
                      vaultRuntimeServices[_service]?.$1 ?? 'Choose a service',
                  selected: _service,
                  enabled: editable,
                  items: d.runtimeServices
                      .map((s) => (s, vaultRuntimeServices[s]!.$1))
                      .toList(),
                  onSelected: (s) => setState(() {
                    _service = s;
                  }),
                ),
                if (d.liveProviders.isNotEmpty)
                  SettingsPickerRow<String>(
                    label: 'Classifier',
                    value: liveVaultProviders[_provider] ?? 'Choose a provider',
                    selected: _provider,
                    enabled: editable,
                    items: d.liveProviders
                        .map((p) => (p, liveVaultProviders[p]!))
                        .toList(),
                    onSelected: (p) => setState(() {
                      _provider = p;
                    }),
                  ),
                if (d.liveProviders.isEmpty)
                  SettingsRow(
                    label: 'Add a classifier key',
                    sub: 'In Accounts → API keys',
                    chevron: true,
                    onTap: editable ? _keys : null,
                  ),
              ],
            ),
          if (legacy == null && _service != null && _provider != null)
            SettingsNote(
              'Save and apply lets Snippet use this secret at ${vaultRuntimeServices[_service]!.$2} only to check ${vaultRuntimeServices[_service]!.$3}. ${liveVaultProviders[_provider]} receives all saved rules and limited request context, never your secret or chat. This applies to all eligible interactive workers on this machine. Other or uncertain requests still need you.',
            ),
          if (_index != null &&
              (runtime != null || legacy != null) &&
              d.rules.length > 1)
            const SettingsNote(
              'Removing a rule returns this secret to manual approval until you apply the remaining rules.',
            ),
          if (legacy != null)
            SettingsNote(
              'These rules apply only when ${legacy.agent} checks whether ${legacy.repository} is private or archived at api.github.com. ${liveVaultProviders[legacy.provider]} receives all saved rules and limited request context, never your secret or chat. No other agent or repository gains access.',
            ),
          if (paused)
            const SettingsNote(
              'Rule checks are paused for this Vault. Saving won’t turn them on.',
            ),
          SizedBox(height: S.s16),
          Wrap(
            spacing: S.s8,
            runSpacing: S.s8,
            alignment: WrapAlignment.end,
            children: [
              if (_index != null)
                Btn(
                  'Remove rule',
                  small: true,
                  variant: BtnVariant.surface,
                  disabled: !editable,
                  onTap: () => _save(remove: true),
                ),
              Btn(
                'Cancel',
                small: true,
                variant: BtnVariant.surface,
                disabled: _busy,
                onTap: _back,
              ),
              if (legacy != null
                  ? !d.liveProviders.contains(legacy.provider)
                  : (d.liveProviders.isEmpty || d.runtimeServices.isEmpty))
                Btn(
                  'Save without applying',
                  small: true,
                  disabled: !editable,
                  busy: _busy,
                  onTap: () => _save(manual: true),
                )
              else
                Btn(
                  'Save and apply',
                  small: true,
                  busy: _busy,
                  disabled: !editable ||
                      (legacy == null &&
                          (_provider == null || _service == null)),
                  onTap: _save,
                ),
            ],
          ),
        ],
        if (error != null)
          SettingsRow(
            label: error,
            trailing: _stale ? Btn('Reload', small: true, onTap: _load) : null,
          ),
      ],
    );
  }
}
