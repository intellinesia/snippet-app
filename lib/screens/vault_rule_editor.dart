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
import 'vault_live_settings.dart';

/// Shared by the inline desktop Vault pane and the pushed phone page.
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

  /// Present only when a standalone settings route owns the header.
  final VoidCallback? onBack;
  final bool Function()? isCurrent;
  @override
  State<VaultRuleEditor> createState() => _VaultRuleEditorState();
}

class _VaultRuleEditorState extends State<VaultRuleEditor> {
  VaultRuleDocument? _doc;
  bool _loaded = false, _busy = false, _missing = false, _stale = false;
  String? _error;
  bool _editing = false, _preview = false, _live = false;
  int _generation = 0;
  int? _index;
  final _text = TextEditingController();
  bool _share = false;
  String _intent = 'read_status', _provider = 'local';
  VaultRulePreview? _result;

  @override
  void initState() {
    super.initState();
    _text.addListener(_changed);
    _load();
  }

  @override
  void didUpdateWidget(covariant VaultRuleEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.client, widget.client) ||
        oldWidget.name != widget.name) {
      _load();
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    setState(() {
      _loaded = false;
      _live = false;
      _busy = false;
      _stale = false;
      _editing = false;
      _preview = false;
      _error = null;
      _result = null;
    });
    try {
      final d = await widget.client.vaultRules(widget.name);
      if (mounted && _generation == generation) {
        setState(() {
          _doc = d;
          _loaded = true;
          _missing = d == null;
        });
      }
    } catch (_) {
      if (mounted && _generation == generation) {
        setState(() {
          _doc = null;
          _loaded = true;
          _missing = false;
          _error = 'Couldn’t load approval rules.';
        });
      }
    }
  }

  void _start({int? index, bool preview = false}) {
    if (_stale) {
      _load();
      return;
    }
    final d = _doc!;
    _text.text = index == null ? '' : d.rules[index];
    setState(() {
      _editing = !preview;
      _preview = preview;
      _index = index;
      _intent = 'read_status';
      _share = false;
      _provider = d.providers.contains('local') ? 'local' : '';
      _error = null;
      _result = null;
    });
  }

  void _close() => setState(() {
        _editing = false;
        _preview = false;
        _live = false;
        _error = null;
        _result = null;
      });
  void _changed() {
    if (_error != null || _result != null) {
      setState(() {
        _error = null;
        _result = null;
      });
    }
  }

  Future<void> _submit({bool remove = false}) async {
    final generation = _generation;
    if (!_rightMachine()) return;
    if (_busy || _stale || _doc == null) return;
    final d = _doc!, r = _text.text.trim();
    if (_editing && !remove && (r.isEmpty || r.runes.length > 320)) {
      setState(() => _error = 'Write a rule between 1 and 320 characters.');
      return;
    }
    if (_preview && !d.providers.contains(_provider)) {
      setState(() => _error = 'Choose an available classifier.');
      return;
    }
    if (_preview && _provider != 'local' && !_share) {
      setState(() => _error = 'Choose whether to share your rule text first.');
      return;
    }
    final shareThisAttempt = _preview && _provider != 'local' && _share;
    setState(() {
      _share = false;
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      if (_preview) {
        final v = await widget.client.previewVaultRules(
          d.name,
          d.revision,
          _intent,
          _provider,
          shareRuleText: shareThisAttempt,
        );
        if (mounted && _generation == generation) {
          setState(() {
            _result = v;
            _share = false;
          });
        }
      } else {
        final next = [...d.rules];
        final i = _index;
        if (remove) {
          next.removeAt(i!);
        } else if (i != null) {
          next[i] = r;
        } else {
          next.add(r);
        }
        final updated = await widget.client.saveVaultRules(
          d.name,
          d.revision,
          next,
        );
        if (mounted && _generation == generation) {
          setState(() {
            _doc = updated;
            _editing = false;
            _index = null;
          });
        }
      }
    } on VaultRuleConflict {
      if (mounted && _generation == generation) {
        setState(() {
          _stale = true;
          _error = 'These rules changed. Reload before continuing.';
        });
      }
    } catch (_) {
      if (mounted && _generation == generation) {
        setState(
          () => _error = _preview
              ? 'No preview available. Nothing was approved.'
              : 'Couldn’t save this change. Your draft is still here.',
        );
      }
    } finally {
      if (mounted && _generation == generation) {
        setState(() {
          _busy = false;
          _share = false;
        });
      }
    }
  }

  bool _rightMachine() {
    if (widget.isCurrent?.call() != false) return true;
    setState(
      () => _error = 'The selected machine changed. Go back and reopen Vault.',
    );
    return false;
  }

  Future<void> _openKeys() async {
    if (!_rightMachine()) return;
    final client = widget.client;
    await openClassifierApiKeys(context, client,
        isCurrent: () =>
            mounted &&
            identical(client, widget.client) &&
            widget.isCurrent?.call() != false);
    if (mounted && identical(client, widget.client) && _rightMachine()) {
      await _load();
    }
  }

  Future<void> _saveLive(VaultLiveScope? scope, bool consent) async {
    final d = _doc;
    if (_busy || _stale || d == null || !d.liveSupported || !_rightMachine()) {
      return;
    }
    final generation = _generation;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await widget.client.setVaultLiveScope(
        d.name,
        d.revision,
        scope,
        shareContext: consent,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _doc = saved;
        _live = false;
      });
    } on VaultRuleConflict {
      if (mounted && generation == _generation) {
        setState(() {
          _stale = true;
          _error = 'These rules changed. Reload before continuing.';
        });
      }
    } catch (_) {
      // An interrupted response doesn't tell us whether the daemon committed.
      if (mounted && generation == _generation) {
        setState(() {
          _stale = true;
          _error =
              'Couldn’t confirm the change. Reload to check live approvals.';
        });
      }
    } finally {
      if (mounted && generation == _generation) setState(() => _busy = false);
    }
  }

  String get _title => _live
      ? 'Live approvals'
      : _preview
          ? 'Preview request'
          : _editing
              ? _index == null
                  ? 'Add rule'
                  : 'Edit rule'
              : 'Approval rules';

  void _back() {
    if (_busy) return;
    if (_editing || _preview || _live) {
      _close();
    } else {
      widget.onBack!();
    }
  }

  @override
  Widget build(BuildContext context) {
    final content = _content();
    if (widget.onBack == null) return content;
    return PopScope<void>(
      canPop: !_busy && !_editing && !_preview && !_live,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && (_editing || _preview || _live)) _back();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsHeader(
            title: _title,
            compact: true,
            onBack: _back,
            // Phone: add sits at the top right, as on Settings.
            actions: [
              if (kMobile &&
                  _doc != null &&
                  !_editing &&
                  !_preview &&
                  !_live &&
                  _doc!.rules.length < 8)
                MkIconButton(
                    key: const ValueKey('vault-rule-add'),
                    icon: 'plus',
                    label: 'Add rule',
                    onTap: _start),
            ],
          ),
          Expanded(child: PageBody(children: [content])),
        ],
      ),
    );
  }

  Widget _content() {
    if (!_loaded) {
      return const SettingsNote('Loading approval rules…');
    }
    final d = _doc;
    if (d == null) {
      return SettingsGroup(
        header: widget.name,
        children: [
          SettingsRow(
            label: _missing ? 'Approval rules unavailable' : _error!,
            sub: _missing
                ? 'This daemon doesn’t offer rules for this secret. Existing approval requests are unchanged.'
                : 'You can still answer approval requests.',
            trailing: !_missing
                ? Btn(
                    'Retry',
                    small: true,
                    variant: BtnVariant.surface,
                    onTap: _load,
                  )
                : null,
          ),
        ],
      );
    }
    final paused = (widget.globalLiveEnabled ?? d.vaultLiveEnabled) == false;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!kMobile)
          SettingsSectionLabel(d.name, key: const ValueKey('vault-rule-inset')),
        if (!_live && !kMobile)
          SettingsNote(
            !d.liveSupported
                ? 'Ask every time. Rules are preview only and never grant access.'
                : paused
                    ? 'Vault live approvals are paused. Requests need your approval.'
                    : d.live == null
                        ? 'Ask every time. Live approvals are off.'
                        : 'Only matching GitHub repository status checks can run without asking. Other requests still need your approval.',
          ),
        if (!kMobile) SizedBox(height: S.s16),
        if (!_editing && !_preview && !_live)
          SettingsGroup(
            // Phone: the secret's name heads its rules; no notes around it.
            header: kMobile ? d.name : 'Your rules',
            children: [
              for (var i = 0; i < d.rules.length; i++)
                SettingsRow(
                  label: d.rules[i],
                  labelWidget: Text(d.rules[i], style: Grouped.titleStyle()),
                  chevron: true,
                  onTap: () => _start(index: i),
                ),
              if (d.rules.isEmpty)
                SettingsRow(
                  label: 'No rules yet',
                  sub: kMobile
                      ? null
                      : 'Add a rule to see which requests would match.',
                ),
              if (d.rules.length < 8 && !kMobile)
                SettingsRow(label: 'Add rule', icon: 'plus', onTap: _start),
              SettingsRow(
                label: 'Preview a request',
                sub: kMobile ? null : 'Try an example without using the secret.',
                chevron: true,
                onTap: () => _start(preview: true),
              ),
              if (d.liveSupported)
                SettingsRow(
                  label: 'Live approvals',
                  value: d.live == null
                      ? 'Off'
                      : paused
                          ? 'Paused'
                          : 'On',
                  sub: d.live?.repository,
                  chevron: true,
                  onTap: () => _stale
                      ? _load()
                      : setState(() {
                          _live = true;
                          _error = null;
                        }),
                ),
            ],
          )
        else ...[
          if (widget.onBack == null) SettingsSectionLabel(_title),
          if (_live)
            VaultLiveSettings(
              client: widget.client,
              doc: d,
              locked: _busy || _stale,
              paused: paused,
              onSave: _saveLive,
              onApiKeys: _openKeys,
            ),
          if (_editing && d.live != null)
            const SettingsNote(
              'Changing these rules turns off live approvals for this secret.',
            ),
          if (_editing)
            AppField(
              label: 'Rule',
              controller: _text,
              hint: 'Ask me before any production deploy.',
              minLines: 3,
              maxLines: 6,
              enabled: !_busy && !_stale,
              helper:
                  'Write in your own words. Don’t include passwords, tokens, or other private values.',
            ),
          if (_preview) ...[
            _previewFields(d),
            SettingsRow(
              label: 'API keys',
              chevron: true,
              onTap: _busy ? null : _openKeys,
            ),
          ],
          if (_error != null)
            SettingsRow(
              label: _error!,
              trailing:
                  _stale ? Btn('Reload', small: true, onTap: _load) : null,
            ),
          if (_result != null) ...[
            SettingsRow(
              label: _result!.matches ? 'Would match' : 'Would ask',
              sub: _result!.reason,
            ),
            const SettingsNote('This was a preview. No secret was used.'),
          ],
          SizedBox(height: S.s16),
          Wrap(
            spacing: S.s8,
            runSpacing: S.s8,
            alignment: WrapAlignment.end,
            children: [
              if (_editing && _index != null)
                Btn(
                  'Remove rule',
                  small: true,
                  disabled: _busy || _stale,
                  variant: BtnVariant.surface,
                  onTap: () => _submit(remove: true),
                ),
              Btn(
                'Cancel',
                small: true,
                disabled: _busy,
                variant: BtnVariant.surface,
                onTap: _close,
              ),
              if (!_live)
                Btn(
                  _preview ? 'Run preview' : 'Save rule',
                  small: true,
                  busy: _busy,
                  disabled: _stale,
                  onTap: _submit,
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _previewFields(VaultRuleDocument d) => SettingsGroup(
        children: [
          SettingsPickerRow<String>(
            label: 'Example request',
            value: vaultRuleIntents[_intent] ?? _intent,
            selected: _intent,
            enabled: !_busy && !_stale,
            items:
                vaultRuleIntents.entries.map((e) => (e.key, e.value)).toList(),
            onSelected: (v) => setState(() {
              _intent = v;
              _share = false;
              _result = null;
              _error = null;
            }),
          ),
          SettingsPickerRow<String>(
            label: 'Classifier',
            value: vaultRuleProviders[_provider] ?? 'Choose',
            selected: _provider,
            detail: _provider == 'local'
                ? 'Checks for an exact phrase on this machine.'
                : 'This provider can interpret rules written in your own words.',
            enabled: !_busy && !_stale,
            items: d.providers.map((s) => (s, vaultRuleProviders[s]!)).toList(),
            onSelected: (v) => setState(() {
              _provider = v;
              _share = false;
              _result = null;
              _error = null;
            }),
          ),
          if (_provider != 'local')
            SettingsRow(
              label: 'Share rule text with ${vaultRuleProviders[_provider]}',
              sub:
                  'For this preview only. Sends these saved rules and the example, not the secret name, value or chat.',
              trailing: SettingsSwitch(
                value: _share,
                onChanged: _busy || _stale
                    ? null
                    : (v) => setState(() {
                          _share = v;
                          _result = null;
                          _error = null;
                        }),
              ),
            ),
        ],
      );
}
