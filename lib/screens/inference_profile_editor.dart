import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/services.dart';

import '../error_text.dart';
import '../api.dart';
import '../desktop_layout.dart';
import '../models.dart';
import '../plain_error.dart';
import '../platform.dart';
import '../theme.dart';
import '../settings_form.dart';
import '../settings_guard.dart';

import '../widgets.dart';
import '../tap_detector.dart';
import '../mobile_kit.dart' show MkPage, MkPill, MkPillTone;

// (value sent to the daemon, label shown in the pill)
const _providers = [
  ('anthropic', 'Anthropic'),
  ('openai', 'OpenAI'),
  ('gemini', 'Google'),
  ('openai-compatible', 'OpenAI-compatible'),
  ('anthropic-compatible', 'Anthropic-compatible'),
  ('openrouter', 'OpenRouter'),
  ('opencode-zen', 'OpenCode Zen'),
  ('opencode-go', 'OpenCode Go'),
  ('xai', 'xAI (Grok)'),
  ('chatgpt', 'ChatGPT'),
  ('claude-code', 'Claude Code'),
  ('antigravity', 'Antigravity'),
  ('devin', 'Devin'),
];

String _providerLabel(String p) =>
    _providers.where((e) => e.$1 == p).map((e) => e.$2).firstOrNull ?? p;

bool _needsBaseUrl(String p) =>
    p == 'openai-compatible' || p == 'anthropic-compatible';
bool _defaultImages(String p) =>
    p == 'anthropic' ||
    p == 'gemini' ||
    p == 'openai' ||
    p == 'chatgpt' ||
    p == 'claude-code' ||
    p == 'antigravity';
// Providers that go through the OpenAI-compatible adapter, where `stream` applies.
bool _usesOpenAiAdapter(String p) =>
    p == 'openai' ||
    p == 'openai-compatible' ||
    p == 'openrouter' ||
    p == 'opencode-zen' ||
    p == 'opencode-go';

class InferenceProfileEditor extends StatefulWidget {
  final DaemonClient client;
  final InferenceProfile? existing;

  /// Skip Scaffold / app bar and fill the parent (settings Models pane).
  final bool embedded;

  /// Dismiss when hosted in a responsive panel (desktop drawer / phone full-screen).
  final VoidCallback? onClose;

  /// Called after a successful save, before [onClose].
  final VoidCallback? onSaved;

  final void Function(InferenceProfile draft, Future<void> save)? onSubmit;
  final VoidCallback? onDelete;
  final bool detail;

  /// Said above the form, such as a delete that did not go through.
  final Widget? notice;

  /// Shown beside the profile list, so the breadcrumb back is redundant.
  final bool inSplit;
  const InferenceProfileEditor(
      {super.key,
      this.inSplit = false,
      this.onDelete,
      this.detail = false,
      this.notice,
      required this.client,
      this.existing,
      this.embedded = false,
      this.onClose,
      this.onSaved,
      this.onSubmit});
  @override
  State<InferenceProfileEditor> createState() => InferenceProfileEditorState();
}

