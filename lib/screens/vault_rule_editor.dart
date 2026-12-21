import 'package:flutter/material.dart';

import '../api.dart';
import '../desktop_layout.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../vault_rules.dart';
import '../widgets.dart';
import 'classifier_settings.dart';

/// One editor for all of a secret's rules and their shared exact scope.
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
  final _rules = <TextEditingController>[];
  final _url = TextEditingController();
  VaultRuleDocument? _doc;
  bool _loading = true, _editing = false, _busy = false, _stale = false;
  bool _automatic = false;
  String? _error, _provider;
  bool? _newerLocalGate;
  ({String url, String? provider, List<String> rules})? _consent;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _url.addListener(_draftChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant VaultRuleEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client) ||
        oldWidget.name != widget.name) {
      _newerLocalGate = null;
      _load();
    } else if (oldWidget.globalLiveEnabled != widget.globalLiveEnabled) {
      _newerLocalGate = widget.globalLiveEnabled;
    }
  }

  @override
  void dispose() {
    for (final controller in _rules) {
      controller.dispose();
    }
    _url.dispose();
    super.dispose();
  }

  bool get _secure =>
      widget.client.canWriteClassifierKeys &&
      widget.client.token.trim().isNotEmpty;
  bool get _editable => _secure && !_busy && !_stale;
  bool get _paused =>
      (_newerLocalGate ?? _doc?.vaultLiveEnabled ?? widget.globalLiveEnabled) ==
      false;
  List<String> get _texts => _rules.map((c) => c.text.trim()).toList();

  bool get _sharing {
    final consent = _consent;
    if (consent == null ||
        consent.url != _url.text.trim() ||
        consent.provider != _provider) {
      return false;
    }
    final texts = _texts;
    return texts.length == consent.rules.length &&
        Iterable<int>.generate(texts.length)
            .every((i) => texts[i] == consent.rules[i]);
  }

  bool _onSelectedMachine() {
    if (widget.isCurrent?.call() != false) return true;
    setState(() {
      _consent = null;
      _stale = true;
      _error = 'The selected machine changed. Reopen Vault to continue.';
    });
    return false;
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _doc = null;
      _loading = true;
      _editing = _busy = _stale = false;
      _consent = null;
      _error = null;
    });
    try {
      final doc = await widget.client.vaultRules(widget.name);
      if (!mounted || _generation != generation) return;
      setState(() => _doc = doc);
    } catch (_) {
      if (mounted && _generation == generation) {
        setState(() => _error = 'Couldn’t load approval rules.');
      }
    } finally {
      if (mounted && _generation == generation) {
        setState(() => _loading = false);
      }
    }
  }

  void _draftChanged() {
    if (!_editing) return;
    if ((_consent != null && !_sharing) || (_error != null && !_stale)) {
      setState(() {
        if (!_sharing) _consent = null;
        if (!_stale) _error = null;
      });
    }
  }

  TextEditingController _rule(String text) =>
      TextEditingController(text: text)..addListener(_draftChanged);

  void _start() {
    final doc = _doc;
    if (doc == null ||
        !doc.policySupported ||
        doc.live != null ||
        !_editable ||
        !_onSelectedMachine()) {
      return;
    }
    for (final controller in _rules) {
      controller.dispose();
    }
    _rules
      ..clear()
      ..addAll((doc.rules.isEmpty ? const [''] : doc.rules).map(_rule));
    _url.text = doc.evaluation?.url ?? '';
    setState(() {
      _editing = true;
      _error = null;
      _consent = null;
      _automatic = doc.evaluation != null;
      _provider = _configuredProvider(doc, doc.evaluation?.provider);
    });
  }

  String? _configuredProvider(VaultRuleDocument doc, String? current) =>
      doc.liveProviders.contains(current)
          ? current
          : doc.liveProviders.length == 1
              ? doc.liveProviders.single
              : null;

  void _back() {
    if (_busy) return;
    if (_editing) {
      setState(() {
        _editing = false;
        _consent = null;
        if (!_stale) _error = null;
      });
    } else {
      widget.onBack?.call();
    }
  }

  void _removeRule(TextEditingController controller) {
    setState(() {
      _rules.remove(controller);
      _consent = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => controller.dispose());
  }

  Future<void> _openKeys() async {
    if (_busy || !_editable || !_onSelectedMachine()) return;
    final client = widget.client;
    final generation = _generation;
    await openClassifierApiKeys(
      context,
      client,
      isCurrent: () =>
          mounted &&
          generation == _generation &&
          widget.isCurrent?.call() != false,
    );
    if (!mounted || generation != _generation || !_onSelectedMachine()) return;
    try {
      final doc = await client.vaultRules(widget.name);
      if (!mounted || generation != _generation || !_onSelectedMachine()) {
        return;
      }
      if (doc == null || doc.revision != _doc?.revision) {
        throw const VaultRuleConflict();
      }
      setState(() {
        _doc = doc;
        _provider = _configuredProvider(doc, _provider);
        _consent = null;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _stale = true;
        _consent = null;
        _error = 'Reload before continuing. Settings may have changed.';
      });
    }
  }

  Future<void> _save({bool revoke = false}) async {
    final d = _doc;
    if (!_editable ||
        d == null ||
        (!revoke && (!d.policySupported || d.live != null)) ||
        !_onSelectedMachine()) {
      return;
    }
    final rules = revoke ? d.rules : _texts;
    VaultRuleEvaluation? scope;
    if (!revoke) {
      if (rules.any((r) => r.isEmpty || r.runes.length > 320) ||
          rules.map((r) => r.toLowerCase()).toSet().length != rules.length) {
        setState(() =>
            _error = 'Write distinct rules between 1 and 320 characters each.');
        return;
      }
      if (_automatic) {
        final provider = _provider, url = _url.text.trim();
        if (rules.isEmpty ||
            provider == null ||
            !d.liveProviders.contains(provider) ||
            !validVaultHttpsUrl(url) ||
            !_sharing) {
          setState(() => _error =
              'Add a rule, an exact public HTTPS URL and a classifier. Confirm sharing before applying.');
          return;
        }
        scope = VaultRuleEvaluation(provider, url);
      }
    }
    final generation = _generation;
    final client = widget.client;
    setState(() {
      _busy = true;
      _consent = null;
      _error = null;
    });
    try {
      final saved = revoke && d.live != null
          ? await client.revokeLegacyVaultScope(d.name, d.revision)
          : await client.saveVaultPolicy(d.name, d.revision, rules, scope,
              shareContext: scope != null);
      if (!mounted || generation != _generation || !_onSelectedMachine()) {
        return;
      }
      setState(() {
        _doc = saved;
        _editing = false;
      });
    } on VaultRuleRejected {
      if (mounted && generation == _generation) {
        setState(() => _error = scope == null
            ? 'Check the rules for unsupported text or private values.'
            : 'Check the URL, its classifier key and the rules. Don’t include private values.');
      }
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() {
          _stale = true;
          _error = e is VaultRuleConflict
              ? 'These rules changed elsewhere. Reload before continuing.'
              : 'Couldn’t confirm the change. Reload to check the saved rules.';
        });
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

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
            title: _editing ? 'Edit approval rules' : 'Approval rules',
            compact: true,
            onBack: _back,
          ),
          Expanded(child: PageBody(children: [content])),
        ],
      ),
    );
  }

  Widget _content() {
    final doc = _doc;
    if (_loading) return const SettingsNote('Loading approval rules…');
    if (doc == null) {
      return SettingsRow(
        label: _error ?? 'Approval rules unavailable',
        sub: _error == null
            ? 'This daemon doesn’t offer rules for this secret.'
            : 'You can still answer approval requests.',
        trailing:
            _error == null ? null : Btn('Retry', small: true, onTap: _load),
      );
    }
    final legacy = doc.live, scope = doc.evaluation;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!kMobile)
          SettingsSectionLabel(doc.name,
              key: const ValueKey('vault-rule-inset')),
        if (!_editing) ...[
          SettingsGroup(
            header: kMobile ? doc.name : 'Approval rules',
            children: [
              for (final rule in doc.rules) SettingsRow(label: rule),
              if (doc.rules.isEmpty) const SettingsRow(label: 'No rules yet'),
              if (doc.policySupported && legacy == null)
                SettingsRow(
                  label: 'Edit rules',
                  icon: 'edit',
                  chevron: true,
                  onTap: _editable ? _start : null,
                ),
            ],
          ),
          if (scope != null)
            SettingsRow(
              label: 'Exact HTTPS GET',
              sub: scope.url,
              value: liveVaultProviders[scope.provider],
            ),
          if (legacy != null)
            SettingsNote(
                'Existing approval: ${legacy.agent} can check ${legacy.repository} on GitHub. Turn it off before applying new rules.'),
          if (scope != null || legacy != null)
            SettingsRow(
              label: 'Ask every time',
              sub: 'Turn off automatic use without deleting these rules.',
              onTap: _editable ? () => _save(revoke: true) : null,
            ),
          if (scope != null && !doc.liveProviders.contains(scope.provider))
            const SettingsNote(
                'The classifier key is unavailable. Requests need your approval.'),
          if (scope == null && legacy == null)
            const SettingsNote(
                'Requests need your approval. Saved text alone grants no access.'),
          if (!doc.policySupported)
            const SettingsNote(
                'Update the daemon to edit or apply these rules.'),
        ] else
          _editor(doc),
        if (_paused && (doc.policySupported || legacy != null))
          const SettingsNote(
              'Vault live approvals are paused. Saving rules won’t turn them on.'),
        if (!_secure)
          const SettingsNote(
              'Use a paired HTTPS or local connection to change rules.'),
        if (_error != null)
          SettingsRow(
            label: _error!,
            trailing: _stale ? Btn('Reload', small: true, onTap: _load) : null,
          ),
      ],
    );
  }

  Widget _editor(VaultRuleDocument doc) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsNote(
              'Write what this secret can be used for. Don’t include passwords, tokens or other private values.'),
          for (final (index, controller) in _rules.indexed)
            Padding(
              key: ObjectKey(controller),
              padding: EdgeInsets.only(top: S.s8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AppField(
                    key: ValueKey('vault-rule-$index'),
                    label: 'Rule ${index + 1}',
                    controller: controller,
                    hint: 'Allow checking the service status.',
                    enabled: _editable,
                    minLines: 2,
                    maxLines: 4,
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Btn('Remove rule',
                        small: true,
                        variant: BtnVariant.surface,
                        disabled: !_editable,
                        onTap: () => _removeRule(controller)),
                  ),
                ],
              ),
            ),
          if (_rules.length < 8)
            SettingsRow(
              label: 'Add rule',
              icon: 'plus',
              onTap: _editable
                  ? () => setState(() {
                        _rules.add(_rule(''));
                        _consent = null;
                      })
                  : null,
            ),
          SettingsGroup(children: [
            SettingsRow(
              label: 'Apply to matching HTTPS requests',
              sub: 'Other requests still need your approval.',
              trailing: SettingsSwitch(
                key: const ValueKey('vault-apply-rules'),
                value: _automatic,
                onChanged: _editable
                    ? (v) => setState(() {
                          _automatic = v;
                          _consent = null;
                        })
                    : null,
              ),
            ),
          ]),
          if (_automatic) ...[
            SizedBox(height: S.s12),
            AppField(
              key: const ValueKey('vault-rule-url'),
              label: 'Exact public HTTPS URL',
              controller: _url,
              hint: 'https://api.example.com/status',
              helper:
                  'Use a full path, or end the domain with /. No query, port, credentials or fragment.',
              keyboardType: TextInputType.url,
              enabled: _editable,
            ),
            SettingsGroup(children: [
              if (doc.liveProviders.isNotEmpty)
                SettingsPickerRow<String>(
                  label: 'Classifier',
                  value: liveVaultProviders[_provider] ?? 'Choose a classifier',
                  selected: _provider,
                  enabled: _editable,
                  items: [
                    for (final provider in doc.liveProviders)
                      (provider, liveVaultProviders[provider]!),
                  ],
                  onSelected: (provider) {
                    if (!mounted || !_editable) return;
                    setState(() {
                      _provider = provider;
                      _consent = null;
                    });
                  },
                ),
              SettingsRow(
                label: doc.liveProviders.isEmpty
                    ? 'Add a classifier key'
                    : 'Manage API keys',
                sub: 'Accounts → API keys',
                chevron: true,
                onTap: _editable ? _openKeys : null,
              ),
              SettingsRow(
                label:
                    'Share rules with ${liveVaultProviders[_provider] ?? 'the classifier'}',
                sub:
                    'Sends the rules you write and limited request facts, not your secret, raw command or chat.',
                trailing: SettingsSwitch(
                  key: const ValueKey('vault-rule-share'),
                  value: _sharing,
                  onChanged: _editable && _provider != null
                      ? (v) => setState(() => _consent = v
                          ? (
                              url: _url.text.trim(),
                              provider: _provider,
                              rules: _texts
                            )
                          : null)
                      : null,
                ),
              ),
            ]),
            const SettingsNote(
                'Choose a URL you trust to be read-only. When the rules match, Snippet sends the secret as a bearer credential only to that URL, makes the GET itself, and returns only the success status.'),
          ],
          SizedBox(height: S.s12),
          Wrap(
            spacing: S.s8,
            runSpacing: S.s8,
            alignment: WrapAlignment.end,
            children: [
              Btn('Cancel',
                  small: true,
                  variant: BtnVariant.surface,
                  disabled: _busy,
                  onTap: _back),
              Btn(
                _automatic ? 'Save and apply' : 'Save rules',
                small: true,
                busy: _busy,
                disabled: !_editable || (_automatic && !_sharing),
                onTap: _save,
              ),
            ],
          ),
        ],
      );
}
