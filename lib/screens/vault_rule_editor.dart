import 'package:flutter/material.dart';
import '../api.dart';
import '../desktop_layout.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../vault_rules.dart';
import '../widgets.dart';
import 'classifier_settings.dart';

/// Shared by the inline desktop Vault pane and the pushed phone page.
class VaultRuleEditor extends StatefulWidget {
  const VaultRuleEditor({
    super.key,
    required this.client,
    required this.name,
    this.onBack,
  });
  final DaemonClient client;
  final String name;

  /// Present only when a standalone settings route owns the header.
  final VoidCallback? onBack;
  @override
  State<VaultRuleEditor> createState() => _VaultRuleEditorState();
}

class _VaultRuleEditorState extends State<VaultRuleEditor> {
  VaultRuleDocument? _doc;
  bool _loaded = false, _busy = false, _missing = false, _stale = false;
  String? _error;
  bool _editing = false, _preview = false;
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
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loaded = false;
      _stale = false;
      _editing = false;
      _preview = false;
      _error = null;
      _result = null;
    });
    try {
      final d = await widget.client.vaultRules(widget.name);
      if (mounted) {
        setState(() {
          _doc = d;
          _loaded = true;
          _missing = d == null;
        });
      }
    } catch (_) {
      if (mounted) {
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
        if (mounted) {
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
        if (mounted) {
          setState(() {
            _doc = updated;
            _editing = false;
            _index = null;
          });
        }
      }
    } on VaultRuleConflict {
      if (mounted) {
        setState(() {
          _stale = true;
          _error = 'These rules changed. Reload before continuing.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _preview
              ? 'No preview available. Nothing was approved.'
              : 'Couldn’t save this change. Your draft is still here.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _share = false;
        });
      }
    }
  }

  String get _title => _preview
      ? 'Preview request'
      : _editing
          ? _index == null
              ? 'Add rule'
              : 'Edit rule'
          : 'Approval rules';

  void _back() {
    if (_busy) return;
    if (_editing || _preview) {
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
      canPop: !_busy && !_editing && !_preview,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && (_editing || _preview)) _back();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsHeader(title: _title, compact: true, onBack: _back),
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSectionLabel(d.name, key: const ValueKey('vault-rule-inset')),
        const SettingsNote(
          'Ask every time. Rules are preview only and never grant access.',
        ),
        SizedBox(height: S.s16),
        if (!_editing && !_preview)
          SettingsGroup(
            header: 'Your rules',
            children: [
              for (var i = 0; i < d.rules.length; i++)
                SettingsRow(
                  label: d.rules[i],
                  labelWidget: Text(d.rules[i], style: Grouped.titleStyle()),
                  chevron: true,
                  onTap: () => _start(index: i),
                ),
              if (d.rules.isEmpty)
                const SettingsRow(
                  label: 'No rules yet',
                  sub: 'Add a rule to see which requests would match.',
                ),
              if (d.rules.length < 8)
                SettingsRow(label: 'Add rule', icon: 'plus', onTap: _start),
              SettingsRow(
                label: 'Preview a request',
                sub: 'Try an example without using the secret.',
                chevron: true,
                onTap: () => _start(preview: true),
              ),
            ],
          )
        else ...[
          if (widget.onBack == null) SettingsSectionLabel(_title),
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
              label: 'Classifier settings',
              chevron: true,
              onTap: _busy
                  ? null
                  : () async {
                      await openClassifierSettings(context, widget.client);
                      if (mounted) await _load();
                    },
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
