/// Fixed samples used only by the preview endpoint.
const vaultRuleIntents = <String, String>{
  'read_status': 'Read staging deployment status.',
  'deploy_staging': 'Deploy the service to staging.',
  'publish_release': 'Publish a production release.',
};
const vaultRuleProviders = <String, String>{
  'local': 'Local match',
  'jev': 'JEV',
  'google': 'Google',
};

const liveVaultProviders = {'jev': 'Jev', 'google': 'Gemini'};

class VaultLiveControl {
  const VaultLiveControl(this.enabled, this.revision);
  final bool enabled;
  final String revision;

  factory VaultLiveControl.fromJson(Map<String, dynamic> j) {
    final enabled = j['enabled'], revision = j['revision'];
    if (enabled is! bool || revision is! String || revision.isEmpty) {
      throw const FormatException('Invalid Vault live approvals status');
    }
    return VaultLiveControl(enabled, revision);
  }
}

class VaultLiveScope {
  const VaultLiveScope(this.provider, this.agent, this.repository);
  final String provider, agent, repository;

  factory VaultLiveScope.fromJson(Map<String, dynamic> json) {
    final provider = json['provider'],
        agent = json['agent'],
        repo = json['repository'];
    if (!liveVaultProviders.containsKey(provider) ||
        agent is! String ||
        agent.isEmpty ||
        repo is! String ||
        repo.isEmpty) {
      throw const FormatException('Unrecognized live approval scope');
    }
    return VaultLiveScope(provider as String, agent, repo);
  }
}

class VaultRuleDocument {
  const VaultRuleDocument(
    this.name,
    this.revision,
    this.rules,
    this.providers, {
    this.liveSupported = false,
    this.vaultLiveEnabled,
    this.liveProviders = const [],
    this.live,
  });
  final String name, revision;
  final List<String> rules;
  final List<String> providers;
  final bool liveSupported;
  final bool? vaultLiveEnabled;
  final List<String> liveProviders;
  final VaultLiveScope? live;
  factory VaultRuleDocument.fromJson(String expected, Map<String, dynamic> j) {
    final live = j['live'] == null
        ? null
        : VaultLiveScope.fromJson(j['live'] as Map<String, dynamic>);
    final supports = j['live_supported'] == true;
    if (j['name'] != expected ||
        (live != null && !supports) ||
        j['mode'] != (live == null ? 'preview_only' : 'scoped_live') ||
        (j['revision'] as String).isEmpty) {
      throw const FormatException('Unsupported vault rule document');
    }
    return VaultRuleDocument(
      expected,
      j['revision'] as String,
      (j['rules'] as List).cast<String>(),
      (j['providers'] as List)
          .whereType<String>()
          .where(vaultRuleProviders.containsKey)
          .toList(),
      liveSupported: supports,
      vaultLiveEnabled: j['vault_live_enabled'] as bool?,
      liveProviders: supports
          ? (j['live_providers'] as List)
              .whereType<String>()
              .where(liveVaultProviders.containsKey)
              .toSet()
              .toList()
          : const [],
      live: live,
    );
  }
}

class VaultRulePreview {
  const VaultRulePreview(this.matches, this.reason);
  final bool matches;
  final String reason;
  factory VaultRulePreview.fromJson(String revision, Map<String, dynamic> j) {
    if (j['mode'] != 'preview_only' ||
        j['revision'] != revision ||
        !['would_match', 'ask'].contains(j['decision'])) {
      throw const FormatException('Unexpected vault rule preview');
    }
    return VaultRulePreview(
      j['decision'] == 'would_match',
      j['reason'] as String,
    );
  }
}

class VaultRuleConflict implements Exception {
  const VaultRuleConflict();
}
