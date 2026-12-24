import 'package:flutter/material.dart';

import '../api.dart';
import '../platform.dart';
import '../desktop_layout.dart';
import '../motion_routes.dart';
import '../settings_form.dart';
import '../settings_guard.dart';
import '../theme.dart';
import '../widgets.dart';

/// The canonical Accounts → API keys route. Feature shortcuts use it too.
Future<void> openClassifierApiKeys(BuildContext context, DaemonClient client,
        {bool Function()? isCurrent}) =>
    Navigator.of(context).push<void>(AppPageRoute<void>(
      builder: (ctx) => Scaffold(
        body: SafeArea(
          bottom: false,
          child: ClassifierSettings(
            client: client,
            isCurrent: isCurrent,
            onBack: () => Navigator.pop(ctx),
          ),
        ),
      ),
    ));

class ClassifierSettings extends StatefulWidget {
  const ClassifierSettings(
      {super.key, required this.client, this.onBack, this.isCurrent});
  final DaemonClient client;
  final VoidCallback? onBack;
  final bool Function()? isCurrent;

  @override
  State<ClassifierSettings> createState() => _ClassifierSettingsState();
}

class _ClassifierSettingsState extends State<ClassifierSettings>
    with SettingsDraft {
  final _key = TextEditingController();
  bool _jev = false, _gemini = false, _legacy = false;
  bool _loading = true, _busy = false, _available = false;
  String? _error;
  bool? _editGemini;
  int _generation = 0;

  @override
  bool get draftDirty => _editGemini != null && _key.text.isNotEmpty;

  @override
  void discardDraft() {
    _key.clear();
    setState(() {
      _editGemini = null;
      _error = null;
    });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ClassifierSettings oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client) _load();
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final client = widget.client;
    _key.clear();
    setState(() {
      _loading = true;
      _busy = false;
      _available = false;
      _error = null;
      _editGemini = null;
    });
    try {
      final status = await client.classifierSettings();
      // Only a missing endpoint allows the old Voice API fallback.
      final jev = status?.jevKeySet ??
          (await client.getAmbientSettings()).watcherKeySet;
      if (!mounted || generation != _generation) return;
      setState(() {
        _jev = jev;
        _gemini = status?.geminiKeySet ?? false;
        _legacy = status == null;
        _available = true;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'Couldn’t load API keys.');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _remove(bool gemini) async {
    final generation = _generation;
    final yes = await confirmAction(
      context,
      title: 'Remove the ${gemini ? 'Gemini' : 'Jev'} key?',
      body:
          'Features using this provider may stop working until you add another key.',
      confirmLabel: 'Remove key',
    );
    if (yes && mounted && generation == _generation) await _save(gemini, '');
  }

  Future<void> _save(bool gemini, String value) async {
    if (widget.isCurrent?.call() == false) {
      _key.clear();
      setState(() {
        _editGemini = null;
        _error = 'The selected machine changed. Reopen API keys.';
      });
      return;
    }
    if (_busy ||
        !_available ||
        (_legacy && gemini) ||
        !widget.client.canWriteClassifierKeys) {
      return;
    }
    final generation = _generation;
    final client = widget.client;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      bool jev, google;
      if (_legacy) {
        jev =
            (await client.setAmbientSettings(typesafeKey: value)).watcherKeySet;
        google = false;
      } else {
        final status = await client.saveClassifierSettings(
          jevApiKey: gemini ? null : value,
          geminiApiKey: gemini ? value : null,
        );
        jev = status.jevKeySet;
        google = status.geminiKeySet;
      }
      if (!mounted || generation != _generation) return;
      _key.clear();
      setState(() {
        _jev = jev;
        _gemini = google;
        _editGemini = null;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'Couldn’t update the key.');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _busy = false);
      }
    }
  }

  Widget _provider(String name, bool configured, bool gemini) {
    // Phone: one word says it all; tapping the row is how you change it.
    final state = kMobile
        ? (configured ? 'Set' : 'Not set')
        : (configured ? 'Key set' : 'No key');
    if (!widget.client.canWriteClassifierKeys) {
      return SettingsRow(label: name, sub: state);
    }
    return SettingsPickerRow<void>(
      label: name,
      value: state,
      detail: kMobile
          ? null
          : configured
              ? 'Replace or remove the key'
              : 'Add a key',
      onTap: () {
        _key.clear();
        setState(() {
          _editGemini = gemini;
          _error = null;
        });
      },
    );
  }

  Widget _editor(bool gemini, bool configured) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppField(
            label: gemini
                ? 'Gemini API key'
                : _legacy
                    ? 'Voice Jev API key'
                    : 'Jev API key',
            hint: 'Enter a new key',
            helper: _legacy
                ? 'Saving a key can enable Jev when Voice is on. Jev receives '
                    'speech transcripts and, if chat context is on, recent Lead '
                    'chat and tool activity.'
                : null,
            obscure: true,
            enabled: !_busy,
            controller: _key,
          ),
          SizedBox(height: S.s12),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _key,
            builder: (context, text, _) => Wrap(
              alignment: WrapAlignment.end,
              spacing: S.s8,
              runSpacing: S.s8,
              children: [
                if (configured)
                  Btn('Remove key',
                      small: true,
                      disabled: _busy,
                      variant: BtnVariant.surface,
                      onTap: () => _remove(gemini)),
                Btn('Cancel',
                    small: true,
                    disabled: _busy,
                    variant: BtnVariant.surface, onTap: () {
                  _key.clear();
                  setState(() {
                    _editGemini = null;
                    _error = null;
                  });
                }),
                Btn('Save key',
                    small: true,
                    busy: _busy,
                    disabled: text.text.trim().isEmpty, onTap: () {
                  final value = _key.text.trim();
                  if (value.isNotEmpty) _save(gemini, value);
                }),
              ],
            ),
          ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final edit = _editGemini;
    // Display the settings destination, not the paired URL or authorization.
    final uri = Uri.tryParse(widget.client.baseUrl);
    final host = uri?.host ?? '';
    final daemon = host.isEmpty
        ? 'Connected machine'
        : 'Machine: ${host.contains(':') ? '[$host]' : host}'
            '${uri!.hasPort ? ':${uri.port}' : ''}';
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!kMobile) ...[
          SettingsSectionLabel(daemon),
          const SettingsNote(
              'Keys are stored on this machine and don’t sync to your account.'),
          SizedBox(height: S.s16),
        ],
        if (_loading)
          const SettingsNote('Loading API keys…')
        else if (_available) ...[
          if (edit != null)
            _editor(edit, edit ? _gemini : _jev)
          else
            SettingsGroup(
              // Phone keeps only the warning that changes what a save does.
              footer: kMobile
                  ? (_legacy ? 'Adding a Jev key may turn it on for Voice.' : null)
                  : _legacy
                      ? 'Keys aren’t shown after saving. On this older daemon, adding a Jev key may turn it on for Voice.'
                      : 'Keys aren’t shown after saving. Adding a key doesn’t enable Voice or approve Vault requests. Set approval rules on each secret you want to use.',
              children: [
                _provider('Jev', _jev, false),
                if (_legacy)
                  const SettingsRow(
                      label: 'Gemini', sub: 'Requires a newer daemon.')
                else
                  _provider('Gemini', _gemini, true),
              ],
            ),
          if (!widget.client.canWriteClassifierKeys)
            const SettingsNote(
              'Use HTTPS or a local connection to change classifier keys.',
            ),
        ],
        if (_error != null) ...[
          SettingsNote(_error!),
          if (!_available)
            Align(
              alignment: Alignment.centerRight,
              child: Btn('Retry', small: true, onTap: _load),
            ),
        ],
      ],
    );
    final back = widget.onBack;
    if (back == null) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsHeader(title: 'API keys', compact: true, onBack: () => leaveDraft(back)),
        Expanded(child: PageBody(children: [content])),
      ],
    );
  }
}