class InferenceProfileEditorState extends State<InferenceProfileEditor>
    with SettingsDraft {
  String _baseline = '';

  String _snapshot() => [
        _provider,
        _name.text,
        _baseUrl.text,
        _model.text,
        _ctx.text,
        _compact.text,
        _key.text,
        _images,
        _active,
        _stream,
        _xSearch,
        _effort,
      ].join('\u0001');

  bool get dirty => _snapshot() != _baseline;

  @override
  bool get draftDirty => dirty;

  @override
  void discardDraft() {
    _baseline = _snapshot();
    if (mounted) widget.onClose?.call();
  }

  final _modelFocus = FocusNode();

  late String _provider;
  late final TextEditingController _name;
  late final TextEditingController _baseUrl;
  late final TextEditingController _model;
  late final TextEditingController _ctx;
  late final TextEditingController _compact;
  final _key = TextEditingController();
  bool _showKey = false;
  late bool _images;
  bool _active = false;
  bool _stream = false;
  bool _xSearch = false;
  String _effort = ''; // '' = provider default
  Map<String, dynamic>? _reasoning;
  Object? _effortError;
  Timer? _reasoningDebounce;
  int _reasoningSeq = 0;
  bool _busy = false;
  String? _error;

  /// Capability line under the Model field, from the provider's live catalog
  /// (effort tiers on Anthropic, reasoning yes/no on OpenRouter, context size).
  String? _modelHint;

  bool _showModelBrowser = false;
  bool _loadingModels = false;
  List<CatalogModel>? _catalogModels;
  final TextEditingController _modelSearch = TextEditingController();

  bool get _isEdit => widget.existing != null;
  bool get _isChatgpt => _provider == 'chatgpt';
  bool get _isXai => _provider == 'xai';
  bool get _isClaudeCode => _provider == 'claude-code';
  bool get _isAntigravity => _provider == 'antigravity';
  bool get _isDevin => _provider == 'devin';

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _provider = e?.provider ?? 'anthropic';
    _name = TextEditingController(text: e?.name ?? '');
    _baseUrl = TextEditingController(text: e?.baseUrl ?? '');
    _model = TextEditingController(text: e?.model ?? '');
    _ctx = TextEditingController(
        text: (e?.contextWindow ?? 0) > 0 ? '${e!.contextWindow}' : '');
    _compact = TextEditingController(text: '${e?.compactAtPct ?? 90}');
    // Editing keeps the profile's actual flag — falling back to the provider
    // default silently reset it on every unrelated edit.
    _images = e?.supportsImages ?? _defaultImages(_provider);
    _active = e?.active ?? !_isEdit;
    _stream = e?.stream ?? false;
    _xSearch = e?.xSearch ?? false;
    _effort = e?.reasoningEffort ?? '';
    // The Save button's enabled state depends on this field; without a listener
    // typing never rebuilt, leaving Save stuck disabled on desktop.
    _model.addListener(() => setState(() {}));
    for (final c in [_name, _baseUrl, _ctx, _compact, _key]) {
      c.addListener(() => setState(() {}));
    }
    _model.addListener(_scheduleReasoning);
    _modelSearch.addListener(() => setState(() {}));
    _loadReasoning();
    _baseline = _snapshot();
  }

  String _reasoningKey = '';

  void _scheduleReasoning() {
    if ('$_provider|${_model.text.trim()}' == _reasoningKey) return;
    // Another model's options must not be offered while this one is checked.
    if (kMobile) {
      _reasoning = null;
      _effortError = null;
      _reasoningKey = '';
      _reasoningSeq++;
    }
    _reasoningDebounce?.cancel();
    _reasoningDebounce =
        Timer(const Duration(milliseconds: 350), _loadReasoning);
  }

  Future<void> _loadReasoning() async {
    final key = '$_provider|${_model.text.trim()}';
    _reasoningKey = key;
    final seq = ++_reasoningSeq;
    try {
      final spec =
          await widget.client.reasoningSpec(_provider, _model.text.trim());
      if (!mounted || seq != _reasoningSeq) return;
      setState(() {
        _reasoning = spec;
        _effortError = null;
      });
    } catch (e) {
      if (mounted && seq == _reasoningSeq) {
        setState(() {
          _reasoning = null;
          _effortError = e;
        });
      }
    }
  }

  List<(String, String)> get _effortItems {
    const labels = {
      'off': 'Off',
      'low': 'Low',
      'medium': 'Medium',
      'high': 'High',
      'xhigh': 'X-High',
      'max': 'Max',
    };
    final spec = _reasoning;
    if (spec == null) {
      // Unchecked levels are not offered; a saved one is never lost.
      return [
        ('', 'Default'),
        for (final v in {widget.existing?.reasoningEffort ?? '', _effort})
          if (v.isNotEmpty) (v, labels[v] ?? v),
      ];
    }
    final options = (spec['options'] as List? ?? const []).cast<String>();
    return [
      ('', 'Default'),
      if (spec['can_disable'] == true) ('off', 'Off'),
      for (final o in options) (o, labels[o] ?? o),
    ];
  }

  String get _effortToSave =>
      _effortAdjustable && _effortItems.any((i) => i.$1 == _effort)
          ? _effort
          : '';

  bool get _effortAdjustable =>
      _reasoning == null || _reasoning!['control'] == 'effort';

  @override
  void dispose() {
    _modelFocus.dispose();
    _name.dispose();
    _baseUrl.dispose();
    _model.dispose();
    _ctx.dispose();
    _compact.dispose();
    _key.dispose();
    _modelSearch.dispose();
    _reasoningDebounce?.cancel();
    super.dispose();
  }

  static String _fmtCtx(int n) => n >= 1000000
      ? '${(n / 1000000).toStringAsFixed(n % 1000000 == 0 ? 0 : 1)}M ctx'
      : '${(n / 1000).round()}k ctx';

  void _applyPick(CatalogModel m) {
    _model.text = m.id;
    // A reported context window beats whatever was there — it's authoritative.
    if (m.contextWindow != null && m.contextWindow! > 0) {
      _ctx.text = '${m.contextWindow}';
    }
    final bits = <String>[];
    if (m.efforts != null) {
      bits.add(m.efforts!.isEmpty
          ? 'no effort control'
          : 'effort: ${m.efforts!.join(' · ')}');
    } else if (m.reasoning != null) {
      bits.add(m.reasoning! ? 'supports reasoning' : 'no reasoning');
    }
    if (m.contextWindow != null && m.contextWindow! > 0) {
      bits.add(_fmtCtx(m.contextWindow!));
    }
    setState(() => _modelHint = bits.isEmpty ? null : bits.join(' · '));
  }

  Future<void> _browseModels() async {
    if (_showModelBrowser) {
      setState(() => _showModelBrowser = false);
      return;
    }
    if (_catalogModels != null && _catalogModels!.isNotEmpty) {
      setState(() => _showModelBrowser = true);
      return;
    }
    setState(() {
      _loadingModels = true;
      _error = null;
    });
    final asked = '$_provider|${_baseUrl.text.trim()}';
    final List<CatalogModel> models;
    try {
      models = await widget.client.providerModels(
        name: widget.existing?.name,
        provider: _provider,
        baseUrl: _baseUrl.text.trim(),
        apiKey: _key.text.trim(),
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadingModels = false;
          _error = thrownText(e);
        });
      }
      return;
    }
    if (!mounted) return;
    setState(() => _loadingModels = false);
    // The provider moved on while this list was loading.
    if (asked != '$_provider|${_baseUrl.text.trim()}') return;
    if (models.isEmpty) {
      setState(() => _error =
          'The provider returned no models (this provider may not have a catalog).');
      return;
    }
    if (!kMobile || widget.embedded) {
      setState(() {
        _catalogModels = models;
        _showModelBrowser = true;
      });
      return;
    }
    final picked = await showModalBottomSheet<CatalogModel>(
      sheetAnimationStyle: sheetMotion,
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: AppColors.scrim,
      isScrollControlled: true,
      builder: (ctx) => AppSheetSurface(
          child: _ModelPickerSheet(
              models: models, current: _model.text.trim())),
    );
    if (picked != null) _applyPick(picked);
  }

  Widget _inlineModelBrowser() {
    final q = _modelSearch.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? _catalogModels!
        : _catalogModels!
            .where((m) =>
                m.id.toLowerCase().contains(q) ||
                (m.displayName?.toLowerCase().contains(q) ?? false))
            .toList();
    return Container(
      margin: EdgeInsets.only(top: S.s8),
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(
        color: AppColors.surface2,
        borderRadius: BorderRadius.circular(R.sm),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(S.of(10), S.s6, S.s8, S.s6),
            child: Row(
              children: [
                AppIcon('search', size: 14, color: AppColors.fg3),
                SizedBox(width: S.s8),
                Expanded(
                  child: TextField(
                    controller: _modelSearch,
                    autofocus: true,
                    style: sans(12, color: AppColors.fg1),
                    decoration: InputDecoration(
                      hintText: 'Search ${_catalogModels!.length} models…',
                      hintStyle: TS.meta(AppColors.fg3),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: S.s4),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                Text('${filtered.length}',
                    style: mono(11, color: AppColors.fg3)),
                SizedBox(width: S.s4),
                IconBtn('x',
                    size: 22,
                    iconSize: 12,
                    tooltip: 'Close catalog',
                    onTap: () => setState(() => _showModelBrowser = false)),
              ],
            ),
          ),
          Divider(height: 1, color: AppColors.border.withValues(alpha: 0.5)),
          Flexible(
            child: filtered.isEmpty
                ? Padding(
                    padding: EdgeInsets.symmetric(vertical: S.s20),
                    child: Center(
                      child: Text('No matching models', style: TS.meta()),
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.symmetric(vertical: S.s2),
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => Divider(
                        height: 1,
                        color: AppColors.border.withValues(alpha: 0.25)),
                    itemBuilder: (ctx, i) {
                      final m = filtered[i];
                      final isSelected = m.id == _model.text.trim();
                      return InkWell(
                        onTap: () {
                          _applyPick(m);
                          setState(() => _showModelBrowser = false);
                        },
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                              horizontal: S.s12, vertical: S.of(7)),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(m.id,
                                        style: mono(12,
                                            weight: isSelected
                                                ? W.label
                                                : FontWeight.normal,
                                            color: isSelected
                                                ? AppColors.accent
                                                : AppColors.fg1)),
                                    if (m.displayName != null &&
                                        m.displayName!.isNotEmpty &&
                                        m.displayName != m.id) ...[
                                      SizedBox(height: S.of(1)),
                                      Text(m.displayName!,
                                          style:
                                              sans(11, color: AppColors.fg3)),
                                    ],
                                  ],
                                ),
                              ),
                              if (m.contextWindow != null &&
                                  m.contextWindow! > 0)
                                Text(_fmtCtx(m.contextWindow!),
                                    style: mono(10, color: AppColors.fg3)),
                              if (isSelected) ...[
                                SizedBox(width: S.s8),
                                AppIcon('check',
                                    size: 14, color: AppColors.accent),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  void _dismiss({bool saved = false}) {
    if (saved) {
      widget.onSaved?.call();
      if (widget.onSaved != null) return;
    }
    if (widget.onClose != null) {
      widget.onClose!();
      return;
    }
    Navigator.pop(context, saved);
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    if (_model.text.trim().isEmpty) {
      setState(() {
        _error = 'Model is required.';
        _busy = false;
      });
      if (!kMobile) _modelFocus.requestFocus();
      return;
    }
    final submit = widget.onSubmit;
    if (submit != null) {
      final savedName = _isEdit
          ? widget.existing!.name
          : (_name.text.trim().isEmpty
              ? _model.text.trim()
              : _name.text.trim());
      final draft = InferenceProfile.fromJson({
        'name': savedName,
        'provider': _provider,
        'base_url': _needsBaseUrl(_provider) ? _baseUrl.text.trim() : '',
        'model': _model.text.trim(),
        'has_key':
            _key.text.trim().isNotEmpty || (widget.existing?.hasKey ?? false),
        'active': _active || (widget.existing?.active ?? false),
        'context_window': int.tryParse(_ctx.text.trim()) ?? 0,
        'compact_at_pct': int.tryParse(_compact.text.trim()) ?? 90,
        'reasoning_effort': _effortToSave,
        'stream': _stream,
        'supports_images': _images,
        'x_search': _isXai && _xSearch,
      });
      if (!kMobile) return _submitAndWait(submit, draft);
      submit(draft, _persist());
      if (widget.detail) {
        setState(() {
          _busy = false;
          _baseline = _snapshot();
        });
        return;
      }
      _dismiss();
      return;
    }
    try {
      await _persist();
      if (mounted) _dismiss(saved: true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = thrownText(e);
          _busy = false;
        });
      }
    }
  }

  /// Desktop: the form stays, and stays unsaved, until the service agrees.
  Future<void> _submitAndWait(
      void Function(InferenceProfile, Future<void>) submit,
      InferenceProfile draft) async {
    final sent = _snapshot();
    final saving = _persist();
    submit(draft, saving);
    try {
      await saving;
      if (!mounted) return;
      setState(() {
        _busy = false;
        _baseline = sent;
      });
      if (!widget.detail) _dismiss();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = "Couldn't save: ${thrownText(e)}";
      });
    }
  }

  Future<void> _persist() async {
    await widget.client.putProfile(
      name: _isEdit
          ? widget.existing!.name
          : (_name.text.trim().isEmpty ? null : _name.text.trim()),
      provider: _provider,
      baseUrl: _needsBaseUrl(_provider) ? _baseUrl.text.trim() : null,
      model: _model.text.trim(),
      apiKey: _key.text.trim().isEmpty ? null : _key.text.trim(),
      // Always send it: '' explicitly clears back to provider default (an
      // omitted field means "keep", so Default could never un-set an effort).
      reasoningEffort: _effortToSave,
      supportsImages: _images,
      contextWindow: int.tryParse(_ctx.text.trim()),
      compactAtPct: int.tryParse(_compact.text.trim()),
      stream: _stream,
      xSearch: _isXai ? _xSearch : null,
      setActive: _active,
    );
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    // include the current provider as a pill even if it's outside the standard list (e.g. chatgpt)
    final pills = [..._providers];
    if (!pills.any((p) => p.$1 == _provider)) {
      pills.insert(0, (_provider, _provider));
    }
    if (!kMobile && widget.embedded) return _deskDialogBuild(pills);
    final title = _isEdit ? 'Edit profile' : 'Add profile';
    final footer = kMobile
        ? Padding(
            padding: EdgeInsets.fromLTRB(S.s16, S.s8, S.s16,
                S.s12 + MediaQuery.of(context).padding.bottom),
            child: Btn('Save profile', busy: _busy,
                full: true,
                disabled: _busy || _model.text.trim().isEmpty,
                onTap: _save),
          )
        : Container(
            padding: EdgeInsets.fromLTRB(
                S.s16,
                S.s6,
                S.s16,
                widget.embedded
                    ? S.s8
                    : S.s8 + MediaQuery.of(context).padding.bottom),
            decoration: const BoxDecoration(),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Btn('Cancel',
                    variant: BtnVariant.ghost, small: true, onTap: _dismiss),
                SizedBox(width: S.s8),
                Btn('Save', busy: _busy,
                    small: true,
                    disabled: _busy || _model.text.trim().isEmpty,
                    onTap: _save),
              ],
            ),
          );
    if (kMobile && !widget.embedded) {
      final name = _isEdit
          ? widget.existing!.name
          : (_name.text.trim().isNotEmpty ? _name.text.trim() : 'New profile');
      return Material(
        color: AppColors.bg,
        child: Column(children: [
          Expanded(
            child: MkPage(
              title: name,
              onBack: _dismiss,
              bottomClearance: false,
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  sliver: SliverList(
                      delegate: SliverChildListDelegate(
                          _formChildren(pills, header: false))),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
                16, 8, 16, 12 + MediaQuery.paddingOf(context).bottom),
            child: MkPill((_isEdit ? 'Save changes' : 'Add profile'), busy: _busy,
                tone: MkPillTone.primary,
                expand: true,
                onTap: _busy || _model.text.trim().isEmpty ? null : _save),
          ),
        ]),
      );
    }
    final body = Column(children: [
      // No embedded header. When embedded, the HOST level owns the header
      // (inference_profiles.dart draws "Edit profile" / "Add profile"), so
      // drawing one here stacked a second back row under it — two rows, two
      // exits, same screen.
      if (!widget.embedded && !kMobile)
        SnAppBar(title: title, onBack: _dismiss),
      Expanded(child: _nativeForm(pills)),
      footer,
    ]);
    if (widget.embedded) return body;
    return Scaffold(
      body: SafeArea(bottom: false, child: body),
    );
  }

  Widget? _subscriptionSignIn() {
    if (_isChatgpt) {
      return _SubSignIn(
        key: const ValueKey('chatgpt'),
        client: widget.client,
        signedInLabel: 'Signed in to ChatGPT',
        blurb: 'ChatGPT uses your Plus / Pro / Team subscription — no API key.',
        buttonLabel: 'Sign in with ChatGPT',
        signedIn: (c) => c.chatgptSignedIn(),
        begin: (c) => c.chatgptLoginBegin(),
        signOut: (c) => c.chatgptLogout(),
      );
    }
    if (_isXai) {
      return _SubSignIn(
        key: const ValueKey('xai'),
        client: widget.client,
        signedInLabel: 'Signed in to xAI',
        blurb:
            'Grok uses your SuperGrok / X Premium subscription — no API key.',
        buttonLabel: 'Sign in with SuperGrok / X Premium',
        signedIn: (c) => c.xaiSignedIn(),
        begin: (c) => c.xaiLoginBegin(),
        signOut: (c) => c.xaiLogout(),
      );
    }
    if (_isClaudeCode || _isAntigravity || _isDevin) {
      return _CliAgentStatus(
          key: ValueKey(_provider), client: widget.client, provider: _provider);
    }
    return null;
  }

  Widget _deskDialogBuild(List<(String, String)> pills) {
    final modelName = _model.text.trim();
    final title = _isEdit
        ? widget.existing!.name
        : (_name.text.trim().isNotEmpty ? _name.text.trim() : 'New profile');
    final effortLabel =
        '${(_reasoning?['label'] as String?) ?? 'Reasoning'} effort';
    final compact = (int.tryParse(_compact.text.trim()) ?? 90).clamp(10, 100);
    final signIn = _subscriptionSignIn();
    Widget providerPicker() => SettingsPopup<String>(
          label: _providerLabel(_provider),
          leading: ProviderLogo(_provider, size: 12),
          items: pills,
          selected: _provider,
          onSelected: (val) => setState(() {
            _provider = val;
            _images = _defaultImages(val);
            _catalogModels = null;
            _showModelBrowser = false;
            _modelSearch.clear();
            _scheduleReasoning();
          }),
        );
    final hosted = !widget.inSplit && SettingsChromeScope.of(context);
    final connection = <Widget>[
      if (signIn != null)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: AppColors.bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.border),
          ),
          child: signIn,
        )
      else
        SettingsRow(
          label: 'API key',
          trailing: SettingsField(
            controller: _key,
            width: 240,
            mono: true,
            obscure: !_showKey,
            hint: _isEdit && widget.existing!.hasKey ? 'Saved' : 'sk-…',
            onChanged: (_) => setState(() {}),
            suffix: TapDetector(
              onTap: () => setState(() => _showKey = !_showKey),
              child: Text(_showKey ? 'Hide' : 'Show',
                  style: sans(12, color: AppColors.fg3)),
            ),
          ),
        ),
      if (_needsBaseUrl(_provider))
        SettingsRow(
          label: 'Base URL',
          trailing: SettingsField(
              controller: _baseUrl,
              width: 240,
              mono: true,
              onChanged: (_) => setState(() {}),
              hint: 'https://api.example.com/v1'),
        ),
    ];
    final sections = <Widget>[
      SettingsGroup(
        header: 'Model',
        footer: _modelHint,
        children: [
          if (!_isEdit)
            SettingsRow(
              label: 'Name',
              trailing: SettingsField(
                  controller: _name,
                  width: 240,
                  hint: 'Defaults to the provider',
                  onChanged: (_) => setState(() {})),
            ),
          SettingsRow(
            label: 'Provider',
            trailing: _isEdit
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    ProviderLogo(_provider, size: 12),
                    SizedBox(width: S.s6),
                    Text(_providerLabel(_provider),
                        style: sans(13, color: AppColors.fg3)),
                  ])
                : providerPicker(),
          ),
          SettingsRow(
            label: 'Model',
            trailing: SettingsField(
              controller: _model,
              focusNode: _modelFocus,
              width: 240,
              mono: true,
              onChanged: (_) {
                setState(() => _error = null);
                _scheduleReasoning();
              },
              hint: _isChatgpt
                  ? 'gpt-5.1-codex'
                  : _isClaudeCode
                      ? 'sonnet'
                      : _isAntigravity
                          ? 'gemini-3.8-flash-high'
                          : _isDevin
                              ? 'swe-2'
                              : 'claude-sonnet-4.5',
              suffix: _loadingModels
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: Center(child: Spinner(size: 12)))
                  : TapDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _busy ? null : _browseModels,
                      child: Padding(
                        padding: EdgeInsets.only(left: S.s2),
                        child: AppIcon(
                          _showModelBrowser ? 'x' : 'chevrons-up-down',
                          size: 13,
                          color: AppColors.fg3,
                        ),
                      ),
                    ),
            ),
          ),
          if (_showModelBrowser && _catalogModels != null)
            Padding(
              padding: EdgeInsets.fromLTRB(S.s12, 0, S.s12, S.s12),
              child: _inlineModelBrowser(),
            ),
          SettingsRow(
            label: effortLabel,
            trailing: _effortAdjustable
                ? SettingsPopup<String>(
                    label: _effortItems
                            .where((i) => i.$1 == _effort)
                            .firstOrNull
                            ?.$2 ??
                        'Default',
                    items: _effortItems,
                    selected: _effort,
                    onSelected: (v) => setState(() => _effort = v),
                  )
                : Text(
                    _reasoning?['control'] == 'model'
                        ? 'Set by the model'
                        : 'Not adjustable',
                    style: sans(13, color: AppColors.fg3)),
          ),
          if (_effortError != null && _reasoning == null)
            SettingsFailed("Couldn't check effort levels",
                error: _effortError, onRetry: _loadReasoning),
        ],
      ),
      SettingsGroup(header: 'Context', children: [
        SettingsRow(
          label: 'Context window',
          sub: 'Tokens. Blank keeps the default.',
          trailing: SettingsField(
              controller: _ctx,
              width: 240,
              mono: true,
              number: true,
              hint: '200000'),
        ),
        SettingsRow(
          label: 'Compact at',
          sub: 'History is summarised when the window is this full.',
          trailing: SizedBox(
            width: 240,
            child: Row(children: [
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: AppColors.accent,
                    inactiveTrackColor: AppColors.surface3,
                    thumbColor: AppColors.fg1,
                    overlayShape: SliderComponentShape.noOverlay,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                  ),
                  child: Slider(
                    value: compact.toDouble(),
                    min: 10,
                    max: 100,
                    divisions: 18,
                    onChanged: (v) =>
                        setState(() => _compact.text = '${v.round()}'),
                  ),
                ),
              ),
              SizedBox(
                width: 40,
                child: Text('$compact%',
                    textAlign: TextAlign.right,
                    style: mono(12, color: AppColors.fg2)),
              ),
            ]),
          ),
        ),
        if (_usesOpenAiAdapter(_provider))
          SettingsRow(
            label: 'Stream responses',
            sub: 'For models that return nothing otherwise.',
            trailing: SettingsSwitch(
                value: _stream, onChanged: (v) => setState(() => _stream = v)),
          ),
      ]),
      SettingsGroup(
        header: 'Connection',
        footer:
            signIn == null ? 'Keys stay on the machine running snippet.' : null,
        children: connection,
      ),
      SettingsGroup(header: 'Options', children: [
        SettingsRow(
          label: 'Supports images',
          sub: 'Send screenshots and diagrams to this model.',
          trailing: SettingsSwitch(
              value: _images, onChanged: (v) => setState(() => _images = v)),
        ),
        if (_isXai)
          SettingsRow(
            label: 'X search',
            sub: 'Let Grok search X with xAI’s server-side tool.',
            trailing: SettingsSwitch(
                value: _xSearch,
                onChanged: (v) => setState(() => _xSearch = v)),
          ),
        SettingsRow(
          label: 'Use for new sessions',
          sub: 'Make this the active profile.',
          trailing: SettingsSwitch(
              value: _active, onChanged: (v) => setState(() => _active = v)),
        ),
      ]),
      if (_isEdit && widget.onDelete != null)
        SettingsGroup(children: [
          SettingsRow(
              label: 'Delete profile', danger: true, onTap: widget.onDelete),
        ]),
      if (_error != null)
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s12),
          child: ErrorText(_error!, style: sans(12, color: AppColors.fault)),
        ),
    ];
    if (hosted) {
      return SettingsNestedPage(
        parent: 'Inference profiles',
        title: title,
        onBack: _dismiss,
        identity: _isEdit
            ? SettingsIdentityStrip(
                leading: ProviderLogo(_provider, size: 16),
                title: title,
                badge: _active
                    ? Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.diffAddBg,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text('Active',
                            style: sans(11,
                                weight: FontWeight.w500,
                                color: AppColors.diffAddFg)),
                      )
                    : null,
                subtitle: [
                  _providerLabel(_provider),
                  if (modelName.isNotEmpty) modelName,
                ].join(' · '),
                trailing: !_active
                    ? Btn('Set active',
                        small: true,
                        variant: BtnVariant.secondary,
                        onTap: () => setState(() => _active = true))
                    : null,
              )
            : null,
        footerLeft: _isEdit
            ? null
            : Text('Used for new sessions if set active',
                style: sans(11.5, color: AppColors.fg3)),
        // An untouched profile has nothing to save or cancel.
        footerRight: _isEdit && !dirty && !_busy
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: [
                Btn('Cancel',
                    small: true, variant: BtnVariant.ghost, onTap: _dismiss),
                const SizedBox(width: 8),
                Btn((_isEdit ? 'Save changes' : 'Add profile'),
                    busy: _busy, small: true, disabled: _busy, onTap: _save),
              ]),
        children: [if (widget.notice case final note?) note, ...sections],
      );
    }
    return SettingsColumn(children: [
      SettingsHeader(
        back: widget.inSplit ? null : SettingsBack('Profiles', onTap: _dismiss),
        title: title,
        subtitle: [
          _providerLabel(_provider),
          if (modelName.isNotEmpty) modelName,
          if (_active) 'used for new sessions',
        ].join(' · '),
        actions: [
          Btn((_isEdit ? 'Save' : 'Add profile'), busy: _busy,
              small: true, disabled: _busy, onTap: _save),
        ],
      ),
      SizedBox(height: S.s8),
      ...sections,
    ]);
  }

  Widget _nativeForm(List<(String, String)> pills) {
    final children = _formChildren(pills);
    return LayoutBuilder(
      builder: (context, constraints) {
        final baseH = kMobile ? 16.0 : (widget.embedded ? 24.0 : 20.0);
        final extra = kMobile
            ? 0.0
            : ((constraints.maxWidth - 768) / 2).clamp(0.0, double.infinity);
        return ListView(
          padding: EdgeInsets.fromLTRB(
              baseH + extra, kMobile ? S.s4 : S.s8, baseH + extra, S.s24),
          children: children,
        );
      },
    );
  }

  List<Widget> _formChildren(List<(String, String)> pills,
      {bool header = true}) {
    final modelName = _model.text.trim();
    final title = _isEdit
        ? widget.existing!.name
        : (_name.text.trim().isNotEmpty ? _name.text.trim() : 'New profile');
    final effortLabel =
        '${(_reasoning?['label'] as String?) ?? 'Reasoning'} effort';
    final compact = (int.tryParse(_compact.text.trim()) ?? 90).clamp(10, 100);
    Widget providerPicker() => SettingsPopup<String>(
          label: _providerLabel(_provider),
          leading: ProviderLogo(_provider, size: kMobile ? 14 : 12),
          items: pills,
          selected: _provider,
          onSelected: (val) => setState(() {
            _provider = val;
            _images = _defaultImages(val);
            _catalogModels = null;
            _showModelBrowser = false;
            _modelSearch.clear();
            _scheduleReasoning();
          }),
        );
    final headerView = kMobile
        ? Padding(
            padding: EdgeInsets.fromLTRB(S.s4, S.of(10), S.s4, S.of(10)),
            child: Text(title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: sans(kMobile ? 22 : 18,
                    weight: FontWeight.w500,
                    height: 1.15,
                    spacing: -0.4,
                    color: AppColors.fg1)),
          )
        : Padding(
            padding: EdgeInsets.only(bottom: S.of(22)),
            child: Row(children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.surface1,
                  borderRadius: BorderRadius.circular(R.lg),
                ),
                child: Center(child: ProviderLogo(_provider, size: 20)),
              ),
              SizedBox(width: S.of(14)),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(17,
                              weight: FontWeight.w500, color: AppColors.fg1)),
                      SizedBox(height: S.s2),
                      Text(
                          [
                            _providerLabel(_provider),
                            if (modelName.isNotEmpty) modelName,
                            if (_active) 'used for new sessions',
                          ].join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: sans(13, color: AppColors.fg3)),
                    ]),
              ),
              if (_isEdit && widget.onDelete != null)
                SettingsPill('Delete', danger: true, onTap: widget.onDelete),
            ]),
          );
    final signIn = _subscriptionSignIn();
    final connection = <Widget>[
      if (signIn != null)
        Padding(padding: EdgeInsets.all(S.s12), child: signIn)
      else
        SettingsRow(
          label: 'API key',
          trailing: SettingsField(
            controller: _key,
            width: 220,
            mono: true,
            obscure: !_showKey,
            hint: _isEdit && widget.existing!.hasKey ? 'Saved' : 'sk-…',
            suffix: TapDetector(
              onTap: () => setState(() => _showKey = !_showKey),
              child: Text(_showKey ? 'Hide' : 'Show',
                  style: sans(12, color: AppColors.fg3)),
            ),
          ),
        ),
      if (_needsBaseUrl(_provider))
        SettingsRow(
          label: 'Base URL',
          trailing: SettingsField(
              controller: _baseUrl,
              width: 220,
              mono: true,
              hint: 'https://api.example.com/v1'),
        ),
    ];
    return [
      if (header) headerView,
      SettingsGroup(header: 'Model', children: [
        if (!_isEdit)
          SettingsRow(
            label: 'Name',
            trailing: SettingsField(
                controller: _name,
                width: 220,
                hint: 'Defaults to the provider',
                onChanged: (_) => setState(() {})),
          ),
        SettingsRow(
          label: 'Provider',
          trailing: _isEdit
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  ProviderLogo(_provider, size: 12),
                  SizedBox(width: S.s6),
                  Text(_providerLabel(_provider),
                      style: sans(kMobile ? 15 : 13, color: AppColors.fg3)),
                ])
              : providerPicker(),
        ),
        SettingsRow(
          label: 'Model',
          trailing: SettingsField(
            controller: _model,
            width: kMobile ? 210 : 240,
            mono: !kMobile,
            onChanged: (_) {
              setState(() {});
              _scheduleReasoning();
            },
            hint: _isChatgpt
                ? 'gpt-5.1-codex'
                : _isClaudeCode
                    ? 'sonnet'
                    : _isAntigravity
                        ? 'gemini-3.8-flash-high'
                        : _isDevin
                            ? 'swe-2'
                            : 'claude-sonnet-4.5',
            suffix: _loadingModels
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: Center(child: Spinner(size: 12)))
                : TapDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _busy ? null : _browseModels,
                    child: Padding(
                      padding: EdgeInsets.only(left: S.s2),
                      child: AppIcon(
                        _showModelBrowser ? 'x' : 'chevrons-up-down',
                        size: kMobile ? 14 : 13,
                        color: AppColors.fg3,
                      ),
                    ),
                  ),
          ),
        ),
        if (_showModelBrowser && _catalogModels != null)
          Padding(
            padding: EdgeInsets.fromLTRB(S.s12, 0, S.s12, S.s12),
            child: _inlineModelBrowser(),
          ),
        SettingsRow(
          label: effortLabel,
          trailing: _effortAdjustable
              ? SettingsPopup<String>(
                  label: _effortItems
                          .where((i) => i.$1 == _effort)
                          .firstOrNull
                          ?.$2 ??
                      'Default',
                  items: _effortItems,
                  selected: _effort,
                  onSelected: (v) => setState(() => _effort = v),
                )
              : Text(
                  _reasoning?['control'] == 'model'
                      ? 'Set by the model'
                      : 'Not adjustable',
                  style: sans(kMobile ? 15 : 13, color: AppColors.fg3)),
        ),
        if (_effortError != null && _reasoning == null)
          SettingsFailed("Couldn't check effort levels",
              error: _effortError, onRetry: _loadReasoning),
      ]),
      if (_modelHint != null)
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.of(18)),
          child: Text(_modelHint!,
              style: sans(12, height: 1.4, color: AppColors.fg3)),
        ),
      SettingsGroup(header: 'Context', children: [
        SettingsRow(
          label: 'Context window',
          sub: 'Tokens. Blank keeps the default.',
          trailing: SettingsField(
              controller: _ctx,
              width: 150,
              mono: true,
              number: true,
              hint: '200000'),
        ),
        SettingsRow(
          label: 'Compact at',
          sub: 'History is summarised when the window is this full.',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: kMobile ? 110 : 160,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: AppColors.accent,
                  inactiveTrackColor: AppColors.surface3,
                  thumbColor: AppColors.fg1,
                  overlayShape: SliderComponentShape.noOverlay,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 7),
                ),
                child: Slider(
                  value: compact.toDouble(),
                  min: 10,
                  max: 100,
                  divisions: 18,
                  onChanged: (v) =>
                      setState(() => _compact.text = '${v.round()}'),
                ),
              ),
            ),
            SizedBox(
              width: 40,
              child: Text('$compact%',
                  textAlign: TextAlign.right,
                  style: sans(kMobile ? 15 : 13, color: AppColors.fg2)),
            ),
          ]),
        ),
        if (_usesOpenAiAdapter(_provider))
          SettingsRow(
            label: 'Stream responses',
            sub: 'For models that return nothing otherwise.',
            trailing: SettingsSwitch(
                value: _stream, onChanged: (v) => setState(() => _stream = v)),
          ),
      ]),
      SettingsGroup(
        header: 'Connection',
        footer: 'Keys stay on the machine running snippet.',
        children: connection,
      ),
      SettingsGroup(header: 'Options', children: [
        SettingsRow(
          label: 'Supports images',
          sub: 'Send screenshots and diagrams to this model.',
          trailing: SettingsSwitch(
              value: _images, onChanged: (v) => setState(() => _images = v)),
        ),
        if (_isXai)
          SettingsRow(
            label: 'X search',
            sub: 'Let Grok search X with xAI’s server-side tool.',
            trailing: SettingsSwitch(
                value: _xSearch,
                onChanged: (v) => setState(() => _xSearch = v)),
          ),
        SettingsRow(
          label: 'Use for new sessions',
          sub: 'Make this the active profile.',
          trailing: SettingsSwitch(
              value: _active, onChanged: (v) => setState(() => _active = v)),
        ),
      ]),
      if (_isEdit && widget.onDelete != null && kMobile)
        SettingsGroup(children: [
          SettingsRow(
              label: 'Delete profile', danger: true, onTap: widget.onDelete),
        ]),
      if (_error != null)
        Padding(
          padding: EdgeInsets.fromLTRB(S.s4, 0, S.s4, S.s12),
          child: ErrorText(_error!, style: sans(12, color: AppColors.fault)),
        ),
    ];
  }
}

