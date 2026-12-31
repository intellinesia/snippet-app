import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../api.dart';
import '../desktop_layout.dart';
import '../inline_flow.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../settings_form.dart';
import '../settings_guard.dart';
import '../settings_saves.dart';
import '../settings_table.dart';
import '../theme.dart';
import '../widgets.dart';
import 'shell_nav.dart';

class WebSearchScreen extends StatefulWidget {
  const WebSearchScreen({
    super.key,
    required this.client,
    this.embedded = false,
    this.onBack,
  });

  final DaemonClient client;
  final bool embedded;
  final VoidCallback? onBack;

  @override
  State<WebSearchScreen> createState() => _WebSearchScreenState();
}

class _WebSearchScreenState extends State<WebSearchScreen>
    with SettingsDraft, SettingsSaves {
  bool? _keySet;
  Object? _error;
  bool _busy = false;
  bool _removing = false;
  final _keyField = TextEditingController();
  final _keyFocus = FocusNode();

  @override
  bool get draftDirty => _keyField.text.trim().isNotEmpty;

  @override
  void discardDraft() => setState(_keyField.clear);

  @override
  void dispose() {
    _keyField.dispose();
    _keyFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await widget.client.getConfig(force: true);
      if (mounted) {
        setState(() {
          _keySet = c.webSearchKeySet;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _save(String apiKey, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final set = await widget.client.setWebSearchKey(apiKey);
      if (!mounted) return;
      setState(() => _keySet = set);
      if (set) _keyField.clear();
      toast(context, done);
    } catch (e) {
      if (mounted) toast(context, "Couldn't save: ${thrownText(e)}", danger: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveRow(String row, String apiKey, String done) =>
      saveRow(row, null, () async {
        final set = await widget.client.setWebSearchKey(apiKey);
        if (!mounted) return;
        setState(() {
          _keySet = set;
          if (set) _keyField.clear();
        });
        toast(context, done);
      });

  Future<void> _saveKeyInline() async {
    final key = _keyField.text.trim();
    if (key.isEmpty) return _keyFocus.requestFocus();
    await _saveRow('key', key, 'Key saved');
  }

  Future<void> _editKey(bool keySet) async {
    final key = await promptText(context,
        title: keySet ? 'Replace Exa key' : 'Exa API key',
        hint: 'Paste the key from dashboard.exa.ai',
        saveLabel: 'Save key');
    if (key == null || key.trim().isEmpty || !mounted) return;
    await _save(key.trim(), 'Key saved');
  }

  static const _removeTitle = 'Remove the web search key?';
  static const _removeBody =
      'New sessions lose web search until you paste a key again.';

  Future<void> _removeKey() async {
    if (!kMobile) {
      setState(() => _removing = true);
      return;
    }
    final ok = await confirmAction(context,
        title: _removeTitle, body: _removeBody, confirmLabel: 'Remove');
    if (ok && mounted) await _save('', 'Key removed');
  }

  Widget _removeStrip() => InlineConfirmStrip(
        title: _removeTitle,
        body: _removeBody,
        onCancel: () {
          if (mounted) setState(() => _removing = false);
        },
        onConfirm: () {
          setState(() => _removing = false);
          _saveRow('remove', '', 'Key removed');
        },
      );

  Future<void> _openDashboard() async {
    try {
      await launchUrl(Uri.parse('https://dashboard.exa.ai'),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) toast(context, "Couldn't open the browser", danger: true);
    }
  }

  Widget _desktopKey() {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      SettingsField(
        controller: _keyField,
        focusNode: _keyFocus,
        hint: 'exa-…',
        width: 240,
        mono: true,
        obscure: true,
        onChanged: (_) => clearSave('key'),
        onSubmitted: (_) => _saveKeyInline(),
      ),
      SizedBox(width: S.s8),
      Btn('Save',
          small: true,
          busy: savingRow('key'),
          onTap: _saveKeyInline),
    ]);
  }

  List<Widget> _groups(bool keySet) {
    if (kMobile) {
      return [
        ListGroup(children: [
          V5SettingsRow(
            label: 'Exa search',
            subtitle: 'Web search and page reading for agents',
            leading: const V5IconTile('globe'),
            value: keySet ? 'Active' : 'Not set',
          ),
        ]),
        SizedBox(height: S.s12),
        ListGroup(children: [
          V5SettingsRow(
            label: keySet ? 'Replace key' : 'API key',
            subtitle: 'From dashboard.exa.ai',
            onTap: () => _editKey(keySet),
          ),
          if (keySet)
            V5SettingsRow(
              label: 'Remove key',
              subtitle: 'Turns web search off for new sessions',
              danger: true,
              chevron: false,
              onTap: _busy ? null : _removeKey,
            ),
        ]),
        Padding(
          padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, 0),
          child: Text(
            'Agents get web_search and web_read, powered by Exa, in '
            'sessions that start after the key is saved. The key stays on '
            'this machine.',
            style: TS.meta(),
          ),
        ),
      ];
    }
    return [
      SettingsGroup(
        footer: 'Agents get web_search and web_read, powered by Exa, in '
            'sessions that start after the key is saved. The key stays on '
            'this machine.',
        children: [
          SettingsRow(
            label: 'Exa search',
            sub: 'Web search and page reading for agents',
            trailing: keySet
                ? const Tag('Active', tone: Tone.ok, dot: true)
                : const SettingsTag('Not set'),
          ),
          SettingsRow(
            label: 'Exa dashboard',
            sub: 'dashboard.exa.ai',
            trailing: SettingsPill('Open', onTap: _openDashboard),
          ),
          savedRow(
            'key',
            SettingsRow(
              label: keySet ? 'Replace key' : 'API key',
              sub: 'Paste a key from the dashboard',
              trailing: _desktopKey(),
            ),
          ),
          if (keySet && _removing)
            _removeStrip()
          else if (keySet)
            savedRow(
              'remove',
              SettingsRow(
                label: 'Remove key',
                sub: 'Turns web search off for new sessions',
                trailing: SettingsPill('Remove',
                    onTap: savingRow('remove') ? null : _removeKey),
              ),
              failed: "Couldn't remove the key",
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final keySet = _keySet;
    if (!kMobile && widget.embedded && widget.onBack == null) {
      if (keySet == null) {
        return SettingsGroup(children: [
          _error == null
              ? const SettingsRow(label: 'Loading web search settings…')
              : SettingsFailed("Couldn't load web search settings",
                    error: _error, onRetry: _load),
        ]);
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _groups(keySet),
      );
    }
    final Widget body;
    if (keySet == null) {
      body = _error == null
          ? const ListSkeleton()
          : EmptyState(
              icon: 'alert-triangle',
              title: "Couldn't load web search settings",
              body: thrownText(_error!),
              action: Btn('Retry', small: true, onTap: _load),
            );
    } else {
      body = ListView(
        padding: kMobile
            ? EdgeInsets.fromLTRB(S.s16, S.s8, S.s16, S.s40)
            // Desktop matches the other Settings pages: 24 in, 18 down.
            : const EdgeInsets.fromLTRB(24, 18, 24, 40),
        children: _groups(keySet),
      );
    }
    final child = kMobile ? CardGroupScope(child: body) : body;
    if (widget.embedded && widget.onBack != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (kMobile)
            SettingsHeader(
                title: 'Web search', compact: true, onBack: widget.onBack!)
          else
            NavBackRow(title: 'Web search', onBack: widget.onBack!),
          Expanded(child: child),
        ],
      );
    }
    return child;
  }
}
