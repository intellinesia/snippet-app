import 'package:flutter/material.dart';
import '../api.dart';
import '../settings_form.dart';
import '../theme.dart';
import '../vault_rules.dart';
import '../widgets.dart';

/// Consent covers one provider, one agent and one fixed repository operation.
class VaultLiveSettings extends StatefulWidget {
  const VaultLiveSettings({
    super.key,
    required this.client,
    required this.doc,
    required this.locked,
    this.paused = false,
    required this.onSave,
    required this.onApiKeys,
  });
  final DaemonClient client;
  final VaultRuleDocument doc;
  final bool locked, paused;
  final Future<void> Function(VaultLiveScope?, bool) onSave;
  final VoidCallback onApiKeys;

  @override
  State<VaultLiveSettings> createState() => _VaultLiveSettingsState();
}

class _VaultLiveSettingsState extends State<VaultLiveSettings> {
  late final TextEditingController _repo;
  String? _provider, _agent;
  Map<String, String>? _agents;
  bool _consent = false, _agentError = false;

  @override
  void initState() {
    super.initState();
    final scope = widget.doc.live;
    _repo = TextEditingController(text: scope?.repository)
      ..addListener(_repoChanged);
    _agent = scope?.agent;
    _provider = widget.doc.liveProviders.contains(scope?.provider)
        ? scope?.provider
        : widget.doc.liveProviders.length == 1
            ? widget.doc.liveProviders.first
            : null;
    _loadAgents();
  }

  void _repoChanged() => setState(() => _consent = false);

  Future<void> _loadAgents() async {
    setState(() {
      _agents = null;
      _agentError = false;
    });
    try {
      final agents = await widget.client.coordinationAgents();
      if (!mounted) return;
      final map = <String, String>{
        for (final a in agents)
          if (a.kind == 'worker' &&
              a.available &&
              RegExp(r'^[a-z0-9_-]{1,64}$').hasMatch(a.id))
            a.id: a.humanShortName,
      };
      setState(() {
        _agents = map;
        if (!map.containsKey(_agent)) _agent = null;
      });
    } catch (_) {
      if (mounted) setState(() => _agentError = true);
    }
  }

  @override
  void dispose() {
    _repo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.doc, agents = _agents;
    final existing = d.live;
    final secure = widget.client.canWriteClassifierKeys &&
        widget.client.token.trim().isNotEmpty;
    final enabled = secure && !widget.locked;
    final repo = _repo.text.trim();
    final validRepo = RegExp(
          r'^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]{1,100}$',
        ).hasMatch(repo) &&
        !repo.split('/').first.endsWith('-') &&
        !{'.', '..'}.contains(repo.split('/').last);
    final configured = _provider != null && d.liveProviders.contains(_provider);
    final complete = enabled &&
        d.rules.isNotEmpty &&
        agents?.containsKey(_agent) == true &&
        configured &&
        validRepo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.paused)
          const SettingsNote(
              'Vault live approvals are paused for all secrets. Changing a per-secret rule will not resume them.'),
        const SettingsNote(
          'In a native interactive work session, this agent can check whether one GitHub repository is private or archived without asking. Risky or uncertain requests still need your review. CLI sessions, unattended runs and other operations are not covered.',
        ),
        SizedBox(height: S.s12),
        if (existing != null)
          SettingsRow(
            label: widget.paused ? 'Saved scope' : 'Currently enabled',
            sub:
                '${agents?[existing.agent] ?? existing.agent} · ${existing.repository} · ${liveVaultProviders[existing.provider]}',
          ),
        if (existing != null &&
            agents != null &&
            !agents.containsKey(existing.agent))
          const SettingsNote(
              'This worker is no longer active. Turn off this scope or select an active worker.'),
        if (existing != null && !d.liveProviders.contains(existing.provider))
          const SettingsNote(
              'This classifier key is unavailable. Requests need manual review.'),
        if (!secure)
          const SettingsNote(
            'Use a paired HTTPS or local connection to change live approvals.',
          ),
        if (d.rules.isEmpty)
          const SettingsNote('Add a rule before turning on live approvals.'),
        if (d.liveProviders.isEmpty)
          const SettingsNote(
            'Add a classifier key in Accounts to turn on live approvals.',
          ),
        SettingsGroup(
          children: [
            SettingsPickerRow<String>(
              label: 'Classifier',
              value: liveVaultProviders[_provider] ?? 'Choose a provider',
              items: d.liveProviders
                  .map((p) => (p, liveVaultProviders[p]!))
                  .toList(),
              selected: _provider,
              enabled: enabled && d.liveProviders.isNotEmpty,
              onSelected: (p) => setState(() {
                _provider = p;
                _consent = false;
              }),
            ),
            SettingsRow(
              label: 'API keys',
              chevron: true,
              onTap: widget.locked ? null : widget.onApiKeys,
            ),
            if (_agentError)
              SettingsRow(
                label: 'Couldn’t load agents',
                trailing: Btn('Retry', small: true, onTap: _loadAgents),
              )
            else
              SettingsPickerRow<String>(
                label: 'Agent',
                detail: _agent == 'snippet'
                    ? 'Includes ordinary Snippet work sessions without a named agent.'
                    : null,
                value: agents?[_agent] ??
                    (agents == null
                        ? 'Loading…'
                        : agents.isEmpty
                            ? 'No active worker agents'
                            : 'Choose an agent'),
                selected: _agent,
                enabled: enabled && agents != null && agents.isNotEmpty,
                items: [
                  for (final a in (agents ?? const <String, String>{}).entries)
                    (a.key, '${a.value} (${a.key})'),
                ],
                onSelected: (a) => setState(() {
                  _agent = a;
                  _consent = false;
                }),
              ),
          ],
        ),
        SizedBox(height: S.s12),
        AppField(
          label: 'GitHub repository',
          hint: 'owner/repository',
          controller: _repo,
          helper: 'Use the exact owner and repository, not a URL or wildcard.',
          enabled: enabled,
        ),
        SizedBox(height: S.s12),
        SettingsRow(
          label:
              'Share context with ${liveVaultProviders[_provider] ?? 'the classifier'}',
          sub:
              'For each eligible request, share your rules, the requested operation, the session role and whether its agent and repository match. We don’t add chat, shell commands, names or the secret value. Keep private details out of your rules.',
          trailing: SettingsSwitch(
            value: _consent,
            onChanged: complete ? (v) => setState(() => _consent = v) : null,
          ),
        ),
        SizedBox(height: S.s8),
        Wrap(
          spacing: S.s8,
          runSpacing: S.s8,
          alignment: WrapAlignment.end,
          children: [
            if (existing != null)
              Btn(
                'Turn off',
                small: true,
                variant: BtnVariant.surface,
                disabled: !enabled,
                onTap: () => widget.onSave(null, false),
              ),
            Btn(
              existing == null
                  ? 'Enable live approvals'
                  : 'Update live approvals',
              small: true,
              disabled: !complete || !_consent,
              onTap: () {
                if (complete && _consent) {
                  widget.onSave(
                    VaultLiveScope(_provider!, _agent!, repo),
                    true,
                  );
                }
              },
            ),
          ],
        ),
      ],
    );
  }
}