/// Searchable list over the provider's live model catalog. Rows show the raw
/// model ID (that's what gets sent) with capability metadata as the subtitle.
class _ModelPickerSheet extends StatefulWidget {
  final List<CatalogModel> models;
  final String current;
  const _ModelPickerSheet({required this.models, required this.current});
  @override
  State<_ModelPickerSheet> createState() => _ModelPickerSheetState();
}

class _ModelPickerSheetState extends State<_ModelPickerSheet> {
  final _query = TextEditingController();
  final _current = GlobalKey();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    // AppField has no onChanged — rebuild the filtered list as the user types.
    _query.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// The list is lazy, so page down until the current row is built.
  void _reveal() {
    if (!mounted || !widget.models.any((m) => m.id == widget.current)) return;
    final row = _current.currentContext;
    if (row != null) {
      Scrollable.ensureVisible(row, alignment: 0.5);
    } else if (_scroll.hasClients &&
        _scroll.offset < _scroll.position.maxScrollExtent) {
      _scroll.jumpTo(math.min(_scroll.position.maxScrollExtent,
          _scroll.offset + _scroll.position.viewportDimension));
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context); // Rebuild on theme change
    final q = _query.text.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.models
        : widget.models
            .where((m) =>
                m.id.toLowerCase().contains(q) ||
                (m.displayName?.toLowerCase().contains(q) ?? false))
            .toList();
    return SafeArea(
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: (MediaQuery.of(context).size.height -
                      MediaQuery.of(context).viewInsets.bottom) *
                  0.75),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Header: title, count, close. The old sheet had no title at all --
            // just a grab handle and a labelled field, so nothing named the
            // surface or offered a visible way out.
            Padding(
              padding: EdgeInsets.fromLTRB(M.gutter, S.s4, M.gutter, S.s12),
              child: Row(children: [
                AppIcon('cpu', size: 16, color: AppColors.fg2),
                SizedBox(width: S.of(9)),
                Text('Model', style: TS.sectionTitle()),
                SizedBox(width: S.s8),
                Container(
                  padding:
                      EdgeInsets.symmetric(horizontal: S.s6, vertical: S.s2),
                  decoration: BoxDecoration(
                    color: AppColors.surface3,
                    borderRadius: BorderRadius.circular(R.pill),
                  ),
                  child: Text('${widget.models.length}',
                      style: mono(10, color: AppColors.fg3)),
                ),
              ]),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(S.s16, 0, S.s16, S.s8),
              child: AppField(
                controller: _query,
                mono: true,
                hint: 'Search models…',
              ),
            ),
            Flexible(
              child: filtered.isEmpty
                  // An empty filter result used to render as a blank sheet --
                  // indistinguishable from "still loading".
                  ? Padding(
                      padding:
                          EdgeInsets.fromLTRB(S.s16, S.of(28), S.s16, S.s32),
                      child: Column(children: [
                        AppIcon('search', size: 18, color: AppColors.fg3),
                        SizedBox(height: S.of(9)),
                        Text('No model matches “${_query.text.trim()}”',
                            textAlign: TextAlign.center, style: TS.meta()),
                        SizedBox(height: S.s8),
                        Btn('Clear', small: true, onTap: _query.clear),
                      ]),
                    )
                  : ListView.builder(
                      controller: _scroll,
                      shrinkWrap: true,
                      padding: EdgeInsets.fromLTRB(S.s8, 0, S.s8, S.s8),
                      itemCount: filtered.length,
                      itemBuilder: (ctx, i) => _modelRow(ctx, filtered[i]),
                    ),
            ),
          ]),
        ),
      ),
    );
  }

  /// One model row: the ID is what actually gets sent, so it leads; everything
  /// else is supporting detail on the second line.
  Widget _modelRow(BuildContext ctx, CatalogModel m) {
    final meta = <String>[
      if (m.efforts != null)
        m.efforts!.isEmpty
            ? 'no effort control'
            : 'effort: ${m.efforts!.join('/')}'
      else if (m.reasoning != null)
        m.reasoning! ? 'reasoning' : 'no reasoning',
      if ((m.contextWindow ?? 0) > 0)
        InferenceProfileEditorState._fmtCtx(m.contextWindow!),
    ];
    final subtitle = [
      if (m.displayName != null) m.displayName!,
      ...meta,
    ].join(' · ');

    final selected = m.id == widget.current;
    return Semantics(
      key: selected ? _current : null,
      selected: selected ? true : null,
      child: Padding(
      padding: EdgeInsets.only(bottom: S.s2),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(R.sm),
        child: InkWell(
          borderRadius: BorderRadius.circular(R.sm),
          hoverColor: AppColors.surface2,
          onTap: () => Navigator.pop(ctx, m),
          child: Padding(
            padding:
                EdgeInsets.symmetric(horizontal: S.s12, vertical: S.of(10)),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(m.id, style: mono(13, color: AppColors.fg1)),
                      if (subtitle.isNotEmpty) ...[
                        SizedBox(height: S.of(3)),
                        Text(subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TS.caption()),
                      ],
                    ]),
              ),
              SizedBox(width: S.s8),
              SizedBox(
                  width: 18,
                  child: selected
                      ? AppIcon('check', size: 18, color: AppColors.fg1)
                      : null),
            ]),
          ),
        ),
      ),
      ),
    );
  }
}

/// Subscription sign-in (ChatGPT / xAI) via the daemon's device-code flow:
/// shows the code + verification URL, then polls until the token is stored.
class _CliAgentStatus extends StatefulWidget {
  final DaemonClient client;
  final String provider;
  const _CliAgentStatus(
      {super.key, required this.client, required this.provider});
  @override
  State<_CliAgentStatus> createState() => _CliAgentStatusState();
}

class _CliAgentStatusState extends State<_CliAgentStatus> {
  Map<String, dynamic>? _status;
  String? _err;
  bool _loading = true;

  bool get _claude => widget.provider == 'claude-code';
  bool get _devin => widget.provider == 'devin';
  String get _label => _claude
      ? 'Claude Code'
      : _devin
          ? 'Devin'
          : 'Antigravity';
  String get _command => _claude
      ? 'claude'
      : _devin
          ? 'devin'
          : 'agy';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      final s = await widget.client.cliAgentStatus(widget.provider);
      if (mounted) {
        setState(() {
          _status = s;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _err = thrownText(e);
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final blurb = Text(
        'Runs the $_label CLI installed on the machine running snippet, signed in the way it already is — no API key. Snippet supplies the prompt, its tools and approvals.',
        style: sans(12, height: 1.4, color: AppColors.fg3));
    final recheck = TapDetector(
        onTap: _loading ? null : _refresh,
        child: BusyLabel('Recheck', busy: _loading, style: TS.meta()));
    final s = _status;
    final installed = s?['installed'] == true;
    final signedIn = s?['signed_in'] == true;
    Widget state;
    if (s == null) {
      state = Row(children: [
        Expanded(
            child: Text(_err == null ? 'Checking this machine…' : shownError(_err!),
                style: sans(12,
                    color: _err == null ? AppColors.fg3 : AppColors.fault))),
        recheck,
      ]);
    } else {
      final version = s['version'] as String?;
      final account = s['account'] as String?;
      final (icon, color, title, hint) = !installed
          ? (
              'alert-triangle',
              AppColors.danger,
              '$_label isn\'t installed',
              'Install the $_label CLI (`$_command`) on the machine running snippet, then recheck.'
            )
          : !signedIn
              ? (
                  'alert-triangle',
                  AppColors.busy,
                  '$_label isn\'t signed in',
                  _devin
                      ? 'Add a Devin account under Accounts, or run devin auth login on the machine running Snippet (over SSH add --force-manual-token-flow).'
                      : 'Run `$_command` once on that machine and sign in, then recheck.'
                )
              : (
                  'check',
                  AppColors.ok,
                  '$_label ${version ?? ''} · signed in${account == null ? '' : ' ($account)'}',
                  s['path'] as String? ?? ''
                );
      state = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          AppIcon(icon, size: 16, color: color),
          SizedBox(width: S.s8),
          Expanded(
              child: Text(title.trim(),
                  style: sans(13, color: AppColors.fg2),
                  overflow: TextOverflow.ellipsis)),
          recheck,
        ]),
        if (hint.isNotEmpty) ...[
          SizedBox(height: S.s4),
          Padding(
              padding: EdgeInsets.only(left: S.s24),
              child: Text(hint,
                  style: installed && signedIn
                      ? mono(11, color: AppColors.fg3)
                      : sans(12, height: 1.4, color: AppColors.fg3))),
        ],
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      state,
      SizedBox(height: S.of(10)),
      blurb,
    ]);
  }
}

class _SubSignIn extends StatefulWidget {
  final DaemonClient client;
  final String signedInLabel;
  final String blurb;
  final String buttonLabel;
  final Future<bool> Function(DaemonClient) signedIn;
  final Future<({String userCode, String verificationUri})> Function(
      DaemonClient) begin;
  final Future<void> Function(DaemonClient) signOut;
  const _SubSignIn({
    super.key,
    required this.client,
    required this.signedInLabel,
    required this.blurb,
    required this.buttonLabel,
    required this.signedIn,
    required this.begin,
    required this.signOut,
  });
  @override
  State<_SubSignIn> createState() => _SubSignInState();
}

class _SubSignInState extends State<_SubSignIn> {
  bool _loading = true;
  bool _signedIn = false;
  String? _code;
  String? _url;
  Timer? _poll;
  String? _err;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final on = await widget.signedIn(widget.client);
      if (mounted) {
        setState(() {
          _signedIn = on;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _err = thrownText(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _begin() async {
    setState(() {
      _err = null;
      _loading = true;
    });
    try {
      final d = await widget.begin(widget.client);
      if (!mounted) return;
      setState(() {
        _code = d.userCode;
        _url = d.verificationUri;
        _loading = false;
      });
      _poll?.cancel();
      _poll = Timer.periodic(const Duration(seconds: 3), (_) async {
        try {
          if (await widget.signedIn(widget.client)) {
            _poll?.cancel();
            if (mounted) {
              setState(() {
                _signedIn = true;
                _code = null;
                _url = null;
              });
            }
          }
        } catch (_) {}
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _err = thrownText(e);
          _loading = false;
        });
      }
    }
  }

  Future<void> _signOut() async {
    try {
      await widget.signOut(widget.client);
      if (mounted) {
        setState(() {
          _signedIn = false;
          _err = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      if (kMobile) {
        toast(context, "Couldn't sign out: ${thrownText(e)}", danger: true);
      } else {
        setState(() => _err = "Couldn't sign out. ${thrownText(e)}");
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    Theme.of(context);
    if (_loading && _code == null) {
      return SizedBox(height: S.s20);
    }
    if (_signedIn) {
      final row = Row(children: [
        AppIcon('check', size: 16, color: AppColors.ok),
        SizedBox(width: S.s8),
        Text(widget.signedInLabel, style: sans(13, color: AppColors.fg2)),
        const Spacer(),
        TapDetector(
            onTap: _signOut,
            child: Text(_err == null ? 'Sign out' : 'Retry sign out',
                style: TS.meta())),
      ]);
      final err = _err;
      if (err == null) return row;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row,
        SizedBox(height: S.s8),
        ErrorText(err, style: sans(13, color: AppColors.fault)),
      ]);
    }
    if (_code != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Open this URL and enter the code:',
            style: sans(12, height: 1.4, color: AppColors.fg2)),
        SizedBox(height: S.s8),
        SelectableText(_url ?? '', style: mono(12, color: AppColors.accent)),
        SizedBox(height: S.s8),
        Row(children: [
          Text(_code!, style: mono(18, weight: W.label, color: AppColors.fg1)),
          SizedBox(width: S.of(10)),
          TapDetector(
            onTap: () => Clipboard.setData(ClipboardData(text: _code!)),
            child: Text('copy', style: TS.meta()),
          ),
        ]),
        SizedBox(height: S.s8),
        Text('Waiting for approval…', style: TS.meta()),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(widget.blurb, style: sans(12, height: 1.4, color: AppColors.fg3)),
      SizedBox(height: S.of(10)),
      Btn(widget.buttonLabel, icon: 'key', small: true, onTap: _begin),
      if (_err != null) ...[
        SizedBox(height: S.s8),
        ErrorText(_err!, style: sans(12, color: AppColors.fault))
      ],
    ]);
  }
}
